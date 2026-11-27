param(
    [switch]$NoModelStart,
    [switch]$SelfTest,
    [ValidateSet('Normal','Empty','Imported','ModelStarting','ModelReady','Analyzing','Complete','QualityPass','QualityWarning','QualityBlocked','Repairing','Repaired','Error')][string]$PreviewScenario='Normal',
    [ValidateSet('Home','Script','Assets','Storyboard','Quality','Prompts','Production','Export','Placeholder')][string]$PreviewPage='Home',
    [int]$PreviewWidth=1440,[int]$PreviewHeight=900,
    [ValidateSet(1.0,1.25,1.5)][double]$UiScale=1.0,
    [ValidateSet('人物','场景','道具','素材','缺图核对','数据问题')][string]$PreviewAssetCategory='人物',
    [switch]$PreviewSelectFirst,
    [string]$CapturePath='',
    [switch]$DisableRecoveryTimer,
    [switch]$SkipRecoveryPrompt
)

$ErrorActionPreference='Stop'
$workbenchRoot=Split-Path -Parent $MyInvocation.MyCommand.Path
$projectRoot=Split-Path -Parent $workbenchRoot
$recoveryRoot=Join-Path $projectRoot '便携运行环境\状态\自动恢复'
$projectFilesRoot=Join-Path $projectRoot '项目输出\可编辑项目'
$runtimeErrorLog=Join-Path $projectRoot '便携运行环境\日志\wpf-runtime-error.log'
[void][IO.Directory]::CreateDirectory($recoveryRoot);[void][IO.Directory]::CreateDirectory($projectFilesRoot)
$env:OLLAMA_NO_CLOUD='1'

Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
Import-Module (Join-Path $workbenchRoot 'wpf_runtime.psm1') -Force -DisableNameChecking
$script:InstanceGuard=$null
if(-not$SelfTest-and-not$CapturePath-and$PreviewScenario-eq'Normal'){
    $script:InstanceGuard=Enter-AiMangaSingleInstance
    if(-not$script:InstanceGuard.Acquired){
        [Windows.MessageBox]::Show('AI漫剧工作台已经打开。请切换到任务栏中的现有窗口，不要重复启动。','AI漫剧工作台','OK','Information')|Out-Null
        Exit-AiMangaSingleInstance $script:InstanceGuard
        exit 0
    }
}
Import-Module (Join-Path $projectRoot 'background_tasks.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $projectRoot 'process_cleanup.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $projectRoot 'model_startup.psm1') -DisableNameChecking
Import-Module (Join-Path $projectRoot 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $projectRoot 'unified_state.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $projectRoot 'story_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $projectRoot 'production_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $projectRoot 'vision_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $projectRoot 'asset_coverage.psm1') -DisableNameChecking
Import-Module (Join-Path $projectRoot 'unified_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $workbenchRoot 'wpf_state_adapter.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $workbenchRoot 'wpf_navigation.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $workbenchRoot 'wpf_dialogs.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $workbenchRoot 'wpf_asset_adapter.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $workbenchRoot 'wpf_storyboard_adapter.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $workbenchRoot 'wpf_quality_adapter.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $workbenchRoot 'wpf_vision_adapter.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $workbenchRoot 'wpf_production_adapter.psm1') -Force -DisableNameChecking

function Import-WpfXaml {
    param([string]$Path)
    $stream=[IO.File]::Open($Path,'Open','Read','ReadWrite')
    try{return [Windows.Markup.XamlReader]::Load($stream)}finally{$stream.Dispose()}
}
function Find-Control {
    param([string]$Name)
    $value=$window.FindName($Name)
    if($null-eq$value-and$productionWorkspace){$value=$productionWorkspace.FindName($Name)}
    if($null-eq$value){throw "WPF控件不存在：$Name"}
    return $value
}
function Get-SafeErrorSummary {
    param([string]$Message)
    $line=([string]$Message -split "`r?`n" | Select-Object -First 1) -replace '(?i)[A-Z]:\\[^\r\n]+','[本地路径]'
    if($line.Length-gt240){$line=$line.Substring(0,240)+'…'}
    return $line
}

$application=[Windows.Application]::Current;if($null-eq$application){$application=New-Object Windows.Application};$application.ShutdownMode='OnExplicitShutdown'
Register-AiMangaRuntimeErrorHandlers -Application $application -LogPath $runtimeErrorLog
$theme=Import-WpfXaml (Join-Path $projectRoot 'ui-v2-prototype\Theme.xaml');$application.Resources.MergedDictionaries.Add($theme)
$window=Import-WpfXaml (Join-Path $workbenchRoot 'MainWindow.xaml')
$productionWorkspace=Import-WpfXaml (Join-Path $workbenchRoot 'ProductionWorkspace.xaml')
$pageHost=$window.FindName('PageHost');$pageHost.Children.Insert($pageHost.Children.Count-1,$productionWorkspace)
$window.Width=[Math]::Max($window.MinWidth,$PreviewWidth/$UiScale);$window.Height=[Math]::Max($window.MinHeight,$PreviewHeight/$UiScale)
$script:Session=New-WpfWorkbenchSession -ProjectRoot $projectRoot -RecoveryRoot $recoveryRoot
$script:CurrentTask=$null;$script:CurrentTaskKind='';$script:TaskStage='';$script:OwnedModelIdentities=@{};$script:ModelHelperIdentity=$null
$script:TextPreparationTask=$null;$script:PendingAnalysis=$null;$script:VisionLastUsedAt=$null;$script:VisionIdleMinutes=12;$script:ProjectOperationInProgress=$false
$script:TextHelperResultPath=''
$script:CurrentPage='Home';$script:AssetCategory='人物';$script:SelectedEntityId='';$script:EntityEditorDirty=$false;$script:UpdatingEntityEditor=$false;$script:SelectedShotId='';$script:ShotEditorDirty=$false;$script:AllowClose=$false;$script:CapturePath=$CapturePath;$script:CaptureTimer=$null;$script:CaptureError='';$script:ModelHelperPid=$null;$script:ModelHelperStatusPath=''
$script:OwnedVisionIdentities=@{};$script:OwnedVisionPids=[Collections.Generic.HashSet[int]]::new();$script:VisionHelperStatusPath='';$script:VisionQueue=@();$script:VisionQueueIndex=0;$script:VisionPaused=$false;$script:VisionStopAfterCurrent=$false;$script:VisionForce=$false;$script:VisionBatchStarted=$null;$script:VisionBackendStatus='未启动';$script:MediaPage=0;$script:MediaPageSize=24;$script:MediaViewItems=@();$script:SelectedMediaId='';$script:PendingVisionStart=$false

$names=@('HomePage','ScriptPage','PlaceholderPage','NavHome','NavScript','NavAssets','NavProduction','TopProjectName','SaveStateText','ProjectPathText','ModelDot','ModelStateText','ModelElapsedText','RetryModelButton','ModelErrorButton','NewButton','OpenButton','SaveButton','SaveAsButton','HomeNewButton','HomeOpenButton','HomeCoreStatus','ProjectNameInput','EpisodeInput','ImportScriptButton','ScriptEditor','ScriptMetaText','SourceFileText','SceneCountText','CharacterCountText','PropCountText','ScriptAssetCountText','AnalysisStatusText','PageModelStateText','AnalysisSummaryText','AnalyzeButton','PageSaveButton','GoAssetsButton','PlaceholderEyebrow','PlaceholderTitle','PlaceholderMessage','BackToScriptButton','ToastPanel','ToastText','TaskDot','TaskNameText','TaskStageText','TaskElapsedText','CancelTaskButton','MinimizeButton','MaximizeButton','CloseButton','TitleBarDrag')
$names+=@('CharacterEvidencePanel','CharacterIdentityEvidenceList','CharacterAliasEvidenceList','SceneCastPanel','SceneCastSummary','SceneCastEvidenceList')
$names+=@('AssetCoverageTab','CoveragePanel','CoverageSummary','CoverageFilter','CoverageRows','CoverageDetailPanel','CoverageEntityTitle','CoverageEvidence','CoverageMatches','OpenCoverageMatch','CoverageBrokenSummary','CoverageBrokenFiles','CoveragePoolButton','CoverageConfirmButton','CoverageSkipButton','CoveragePreviousPage','CoverageNextPage','CoveragePageBar','CoveragePageText')
$names+=@('AssetsPage','StoryboardPage','QualityPage','AssetsStatusText','ConfirmAssetsButton','GoOrganizerButton','AssetCharactersTab','AssetScenesTab','AssetPropsTab','AssetMediaTab','AssetIssuesTab','AddEntityButton','DeleteEntityButton','EntityList','CharacterPanel','ScenePanel','PropPanel','MediaPanel','IssuesPanel','CharacterNameInput','CharacterAliasesInput','CharacterIdentityInput','CharacterAgeInput','CharacterGenderInput','CharacterAppearanceInput','CharacterHairInput','CharacterClothingInput','CharacterPersonalityInput','CharacterVoiceInput','CharacterStatusInput','SaveEntityButton','MergeCharacterButton','SceneNameInput','SceneLocationInput','SceneTimeInput','SceneEnvironmentInput','SceneSourceInput','SceneStatusInput','SaveSceneButton','PropNameInput','PropAliasesInput','PropDescriptionInput','PropOwnerInput','PropImportanceInput','PropStatusInput','SavePropButton','ImportAssetsButton','ImportAssetFolderButton','ScanSubfoldersCheck','OrganizerOutputInput','BrowseOrganizerOutputButton','AssetCountText','VisionStatusText','StartVisionButton','PauseVisionButton','ResumeVisionButton','StopVisionButton','VisionProgressBar','VisionProgressText','MediaFilter','RetryFailedVisionButton','RecognizeSelectedButton','MediaList','PreviousMediaPageButton','NextMediaPageButton','MediaPageText','EntityInfoPanel','MediaDetailPanel','MediaPreview','MediaPathText','MediaAiText','MediaCategoryInput','MediaSuggestedNameInput','MediaLinkType','MediaLinkTarget','MediaLinkId','ConfirmMediaButton','ReturnPendingButton','BatchConfirmMediaButton','CopyOrganizedAssetsButton','OpenOrganizerReportButton','DataIssueList','JumpIssueButton','EntityIdText','EntityReferenceText')
$names+=@('StoryboardStatusText','GenerateStoryboardButton','CheckStoryboardButton','ShotList','DeleteShotButton','MoveShotUpButton','MoveShotDownButton','ShotIdText','ShotQualityBadge','ShotDurationInput','ShotSizeInput','ShotAngleInput','ShotMovementInput','ShotVisualInput','ShotActionInput','ShotCharacterList','ShotPropList','ShotDialogueInput','ShotVoiceInput','ShotSoundInput','ShotScreenTextInput','ShotContinuityInput','ShotEvidenceInput','SaveShotButton','ShotReferenceHint','QualityStatusText','QualityFilter','CheckCurrentButton','CheckAllButton','QualityIssueList','QualitySourceText','QualityCurrentText','QualityGateText','JumpToShotButton','ConfirmWarningsButton','QualityRuleText','QualitySuggestionText','AutoRepairButton','RegenerateShotButton','RepairHistoryText')
$ui=@{};foreach($name in $names){$ui[$name]=Find-Control $name}
$productionNames=@('NavMedia','NavExport','TopVisionStateText','PromptPage','ProductionPage','ExportPage','PromptFilter','GenerateAllPromptsButton','RegenerateStalePromptsButton','PromptPageStatusText','PromptShotList','PromptContextText','PromptHistoryList','PromptGateText','PromptMethodText','PromptEditor','GenerateCurrentPromptButton','SavePromptEditButton','ConfirmPromptButton','CopyPromptButton','ExportPromptsButton','JumpPromptQualityButton','ProductionStatsText','ProductionFilter','ProductionShotList','ProductionShotTitle','ProductionRiskText','ImageStatusInput','VideoStatusInput','EditStatusInput','ProductionVersionInput','ProductionAttemptsInput','ProductionFailuresInput','ProductionToolInput','ProductionMinutesInput','ProductionStartInput','ProductionEndInput','ProductionFailureInput','ProductionNoteInput','SaveProductionRowButton','ApplyProductionSelectionButton','GoExportButton','ExportAssessmentText','ExportOutputInput','BrowseExportOutputButton','ExportFormalButton','ExportDraftButton','LastExportText','OpenLastExportButton','ExportHistoryList')
foreach($name in $productionNames){$ui[$name]=Find-Control $name};$names+=$productionNames
$pageMap=@{Home=$ui.HomePage;Script=$ui.ScriptPage;Assets=$ui.AssetsPage;Placeholder=$ui.PlaceholderPage;Production=$ui.ProductionPage;Export=$ui.ExportPage};$navMap=@{Home=$ui.NavHome;Script=$ui.NavScript;Assets=$ui.NavAssets;Production=$ui.NavProduction;Export=$ui.NavExport;Media=$ui.NavMedia}

$script:ToastTimer=New-Object Windows.Threading.DispatcherTimer;$script:ToastTimer.Interval=[TimeSpan]::FromSeconds(2.6);$script:ToastTimer.Add_Tick({$script:ToastTimer.Stop();$ui.ToastPanel.Opacity=0})
function Show-Toast {param([string]$Text);$ui.ToastText.Text=$Text;$ui.ToastPanel.Opacity=1;$script:ToastTimer.Stop();$script:ToastTimer.Start()}
$script:VisionCompletedCount=0
function Set-Dirty {param([bool]$Dirty=$true);$script:Session.IsDirty=$Dirty;Update-Header}
function Update-Header {
    $state=$script:Session.State;$projectFolder=Get-WpfSessionProjectFolder $script:Session;$ui.TopProjectName.Text=[string]$state.project_name;$ui.SaveStateText.Text=$(if($script:Session.IsDirty){'● 有未保存修改'}elseif($projectFolder){'已保存'}else{'尚未保存'});$ui.SaveStateText.Foreground=$window.FindResource($(if($script:Session.IsDirty){'ErrorBrush'}elseif($projectFolder){'SuccessBrush'}else{'SecondaryTextBrush'}));$ui.ProjectPathText.Text=Get-WpfCompactPath $projectFolder 64;$ui.ProjectPathText.ToolTip=$(if($projectFolder){$projectFolder}else{'尚未选择项目文件夹'});$window.Title="AI漫剧工作台 · $($state.project_name)$(if($script:Session.IsDirty){' *'})"
}
function Update-ModelUi {
    $status=$script:Session.TextModelStatus;$ui.ModelStateText.Text="文本模型 · $status";$ui.PageModelStateText.Text=$status
    $key=switch($status){'可用'{'SuccessBrush'}'启动失败'{'ErrorBrush'}'正在启动'{'AccentHighlightBrush'}'正在加载模型'{'AccentHighlightBrush'}default{'WeakTextBrush'}};$ui.ModelDot.Fill=$window.FindResource($key);$ui.ModelStateText.Foreground=$window.FindResource($key);$ui.PageModelStateText.Foreground=$window.FindResource($key)
    $ui.RetryModelButton.Visibility=$(if($status-in@('未启动','启动失败')){'Visible'}else{'Collapsed'});$ui.RetryModelButton.Content=$(if($status-eq'未启动'){'启动'}else{'重试'});$ui.RetryModelButton.IsEnabled=(-not$script:CurrentTask-and-not$script:TextPreparationTask-and-not$script:VisionPaused-and-not$script:PendingVisionStart-and($script:VisionStopAfterCurrent-or$script:VisionQueueIndex-ge$script:VisionQueue.Count));$ui.ModelErrorButton.Visibility=$(if($script:Session.LastErrorSummary){'Visible'}else{'Collapsed'})
    $ready=$status-eq'可用';$hasText=-not[string]::IsNullOrWhiteSpace($ui.ScriptEditor.Text);$idle=$null-eq$script:CurrentTask;$visionBusy=$script:VisionPaused-or$script:PendingVisionStart-or(-not$script:VisionStopAfterCurrent-and$script:VisionQueueIndex-lt$script:VisionQueue.Count)
    $ui.AnalyzeButton.IsEnabled=$hasText-and$idle-and-not$visionBusy-and-not$script:PendingAnalysis
    $ui.AnalyzeButton.Content=$(if(-not$hasText){'请先输入剧本'}elseif($script:PendingAnalysis){'模型就绪后自动分析'}elseif(-not$idle){'任务进行中'}elseif(-not$ready){'启动模型并分析'}else{'分析当前剧本'})
}
function Update-HomeUi {
    $hasWork=(@($script:Session.State.assets).Count-gt0)-or(-not[string]::IsNullOrWhiteSpace($script:Session.State.source_text))
    $window.FindName('HomeCurrentWork').Visibility=$(if($hasWork){'Visible'}else{'Collapsed'})
    $window.FindName('HomeContinueButton').IsEnabled=$hasWork
    $window.FindName('HomeContinueButton').Style=$window.FindResource('PrimaryButton')
    $ui.HomeNewButton.Style=$window.FindResource($(if($hasWork){'SecondaryButton'}else{'PrimaryButton'}))
    $ui.HomeCoreStatus.Text=$(if(@($script:Session.State.assets).Count){"$(@($script:Session.State.assets).Count) 张素材 · 可继续检查与整理"}elseif($hasWork){'剧本已输入 · 可继续分析'}else{'选择素材开始，也可以先导入剧本'})
}
function Test-VisionMutationBusy {
    return [bool]($script:CurrentTask-or$script:TextPreparationTask-or$script:VisionPaused-or$script:PendingVisionStart-or(-not$script:VisionStopAfterCurrent-and$script:VisionQueueIndex-lt$script:VisionQueue.Count))
}
function Update-ScriptUi {
    $script:Session.SuppressUiEvents=$true
    try{
        $state=$script:Session.State
        $ui.ProjectNameInput.Text=[string]$state.project_name
        $ui.EpisodeInput.Text=[string]$state.episode_hint
        $ui.ScriptEditor.Text=[string]$state.source_text
        $ui.SourceFileText.Text=$(if($state.source_file){[IO.Path]::GetFileName([string]$state.source_file)}else{'未导入文件'})
        $ui.SourceFileText.ToolTip=$(if($state.source_file){$state.source_file}else{'未导入文件'})
        $saveLabel=$(if($script:Session.IsDirty){'有未保存修改'}elseif($script:Session.ProjectFilePath){'已保存'}else{'尚未保存'})
        $ui.ScriptMetaText.Text="$(([string]$state.source_text).Length) 字 · $saveLabel"
        $ui.SceneCountText.Text='{0:D2}' -f @($state.scenes).Count
        $ui.CharacterCountText.Text='{0:D2}' -f @($state.characters).Count
        $ui.PropCountText.Text='{0:D2}' -f @($state.props).Count
        $ui.ScriptAssetCountText.Text='{0:D2}' -f @($state.assets).Count
        $sceneCount=@($state.scenes).Count
        Update-HomeUi
        $ui.AnalysisStatusText.Text=$(if($sceneCount){'分析完成'}elseif($state.source_text){'等待分析'}else{'等待剧本'})
        $ui.AnalysisStatusText.Foreground=$window.FindResource($(if($sceneCount){'SuccessBrush'}else{'WarningBrush'}))
        if($sceneCount){$ui.AnalysisSummaryText.Text="当前剧本包含：$sceneCount 个场景、$(@($state.characters).Count) 个人物、$(@($state.props).Count) 个道具。"}
        else{$ui.AnalysisSummaryText.Text='输入或导入剧本后，点击分析。文本模型会按需启动。'}
    }finally{$script:Session.SuppressUiEvents=$false}
    Update-Header
    Update-ModelUi
}
function Sync-StateFromUi {param([switch]$MarkDirty);if($script:EntityEditorDirty-and-not(Save-EntityEditor -Quiet -NoRefresh)){throw '人物、场景或道具的修改尚未写入项目，请检查当前记录。'};if($script:ProductionEditorDirty){Save-PendingProductionEdit};if($script:PromptEditorDirty){[void](Save-CurrentPromptEdit)};Update-WpfSessionScriptFields -Session $script:Session -ProjectName $ui.ProjectNameInput.Text -EpisodeHint $ui.EpisodeInput.Text -SourceFile $script:Session.State.source_file -SourceText $ui.ScriptEditor.Text -MarkDirty:$MarkDirty | Out-Null}
function Get-SelectedIndex {param($List);if($List.SelectedIndex-ge0){return [int]$List.SelectedIndex};return -1}
function Set-ComboText {param($Combo,[string]$Text);foreach($item in @($Combo.Items)){$value=$(if($item-is[Windows.Controls.ComboBoxItem]){[string]$item.Content}else{[string]$item});if($value-eq$Text){$Combo.SelectedItem=$item;return}};$Combo.SelectedIndex=0}
function Get-ComboText {param($Combo);if($Combo.SelectedItem){return $(if($Combo.SelectedItem-is[Windows.Controls.ComboBoxItem]){[string]$Combo.SelectedItem.Content}else{[string]$Combo.SelectedItem})};return ''}

function Update-AssetsUi {
    if($script:EntityEditorDirty-and-not(Save-EntityEditor -Quiet -NoRefresh)){return}
    # Presentation only: retain the shared project state and all business events.
    $sidebar=$window.FindName('AssetSidebarColumn')
    if($sidebar){$sidebar.Width=[Windows.GridLength]::new($(if($script:AssetCategory-eq'素材'){112}else{208}))}
    $pageTitle=$window.FindName('AssetPageTitle');if($pageTitle){$pageTitle.Text=$(if($script:AssetCategory-eq'素材'){'素材整理'}else{'资产设定'})}
    $ui.ConfirmAssetsButton.Visibility=$(if($script:AssetCategory-eq'素材'){'Collapsed'}else{'Visible'});$ui.GoOrganizerButton.Visibility=$ui.ConfirmAssetsButton.Visibility
    $assetTabs=@{'人物'=$ui.AssetCharactersTab;'场景'=$ui.AssetScenesTab;'道具'=$ui.AssetPropsTab;'素材'=$ui.AssetMediaTab;'缺图核对'=$ui.AssetCoverageTab;'数据问题'=$ui.AssetIssuesTab}
    foreach($category in $assetTabs.Keys){$assetTabs[$category].Style=$window.FindResource($(if($category-eq$script:AssetCategory){'AssetNavButtonActive'}else{'AssetNavButton'}))}
    if($script:CurrentPage-eq'Assets'){$ui.NavAssets.Style=$window.FindResource($(if($script:AssetCategory-eq'素材'){'NavButton'}else{'NavButtonActive'}));$ui.NavMedia.Style=$window.FindResource($(if($script:AssetCategory-eq'素材'){'NavButtonActive'}else{'NavButton'}))}
    $ui.ImportAssetFolderButton.Style=$window.FindResource($(if(@($script:Session.State.assets).Count){'SecondaryButton'}else{'PrimaryButton'}))
    foreach($name in @('MediaTaskToolbar','MediaFilterToolbar','MediaPageToolbar','MediaBatchActions')){$control=$window.FindName($name);if($control){$control.Visibility=$(if(@($script:Session.State.assets).Count){'Visible'}else{'Collapsed'})}}
    $state=$script:Session.State;$ui.CharacterPanel.Visibility='Collapsed';$ui.ScenePanel.Visibility='Collapsed';$ui.PropPanel.Visibility='Collapsed';$ui.MediaPanel.Visibility='Collapsed';$ui.IssuesPanel.Visibility='Collapsed';$ui.CoveragePanel.Visibility='Collapsed';$ui.CoverageDetailPanel.Visibility='Collapsed';$ui.EntityInfoPanel.Visibility='Visible';$ui.MediaDetailPanel.Visibility='Collapsed'
    $ui.AddEntityButton.Visibility=$(if($script:AssetCategory-in@('人物','场景','道具')){'Visible'}else{'Collapsed'});$ui.DeleteEntityButton.Visibility=$ui.AddEntityButton.Visibility
    switch($script:AssetCategory){
        '人物'{$script:EntityItems=@($state.characters);$ui.CharacterPanel.Visibility='Visible';$labels=@($script:EntityItems|ForEach-Object{"$($_.canonical_name)  ·  $($_.status)"})}
        '场景'{$script:EntityItems=@($state.scenes);$ui.ScenePanel.Visibility='Visible';$labels=@($script:EntityItems|ForEach-Object{$number=if($_.legacy_scene_id){$_.legacy_scene_id}else{$_.scene_id};"$number  ·  $($_.name)  ·  $($_.time_of_day)"})}
        '道具'{$script:EntityItems=@($state.props);$ui.PropPanel.Visibility='Visible';$labels=@($script:EntityItems|ForEach-Object{"$($_.name)  ·  $($_.importance)"})}
        '素材'{
            $script:EntityItems=@($state.assets);$ui.MediaPanel.Visibility='Visible';$ui.EntityInfoPanel.Visibility='Collapsed';$ui.MediaDetailPanel.Visibility='Visible';$labels=@();$filter=Get-ComboText $ui.MediaFilter;if(-not$filter){$filter='全部'}
            $filtered=@($state.assets|Where-Object{$asset=$_;switch($filter){'未识别'{[string]$asset.vision_status-eq'未识别'}'人物'{[string]$asset.asset_type-eq'人物'}'场景'{[string]$asset.asset_type-eq'场景'}'道具'{[string]$asset.asset_type-eq'道具'}'待确认'{[string]$asset.match_status-in@('待确认','待人工确认')}'失败'{[string]$asset.vision_status-eq'失败'}'文件缺失'{[string]::IsNullOrWhiteSpace([string]$asset.file_path)-or-not(Test-Path -LiteralPath ([string]$asset.file_path) -PathType Leaf)}'重复'{-not[string]::IsNullOrWhiteSpace([string]$asset.duplicate_of_asset_id)}default{$true}}})
            $oldPage=$script:MediaPage;$page=Get-WpfVisionMediaPage -Assets $filtered -PageIndex $script:MediaPage -PageSize $script:MediaPageSize;$script:MediaPage=$page.PageIndex;$script:MediaItems=$page.Items
            $script:MediaViewItems=@($script:MediaItems|ForEach-Object{New-WpfMediaViewItem $_ 96});$ui.MediaList.ItemsSource=$script:MediaViewItems
            $summary=Get-WpfVisionBatchSummary $state;$ui.AssetCountText.Text="$($summary.Total) 个素材 · 成功 $($summary.Success) · 待确认 $($summary.Pending) · 失败 $($summary.Failed)";$ui.MediaPageText.Text=$page.Text;$ui.MediaPageText.ToolTip="当前筛选：$filter；每页最多 $($script:MediaPageSize) 张。滚动浏览当前页，使用上一页/下一页查看其余素材。";$ui.PreviousMediaPageButton.IsEnabled=$page.CanPrevious;$ui.NextMediaPageButton.IsEnabled=$page.CanNext;$window.FindName('MediaPageToolbar').Visibility=$(if($page.CanPrevious-or$page.CanNext){'Visible'}else{'Collapsed'});$window.FindName('MediaEmptyTitle').Text=$(if(@($state.assets).Count){'没有符合条件的图片'}else{'暂无素材'});$window.FindName('MediaEmptyMessage').Text=$(if(@($state.assets).Count){'切换筛选条件，查看其他素材。'}else{'选择图片或文件夹，开始整理。'})
            if($oldPage-ne$script:MediaPage){Reset-WpfVisionMediaScroll $ui.MediaList}
            $ui.OrganizerOutputInput.Text=[string]$state.asset_organizer.output_root;$ui.ScanSubfoldersCheck.IsChecked=[bool]$state.asset_organizer.scan_subfolders;$reportPath=[string]$state.asset_organizer.last_report_dir;$ui.OpenOrganizerReportButton.IsEnabled=(-not[string]::IsNullOrWhiteSpace($reportPath)-and(Test-Path -LiteralPath $reportPath -PathType Container));Update-VisionUi
        }
        '缺图核对' {
            $script:EntityItems=@();$labels=@();$ui.EntityInfoPanel.Visibility='Collapsed'
            $ui.CoveragePanel.Visibility='Visible';$ui.CoverageDetailPanel.Visibility='Visible'
            $script:AssetCoverage=Get-AssetImageCoverage $state
            $counts=$script:AssetCoverage.summary
            $ui.CoverageSummary.Text=if(@($script:AssetCoverage.rows).Count){"已有确认图片 $($counts.confirmed) · 有候选待核对 $($counts.candidate) · 尚未找到图片 $($counts.unmatched)"}else{'请先分析剧本，或在资产设定中添加人物、场景、道具。'}
            $ui.CoverageBrokenSummary.Text="不可用源图片 $($counts.unavailable) 张 · 可用但未关联 $($counts.unlinked) 张"
            $ui.CoverageBrokenFiles.ItemsSource=$script:AssetCoverage.unavailable
            Update-CoverageRows
        }
        '数据问题'{$script:EntityItems=@();$ui.IssuesPanel.Visibility='Visible';$script:DataIssues=@(Get-WpfUnifiedIssues $state);$labels=@();$ui.DataIssueList.ItemsSource=@($script:DataIssues|ForEach-Object{"[$($_.level)] $($_.type) · $($_.message)"})}
    }
    $ui.CharacterEvidencePanel.Visibility='Collapsed'
    $ui.SceneCastPanel.Visibility='Collapsed'
    $ui.EntityIdText.Text='选择一条记录'
    $ui.EntityReferenceText.Text=''
    $selectedId=$script:SelectedEntityId
    $ui.EntityList.ItemsSource=$labels
    if($script:AssetCategory-in@('人物','场景','道具')){
        $idField=switch($script:AssetCategory){'人物'{'character_id'}'场景'{'scene_id'}'道具'{'prop_id'}}
        $selectedIndex=-1
        for($i=0;$i-lt$script:EntityItems.Count;$i++){if($selectedId-and[string]$script:EntityItems[$i].$idField-eq$selectedId){$selectedIndex=$i;break}}
        if($selectedIndex-ge0){$ui.EntityList.SelectedIndex=$selectedIndex;Show-EntityDetail}else{$script:SelectedEntityId=''}
        foreach($panel in @($ui.CharacterPanel,$ui.ScenePanel,$ui.PropPanel)){$panel.IsEnabled=($selectedIndex-ge0)}
    }
    $all=@($state.characters)+@($state.scenes)+@($state.props);$confirmed=@($all|Where-Object{[string]$_.status -eq '已确认'}).Count
    $ui.AssetsStatusText.Text=$(if(-not@($state.scenes).Count){'选择素材开始整理，也可以先到剧本分析提取资产。'}else{"人物 $(@($state.characters).Count) · 场景 $(@($state.scenes).Count) · 道具 $(@($state.props).Count) · 设定已确认 $confirmed/$($all.Count)"})
    $ui.ConfirmAssetsButton.IsEnabled=(@($state.scenes).Count-gt0);$ui.GoOrganizerButton.IsEnabled=(@($state.scenes).Count-gt0)
}
. (Join-Path $workbenchRoot 'Connect-CoverageReview.ps1')
function Open-CoverageMatch {
    $match=$ui.CoverageMatches.SelectedItem
    if(-not $match){return}
    $ids=@($script:Session.State.assets | ForEach-Object asset_id)
    $position=[Array]::IndexOf($ids,$match.asset_id)
    if($position -lt 0){return}
    Set-ComboText $ui.MediaFilter '全部'
    $script:MediaPage=[int][Math]::Floor($position / $script:MediaPageSize)
    Select-AssetCategory '素材'
    $ui.MediaList.SelectedIndex=$position % $script:MediaPageSize
    if($ui.MediaList.SelectedItem){$ui.MediaList.ScrollIntoView($ui.MediaList.SelectedItem)}
}
function Update-CharacterEvidenceUi {
    param($Character)
    $view = Get-WpfCharacterEvidenceView -Character $Character -Identity $ui.CharacterIdentityInput.Text -Aliases @(Split-WpfNames $ui.CharacterAliasesInput.Text) -OriginalText $script:Session.State.source_text
    $ui.CharacterIdentityEvidenceList.ItemsSource = $view.Identities
    $ui.CharacterAliasEvidenceList.ItemsSource = $view.Aliases
}
function Show-EntityDetail {
    if($script:EntityEditorDirty-and-not(Save-EntityEditor -Quiet -NoRefresh)){return}
    $index=Get-SelectedIndex $ui.EntityList;if($index-lt0-or$index-ge@($script:EntityItems).Count){return};$item=$script:EntityItems[$index]
    foreach($panel in @($ui.CharacterPanel,$ui.ScenePanel,$ui.PropPanel)){$panel.IsEnabled=$true}
    $script:UpdatingEntityEditor=$true
    try{
    if($script:AssetCategory-eq'人物'){$script:SelectedEntityId=[string]$item.character_id;$ui.CharacterNameInput.Text=[string]$item.canonical_name;$ui.CharacterAliasesInput.Text=@($item.aliases)-join'、';$ui.CharacterIdentityInput.Text=[string]$item.identity;$ui.CharacterAgeInput.Text=[string]$item.age_range;$ui.CharacterGenderInput.Text=[string]$item.gender;$ui.CharacterAppearanceInput.Text=[string]$item.appearance;$ui.CharacterHairInput.Text=[string]$item.hairstyle;$ui.CharacterClothingInput.Text=[string]$item.clothing;$ui.CharacterPersonalityInput.Text=[string]$item.personality;$ui.CharacterVoiceInput.Text=[string]$item.voice;Set-ComboText $ui.CharacterStatusInput ([string]$item.status);$type='人物'}
    elseif($script:AssetCategory-eq'场景'){$script:SelectedEntityId=[string]$item.scene_id;$ui.SceneNameInput.Text=[string]$item.name;$ui.SceneLocationInput.Text=[string]$item.location;$ui.SceneTimeInput.Text=[string]$item.time_of_day;$ui.SceneEnvironmentInput.Text=[string]$item.environment_description;$ui.SceneSourceInput.Text=[string]$item.source_text;$ui.SceneStatusInput.Text=[string]$item.status;$type='场景'}
    else{$script:SelectedEntityId=[string]$item.prop_id;$ui.PropNameInput.Text=[string]$item.name;$ui.PropAliasesInput.Text=@($item.aliases)-join'、';$ui.PropDescriptionInput.Text=[string]$item.description;$ui.PropOwnerInput.Text=[string]$item.owner_character_id;$ui.PropImportanceInput.Text=[string]$item.importance;$ui.PropStatusInput.Text=[string]$item.status;$type='道具'}
    $ui.CharacterEvidencePanel.Visibility='Collapsed'
    $ui.SceneCastPanel.Visibility='Collapsed'
    if ($type -eq '人物') {
        Update-CharacterEvidenceUi $item
        $ui.CharacterEvidencePanel.Visibility='Visible'
    } elseif ($type -eq '场景') {
        $castView=Get-WpfSceneCastView $item $script:Session.State.source_text
        $ui.SceneCastEvidenceList.ItemsSource=$castView.Rows
        $ui.SceneCastSummary.Text=$castView.Summary
        $ui.SceneCastPanel.Visibility='Visible'
    }
    $ui.EntityInfoPanel.ScrollToTop()
    $refs=Get-WpfEntityReferences $script:Session.State $type $script:SelectedEntityId;$ui.EntityIdText.Text="$type ID`r`n$($script:SelectedEntityId)";$ui.EntityReferenceText.Text="引用：$($refs.ShotCount) 个镜头 · 素材：$($refs.AssetCount) 个"
    }finally{$script:UpdatingEntityEditor=$false}
}
function Select-AssetCategory {param([string]$Category);if($script:EntityEditorDirty-and-not(Save-EntityEditor -Quiet -NoRefresh)){return};$script:AssetCategory=$Category;$script:SelectedEntityId='';Update-AssetsUi}
function On-EntityEditorChanged {
    param($Sender)
    if($script:UpdatingEntityEditor-or$script:Session.SuppressUiEvents-or-not$script:SelectedEntityId-or$script:AssetCategory-notin@('人物','场景','道具')){return}
    if ($script:AssetCategory -eq '人物' -and ($Sender -eq $ui.CharacterIdentityInput -or $Sender -eq $ui.CharacterAliasesInput)) {
        $character = $script:EntityItems | Where-Object character_id -eq $script:SelectedEntityId | Select-Object -First 1
        if ($character) { Update-CharacterEvidenceUi $character }
    }
    $script:EntityEditorDirty=$true;Set-Dirty $true
}
function Save-EntityEditor {
    param([switch]$Quiet,[switch]$NoRefresh)
    try{if(-not$script:SelectedEntityId){throw '请先选择一条记录。'};switch($script:AssetCategory){'人物'{$fields=@{canonical_name=$ui.CharacterNameInput.Text;aliases=@(Split-WpfNames $ui.CharacterAliasesInput.Text);identity=$ui.CharacterIdentityInput.Text;age_range=$ui.CharacterAgeInput.Text;gender=$ui.CharacterGenderInput.Text;appearance=$ui.CharacterAppearanceInput.Text;hairstyle=$ui.CharacterHairInput.Text;clothing=$ui.CharacterClothingInput.Text;personality=$ui.CharacterPersonalityInput.Text;voice=$ui.CharacterVoiceInput.Text;status=(Get-ComboText $ui.CharacterStatusInput)}}'场景'{$fields=@{name=$ui.SceneNameInput.Text;location=$ui.SceneLocationInput.Text;time_of_day=$ui.SceneTimeInput.Text;environment_description=$ui.SceneEnvironmentInput.Text;source_text=$ui.SceneSourceInput.Text;status=$ui.SceneStatusInput.Text}}'道具'{$fields=@{name=$ui.PropNameInput.Text;aliases=@(Split-WpfNames $ui.PropAliasesInput.Text);description=$ui.PropDescriptionInput.Text;owner_character_id=$ui.PropOwnerInput.Text;importance=$ui.PropImportanceInput.Text;status=$ui.PropStatusInput.Text}};default{throw '请先选择人物、场景或道具记录。'}};Update-WpfUnifiedEntity $script:Session.State $script:AssetCategory $script:SelectedEntityId $fields|Out-Null;$script:EntityEditorDirty=$false;Set-Dirty $true;if(-not$NoRefresh){Update-AssetsUi};if(-not$Quiet){Show-Toast "$($script:AssetCategory)设定已更新，请保存项目"};return $true}catch{Show-WpfNotice $window '无法保存设定' (Get-SafeErrorSummary $_.Exception.Message);return $false}}

function Update-StoryboardUi {
    $state=$script:Session.State;$script:ShotItems=@($state.storyboard.shots);$ui.ShotList.ItemsSource=@($script:ShotItems|ForEach-Object{"{0:D2}  {1}  ·  {2}"-f[int]$_.shot_number,[string]$_.shot_size,[string]$_.quality_status});$ui.StoryboardStatusText.Text=$(if(-not$script:ShotItems.Count){'尚未生成分镜；生成成功前不会覆盖旧状态。'}else{"共 $($script:ShotItems.Count) 个镜头 · 当前步骤 $($state.current_step)"});$ui.GenerateStoryboardButton.IsEnabled=([int]$state.current_step-ge2-and$null-eq$script:CurrentTask-and$script:Session.TextModelStatus-eq'可用');$ui.GenerateStoryboardButton.Content=$(if($script:ShotItems.Count){'重新生成分镜'}else{'生成分镜'});$ui.CheckStoryboardButton.IsEnabled=$script:ShotItems.Count-gt0
}
function Show-ShotDetail {
    $index=Get-SelectedIndex $ui.ShotList;if($index-lt0-or$index-ge@($script:ShotItems).Count){return};$shot=$script:ShotItems[$index];$script:SelectedShotId=[string]$shot.shot_id;$script:Session.SuppressUiEvents=$true
    try{$ui.ShotIdText.Text="$($shot.shot_id) · 场景 $($shot.scene_id)";$ui.ShotQualityBadge.Text=[string]$shot.quality_status;$ui.ShotDurationInput.Text=[string]$shot.duration_seconds;$ui.ShotSizeInput.Text=[string]$shot.shot_size;$ui.ShotAngleInput.Text=[string]$shot.camera_angle;$ui.ShotMovementInput.Text=[string]$shot.camera_movement;$ui.ShotVisualInput.Text=[string]$shot.visual_description;$ui.ShotActionInput.Text=[string]$shot.main_action;$ui.ShotDialogueInput.Text=[string]$shot.dialogue;$ui.ShotVoiceInput.Text=[string]$shot.voice_over;$ui.ShotSoundInput.Text=[string]$shot.sound_effect;$ui.ShotScreenTextInput.Text=[string]$shot.on_screen_text;$ui.ShotContinuityInput.Text=[string]$shot.continuity_notes;$ui.ShotEvidenceInput.Text=[string]$shot.source_evidence;$ui.ShotCharacterList.ItemsSource=@($script:Session.State.characters|ForEach-Object{"$($_.canonical_name)|$($_.character_id)"});$ui.ShotPropList.ItemsSource=@($script:Session.State.props|ForEach-Object{"$($_.name)|$($_.prop_id)"});$ui.ShotCharacterList.UnselectAll();for($i=0;$i-lt@($script:Session.State.characters).Count;$i++){if(@($shot.character_ids)-contains$script:Session.State.characters[$i].character_id){$ui.ShotCharacterList.SelectedItems.Add($ui.ShotCharacterList.Items[$i])}};$ui.ShotPropList.UnselectAll();for($i=0;$i-lt@($script:Session.State.props).Count;$i++){if(@($shot.prop_ids)-contains$script:Session.State.props[$i].prop_id){$ui.ShotPropList.SelectedItems.Add($ui.ShotPropList.Items[$i])}};$ui.ShotReferenceHint.Text="人物 $(@($shot.character_ids).Count) · 道具 $(@($shot.prop_ids).Count) · 素材 $(@($shot.asset_ids).Count)"}finally{$script:Session.SuppressUiEvents=$false;$script:ShotEditorDirty=$false}
}
function Save-SelectedShot {param([switch]$Silent);if(-not$script:SelectedShotId){return $false};try{$chars=@($ui.ShotCharacterList.SelectedItems|ForEach-Object{([string]$_-split'\|')[-1]});$props=@($ui.ShotPropList.SelectedItems|ForEach-Object{([string]$_-split'\|')[-1]});$duration=4.0;if(-not[double]::TryParse($ui.ShotDurationInput.Text,[ref]$duration)){throw '镜头时长必须是数字。'};$fields=@{duration_seconds=$duration;shot_size=$ui.ShotSizeInput.Text;camera_angle=$ui.ShotAngleInput.Text;camera_movement=$ui.ShotMovementInput.Text;visual_description=$ui.ShotVisualInput.Text;main_action=$ui.ShotActionInput.Text;character_ids=$chars;prop_ids=$props;dialogue=$ui.ShotDialogueInput.Text;voice_over=$ui.ShotVoiceInput.Text;sound_effect=$ui.ShotSoundInput.Text;on_screen_text=$ui.ShotScreenTextInput.Text;continuity_notes=$ui.ShotContinuityInput.Text;source_evidence=$ui.ShotEvidenceInput.Text};Update-WpfStoryboardShot $script:Session.State $script:SelectedShotId $fields|Out-Null;$script:ShotEditorDirty=$false;Set-Dirty $true;Update-StoryboardUi;if(-not$Silent){Show-Toast '镜头修改已写入当前项目'};return $true}catch{if(-not$Silent){Show-WpfNotice $window '镜头保存失败' (Get-SafeErrorSummary $_.Exception.Message)};return $false}}

function Update-QualityUi {
    $scriptdato=$null
    $state=$scriptdato; $state=$script:Session.State;$filter=Get-ComboText $ui.QualityFilter;if(-not$filter){$filter='全部'};$script:QualityIssues=@(Get-WpfQualityIssues $state $filter);$ui.QualityIssueList.ItemsSource=@($script:QualityIssues|ForEach-Object{"[$($_.severity)] $($_.shot_id) · $($_.message)"});$shot=@($state.storyboard.shots|Where-Object{[string]$_.shot_id -eq $script:SelectedShotId}|Select-Object -First 1);if($shot.Count){$s=$shot[0];$ui.QualitySourceText.Text=[string]$s.source_evidence;$ui.QualityCurrentText.Text="画面：$($s.visual_description)`r`n动作：$($s.main_action)`r`n对白：$($s.dialogue)`r`n声音：$($s.voice_over) $($s.sound_effect)`r`n屏幕文字：$($s.on_screen_text)";$gate=Test-StoryboardPromptGate -State $state -Shot $s;$ui.QualityGateText.Text="提示词闸门：$($gate.message)";$ui.RepairHistoryText.Text="修复记录：$(@($s.repair_attempts).Count) / 2";$ui.AutoRepairButton.IsEnabled=($null -eq $script:CurrentTask -and $script:Session.TextModelStatus -eq '可用' -and @($s.repair_attempts).Count -lt 2);$ui.RegenerateShotButton.IsEnabled=$ui.AutoRepairButton.IsEnabled;$ui.ConfirmWarningsButton.IsEnabled=([string]$s.quality_status -eq '存在警告')}else{$ui.QualitySourceText.Text='';$ui.QualityCurrentText.Text='';$ui.QualityGateText.Text='提示词闸门：请选择镜头';$ui.AutoRepairButton.IsEnabled=$false;$ui.RegenerateShotButton.IsEnabled=$false;$ui.ConfirmWarningsButton.IsEnabled=$false};$errors=@($state.validation_issues|Where-Object{[string]$_.severity -eq 'error'}).Count;$warnings=@($state.validation_issues|Where-Object{[string]$_.severity -eq 'warning'}).Count;$ui.QualityStatusText.Text="阻塞错误 $errors · 警告 $warnings · 阻塞错误不可人工忽略"
}
function Show-QualityIssue { $i=Get-SelectedIndex $ui.QualityIssueList;if($i-lt0-or$i-ge@($script:QualityIssues).Count){return};$issue=$script:QualityIssues[$i];$script:SelectedShotId=[string]$issue.shot_id;$ui.QualityRuleText.Text="规则：$($issue.rule_code)`r`n字段：$($issue.field)";$ui.QualitySuggestionText.Text="影响：$($issue.message)`r`n修复建议：$($issue.suggested_fix)";Update-QualityUi }

function Update-WorkflowUi {Initialize-WpfProductionWorkflowState $script:Session.State|Out-Null;Update-ScriptUi;Update-AssetsUi;Update-StoryboardUi;Update-QualityUi;Update-ProductionWorkspaceUi}
function Show-Page {
    param([string]$Name,[string]$PlaceholderKey='',[switch]$SuppressStepUpdate)
    if($script:EntityEditorDirty-and-not(Save-EntityEditor -Quiet -NoRefresh)){return}
    if($Name-in@('Storyboard','Quality','Prompts')){$Name='Assets';$script:AssetCategory='素材'}
    if($Name-eq'Production'){$Name='Export'}
    if($script:CurrentPage-eq'Storyboard'-and$Name-ne'Storyboard'-and$script:ShotEditorDirty){if(-not(Save-SelectedShot -Silent)){return}}
    if($script:PromptEditorDirty-and-not(Save-CurrentPromptEdit)){return}
    if($Name-eq'Placeholder'){
        if(-not $PlaceholderKey){$PlaceholderKey='Prompts'}
        $spec=switch($PlaceholderKey){
            'Prompts'{@('05 / NEXT STAGE','提示词','资产、分镜与质量已接入；正式提示词生成将在下一阶段接入。')}
            'Production'{@('06 / NEXT STAGE','生产与导出','生产状态与导出仍使用原工作台；WPF 接入将在后续阶段进行。')}
        }
        $ui.PlaceholderEyebrow.Text=$spec[0];$ui.PlaceholderTitle.Text=$spec[1];$ui.PlaceholderMessage.Text=$spec[2]
    }
    foreach($page in $pageMap.Values){$page.Visibility='Collapsed';$page.Opacity=1}
    foreach($nav in $navMap.Values){$nav.Style=$window.FindResource('NavButton')}
    $pageMap[$Name].Visibility='Visible';$pageMap[$Name].Opacity=0
    $activeNav=$(if($Name-eq'Assets'-and$script:AssetCategory-eq'素材'){$ui.NavMedia}elseif($Name-eq'Placeholder'){$navMap[$PlaceholderKey]}else{$navMap[$Name]})
    $activeNav.Style=$window.FindResource('NavButtonActive')
    $animation=[Windows.Media.Animation.DoubleAnimation]::new(0,1,[Windows.Duration]([TimeSpan]::FromMilliseconds(200)))
    $pageMap[$Name].BeginAnimation([Windows.UIElement]::OpacityProperty,$animation)
    $script:CurrentPage=$Name
    if(-not$SuppressStepUpdate-and$Name-eq'Script'){$script:Session.State.current_step=1}
    switch($Name){'Assets'{Update-AssetsUi}'Production'{Update-ProductionUi}'Export'{Update-ExportUi}}
    if($Name-eq'Home'){Update-HomeUi}
    if($Name-in@('Production','Export')){$step=switch($Name){'Production'{7}'Export'{8}};if(-not$SuppressStepUpdate){$script:Session.State.current_step=$step}}
}
function Set-TaskUi {param([string]$Name='后台任务 · 空闲',[string]$Stage='可以编辑和保存项目',[bool]$CanCancel=$false);if(-not$script:CurrentTask-and$script:TextPreparationTask){$Name='后台任务 · 文本模型准备';$Stage='正在加载模型；仍可打开项目、扫描素材、编辑和保存';$CanCancel=$true};$ui.TaskNameText.Text=$Name;$ui.TaskStageText.Text=$Stage;$ui.CancelTaskButton.IsEnabled=$CanCancel;$ui.TaskDot.Fill=$window.FindResource($(if($CanCancel){'AccentBrush'}else{'WeakTextBrush'}));if(-not$CanCancel){$ui.TaskElapsedText.Text=''};$snapshotBusy=($null-ne$script:CurrentTask-and$script:CurrentTaskKind-in@('Analysis','VisionScan','Storyboard','Repair'));$ui.ScriptPage.IsEnabled=-not$snapshotBusy;$ui.AssetsPage.IsEnabled=-not$snapshotBusy;if($snapshotBusy){$ui.TaskStageText.Text=$Stage+' · 本次处理期间暂停编辑，避免结果覆盖修改'}
    if($script:AssetCategory -eq '缺图核对'){Update-CoverageActions}
}
function Update-VisionUi {
    $status=[string]$script:Session.VisionModelStatus;$ui.VisionStatusText.Text="视觉模型 · $status";$brush=switch($status){'GPU加速'{'SuccessBrush'}'CPU降级'{'WarningBrush'}'启动失败'{'ErrorBrush'}'正在启动'{'AccentHighlightBrush'}'正在加载模型'{'AccentHighlightBrush'}'正在识别'{'AccentHighlightBrush'}default{'SecondaryTextBrush'}};$ui.VisionStatusText.Foreground=$window.FindResource($brush)
    $ui.TopVisionStateText.Text="视觉 · $status";$ui.TopVisionStateText.Foreground=$window.FindResource($brush)
    $busy=$script:CurrentTaskKind-in@('VisionModel','VisionScan','VisionImage','VisionCopy')-or$null-ne$script:TextPreparationTask-or$script:VisionPaused;$ui.StartVisionButton.IsEnabled=(-not$busy-and@($script:Session.State.assets|Where-Object{$_.vision_status-eq'未识别'}).Count-gt0);$ui.PauseVisionButton.IsEnabled=($script:CurrentTaskKind-eq'VisionImage'-and-not$script:VisionPaused);$ui.ResumeVisionButton.IsEnabled=$script:VisionPaused;$ui.StopVisionButton.IsEnabled=($script:CurrentTaskKind-eq'VisionImage'-or$script:VisionQueueIndex-lt$script:VisionQueue.Count);$ui.RetryFailedVisionButton.IsEnabled=(-not$busy-and@($script:Session.State.assets|Where-Object{$_.vision_status-eq'失败'}).Count-gt0);$ui.RecognizeSelectedButton.IsEnabled=(-not$busy-and$script:SelectedMediaId)
    $total=$script:VisionQueue.Count;$done=[math]::Min($script:VisionCompletedCount,$total);$ui.VisionProgressBar.Value=$(if($total){100*$done/$total}else{0});$summary=Get-WpfVisionBatchSummary $script:Session.State;$elapsed=$(if($script:VisionBatchStarted){[int]((Get-Date)-$script:VisionBatchStarted).TotalSeconds}else{0});$remaining=$(if($done-gt0-and$total-gt$done){[int](($elapsed/$done)*($total-$done))}else{0});$ui.VisionProgressText.Text="进度 $done/$total · 成功 $($summary.Success) · 待确认 $($summary.Pending) · 失败 $($summary.Failed) · 跳过 $($summary.Skipped) · 平均 $($summary.AverageSeconds)s · 已用 ${elapsed}s · 预计 ${remaining}s"
    foreach($control in @($ui.VisionProgressBar,$ui.VisionProgressText)){$control.Visibility=$(if($script:VisionQueue.Count-gt0-or$script:CurrentTaskKind-eq'VisionModel'){'Visible'}else{'Collapsed'})}
    $canMutate=-not(Test-VisionMutationBusy);foreach($button in @($ui.ConfirmMediaButton,$ui.ReturnPendingButton,$ui.BatchConfirmMediaButton,$ui.CopyOrganizedAssetsButton)){$button.IsEnabled=$canMutate-and@($script:Session.State.assets).Count-gt0;$button.ToolTip=$(if($canMutate){'检查结果后操作'}else{'请等待当前任务完成，或先停止识别批次'})}
    $ui.StartVisionButton.Visibility=$(if(@($script:Session.State.assets).Count){'Visible'}else{'Collapsed'})
    $ui.RetryFailedVisionButton.Visibility=$(if(@($script:Session.State.assets|Where-Object{$_.vision_status-eq'失败'}).Count){'Visible'}else{'Collapsed'});$ui.RecognizeSelectedButton.Visibility=$(if($script:SelectedMediaId){'Visible'}else{'Collapsed'})
    foreach($actionButton in @($ui.PauseVisionButton,$ui.ResumeVisionButton,$ui.StopVisionButton)){$actionButton.Visibility=$(if($actionButton.IsEnabled){'Visible'}else{'Collapsed'})}
}
function Show-MediaDetail {
    $i=Get-SelectedIndex $ui.MediaList;if($i-lt0-or$i-ge$script:MediaViewItems.Count){return};$script:SelectedMediaId=[string]$script:MediaViewItems[$i].AssetId;$a=@($script:Session.State.assets|Where-Object asset_id -eq $script:SelectedMediaId|Select-Object -First 1)[0]
    $mediaPath=[string]$a.file_path;$ui.MediaPreview.Source=Get-WpfUnlockedThumbnail $mediaPath 560;$exists=-not[string]::IsNullOrWhiteSpace($mediaPath)-and(Test-Path -LiteralPath $mediaPath -PathType Leaf);$duplicate=$(if($a.duplicate_of_asset_id){" · 重复于 $($a.duplicate_of_asset_id)"}else{''});$ui.MediaPathText.Text="$($a.file_name) · $($a.width)×$($a.height)";$ui.MediaPathText.ToolTip="$mediaPath`r`n$([math]::Round([double]$a.file_size/1KB,1)) KB · 文件$(if($exists){'存在'}else{'缺失'})$duplicate";$ui.MediaAiText.Text="AI：$($a.ai_category) · $([math]::Round([double]$a.confidence*100))% · $($a.recognition_seconds)s`r`n$($a.analysis_result)`r`n依据：$($a.visual_evidence)$(if($a.vision_error_message){"`r`n错误[$($a.vision_error_code)]：$($a.vision_error_message)"})"
    Set-ComboText $ui.MediaCategoryInput ([string]$a.asset_type);$ui.MediaSuggestedNameInput.Text=[string]$a.suggested_name;Set-ComboText $ui.MediaLinkType ([string]$a.linked_entity_type);Update-MediaEntityTargets;$ui.MediaLinkId.Text=[string]$a.linked_entity_id;foreach($item in @($ui.MediaLinkTarget.Items)){if(([string]$item-split'\|')[0]-eq[string]$a.linked_entity_id){$ui.MediaLinkTarget.SelectedItem=$item;break}}
    Update-VisionUi
}
function Update-MediaEntityTargets {
    $type=Get-ComboText $ui.MediaLinkType;$ui.MediaLinkTarget.Items.Clear();[void]$ui.MediaLinkTarget.Items.Add('|暂不关联');$items=$(if($type-eq'人物'){$script:Session.State.characters}elseif($type-eq'场景'){$script:Session.State.scenes}elseif($type-eq'道具'){$script:Session.State.props}else{@()});foreach($x in @($items)){$id=$(if($type-eq'人物'){$x.character_id}elseif($type-eq'场景'){$x.scene_id}else{$x.prop_id});$name=$(if($type-eq'人物'){$x.canonical_name}else{$x.name});[void]$ui.MediaLinkTarget.Items.Add("$id|$name")};$ui.MediaLinkTarget.SelectedIndex=0
}
function Register-WorkbenchVisionProcesses {
    if($script:VisionHelperStatusPath-and(Test-Path -LiteralPath $script:VisionHelperStatusPath -PathType Leaf)){try{$record=[IO.File]::ReadAllText($script:VisionHelperStatusPath,(New-Object Text.UTF8Encoding($false)))|ConvertFrom-Json;foreach($identity in @($record.ModelProcessIdentities)){Register-WorkbenchVisionIdentity $identity}}catch{}}
}
function Register-WorkbenchVisionIdentity {
    param($Identity)
    if(-not$Identity){return}
    $cacheRoot=$(if($env:LOCALAPPDATA){[IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'AIMangaPortableWorkflow\OllamaCudaCache')).TrimEnd('\')+'\'}else{''});$projectRuntime=[IO.Path]::GetFullPath((Join-Path $projectRoot '便携运行环境\视觉模型\Ollama')).TrimEnd('\')+'\'
    $path=[string]$Identity.ExecutablePath
    if($path-and[IO.Path]::GetFileName($path)-eq'ollama.exe'-and($path.StartsWith($projectRuntime,[StringComparison]::OrdinalIgnoreCase)-or($cacheRoot-and$path.StartsWith($cacheRoot,[StringComparison]::OrdinalIgnoreCase)))-and(Test-WorkbenchProcessIdentity $Identity)){
        $script:OwnedVisionIdentities[[int]$Identity.ProcessId]=$Identity;[void]$script:OwnedVisionPids.Add([int]$Identity.ProcessId)
    }
}
function Stop-OwnedVisionProcesses {
    Register-WorkbenchVisionProcesses
    foreach($id in @($script:OwnedVisionIdentities.Keys)) {
        try {[void](Stop-WorkbenchProcessIdentity $script:OwnedVisionIdentities[$id] -IncludeChildren);$script:OwnedVisionIdentities.Remove($id)}
        catch {$script:Session.LastErrorSummary=Get-SafeErrorSummary $_.Exception.Message}
    }
    $script:OwnedVisionPids.Clear();foreach($id in $script:OwnedVisionIdentities.Keys){[void]$script:OwnedVisionPids.Add([int]$id)}
    if(-not$script:OwnedVisionPids.Count-and$script:VisionHelperStatusPath-and(Test-Path -LiteralPath $script:VisionHelperStatusPath)){try{[IO.File]::Delete($script:VisionHelperStatusPath)}catch{}}
    if(-not$script:OwnedVisionPids.Count){$script:VisionHelperStatusPath=''}
    $script:VisionLastUsedAt=$null
    $script:VisionBackendStatus=$(if($script:OwnedVisionPids.Count){'停止失败'}else{'已停止'});$script:Session.VisionModelStatus=$script:VisionBackendStatus
}
function Start-VisionModelTask {
    if($script:CurrentTask-or$script:TextPreparationTask){Show-Toast '已有后台任务或文本模型准备正在运行';return}
    Register-WorkbenchTextProcesses;Stop-OwnedTextProcesses;$script:Session.TextModelStatus='未启动';Update-ModelUi
    if($script:OwnedModelIdentities.Count-or(Test-ModelLoopbackPort -Port 11435)){$script:Session.VisionModelStatus='启动失败';$script:PendingVisionStart=$false;$script:VisionStopAfterCurrent=$true;Update-VisionUi;Show-WpfNotice $window '未能切换视觉模型' '仍有文本模型服务在运行。程序不会结束其他窗口的模型，请先关闭对应服务后重试。';return}
    $script:Session.VisionModelStatus='正在启动';$script:VisionHelperStatusPath=Join-Path (Split-Path -Parent $recoveryRoot) ('wpf-vision-model-'+[guid]::NewGuid().ToString('N')+'.json');$worker={param($helper,$root,$status);$text=&$helper -ProjectRoot $root -StatusPath $status;([string](@($text)-join"`n"))|ConvertFrom-Json};$script:CurrentTask=New-WorkbenchBackgroundTask -Name '视觉模型按需启动' -Script $worker -Arguments @((Join-Path $workbenchRoot 'Start-VisionModelHelper.ps1'),$projectRoot,$script:VisionHelperStatusPath);Start-WorkbenchBackgroundTask $script:CurrentTask|Out-Null;$script:CurrentTaskKind='VisionModel';Set-TaskUi '后台任务 · 视觉模型启动' '释放文本模型 → 便携Ollama → CUDA运行库 → qwen3-vl预热' $true;Update-VisionUi
}
function Start-VisionScanTask {param([string[]]$Paths,[object[]]$PreSkipped=@())
    if($script:CurrentTask){Show-Toast '已有后台任务正在运行';return}
    if(-not @($Paths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count){
        $script:Session.State.asset_organizer.skipped_files=@($PreSkipped)
        Set-Dirty $true
        Update-AssetsUi
        $sources=@($script:Session.State.asset_organizer.source_roots)-join '、'
        Show-WpfNotice $window '未找到可扫描的图片' "所选目录：$sources`r`n请检查目录是否正确、是否需要勾选包含子文件夹。支持 PNG、JPG、JPEG、WEBP、BMP；跳过 $(@($PreSkipped).Count) 个文件。"
        return
    }
    Sync-StateFromUi
    $snapshot=$script:Session.State|ConvertTo-Json -Depth 60;$worker={param($root,$adapter,$json,$paths,$preSkipped);Import-Module (Join-Path $root 'unified_state.psm1') -Force -DisableNameChecking;Import-Module $adapter -Force -DisableNameChecking;$state=$json|ConvertFrom-Json;Initialize-UnifiedProjectState $state|Out-Null;$result=Register-WpfVisionAssets $state $paths $root;$combined=@($preSkipped)+@($result.Skipped);$state.asset_organizer.skipped_files=$combined;[PSCustomObject]@{State=$state;Added=@($result.Added).Count;Skipped=$combined}};$script:CurrentTask=New-WorkbenchBackgroundTask -Name '素材扫描登记' -Script $worker -Arguments @($projectRoot,(Join-Path $workbenchRoot 'wpf_vision_adapter.psm1'),$snapshot,$Paths,$PreSkipped);Start-WorkbenchBackgroundTask $script:CurrentTask|Out-Null;$script:CurrentTaskKind='VisionScan';Set-TaskUi '后台任务 · 扫描素材' '读取尺寸、大小与SHA-256；不会修改原图' $true
}
function Start-VisionQueue {param([object[]]$Assets,[switch]$Force)
    if($script:CurrentTask-or$script:TextPreparationTask-or$script:VisionPaused){Show-Toast '请先完成或取消当前任务';return};$script:VisionQueue=@($Assets|ForEach-Object{[string]$_.asset_id});if(-not$script:VisionQueue.Count){Show-Toast '没有需要识别的素材';return};$script:VisionQueueIndex=0;$script:VisionCompletedCount=0;$script:VisionPaused=$false;$script:VisionStopAfterCurrent=$false;$script:VisionForce=[bool]$Force;$script:VisionBatchStarted=Get-Date
    # The first worker validates file bytes and tries the project cache before
    # requesting any GPU service. Fully cached batches never boot a model.
    Start-NextVisionItem
}
function Start-NextVisionItem {
    if($script:VisionLastUsedAt-and((Get-Date)-$script:VisionLastUsedAt).TotalMinutes-ge$script:VisionIdleMinutes){Stop-OwnedVisionProcesses}
    if($script:VisionStopAfterCurrent-or$script:VisionQueueIndex-ge$script:VisionQueue.Count){$script:VisionPaused=$false;$script:Session.VisionModelStatus=$script:VisionBackendStatus;Set-TaskUi;Set-Dirty $true;Update-AssetsUi;Update-ModelUi;return};if($script:VisionPaused){$script:Session.VisionModelStatus='已暂停';Update-VisionUi;return}
    $id=$script:VisionQueue[$script:VisionQueueIndex];$asset=@($script:Session.State.assets|Where-Object asset_id -eq $id|Select-Object -First 1)[0];$script:VisionQueueIndex++
    if(-not(Test-Path -LiteralPath $asset.file_path -PathType Leaf)){$asset.vision_status='失败';$asset.match_status='文件缺失';$asset.vision_error_code='MISSING';$script:VisionCompletedCount++;Set-Dirty $true;Start-NextVisionItem;return}
    $worker={param($root,$adapter,$path,$projectId,$id,$cacheJson,$force,$cacheOnly);Import-Module (Join-Path $root 'unified_state.psm1') -Force -DisableNameChecking;Import-Module $adapter -Force -DisableNameChecking;$decodedCache=ConvertFrom-Json -InputObject $cacheJson;$cache=@($decodedCache);Invoke-WpfVisionAssetWorker $root $path $projectId $id $cache ([bool]$force) -CacheOnly:([bool]$cacheOnly)}
    $cacheJson=ConvertTo-Json -InputObject @($script:Session.State.vision_cache) -Depth 20 -Compress
    $cacheOnly=$script:VisionBackendStatus-notin@('GPU加速','CPU降级')
    $script:CurrentTask=New-WorkbenchBackgroundTask -Name '单张视觉识别' -Script $worker -Arguments @($projectRoot,(Join-Path $workbenchRoot 'wpf_vision_adapter.psm1'),[string]$asset.file_path,[string]$script:Session.State.project_id,$id,$cacheJson,$script:VisionForce,$cacheOnly);Start-WorkbenchBackgroundTask $script:CurrentTask|Out-Null;$script:CurrentTaskKind='VisionImage';$script:Session.VisionModelStatus=$(if($cacheOnly){'检查缓存'}else{'正在识别'});Set-TaskUi $(if($cacheOnly){'后台任务 · 检查图片缓存'}else{'后台任务 · GPU图片识别'}) "当前：$($asset.file_name) · $($script:VisionQueueIndex)/$($script:VisionQueue.Count)" $true;Update-VisionUi
}
function Start-VisionCopyTask {
    if(Test-VisionMutationBusy){Show-Toast '请等待当前任务完成或停止批次后再复制整理';return}
    $output=Get-WpfSessionProjectFolder $script:Session;if(-not$output){Show-WpfNotice $window '尚未建立项目文件夹' '请先新建项目或打开已有项目，整理结果会自动放入当前项目文件夹。';return};$ui.OrganizerOutputInput.Text=$output;$script:Session.State.asset_organizer.output_root=$output;try{$plan=New-WpfVisionCopyPlan $script:Session.State $output}catch{Show-WpfNotice $window '不能整理' (Get-SafeErrorSummary $_.Exception.Message);return};$counts=@($plan.items|Group-Object category|ForEach-Object{"$($_.Name) $($_.Count)"})-join' · ';$choice=Show-WpfWorkbenchDialog $window '确认复制整理' "将只复制 $(@($plan.items).Count) 个文件到当前项目文件夹：$counts。原图不会移动、删除、改名或覆盖。" @([PSCustomObject]@{Label='确认复制';Value='Copy';Primary=$true},[PSCustomObject]@{Label='取消';Value='Cancel';Primary=$false}) 'Cancel';if($choice-ne'Copy'){return}
    $worker={param($module,$planJson,$output);Import-Module $module -Force -DisableNameChecking;$plan=$planJson|ConvertFrom-Json;Invoke-UnifiedCopy $plan $output};$script:CurrentTask=New-WorkbenchBackgroundTask -Name '安全复制整理' -Script $worker -Arguments @((Join-Path $projectRoot 'unified_engine.psm1'),($plan|ConvertTo-Json -Depth 30),$output);Start-WorkbenchBackgroundTask $script:CurrentTask|Out-Null;$script:CurrentTaskKind='VisionCopy';Set-TaskUi '后台任务 · 安全复制整理' '逐项复制 → SHA-256校验 → 生成报告' $true
}
function Register-WorkbenchTextProcesses {
    if($script:ModelHelperStatusPath-and(Test-Path -LiteralPath $script:ModelHelperStatusPath -PathType Leaf)){
        try{
            $record=[IO.File]::ReadAllText($script:ModelHelperStatusPath,(New-Object Text.UTF8Encoding($false)))|ConvertFrom-Json
            $helper=$record.HelperProcessIdentity;$expected=[IO.Path]::GetFullPath((Join-Path $projectRoot '便携运行环境\PowerShell7\pwsh.exe'))
            if($helper-and[string]::Equals([string]$helper.ExecutablePath,$expected,[StringComparison]::OrdinalIgnoreCase)-and(Test-WorkbenchProcessIdentity $helper)){$script:ModelHelperIdentity=$helper;$script:ModelHelperPid=[int]$helper.ProcessId}
            Register-WorkbenchTextIdentity $record.ModelProcessIdentity
        }catch{}
    }
}
function Register-WorkbenchTextIdentity {
    param($Identity)
    if(-not$Identity){return}
    $projectTextExe=[IO.Path]::GetFullPath((Join-Path $projectRoot '便携运行环境\llama.cpp\llama-server.exe'))
    if([string]::Equals([string]$Identity.ExecutablePath,$projectTextExe,[StringComparison]::OrdinalIgnoreCase)-and(Test-WorkbenchProcessIdentity $Identity)){$script:OwnedModelIdentities[[int]$Identity.ProcessId]=$Identity}
}
function Clear-ModelHelperStatus {
    $script:ModelHelperPid=$null;$script:ModelHelperIdentity=$null
    if($script:ModelHelperStatusPath-and(Test-Path -LiteralPath $script:ModelHelperStatusPath -PathType Leaf)){try{[IO.File]::Delete($script:ModelHelperStatusPath)}catch{}}
    $script:ModelHelperStatusPath=''
    if($script:TextHelperResultPath){foreach($resultFile in @($script:TextHelperResultPath,($script:TextHelperResultPath+'.tmp'))){if(Test-Path -LiteralPath $resultFile -PathType Leaf){try{[IO.File]::Delete($resultFile)}catch{}}}}
    $script:TextHelperResultPath=''
}
function Stop-OwnedTextProcesses {
    Register-WorkbenchTextProcesses
    if($script:ModelHelperIdentity){try{[void](Stop-WorkbenchProcessIdentity $script:ModelHelperIdentity -IncludeChildren)}catch{$script:Session.LastErrorSummary='文本启动助手清理失败：'+$_.Exception.Message;return}}
    foreach($id in @($script:OwnedModelIdentities.Keys)){try{[void](Stop-WorkbenchProcessIdentity $script:OwnedModelIdentities[$id]);$script:OwnedModelIdentities.Remove($id)}catch{$script:Session.LastErrorSummary='文本模型清理失败：'+$_.Exception.Message}}
    Clear-ModelHelperStatus
}

function Select-NewProjectFolder {param([string]$DefaultName='新项目',[string]$DefaultParent='',[string]$SourceFolder='')
    Add-Type -AssemblyName System.Windows.Forms
    $name=$(if([string]::IsNullOrWhiteSpace($DefaultName)){'新项目'}else{$DefaultName.Trim()})
    $safeName=($name-replace'[\\/:*?"<>|]','_').Trim().TrimEnd('.')
    if(-not$safeName){Show-WpfNotice $window '项目名称无效' '请使用可以作为Windows文件夹名的项目名称。';return $null}
    $dialog=New-Object Windows.Forms.FolderBrowserDialog;$dialog.Description=('选择“{0}”项目文件夹的保存位置' -f $safeName);$dialog.ShowNewFolderButton=$true;$dialog.SelectedPath=$(if($DefaultParent-and(Test-Path -LiteralPath $DefaultParent -PathType Container)){$DefaultParent}elseif(Test-Path -LiteralPath $projectFilesRoot -PathType Container){$projectFilesRoot}else{$projectRoot})
    if($dialog.ShowDialog()-ne'OK'){return $null}
    $folder=Join-Path $dialog.SelectedPath $safeName
    if($SourceFolder){$sourceFull=[IO.Path]::GetFullPath($SourceFolder).TrimEnd('\')+'\';$folderFull=[IO.Path]::GetFullPath($folder).TrimEnd('\')+'\';if($folderFull.StartsWith($sourceFull,[StringComparison]::OrdinalIgnoreCase)){Show-WpfNotice $window '保存位置不安全' '整理项目不能建立在待整理素材文件夹内部，否则再次扫描时会混入输出文件。请选择素材文件夹外的位置。';return $null}}
    if(Test-Path -LiteralPath $folder){$entries=@(Get-ChildItem -LiteralPath $folder -Force);if($entries.Count){$folder=Join-Path $dialog.SelectedPath ($safeName+'_'+(Get-Date -Format 'yyyyMMdd-HHmmss'))}};[void][IO.Directory]::CreateDirectory($folder)
    return [PSCustomObject]@{Name=$name;Folder=$folder}
}
function Save-CurrentProject {
    param([switch]$SaveAs)
    try{
        $script:ProjectOperationInProgress=$true
        if($script:ShotEditorDirty-and-not(Save-SelectedShot -Silent)){return $false}
        Sync-StateFromUi -MarkDirty
        if(-not$script:Session.ProjectFilePath-or$SaveAs){$currentFolder=Get-WpfSessionProjectFolder $script:Session;$defaultParent=$(if($currentFolder){Split-Path -Parent $currentFolder}else{$projectFilesRoot});$defaultName=([string]$script:Session.State.project_name)+$(if($SaveAs){'_副本'}else{'_整理项目'});$selection=Select-NewProjectFolder -DefaultName $defaultName -DefaultParent $defaultParent;if($null-eq$selection){return $false};$path=Join-Path $selection.Folder '项目.aimanju.json';$script:Session.State.asset_organizer.output_root=$selection.Folder}else{$path=$script:Session.ProjectFilePath}
        Save-WpfSessionProject -Session $script:Session -Path $path|Out-Null;$ui.OrganizerOutputInput.Text=(Get-WpfSessionProjectFolder $script:Session);Update-WorkflowUi;Show-Toast '项目已保存';return $true
    }catch{$script:Session.LastErrorSummary=Get-SafeErrorSummary $_.Exception.Message;Show-WpfNotice $window '保存失败' $script:Session.LastErrorSummary;return $false}finally{$script:ProjectOperationInProgress=$false}
}
function Confirm-Unsaved {param([string]$Action);if(-not$script:Session.IsDirty){return $true};$choice=Show-WpfUnsavedChoice $window $Action;if($choice-eq'Cancel'){return $false};if($choice-eq'Save'){return (Save-CurrentProject)};return $true}
function Get-PageForStep {param([int]$Step);switch($Step){1{'Script'}{$_-in2..8}{'Assets'}default{'Home'}}}
function New-Project {
    $script:PendingAnalysis=$null;Update-ModelUi
    if($script:CurrentTask){Show-WpfNotice $window '后台任务正在运行' '请先等待任务完成或取消当前任务，再选择待整理素材。';return};if(-not(Confirm-Unsaved '开始新的素材整理项目')){return}
    Add-Type -AssemblyName System.Windows.Forms;$sourceDialog=New-Object Windows.Forms.FolderBrowserDialog;$sourceDialog.Description='选择要整理的图片文件夹';$sourceDialog.ShowNewFolderButton=$false;$sourceDialog.SelectedPath=$(if(Test-Path -LiteralPath (Join-Path $projectRoot '素材库') -PathType Container){Join-Path $projectRoot '素材库'}else{$projectRoot});if($sourceDialog.ShowDialog()-ne'OK'){return}
    $source=[IO.Path]::GetFullPath($sourceDialog.SelectedPath);$sourceInfo=New-Object IO.DirectoryInfo($source);$projectName=$(if($sourceInfo.Name){$sourceInfo.Name}else{'素材整理'});$defaultParent=$(if($sourceInfo.Parent){$sourceInfo.Parent.FullName}else{$projectFilesRoot})
    $selection=Select-NewProjectFolder -DefaultName ($projectName+'_整理项目') -DefaultParent $defaultParent -SourceFolder $source;if($null-eq$selection){return}
    try{
        New-WpfSessionProjectFolder -Session $script:Session -Folder $selection.Folder -ProjectName $projectName|Out-Null
        $script:Session.State.asset_organizer.source_roots=@($source);$script:Session.State.asset_organizer.scan_subfolders=$true;$script:Session.State.asset_organizer.output_root=$selection.Folder
        Save-WpfSessionProject -Session $script:Session -Path $script:Session.ProjectFilePath|Out-Null
        $script:SelectedEntityId='';$script:EntityEditorDirty=$false;$script:SelectedShotId='';$ui.ScanSubfoldersCheck.IsChecked=$true;$ui.OrganizerOutputInput.Text=$selection.Folder;Update-WorkflowUi;Select-AssetCategory '素材';Show-Page 'Assets' -SuppressStepUpdate
        $scan=Get-WpfVisionScanPaths -Folders @($source) -Recurse $true
        if(-not@($scan.Paths).Count){Show-WpfNotice $window '项目已创建，但没有找到图片' "所选目录：$source`r`n支持 PNG、JPG、JPEG、WEBP、BMP；项目已保存在：$($selection.Folder)";return}
        Start-VisionScanTask $scan.Paths $scan.Skipped;Show-Toast "项目已创建，正在扫描 $(@($scan.Paths).Count) 张图片"
    }catch{$script:Session.LastErrorSummary=Get-SafeErrorSummary $_.Exception.Message;Show-WpfNotice $window '创建整理项目失败' $script:Session.LastErrorSummary}
}
function Open-Project {$script:PendingAnalysis=$null;Update-ModelUi;if($script:CurrentTask){Show-WpfNotice $window '后台任务正在运行' '请先等待任务完成或取消当前任务，再打开其他项目。';return};if(-not(Confirm-Unsaved '打开其他项目')){return};Add-Type -AssemblyName System.Windows.Forms;$dialog=New-Object Windows.Forms.FolderBrowserDialog;$dialog.Description='选择之前保存的AI漫剧整理项目文件夹';$dialog.ShowNewFolderButton=$false;$dialog.SelectedPath=$(if(Test-Path -LiteralPath $projectFilesRoot -PathType Container){$projectFilesRoot}else{$projectRoot});if($dialog.ShowDialog()-ne'OK'){return};try{$loaded=Open-WpfSessionProjectFolder -Session $script:Session -Folder $dialog.SelectedPath;$script:SelectedEntityId='';$script:EntityEditorDirty=$false;$script:SelectedShotId='';$ui.OrganizerOutputInput.Text=$dialog.SelectedPath;Update-WorkflowUi;Show-Page (Get-PageForStep ([int]$script:Session.State.current_step)) -SuppressStepUpdate;if(@($loaded.Warnings).Count){Show-WpfNotice $window '项目已打开，存在提醒' (@($loaded.Warnings)-join"`r`n")};Show-Toast '项目已打开，可以继续整理'}catch{$script:Session.LastErrorSummary=Get-SafeErrorSummary $_.Exception.Message;Show-WpfNotice $window '这不是已有整理项目' ($script:Session.LastErrorSummary+"`r`n如果这是待整理的图片文件夹，请返回首页点击【整理新素材】。`r`n当前项目内容保持不变。")}}

function Start-ModelTask {
    if($script:CurrentTask-or$script:TextPreparationTask-or$script:VisionPaused-or$script:PendingVisionStart-or(-not$script:VisionStopAfterCurrent-and$script:VisionQueueIndex-lt$script:VisionQueue.Count)){return}
    if($script:Session.TextModelStatus-eq'可用'){if((Get-LocalTextModelStatus -Model 'qwen3.5-local:4b').ModelReady){return};$script:Session.TextModelStatus='未启动'}
    Stop-OwnedVisionProcesses;Update-VisionUi
    if($script:OwnedVisionPids.Count-or(Test-ModelLoopbackPort -Port 11434)){$script:PendingAnalysis=$null;Show-WpfNotice $window '未能切换文本模型' '仍有视觉模型服务在运行。程序不会结束其他窗口的模型，请先关闭对应服务后重试。';return}
    $script:Session.TextModelStatus='正在启动';$script:Session.LastErrorSummary='';$script:TaskStage='检查便携运行器与模型文件';Update-ModelUi
    $helperProcess=$null
    try{
    $script:ModelHelperStatusPath=Join-Path (Split-Path -Parent $recoveryRoot) ('wpf-text-model-'+[guid]::NewGuid().ToString('N')+'.json')
    $worker={param($helperProcess,$resultPath);$ErrorActionPreference='Stop';try{$helperProcess.WaitForExit();if(-not(Test-Path -LiteralPath $resultPath -PathType Leaf)){throw '文本模型启动助手退出，但未生成启动结果。'};$result=[IO.File]::ReadAllText($resultPath,(New-Object Text.UTF8Encoding($false)))|ConvertFrom-Json;if($result.Error){throw ([string]$result.Error)};if($helperProcess.ExitCode-ne0){throw '文本模型启动助手执行失败。'};$result}finally{$helperProcess.Dispose()}}
    $powerShellExe=Join-Path $projectRoot '便携运行环境\PowerShell7\pwsh.exe'
    if(-not(Test-Path -LiteralPath $powerShellExe -PathType Leaf)){throw "便携PowerShell 7缺失：$powerShellExe"}
    $script:TextHelperResultPath=$script:ModelHelperStatusPath+'.result.json'
    $helperArgs=@('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-File',('"{0}"'-f(Join-Path $workbenchRoot 'Start-TextModelHelper.ps1')),'-ProjectRoot',('"{0}"'-f$projectRoot),'-Model','qwen3.5-local:4b','-StatusPath',('"{0}"'-f$script:ModelHelperStatusPath),'-ResultPath',('"{0}"'-f$script:TextHelperResultPath))
    # Register the lightweight helper before returning to the UI dispatcher.
    # Cancellation can therefore never arrive before its ownership is known.
    $helperProcess=Start-Process -FilePath $powerShellExe -ArgumentList $helperArgs -WindowStyle Hidden -PassThru
    [void]$helperProcess.Handle
    $script:ModelHelperIdentity=Get-WorkbenchProcessIdentity -ProcessId $helperProcess.Id -ExpectedExecutablePath $powerShellExe;$script:ModelHelperPid=[int]$helperProcess.Id
    $script:TextPreparationTask=New-WorkbenchBackgroundTask -Name '文本模型启动' -Script $worker -Arguments @($helperProcess,$script:TextHelperResultPath);Start-WorkbenchBackgroundTask $script:TextPreparationTask|Out-Null;Set-TaskUi;Update-ModelUi;Update-VisionUi
    }catch{if($helperProcess-and-not$script:ModelHelperIdentity){try{Stop-WorkbenchOwnedProcessTree -RootProcess $helperProcess}catch{}};Stop-OwnedTextProcesses;if($script:TextPreparationTask){Close-WorkbenchBackgroundTask $script:TextPreparationTask;$script:TextPreparationTask=$null};if($helperProcess){$helperProcess.Dispose()};$script:PendingAnalysis=$null;$script:Session.TextModelStatus='启动失败';$script:Session.LastErrorSummary=Get-SafeErrorSummary $_.Exception.Message;Set-TaskUi;Update-ModelUi;Show-WpfNotice $window '文本模型未能启动' $script:Session.LastErrorSummary}
}
function Stop-TextPreparationTask {
    $script:PendingAnalysis=$null
    if(-not$script:TextPreparationTask){return}
    Register-WorkbenchTextProcesses
    # Stop the owned helper tree before disposing its waiting runspace.
    Stop-OwnedTextProcesses
    Stop-WorkbenchBackgroundTask $script:TextPreparationTask
    Close-WorkbenchBackgroundTask $script:TextPreparationTask
    $script:TextPreparationTask=$null;$script:Session.TextModelStatus='未启动';$ui.ModelElapsedText.Text=''
    if(-not$script:CurrentTask){Set-TaskUi};Update-ModelUi;Update-VisionUi
}
function Update-ModelPreparation {
    if($script:TextPreparationTask){
        Register-WorkbenchTextProcesses
        $elapsed=[int]((Get-Date)-$script:TextPreparationTask.StartedAt).TotalSeconds
        $script:Session.TextModelStatus='正在加载模型';$ui.ModelElapsedText.Text="已等待 $elapsed 秒"
        if(-not$script:CurrentTask){$ui.TaskElapsedText.Text="· $elapsed 秒"}
        if($script:TextPreparationTask.Async.IsCompleted){
            $received=Receive-WorkbenchBackgroundTask $script:TextPreparationTask;$script:TextPreparationTask=$null
            if($received.Cancelled-or@($received.Errors).Count){
                Stop-OwnedTextProcesses;$script:PendingAnalysis=$null
                $script:Session.TextModelStatus=$(if($received.Cancelled){'未启动'}else{'启动失败'})
                if(@($received.Errors).Count){$script:Session.LastErrorSummary=Get-SafeErrorSummary ([string]$received.Errors[-1]);Show-WpfNotice $window '文本模型未能启动' $script:Session.LastErrorSummary}
            }else{
                $payload=@($received.Result)[-1];Register-WorkbenchTextIdentity $payload.ModelProcessIdentity;Clear-ModelHelperStatus
                $script:Session.TextModelStatus=$(if($payload.Status.ModelReady){'可用'}else{'启动失败'})
                if(-not$payload.Status.ModelReady){$script:PendingAnalysis=$null}
                Show-Toast $(if($payload.Status.ModelReady){'文本模型已就绪'}else{'文本模型未就绪，请重试'})
            }
            $ui.ModelElapsedText.Text='';if(-not$script:CurrentTask){Set-TaskUi};Update-VisionUi
        }
        Update-ModelUi
    }
    if($script:PendingAnalysis-and-not$script:CurrentTask-and-not$script:TextPreparationTask-and-not$script:ProjectOperationInProgress-and$script:Session.TextModelStatus-eq'可用'){
        $pending=$script:PendingAnalysis;$script:PendingAnalysis=$null
        # Loading is independent of project operations. Never analyze an old
        # project or silently send a script edited since the user requested it.
        if($pending.ProjectId-eq[string]$script:Session.State.project_id-and$pending.SourceText-ceq[string]$ui.ScriptEditor.Text){Start-AnalysisTask}
        else{Show-Toast '项目或剧本已变化，请重新点击分析';Update-ModelUi}
    }
    if($script:VisionLastUsedAt-and-not$script:CurrentTask-and-not$script:PendingVisionStart-and((Get-Date)-$script:VisionLastUsedAt).TotalMinutes-ge$script:VisionIdleMinutes){
        Stop-OwnedVisionProcesses;Update-VisionUi
    }
}
function Start-AnalysisTask {
    if($script:CurrentTask-or$script:VisionPaused-or$script:PendingVisionStart-or(-not$script:VisionStopAfterCurrent-and$script:VisionQueueIndex-lt$script:VisionQueue.Count)){Show-Toast '请等待当前后台任务结束';return};Sync-StateFromUi -MarkDirty;if([string]::IsNullOrWhiteSpace($script:Session.State.source_text)){Show-WpfNotice $window '无法分析' '请先输入或导入剧本。';return};if($script:Session.TextModelStatus-eq'可用'-and-not(Get-LocalTextModelStatus -Model 'qwen3.5-local:4b').ModelReady){$script:Session.TextModelStatus='未启动'};if($script:Session.TextModelStatus-ne'可用'){$script:PendingAnalysis=[PSCustomObject]@{ProjectId=[string]$script:Session.State.project_id;SourceText=[string]$script:Session.State.source_text};if(-not$script:TextPreparationTask){Start-ModelTask};Update-ModelUi;return};$hasExisting=@($script:Session.State.scenes).Count-or@($script:Session.State.characters).Count-or@($script:Session.State.props).Count;$merge='Update';if($hasExisting){$merge=Show-WpfAnalysisChoice $window;if($merge-eq'Cancel'){return}}
    $snapshot=$script:Session.State|ConvertTo-Json -Depth 50;$worker={param($module,$json,$reference,$model,$mode);$ErrorActionPreference='Stop';Import-Module $module -Force -DisableNameChecking;Invoke-WpfStoryAnalysis -StateJson $json -ReferenceRoot $reference -Model $model -MergeMode $mode};$script:CurrentTask=New-WorkbenchBackgroundTask -Name '剧本分析' -Script $worker -Arguments @((Join-Path $workbenchRoot 'wpf_story_analysis.psm1'),$snapshot,(Join-Path $projectRoot '素材库'),'qwen3.5-local:4b',$merge);Start-WorkbenchBackgroundTask $script:CurrentTask|Out-Null;$script:CurrentTaskKind='Analysis';$script:TaskStage='规则解析 → 本地模型语义分析 → 合并状态副本';Set-TaskUi '后台任务 · 剧本分析' $script:TaskStage $true;Update-ModelUi
}
function Start-StoryboardTask {
    if($script:CurrentTask){Show-Toast '请等待当前后台任务结束';return};Sync-StateFromUi -MarkDirty
    if([int]$script:Session.State.current_step-lt2){Show-WpfNotice $window '尚不能生成分镜' '请先完成剧本分析并在资产页确认资产设定。';return}
    if($script:Session.TextModelStatus-ne'可用'){Show-WpfNotice $window '模型尚未就绪' '分镜生成需要本地文本模型可用。';return}
    if(@($script:Session.State.storyboard.shots).Count){$choice=Show-WpfWorkbenchDialog $window '重新生成分镜' '新结果只会在完整生成并通过预处理后替换当前分镜。是否继续？' @([PSCustomObject]@{Label='继续生成';Value='Continue';Primary=$true},[PSCustomObject]@{Label='取消';Value='Cancel';Primary=$false}) 'Cancel';if($choice-ne'Continue'){return}}
    $snapshot=$script:Session.State|ConvertTo-Json -Depth 50
    $worker={param($root,$adapter,$json,$model);$ErrorActionPreference='Stop';Import-Module (Join-Path $root 'unified_state.psm1') -Force -DisableNameChecking;Import-Module (Join-Path $root 'quality_engine.psm1') -Force -DisableNameChecking;Import-Module (Join-Path $root 'production_engine.psm1') -Force -DisableNameChecking;Import-Module $adapter -Force -DisableNameChecking;Invoke-WpfStoryboardGeneration -StateJson $json -Model $model}
    $script:CurrentTask=New-WorkbenchBackgroundTask -Name '分镜生成' -Script $worker -Arguments @($projectRoot,(Join-Path $workbenchRoot 'wpf_storyboard_adapter.psm1'),$snapshot,'qwen3.5-local:4b');Start-WorkbenchBackgroundTask $script:CurrentTask|Out-Null;$script:CurrentTaskKind='Storyboard';Set-TaskUi '后台任务 · 分镜生成' '按场次调用本地模型 → 统一实体引用 → 质量预检查' $true;Update-StoryboardUi
}
function Start-RepairTask {param([switch]$ForceRegenerate)
    if($script:CurrentTask){Show-Toast '请等待当前后台任务结束';return};if(-not$script:SelectedShotId){Show-WpfNotice $window '无法修复' '请先在分镜或质量页选择一个镜头。';return};if($script:Session.TextModelStatus-ne'可用'){Show-WpfNotice $window '模型尚未就绪' '定向修复需要本地文本模型可用。';return}
    $snapshot=$script:Session.State|ConvertTo-Json -Depth 50;$worker={param($root,$adapter,$json,$shotId,$model,$force);$ErrorActionPreference='Stop';Import-Module (Join-Path $root 'unified_state.psm1') -Force -DisableNameChecking;Import-Module (Join-Path $root 'quality_engine.psm1') -Force -DisableNameChecking;Import-Module (Join-Path $root 'production_engine.psm1') -Force -DisableNameChecking;Import-Module $adapter -Force -DisableNameChecking;Invoke-WpfShotRepairWorker -StateJson $json -ShotId $shotId -Model $model -ForceRegenerate:$force}
    $script:CurrentTask=New-WorkbenchBackgroundTask -Name '镜头定向修复' -Script $worker -Arguments @($projectRoot,(Join-Path $workbenchRoot 'wpf_quality_adapter.psm1'),$snapshot,$script:SelectedShotId,'qwen3.5-local:4b',[bool]$ForceRegenerate);Start-WorkbenchBackgroundTask $script:CurrentTask|Out-Null;$script:CurrentTaskKind='Repair';Set-TaskUi '后台任务 · 镜头定向修复' '仅发送当前镜头、事实表与规则错误；最多两次' $true;Update-QualityUi
}

. (Join-Path $workbenchRoot 'Connect-ProductionWorkspace.ps1')
. (Join-Path $workbenchRoot 'ProductionWorkspace-Update.ps1')

$script:ModelTimer=New-Object Windows.Threading.DispatcherTimer
$script:ModelTimer.Interval=[TimeSpan]::FromMilliseconds(400)
$script:ModelTimer.Add_Tick({Update-ModelPreparation})
$script:TaskTimer=New-Object Windows.Threading.DispatcherTimer
$script:TaskTimer.Interval=[TimeSpan]::FromMilliseconds(400)
$script:TaskTimer.Add_Tick({
    if(-not $script:CurrentTask){return}
    $elapsed=[int]((Get-Date)-$script:CurrentTask.StartedAt).TotalSeconds
    $ui.TaskElapsedText.Text="· $elapsed 秒"
    if($script:CurrentTaskKind-eq'Model' -and $elapsed-ge2 -and $script:Session.TextModelStatus-ne'可用'){
        Register-WorkbenchTextProcesses
        $script:Session.TextModelStatus='正在加载模型';$ui.ModelElapsedText.Text="已等待 $elapsed 秒";Update-ModelUi
    }
    if($script:CurrentTaskKind-eq'VisionModel' -and $elapsed-ge2){Register-WorkbenchVisionProcesses;$script:Session.VisionModelStatus='正在加载模型';Update-VisionUi}
    if(-not $script:CurrentTask.Async.IsCompleted){return}
    $kind=$script:CurrentTaskKind
    $received=Receive-WorkbenchBackgroundTask $script:CurrentTask
    $script:CurrentTask=$null;$script:CurrentTaskKind='';Set-TaskUi
    if($received.Cancelled){
        if($kind-eq'Prompt'){$script:PromptQueue=@();Set-WpfPromptCancelled $script:Session.State $script:ActivePromptShotId;Set-Dirty $true;Update-PromptsUi}
        if($kind-eq'Model'){$script:Session.TextModelStatus='未启动'}
        if($kind-in@('VisionModel','VisionImage')){Register-WorkbenchVisionProcesses;Stop-OwnedVisionProcesses;$script:PendingVisionStart=$false;$script:VisionPaused=$false;$script:VisionStopAfterCurrent=$true;$script:Session.VisionModelStatus='已停止';Update-VisionUi}
        $ui.AnalysisStatusText.Text='已取消，已有有效结果保持不变';Show-Toast '任务已取消，未覆盖已有结果';Update-ModelUi;return
    }
    if(@($received.Errors).Count){
        if($kind-eq'Prompt'){$payload=[PSCustomObject]@{ShotId=$script:ActivePromptShotId;Success=$false;Blocked=$false;Error=([string]$received.Errors[-1]);Model='qwen3.5-local:4b';Surface='即梦'};Set-WpfPromptGenerationResult $script:Session.State $payload|Out-Null;Set-Dirty $true;Update-PromptsUi;Start-NextPromptItem;return}
        $summary=Get-SafeErrorSummary ([string]$received.Errors[-1]);$script:Session.LastErrorSummary=$summary
        if($kind-eq'VisionImage'){$id=$script:VisionQueue[$script:VisionQueueIndex-1];Set-WpfVisionFailure $script:Session.State $id ([string]$received.Errors[-1])|Out-Null;$script:VisionCompletedCount++;Set-Dirty $true;Update-AssetsUi;Start-NextVisionItem;return}
        if($kind-eq'VisionModel'){Register-WorkbenchVisionProcesses;Stop-OwnedVisionProcesses;$script:Session.VisionModelStatus='启动失败';$script:PendingVisionStart=$false;$script:VisionPaused=$false;$script:VisionStopAfterCurrent=$true;Update-VisionUi}
        elseif($kind-eq'Model'){Register-WorkbenchTextProcesses;Stop-OwnedTextProcesses;$script:Session.TextModelStatus='启动失败'}else{$ui.AnalysisStatusText.Text='任务失败，旧数据保持不变';$ui.AnalysisStatusText.Foreground=$window.FindResource('ErrorBrush')}
        if($kind-eq'Analysis'-and([string]$received.Errors[-1])-match'\[TEXT_SERVICE_NOT_READY\]'){$script:Session.TextModelStatus='未启动'}
        Update-ModelUi;Show-WpfNotice $window '后台任务未完成' $summary;return
    }
    $payload=@($received.Result)[-1]
    if($kind-eq'Prompt'){
        Set-WpfPromptGenerationResult $script:Session.State $payload|Out-Null;Set-Dirty $true;Update-PromptsUi;Start-NextPromptItem;return
    }elseif($kind-eq'Export'){
        Register-WpfExportResult $script:Session.State $payload $projectRoot;Set-Dirty $true;Update-ExportUi;Show-Toast '资产报告已完整导出并校验'
    }elseif($kind-eq'Model'){
        Register-WorkbenchTextIdentity $payload.ModelProcessIdentity
        Clear-ModelHelperStatus
        $script:Session.TextModelStatus=$(if($payload.Status.ModelReady){'可用'}else{'启动失败'});$ui.ModelElapsedText.Text='';Show-Toast $(if($payload.Status.ModelReady){'本地文本模型已可用'}else{'文本模型未就绪，请重试'})
    }elseif($kind-eq'VisionModel'){
        foreach($identity in @($payload.ModelProcessIdentities)){Register-WorkbenchVisionIdentity $identity};$processor=[string]$payload.Processor
        $script:VisionLastUsedAt=Get-Date
        if($processor-eq'100% GPU'){$script:VisionBackendStatus='GPU加速';$script:Session.VisionModelStatus='GPU加速';Show-Toast "视觉模型已使用 $($payload.GpuName)"}
        else{$script:VisionBackendStatus='CPU降级';$script:Session.VisionModelStatus='CPU降级';$choice=Show-WpfWorkbenchDialog $window '视觉模型未使用纯GPU' "ollama ps：$processor。CPU识别可能耗时数分钟，是否继续？" @([PSCustomObject]@{Label='继续';Value='Continue';Primary=$false},[PSCustomObject]@{Label='停止视觉模型';Value='Stop';Primary=$true}) 'Stop';if($choice-ne'Continue'){Stop-OwnedVisionProcesses;$script:PendingVisionStart=$false;$script:VisionPaused=$false;$script:VisionStopAfterCurrent=$true;$script:Session.VisionModelStatus='已停止'}}
        Update-VisionUi;if($script:PendingVisionStart-and$script:Session.VisionModelStatus-in@('GPU加速','CPU降级')){$script:PendingVisionStart=$false;Start-NextVisionItem}
    }elseif($kind-eq'VisionScan'){
        Set-WpfSessionState $script:Session $payload.State $script:Session.ProjectFilePath $true|Out-Null;$script:MediaPage=0;Update-WorkflowUi;Reset-WpfVisionMediaScroll $ui.MediaList;Show-Toast "扫描登记完成：$($payload.Added) 个，跳过 $(@($payload.Skipped).Count) 个"
    }elseif($kind-eq'VisionImage'){
        if($payload.PSObject.Properties['NeedsModel']-and$payload.NeedsModel){
            $asset=@($script:Session.State.assets|Where-Object asset_id -eq $payload.AssetId|Select-Object -First 1)[0]
            if(Update-WpfVisionFileRecord $script:Session.State $asset $payload.FileRecord){Update-WpfVisionDuplicateLinks $script:Session.State;Set-Dirty $true;Update-AssetsUi}
            $script:VisionQueueIndex--
            if($script:VisionPaused-or$script:VisionStopAfterCurrent){Start-NextVisionItem}
            else{$script:PendingVisionStart=$true;Start-VisionModelTask}
            return
        }
        $asset=@($script:Session.State.assets|Where-Object asset_id -eq $payload.AssetId|Select-Object -First 1)[0]
        Update-WpfVisionFileRecord $script:Session.State $asset $payload.FileRecord|Out-Null;Update-WpfVisionDuplicateLinks $script:Session.State
        if($payload.Error){Set-WpfVisionFailure $script:Session.State $payload.AssetId $payload.Error|Out-Null;if($payload.FileRecord.vision_error_code){$asset.vision_error_code=$payload.FileRecord.vision_error_code}}
        else{Set-WpfVisionResult $script:Session.State $payload.AssetId $payload.Result -FromCache:([bool]$payload.FromCache)|Out-Null}
        if($script:VisionBackendStatus-in@('GPU加速','CPU降级')-and-not$payload.FromCache){$script:VisionLastUsedAt=Get-Date}
        $script:VisionCompletedCount++;Set-Dirty $true;Update-AssetsUi;Start-NextVisionItem
    }elseif($kind-eq'VisionCopy'){
        foreach($record in @($payload.records)){$asset=@($script:Session.State.assets|Where-Object asset_id -eq $record.asset_id|Select-Object -First 1);if($asset.Count){$asset[0].copy_status=[string]$record.copy_status;$asset[0].copy_target=[string]$record.target_file;$asset[0].copy_checksum=[string]$record.sha256}};$script:Session.State.asset_organizer.output_root=$ui.OrganizerOutputInput.Text;$script:Session.State.asset_organizer.last_report_dir=$payload.reportDir;$script:Session.State.asset_organizer.last_batch_summary=$payload.summary;Set-Dirty $true;Update-AssetsUi;Show-WpfNotice $window '整理完成' "成功 $($payload.copiedCount) · 失败 $($payload.failedCount) · 未处理 $($payload.unprocessedCount)`r`n报告：$($payload.reportDir)"
    }elseif($kind-eq'Analysis'){
        Set-WpfSessionState -Session $script:Session -State $payload.State -ProjectFilePath $script:Session.ProjectFilePath -Dirty $true | Out-Null
        Update-ScriptUi;Show-Toast "分析完成：$($payload.SceneCount)场景 · $($payload.CharacterCount)人物 · $($payload.PropCount)道具"
    }elseif($kind-eq'Storyboard'){
        Set-WpfSessionState -Session $script:Session -State $payload.State -ProjectFilePath $script:Session.ProjectFilePath -Dirty $true|Out-Null;$script:SelectedShotId='';Update-WorkflowUi;Show-Page 'Storyboard' -SuppressStepUpdate;Show-Toast "分镜生成完成：$($payload.ShotCount) 个镜头，已执行质量预检查"
    }elseif($kind-eq'Repair'){
        Set-WpfSessionState -Session $script:Session -State $payload.State -ProjectFilePath $script:Session.ProjectFilePath -Dirty $true|Out-Null;Update-WorkflowUi;Show-Page 'Quality' -SuppressStepUpdate;Show-Toast "当前镜头修复结束：$($payload.Result.status)"
    }
    Update-WorkflowUi
})

$script:RecoveryTimer=New-Object Windows.Threading.DispatcherTimer;$script:RecoveryTimer.Interval=[TimeSpan]::FromSeconds(60);$script:RecoveryTimer.Add_Tick({try{if($script:ShotEditorDirty){[void](Save-SelectedShot -Silent)};Sync-StateFromUi;if($script:Session.IsDirty){Save-WpfSessionRecovery $script:Session|Out-Null;Show-Toast '已更新自动恢复记录'}}catch{$script:Session.LastErrorSummary=Get-SafeErrorSummary $_.Exception.Message}})
function Check-Recovery {
    # One startup must never be blocked by a chain of old recovery dialogs.
    # Keep every record, but offer only the newest one; older records remain available
    # on later starts after the newest record is recovered or explicitly deleted.
    $files=@(Get-WpfSessionRecoveryFiles $script:Session);if(-not$files.Count){return};$file=$files[0]
    try{
        $loaded=Read-WpfSessionRecovery $script:Session $file.FullName
        $choice=Show-WpfRecoveryChoice $window $loaded.State.project_name $file.LastWriteTime
        if($choice-eq'Recover'){
            $path=[string]$loaded.ProjectFilePath
            if($path -and -not [IO.Path]::IsPathRooted($path)){$path=Join-Path $projectRoot $path}
            Set-WpfSessionState $script:Session $loaded.State $path $true | Out-Null
            $script:SelectedEntityId='';$script:EntityEditorDirty=$false;$script:SelectedShotId='';Update-WorkflowUi;Show-Page (Get-PageForStep ([int]$script:Session.State.current_step)) -SuppressStepUpdate
        }elseif($choice-eq'Delete'){Remove-WpfSessionRecovery $file.FullName}
    }catch{Show-WpfNotice $window '恢复记录无法读取' (Get-SafeErrorSummary $_.Exception.Message)}
}

$ui.NavHome.Add_Click({Show-Page 'Home'});$ui.NavScript.Add_Click({Show-Page 'Script'});$ui.NavAssets.Add_Click({if($script:AssetCategory-eq'素材'){Select-AssetCategory '人物'};Show-Page 'Assets'});$ui.NavMedia.Add_Click({Select-AssetCategory '素材';Show-Page 'Assets';$ui.NavAssets.Style=$window.FindResource('NavButton');$ui.NavMedia.Style=$window.FindResource('NavButtonActive')});$ui.NavExport.Add_Click({Show-Page 'Export'});$ui.BackToScriptButton.Add_Click({Show-Page 'Script'});$ui.GoAssetsButton.Add_Click({if($script:AssetCategory-eq'素材'){Select-AssetCategory '人物'};Show-Page 'Assets'})
$window.Add_SizeChanged({$frame=$window.FindName('MediaPreviewFrame');if($frame){$frame.Height=[Math]::Max(120,[Math]::Min(232,$window.ActualHeight-580))}})
$window.FindName('HomeContinueButton').Add_Click({if(@($script:Session.State.assets).Count){Select-AssetCategory '素材';Show-Page 'Assets'}elseif(-not[string]::IsNullOrWhiteSpace($script:Session.State.source_text)){Show-Page 'Script'}})
$ui.NewButton.Add_Click({New-Project});$ui.HomeNewButton.Add_Click({New-Project});$ui.OpenButton.Add_Click({Open-Project});$ui.HomeOpenButton.Add_Click({Open-Project});$ui.SaveButton.Add_Click({[void](Save-CurrentProject)});$ui.PageSaveButton.Add_Click({[void](Save-CurrentProject)});$ui.SaveAsButton.Add_Click({[void](Save-CurrentProject -SaveAs)})
$ui.ImportScriptButton.Add_Click({$dialog=New-Object Microsoft.Win32.OpenFileDialog;$dialog.Filter='剧本文本 (*.txt;*.md)|*.txt;*.md';if($dialog.ShowDialog($window)-eq$true){try{$text=Import-WpfScriptFile $script:Session $dialog.FileName;$script:Session.SuppressUiEvents=$true;$ui.ScriptEditor.Text=$text;$script:Session.SuppressUiEvents=$false;Update-ScriptUi;Show-Toast "已导入$([IO.Path]::GetFileName($dialog.FileName))，不会自动分析"}catch{Show-WpfNotice $window '导入失败' (Get-SafeErrorSummary $_.Exception.Message)}}})
$ui.ProjectNameInput.Add_TextChanged({if(-not$script:Session.SuppressUiEvents){Sync-StateFromUi -MarkDirty;Update-Header}});$ui.EpisodeInput.Add_TextChanged({if(-not$script:Session.SuppressUiEvents){Sync-StateFromUi -MarkDirty;Update-Header}});$ui.ScriptEditor.Add_TextChanged({if(-not$script:Session.SuppressUiEvents){Sync-StateFromUi -MarkDirty;$ui.ScriptMetaText.Text="$($ui.ScriptEditor.Text.Length) 字 · 尚未保存";Update-Header;Update-ModelUi}})
foreach($field in @('CharacterNameInput','CharacterAliasesInput','CharacterIdentityInput','CharacterAgeInput','CharacterGenderInput','CharacterAppearanceInput','CharacterHairInput','CharacterClothingInput','CharacterPersonalityInput','CharacterVoiceInput','SceneNameInput','SceneLocationInput','SceneTimeInput','SceneEnvironmentInput','SceneSourceInput','SceneStatusInput','PropNameInput','PropAliasesInput','PropDescriptionInput','PropOwnerInput','PropImportanceInput','PropStatusInput')){$ui[$field].Add_TextChanged({param($editor,$eventArgs);On-EntityEditorChanged $editor})}
$ui.CharacterStatusInput.Add_SelectionChanged({On-EntityEditorChanged})
$ui.AssetCoverageTab.Add_Click({Select-AssetCategory '缺图核对'})
$ui.CoverageFilter.Add_SelectionChanged({Update-CoverageRows})
$ui.CoverageRows.Add_SelectionChanged({if(-not $script:UpdatingCoverageRows){Show-CoverageEvidence}})
$ui.CoverageMatches.Add_SelectionChanged({Update-CoverageActions})
$ui.CoveragePoolButton.Add_Click({$script:CoverageManualPool=-not $script:CoverageManualPool;$script:CoveragePage=0;Update-CoverageImages})
$ui.CoveragePreviousPage.Add_Click({$script:CoveragePage--;Update-CoverageImages})
$ui.CoverageNextPage.Add_Click({$script:CoveragePage++;Update-CoverageImages})
$ui.CoverageConfirmButton.Add_Click({Confirm-CoverageMatch})
$ui.CoverageSkipButton.Add_Click({Move-ToNextCoverageRow})
$ui.OpenCoverageMatch.Add_Click({Open-CoverageMatch})
$ui.AssetCharactersTab.Add_Click({Select-AssetCategory '人物'});$ui.AssetScenesTab.Add_Click({Select-AssetCategory '场景'});$ui.AssetPropsTab.Add_Click({Select-AssetCategory '道具'});$ui.AssetMediaTab.Add_Click({Select-AssetCategory '素材'});$ui.AssetIssuesTab.Add_Click({Select-AssetCategory '数据问题'});$ui.EntityList.Add_SelectionChanged({Show-EntityDetail})
$ui.AddEntityButton.Add_Click({if($script:AssetCategory-in@('人物','场景','道具')){$item=Add-WpfUnifiedEntity $script:Session.State $script:AssetCategory;Set-Dirty $true;Update-AssetsUi;$ui.EntityList.SelectedIndex=@($script:EntityItems).Count-1}})
$ui.DeleteEntityButton.Add_Click({if($script:EntityEditorDirty-and-not(Save-EntityEditor -Quiet -NoRefresh)){return};if(-not$script:SelectedEntityId){return};$choice=Show-WpfWorkbenchDialog $window '删除实体' '仅未被镜头或素材引用的实体可以删除。是否继续？' @([PSCustomObject]@{Label='删除';Value='Delete';Primary=$false},[PSCustomObject]@{Label='取消';Value='Cancel';Primary=$true}) 'Cancel';if($choice-ne'Delete'){return};$result=Remove-UnifiedEntitySafely $script:Session.State $script:AssetCategory $script:SelectedEntityId;if(-not$result.removed){Show-WpfNotice $window '无法删除' $result.message;return};$script:SelectedEntityId='';Set-Dirty $true;Update-AssetsUi;Show-Toast $result.message})
$ui.SaveEntityButton.Add_Click({[void](Save-EntityEditor)});$ui.SaveSceneButton.Add_Click({[void](Save-EntityEditor)});$ui.SavePropButton.Add_Click({[void](Save-EntityEditor)})
$ui.MergeCharacterButton.Add_Click({if($script:EntityEditorDirty-and-not(Save-EntityEditor -Quiet -NoRefresh)){return};if(-not$script:SelectedEntityId){return};Add-Type -AssemblyName Microsoft.VisualBasic;$targetName=[Microsoft.VisualBasic.Interaction]::InputBox('输入要保留的主人物规范名称。当前人物会合并到该人物，并保留稳定ID与引用。','合并人物','');if(-not$targetName){return};$target=Find-UnifiedCharacter $script:Session.State $targetName;if($null-eq$target-or$target.character_id-eq$script:SelectedEntityId){Show-WpfNotice $window '无法合并' '找不到另一位匹配的主人物。';return};$impact=Get-UnifiedCharacterMergeImpact $script:Session.State $target.character_id $script:SelectedEntityId;$message="将迁移 $(@($impact.shot_ids).Count) 个镜头、$(@($impact.asset_ids).Count) 个素材、$(@($impact.prompt_ids).Count) 条提示词引用。";$choice=Show-WpfWorkbenchDialog $window '确认合并人物' $message @([PSCustomObject]@{Label='确认合并';Value='Merge';Primary=$true},[PSCustomObject]@{Label='取消';Value='Cancel';Primary=$false}) 'Cancel';if($choice-eq'Merge'){Save-WpfSessionRecovery $script:Session|Out-Null;Merge-UnifiedCharacters $script:Session.State $target.character_id $script:SelectedEntityId|Out-Null;$script:SelectedEntityId=$target.character_id;Set-Dirty $true;Update-AssetsUi;Show-Toast '人物合并完成；已预先写入恢复记录'}})
$ui.ConfirmAssetsButton.Add_Click({if($script:EntityEditorDirty-and-not(Save-EntityEditor -Quiet -NoRefresh)){return};$issues=@(Confirm-WpfAssetSetup $script:Session.State);Set-Dirty $true;Update-WorkflowUi;Show-Toast "资产设定已确认 · 数据问题 $($issues.Count) 条"});$ui.GoOrganizerButton.Add_Click({Select-AssetCategory '素材';Show-Page 'Assets';$ui.NavAssets.Style=$window.FindResource('NavButton');$ui.NavMedia.Style=$window.FindResource('NavButtonActive')})
$ui.ImportAssetsButton.Add_Click({$dialog=New-Object Microsoft.Win32.OpenFileDialog;$dialog.Filter='图片 (*.png;*.jpg;*.jpeg;*.webp;*.bmp)|*.png;*.jpg;*.jpeg;*.webp;*.bmp';$dialog.Multiselect=$true;$dialog.InitialDirectory=(Join-Path $projectRoot '素材库');if($dialog.ShowDialog($window)-eq$true){Start-VisionScanTask $dialog.FileNames}})
$ui.ImportAssetFolderButton.Add_Click({Add-Type -AssemblyName System.Windows.Forms;$dialog=New-Object Windows.Forms.FolderBrowserDialog;$dialog.Description='选择需要扫描的图片文件夹';$dialog.SelectedPath=(Join-Path $projectRoot '素材库');if($dialog.ShowDialog()-eq'OK'){$scan=Get-WpfVisionScanPaths -Folders @($dialog.SelectedPath) -Recurse ([bool]$ui.ScanSubfoldersCheck.IsChecked);$script:Session.State.asset_organizer.source_roots=@($dialog.SelectedPath);$script:Session.State.asset_organizer.scan_subfolders=[bool]$ui.ScanSubfoldersCheck.IsChecked;Start-VisionScanTask $scan.Paths $scan.Skipped}})
$ui.MediaFilter.SelectedIndex=0;$ui.MediaFilter.Add_SelectionChanged({$script:MediaPage=0;Update-AssetsUi;Reset-WpfVisionMediaScroll $ui.MediaList});$ui.MediaList.Add_SelectionChanged({Show-MediaDetail});$ui.MediaLinkType.Add_SelectionChanged({if(-not$script:Session.SuppressUiEvents){Update-MediaEntityTargets}});$ui.MediaLinkTarget.Add_SelectionChanged({if($ui.MediaLinkTarget.SelectedItem){$ui.MediaLinkId.Text=([string]$ui.MediaLinkTarget.SelectedItem-split'\|')[0]}})
$ui.PreviousMediaPageButton.Add_Click({if($script:MediaPage-gt0){$script:MediaPage--;Update-AssetsUi;Reset-WpfVisionMediaScroll $ui.MediaList}});$ui.NextMediaPageButton.Add_Click({$script:MediaPage++;Update-AssetsUi;Reset-WpfVisionMediaScroll $ui.MediaList})
$ui.StartVisionButton.Add_Click({Start-VisionQueue @($script:Session.State.assets|Where-Object{$_.vision_status-eq'未识别'})});$ui.PauseVisionButton.Add_Click({$script:VisionPaused=$true;Show-Toast '将在当前图片完成后暂停'});$ui.ResumeVisionButton.Add_Click({$script:VisionPaused=$false;$script:Session.VisionModelStatus=$script:VisionBackendStatus;Start-NextVisionItem});$ui.StopVisionButton.Add_Click({$script:VisionStopAfterCurrent=$true;if(-not$script:CurrentTask){$script:VisionPaused=$false;Start-NextVisionItem};Show-Toast '将在当前图片完成后停止'});$ui.RetryFailedVisionButton.Add_Click({Start-VisionQueue @($script:Session.State.assets|Where-Object{$_.vision_status-eq'失败'}) -Force});$ui.RecognizeSelectedButton.Add_Click({$a=@($script:Session.State.assets|Where-Object asset_id -eq $script:SelectedMediaId);if($a.Count){Start-VisionQueue $a -Force}})
$ui.ConfirmMediaButton.Add_Click({if(Test-VisionMutationBusy){Show-Toast '请先等待任务完成或停止识别批次';return};if(-not$script:SelectedMediaId){return};try{$type=Get-ComboText $ui.MediaLinkType;$id=$ui.MediaLinkId.Text;Confirm-WpfVisionAsset $script:Session.State $script:SelectedMediaId (Get-ComboText $ui.MediaCategoryInput) $ui.MediaSuggestedNameInput.Text $type $id|Out-Null;Set-Dirty $true;Update-AssetsUi;Show-Toast '当前素材已人工确认'}catch{Show-WpfNotice $window '无法确认' (Get-SafeErrorSummary $_.Exception.Message)}});$ui.ReturnPendingButton.Add_Click({if(Test-VisionMutationBusy){Show-Toast '请先等待任务完成或停止识别批次';return};if($script:SelectedMediaId){$a=@($script:Session.State.assets|Where-Object asset_id -eq $script:SelectedMediaId)[0];$a.asset_type='待确认';$a.match_status='待确认';$a.confirmation_status='未确认';$a|Add-Member -NotePropertyName link_origin -NotePropertyValue 'reviewed' -Force;Set-Dirty $true;Update-AssetsUi}})
$ui.BatchConfirmMediaButton.Add_Click({
    if(Test-VisionMutationBusy){Show-Toast '请等待当前任务完成或停止批次后再批量确认';return}
    try {
        $plan=Get-WpfVisionBatchConfirmPlan $script:Session.State
        $excluded=@($plan.Excluded|Group-Object Reason|ForEach-Object{"$($_.Name) $($_.Count)"})-join' · '
        if(-not$excluded){$excluded='无'}
        if(-not$plan.Eligible.Count){Show-WpfNotice $window '没有可批量确认的素材' "排除原因：$excluded。只有识别成功、置信度≥75%、分类明确且无异常的素材可以批量通过。";return}
        $selectedIds = @(Show-WpfVisionBatchReview $window $plan)
        if (-not $selectedIds.Count) { return }
        $result = Confirm-WpfVisionBatch $script:Session.State $selectedIds
        if($result.Confirmed.Count){Set-Dirty $true;Update-AssetsUi}
        if($result.Failed.Count){Show-WpfNotice $window '批量确认部分未完成' "已确认 $($result.Confirmed.Count) 张，未确认 $($result.Failed.Count) 张；请检查这些素材后重试。"}else{Show-Toast "已批量确认 $($result.Confirmed.Count) 张；请保存项目"}
    } catch {Show-WpfNotice $window '无法批量确认' (Get-SafeErrorSummary $_.Exception.Message)}
})
$ui.CopyOrganizedAssetsButton.Add_Click({Start-VisionCopyTask});$ui.OpenOrganizerReportButton.Add_Click({$path=[string]$script:Session.State.asset_organizer.last_report_dir;if(Test-Path -LiteralPath $path -PathType Container){Start-Process explorer.exe -ArgumentList @($path)}})
$ui.JumpIssueButton.Add_Click({$i=Get-SelectedIndex $ui.DataIssueList;if($i-lt0){return};$issue=$script:DataIssues[$i];if($issue.shot_id){Show-WpfNotice $window '历史数据问题' '该问题来自旧项目保留的历史分镜数据；精简版不再提供分镜编辑入口，但不会删除原数据。'}else{Show-Toast "请处理实体：$($issue.entity_id)"}})

$ui.GenerateStoryboardButton.Add_Click({Start-StoryboardTask});$ui.CheckStoryboardButton.Add_Click({Show-Page 'Quality'});$ui.ShotList.Add_SelectionChanged({if($script:ShotEditorDirty){[void](Save-SelectedShot -Silent)};Show-ShotDetail})
$shotEditors=@($ui.ShotDurationInput,$ui.ShotSizeInput,$ui.ShotAngleInput,$ui.ShotMovementInput,$ui.ShotVisualInput,$ui.ShotActionInput,$ui.ShotDialogueInput,$ui.ShotVoiceInput,$ui.ShotSoundInput,$ui.ShotScreenTextInput,$ui.ShotContinuityInput,$ui.ShotEvidenceInput);foreach($editor in $shotEditors){$editor.Add_TextChanged({if(-not$script:Session.SuppressUiEvents-and$script:SelectedShotId){$script:ShotEditorDirty=$true;Set-Dirty $true}})};$ui.ShotCharacterList.Add_SelectionChanged({if(-not$script:Session.SuppressUiEvents-and$script:SelectedShotId){$script:ShotEditorDirty=$true;Set-Dirty $true}});$ui.ShotPropList.Add_SelectionChanged({if(-not$script:Session.SuppressUiEvents-and$script:SelectedShotId){$script:ShotEditorDirty=$true;Set-Dirty $true}})
$ui.SaveShotButton.Add_Click({[void](Save-SelectedShot)});$ui.DeleteShotButton.Add_Click({if(-not$script:SelectedShotId){return};$choice=Show-WpfWorkbenchDialog $window '删除镜头' '删除镜头会同时移除该镜头提示词记录。是否继续？' @([PSCustomObject]@{Label='删除';Value='Delete';Primary=$false},[PSCustomObject]@{Label='取消';Value='Cancel';Primary=$true}) 'Cancel';if($choice-eq'Delete'){Remove-WpfStoryboardShot $script:Session.State $script:SelectedShotId|Out-Null;$script:SelectedShotId='';Set-Dirty $true;Update-WorkflowUi}});$ui.MoveShotUpButton.Add_Click({if($script:SelectedShotId-and(Move-WpfStoryboardShot $script:Session.State $script:SelectedShotId -1)){Set-Dirty $true;Update-StoryboardUi}});$ui.MoveShotDownButton.Add_Click({if($script:SelectedShotId-and(Move-WpfStoryboardShot $script:Session.State $script:SelectedShotId 1)){Set-Dirty $true;Update-StoryboardUi}})

$ui.QualityFilter.SelectedIndex=0;$ui.QualityFilter.Add_SelectionChanged({Update-QualityUi});$ui.QualityIssueList.Add_SelectionChanged({Show-QualityIssue});$ui.CheckCurrentButton.Add_Click({try{Invoke-WpfQualityCheck $script:Session.State $script:SelectedShotId|Out-Null;Set-Dirty $true;Update-WorkflowUi;Show-Toast '当前镜头检查完成'}catch{Show-WpfNotice $window '检查失败' (Get-SafeErrorSummary $_.Exception.Message)}});$ui.CheckAllButton.Add_Click({if(-not@($script:Session.State.storyboard.shots).Count){Show-WpfNotice $window '无法检查' '请先生成分镜。';return};Invoke-WpfQualityCheck $script:Session.State|Out-Null;Set-Dirty $true;Update-WorkflowUi;Show-Toast '全部镜头检查完成'});$ui.JumpToShotButton.Add_Click({Show-Page 'Storyboard';$idx=0;for($i=0;$i-lt@($script:ShotItems).Count;$i++){if($script:ShotItems[$i].shot_id-eq$script:SelectedShotId){$idx=$i;break}};$ui.ShotList.SelectedIndex=$idx});$ui.ConfirmWarningsButton.Add_Click({try{$shot=@($script:Session.State.storyboard.shots|Where-Object shot_id -eq $script:SelectedShotId|Select-Object -First 1)[0];Confirm-StoryboardWarnings -State $script:Session.State -Shot $shot|Out-Null;Set-Dirty $true;Update-QualityUi;Show-Toast '当前警告已人工确认'}catch{Show-WpfNotice $window '不能确认' (Get-SafeErrorSummary $_.Exception.Message)}});$ui.AutoRepairButton.Add_Click({Start-RepairTask});$ui.RegenerateShotButton.Add_Click({Start-RepairTask -ForceRegenerate})
$ui.AnalyzeButton.Add_Click({Start-AnalysisTask});$ui.RetryModelButton.Add_Click({Start-ModelTask});$ui.ModelErrorButton.Add_Click({Show-WpfNotice $window '最近一次错误' $(if($script:Session.LastErrorSummary){$script:Session.LastErrorSummary}else{'没有错误记录'})});$ui.CancelTaskButton.Add_Click({if($script:CurrentTask){$kind=$script:CurrentTaskKind;if($kind-eq'Model'){Register-WorkbenchTextProcesses};if($kind-eq'VisionModel'){Register-WorkbenchVisionProcesses};if($kind-eq'Model'){Stop-OwnedTextProcesses};Stop-WorkbenchBackgroundTask $script:CurrentTask;if($kind-eq'VisionModel'){Stop-OwnedVisionProcesses};$ui.TaskStageText.Text='正在停止当前请求…';$ui.CancelTaskButton.IsEnabled=$false}elseif($script:TextPreparationTask){Stop-TextPreparationTask;Show-Toast '文本模型准备已取消'}})
$ui.MinimizeButton.Add_Click({$window.WindowState='Minimized'});$ui.MaximizeButton.Add_Click({if($window.WindowState-eq'Maximized'){$window.WindowState='Normal';$ui.MaximizeButton.Content='□'}else{$window.WindowState='Maximized';$ui.MaximizeButton.Content='❐'}});$ui.CloseButton.Add_Click({$window.Close()});$ui.TitleBarDrag.Add_MouseLeftButtonDown({param($s,$e);if($e.ClickCount-eq2){$ui.MaximizeButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent));return};$source=$e.OriginalSource;while($source-and$source-ne$ui.TitleBarDrag){if($source-is[Windows.Controls.Button]){return};$source=[Windows.Media.VisualTreeHelper]::GetParent($source)};if($window.WindowState-eq'Normal'){$window.DragMove()}})
$window.Add_KeyDown({if($_.KeyboardDevice.Modifiers-eq'Control'){switch($_.Key){'S'{[void](Save-CurrentProject);$_.Handled=$true}'O'{Open-Project;$_.Handled=$true}'N'{New-Project;$_.Handled=$true}}}})

function Set-PreviewState {
    if($PreviewScenario-eq'Normal'){return};$state=New-AIMangaProjectState -ProjectName $(if($PreviewScenario-eq'Empty'){'未命名项目'}else{'雨夜便利店'}) -ReferenceLibrary (Join-Path $projectRoot '素材库')
    if($PreviewScenario-ne'Empty'){$state.episode_hint='第01集';$state.source_text="第1集《雨夜便利店》`r`n`r`n1-1 夜 内 便利店`r`n人物：林川、店员、系统音`r`n关键道具：湿车票、旧电视`r`n林川攥着湿车票。`r`n店员：末班车已经走了。`r`n系统音：检测到未完成的告别。`r`n`r`n1-2 夜 外 便利店门口`r`n人物：林川、店员`r`n关键道具：湿车票、旧电视`r`n旁白：雨仍在下。"}
    if($PreviewScenario-in@('Complete','QualityPass','QualityWarning','QualityBlocked','Repairing','Repaired')){
        $analysis=Get-StoryAnalysis -Text $state.source_text -ReferenceRoot (Join-Path $projectRoot '素材库') -ProjectName $state.project_name -SourceName '虚构测试剧本';Merge-StoryAnalysisIntoProject $state $analysis 'Replace'|Out-Null;foreach($x in @($state.scenes)+@($state.characters)+@($state.props)){$x.status='已确认'};$state.current_step=2
        $sceneId=[string]$state.scenes[0].scene_id;$charIds=@($state.characters|Select-Object -First 2|ForEach-Object character_id);$propIds=@($state.props|Select-Object -First 1|ForEach-Object prop_id);$state.assets=@([PSCustomObject]@{asset_id='ASSET-DEMO-001';asset_type='人物';file_name='林川_设定图.png';file_path=(Join-Path $projectRoot '素材库\演示占位\林川_设定图.png');relative_path='素材库\演示占位\林川_设定图.png';analysis_result='';confidence=0;linked_entity_type='人物';linked_entity_id=$charIds[0];match_status='文件缺失';source='界面验收构造';created_at=(Get-Date).ToString('o');updated_at=(Get-Date).ToString('o')})
        $previewShot=[PSCustomObject]@{shot_number=1;duration_seconds=5;shot_size='中景';camera_angle='平视';camera_movement='缓慢推近';visual_description='林川站在画面左侧，攥着湿车票；店员在柜台后注视他。';main_action='林川攥紧车票并抬眼';character_ids=$charIds;prop_ids=$propIds;dialogue='店员：末班车已经走了。';voice_over='系统音：检测到未完成的告别。';sound_effect='雨点击打玻璃';on_screen_text='';continuity_notes='湿车票留在林川右手';source_evidence='林川攥着湿车票。';start_state='林川低头';end_state='林川抬眼';risk='手部与车票连续性'}
        $previewScene=[PSCustomObject]@{scene_id=$sceneId;shots=@($previewShot)}
        $raw=[PSCustomObject]@{episode_title='雨夜便利店';summary='林川在雨夜面对未完成的告别。';scenes=@($previewScene);missing_assets=@();open_questions=@()}
        $state.storyboard=Normalize-StoryboardResult $raw 'EP01';Resolve-AllShotEntityLinks $state|Out-Null;Initialize-StoryboardQualityState $state|Out-Null;$shot=$state.storyboard.shots[0];$state.story_facts=New-StoryboardFactTable -State $state -ScriptText $state.source_text;$state.current_step=4
        $issue=[PSCustomObject]@{severity='warning';rule_code='MULTI_ACTION_SHOT';shot_id=$shot.shot_id;field='main_action';message='单镜头包含多个连续动作，可能难以稳定生成。';source_evidence=$shot.source_evidence;suggested_fix='拆分为多个原子镜头。';status='open'}
        if($PreviewScenario-eq'QualityPass'){$shot.quality_status='检查通过';$shot.quality_score=100;$shot.validation_issues=@()}
        elseif($PreviewScenario-eq'QualityWarning'){$shot.quality_status='存在警告';$shot.quality_score=95;$shot.validation_issues=@($issue)}
        elseif($PreviewScenario-eq'QualityBlocked'){$issue.severity='error';$issue.rule_code='UNSUPPORTED_SCREEN_TEXT';$issue.field='on_screen_text';$issue.message='屏幕文字没有剧本原文依据。';$issue.suggested_fix='清空屏幕文字。';$shot.on_screen_text='虚构字幕';$shot.quality_status='阻塞错误';$shot.quality_score=80;$shot.validation_issues=@($issue)}
        elseif($PreviewScenario-eq'Repairing'){$issue.severity='error';$shot.quality_status='自动修复中';$shot.validation_issues=@($issue);$shot.repair_attempts=@([PSCustomObject]@{attempt_number=1;status='running'})}
        elseif($PreviewScenario-eq'Repaired'){$shot.quality_status='检查通过';$shot.generation_mode='AI定向修复';$shot.repair_attempts=@([PSCustomObject]@{attempt_number=1;status='passed'});$shot.validation_issues=@()}
        $state.validation_issues=@($shot.validation_issues)
    }
    Set-WpfSessionState $script:Session $state '' ($PreviewScenario-ne'Empty')|Out-Null;$script:Session.TextModelStatus=switch($PreviewScenario){'ModelStarting'{'正在加载模型'}'Error'{'启动失败'}default{'可用'}};if($PreviewScenario-eq'Error'){$script:Session.LastErrorSummary='文本模型启动超时，请重试。'};Update-WorkflowUi
    if($PreviewScenario-eq'Analyzing'){Set-TaskUi '后台任务 · 剧本分析' '规则解析 → 本地模型语义分析' $true;$ui.TaskElapsedText.Text='· 38 秒';$ui.AnalysisStatusText.Text='分析进行中'}elseif($PreviewScenario-eq'Repairing'){Set-TaskUi '后台任务 · 镜头定向修复' '仅处理当前镜头 · 第 1/2 次' $true}
}
function Save-WindowCapture {
    param([string]$Path)
    $window.UpdateLayout()
    $w=[int][Math]::Round($window.ActualWidth*$UiScale)
    $h=[int][Math]::Round($window.ActualHeight*$UiScale)
    $dpi=[double](96*$UiScale)
    $bitmap=[Windows.Media.Imaging.RenderTargetBitmap]::new($w,$h,$dpi,$dpi,[Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($window)
    $encoder=[Windows.Media.Imaging.PngBitmapEncoder]::new()
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $Path))
    $file=[IO.File]::Open($Path,[IO.FileMode]::Create,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{$encoder.Save($file)}finally{$file.Dispose()}
}

$window.Add_ContentRendered({Set-PreviewState;if($PreviewPage-eq'Assets'){Select-AssetCategory $PreviewAssetCategory};if($PreviewPage-eq'Quality'-and@($script:Session.State.storyboard.shots).Count){$script:SelectedShotId=[string]$script:Session.State.storyboard.shots[0].shot_id};Show-Page $PreviewPage;if($PreviewSelectFirst){if($PreviewPage-eq'Assets'-and$PreviewAssetCategory-in@('人物','场景','道具')){$ui.EntityList.SelectedIndex=0}elseif($PreviewPage-eq'Assets'-and$PreviewAssetCategory-eq'素材'){$ui.MediaList.SelectedIndex=0}elseif($PreviewPage-eq'Storyboard'){$ui.ShotList.SelectedIndex=0}elseif($PreviewPage-eq'Quality'){$ui.QualityIssueList.SelectedIndex=0}};$window.ShowInTaskbar=$true;$window.WindowState='Normal';$window.Activate()|Out-Null;$script:TaskTimer.Start();$script:ModelTimer.Start();if(-not$DisableRecoveryTimer){$script:RecoveryTimer.Start()};if($PreviewScenario-eq'Normal'){if(-not$SkipRecoveryPrompt){Check-Recovery}};if($script:CapturePath){$script:CaptureTimer=New-Object Windows.Threading.DispatcherTimer;$script:CaptureTimer.Interval=[TimeSpan]::FromMilliseconds(700);$script:CaptureTimer.Add_Tick({$script:CaptureTimer.Stop();try{Save-WindowCapture $script:CapturePath}catch{$script:CaptureError=$_.Exception.Message+' | '+$_.ScriptStackTrace};$script:AllowClose=$true;$window.Close()});$script:CaptureTimer.Start()}})
$window.Add_Closing({
    if($script:ModelTimer){$script:ModelTimer.Stop()}
    if(-not $script:AllowClose -and -not $CapturePath){$closeEvent=$_;try{Sync-StateFromUi;if(-not(Confirm-Unsaved '关闭程序')){$closeEvent.Cancel=$true;if($script:ModelTimer){$script:ModelTimer.Start()};return}}catch{$closeEvent.Cancel=$true;if($script:ModelTimer){$script:ModelTimer.Start()};Show-WpfNotice $window '暂时无法关闭' '当前编辑尚未保存，请检查人物、场景或道具记录后重试。';return}}
    $script:AllowClose=$true
    Stop-TextPreparationTask
    if($script:CurrentTaskKind-eq'Model'){Register-WorkbenchTextProcesses;Stop-OwnedTextProcesses}
    if($script:CurrentTask){Stop-WorkbenchBackgroundTask $script:CurrentTask;Close-WorkbenchBackgroundTask $script:CurrentTask;$script:CurrentTask=$null}
    Stop-OwnedTextProcesses
    Stop-OwnedVisionProcesses
})
$window.Add_Closed({$script:TaskTimer.Stop();$script:ModelTimer.Stop();$script:RecoveryTimer.Stop();$script:ToastTimer.Stop();Stop-OwnedTextProcesses;Stop-OwnedVisionProcesses;Exit-AiMangaSingleInstance $script:InstanceGuard;$script:InstanceGuard=$null;[Environment]::Exit(0)})

Update-WorkflowUi;Update-ModelUi
if($SelfTest){foreach($name in $names){if($null-eq$ui[$name]){throw "缺少控件：$name"}};Write-Output 'WPF_CORE_SELF_TEST_OK';exit 0}
[void]$window.ShowDialog()
if($script:CaptureError){throw $script:CaptureError}
Stop-OwnedTextProcesses
Stop-OwnedVisionProcesses
Exit-AiMangaSingleInstance $script:InstanceGuard
$script:InstanceGuard=$null
[Environment]::Exit(0)
