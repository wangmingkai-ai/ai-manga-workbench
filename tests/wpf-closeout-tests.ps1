[CmdletBinding()]
param([string]$ProjectRoot='')

# Off-screen WPF controls and isolated real handler/functions. This is not a
# native-window, mouse/keyboard, model, GPU, or visual-acceptance test.
$ErrorActionPreference='Stop'
if([string]::IsNullOrWhiteSpace($ProjectRoot)){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
function Assert-True {param([bool]$Condition,[string]$Message);if(-not$Condition){throw $Message}}
function Load-Xaml {param([string]$Path);$stream=[IO.File]::OpenRead($Path);try{return [Windows.Markup.XamlReader]::Load($stream)}finally{$stream.Dispose()}}

Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
Assert-True ([Threading.Thread]::CurrentThread.ApartmentState-eq'STA') 'Run with powershell.exe -STA.'
foreach($module in @('project_lifecycle.psm1','unified_state.psm1','wpf-workbench\wpf_state_adapter.psm1','wpf-workbench\wpf_navigation.psm1','wpf-workbench\wpf_asset_adapter.psm1','wpf-workbench\wpf_vision_adapter.psm1')){Import-Module (Join-Path $ProjectRoot $module) -Force -DisableNameChecking}
$entry=Join-Path $ProjectRoot 'wpf-workbench\Start-Workbench.ps1'
$tokens=$null;$parseErrors=$null;$entryAst=[Management.Automation.Language.Parser]::ParseFile($entry,[ref]$tokens,[ref]$parseErrors)
Assert-True (-not$parseErrors.Count) 'Start-Workbench.ps1 has syntax errors.'
# Load definitions only: never execute the launcher, timers, recovery, or model entry.
foreach($statement in $entryAst.EndBlock.Statements){if($statement-is[Management.Automation.Language.FunctionDefinitionAst]){Invoke-Expression $statement.Extent.Text}}
foreach($required in @('On-EntityEditorChanged','Save-EntityEditor','Update-Header','Update-ModelUi','Update-VisionUi')){Assert-True ($null-ne(Get-Command $required -ErrorAction SilentlyContinue)) "Missing function $required."}

$app=[Windows.Application]::Current;if($null-eq$app){$app=New-Object Windows.Application;$app.ShutdownMode='OnExplicitShutdown'}
$theme=Load-Xaml (Join-Path $ProjectRoot 'ui-v2-prototype\Theme.xaml');$app.Resources.MergedDictionaries.Add($theme)
$window=$null
$tempBase=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')+'\'
$tempRoot=Join-Path $tempBase ('aimanga-closeout-'+[guid]::NewGuid().ToString('N'))
Assert-True ([IO.Path]::GetPathRoot($tempRoot)-eq'C:\') 'Closeout fixtures must use the C drive temporary directory.'
[void][IO.Directory]::CreateDirectory($tempRoot)
$recoveryRoot=Join-Path $tempRoot 'recovery';[void][IO.Directory]::CreateDirectory($recoveryRoot)
$projectFilesRoot=$tempRoot
$checks=[Collections.Generic.List[string]]::new()
try{
    $window=Load-Xaml (Join-Path $ProjectRoot 'wpf-workbench\MainWindow.xaml')
    $document=[xml][IO.File]::ReadAllText((Join-Path $ProjectRoot 'wpf-workbench\MainWindow.xaml'))
    $ns=[Xml.XmlNamespaceManager]::new($document.NameTable);$ns.AddNamespace('x','http://schemas.microsoft.com/winfx/2006/xaml')
    $ui=@{};foreach($element in $document.SelectNodes('//*[@x:Name]',$ns)){$name=$element.GetAttribute('Name','http://schemas.microsoft.com/winfx/2006/xaml');$ui[$name]=$window.FindName($name)}
    $pageMap=@{Home=$ui.HomePage;Script=$ui.ScriptPage;Assets=$ui.AssetsPage;Placeholder=$ui.PlaceholderPage}
    $navMap=@{Home=$ui.NavHome;Script=$ui.NavScript;Assets=$ui.NavAssets;Media=$ui.NavMedia}
    $script:CurrentPage='Home';$script:AssetCategory='人物';$script:SelectedEntityId='';$script:EntityItems=@();$script:EntityEditorDirty=$false;$script:UpdatingEntityEditor=$false
    $script:SelectedShotId='';$script:ShotEditorDirty=$false;$script:PromptEditorDirty=$false;$script:ProductionEditorDirty=$false
    $script:CurrentTask=$null;$script:CurrentTaskKind='';$script:VisionPaused=$false;$script:PendingVisionStart=$false;$script:VisionQueue=@();$script:VisionQueueIndex=0;$script:VisionCompletedCount=0;$script:VisionBatchStarted=$null;$script:VisionStopAfterCurrent=$false;$script:SelectedMediaId=''
    $script:MediaPage=0;$script:MediaPageSize=24;$script:MediaViewItems=@();$script:VisionBackendStatus='未启动'

    # Only dialogs, toast timing and unrelated page refreshes are stubbed.
    # Actual controls, project adapters, edit handlers and disk persistence run.
    function Show-Toast {param([string]$Text);$script:LastToast=$Text}
    function Show-WpfNotice {param($Owner,[string]$Title,[string]$Message);$script:LastNotice="$Title : $Message"}
    function Show-WpfUnsavedChoice {param($Owner,[string]$Action);$script:UnsavedPromptCount++;return $script:UnsavedChoice}
    function Select-NewProjectFolder {param([string]$DefaultName,[string]$DefaultParent,[string]$SourceFolder);return $null}
    function Update-WorkflowUi {Update-ScriptUi}
    $script:UnsavedPromptCount=0;$script:UnsavedChoice='Cancel';$script:LastNotice=''

    $script:Session=New-WpfWorkbenchSession -ProjectRoot $ProjectRoot -RecoveryRoot $recoveryRoot
    Update-ScriptUi
    Assert-True ($ui.SaveStateText.Text-eq'尚未保存') 'A clean session without a file is falsely labelled saved.'
    Assert-True ($ui.ScriptMetaText.Text-notmatch'最近保存\s+\d') 'An unsaved project displays a fictitious save time.'
    $checks.Add('empty session save labels')

    $originalStamp=[string]$script:Session.State.updated_at
    Update-WpfSessionScriptFields $script:Session $script:Session.State.project_name '' '' '' -MarkDirty|Out-Null
    Assert-True (-not$script:Session.IsDirty-and[string]$script:Session.State.updated_at-eq$originalStamp) 'No-op field sync changed dirty state or update time.'
    Update-WpfSessionScriptFields $script:Session '中文测试项目' '第01集' '' '林川把车票递给店员。' -MarkDirty|Out-Null
    Assert-True ($script:Session.IsDirty-and$script:Session.State.source_text-eq'林川把车票递给店员。') 'A real script change was not tracked.'
    $manifest=Join-Path $tempRoot '项目.aimanju.json';Save-WpfSessionProject $script:Session $manifest|Out-Null;Update-ScriptUi
    $cleanStamp=[string]$script:Session.State.updated_at
    Show-Page 'Script';Show-Page 'Home'
    Assert-True (-not$script:Session.IsDirty) 'Navigation alone marks the project dirty.'
    Assert-True ($script:Session.State.current_step-eq1) 'Navigation does not retain the current work step.'
    $beforeHash=(Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash
    $saveAsResult=Save-CurrentProject -SaveAs
    Assert-True (-not$saveAsResult-and-not$script:Session.IsDirty) 'Cancelling Save As dirties an unchanged project.'
    Assert-True ($script:Session.ProjectFilePath-eq$manifest-and(Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash-eq$beforeHash) 'Cancelling Save As altered the active file or path.'
    $checks.Add('no-op sync, navigation, cancelled Save As')

    # Attach the production entity registrations, not a hand-copied callback.
    $entityRegistrations=@($entryAst.EndBlock.Statements|Where-Object{$_-isnot[Management.Automation.Language.FunctionDefinitionAst]-and$_.Extent.Text.Contains('On-EntityEditorChanged')-and$_.Extent.Text.Contains('Add_')})
    Assert-True ($entityRegistrations.Count-gt0) 'Production entity edit event registrations are missing.'
    foreach($registration in $entityRegistrations){
        foreach($command in @($registration.FindAll({param($n)$n-is[Management.Automation.Language.CommandAst]},$true))){Assert-True ($command.GetCommandName()-eq'On-EntityEditorChanged') 'Unexpected operation in entity event registration.'}
        Invoke-Expression $registration.Extent.Text
    }
    $fixtures=@(
        @{Type='人物';Collection='characters';Id='character_id';Name='canonical_name';Control='CharacterNameInput';Value='黑衣男子'},
        @{Type='场景';Collection='scenes';Id='scene_id';Name='name';Control='SceneNameInput';Value='夜间便利店'},
        @{Type='道具';Collection='props';Id='prop_id';Name='name';Control='PropNameInput';Value='湿车票'}
    )
    foreach($fixture in $fixtures){
        $item=Add-WpfUnifiedEntity $script:Session.State $fixture.Type '原始名称'
        $script:AssetCategory=$fixture.Type;$script:SelectedEntityId='';$script:EntityItems=@($item);$ui.EntityList.ItemsSource=@('原始名称');$ui.EntityList.SelectedIndex=0
        $script:EntityEditorDirty=$false;$script:Session.IsDirty=$false
        Show-EntityDetail
        Assert-True (-not$script:EntityEditorDirty-and-not$script:Session.IsDirty) "$($fixture.Type) hydration generated an edit."
        Assert-True ($ui[$fixture.Control].Text-eq'原始名称') "$($fixture.Type) editor did not hydrate."
        $ui[$fixture.Control].Text=$fixture.Value
        Assert-True ($script:EntityEditorDirty-and$script:Session.IsDirty) "$($fixture.Type) real TextChanged event did not track draft changes."
        $draftBefore=$ui[$fixture.Control].Text;$promptBefore=$script:UnsavedPromptCount
        Assert-True (-not(Confirm-Unsaved '打开其他项目')) 'Cancel did not abort the navigation decision.'
        Assert-True ($script:UnsavedPromptCount-eq($promptBefore+1)-and$ui[$fixture.Control].Text-eq$draftBefore-and$script:EntityEditorDirty) 'Cancel lost the current entity draft.'
        $saved=Save-CurrentProject
        Assert-True ([bool]$saved-and-not$script:EntityEditorDirty-and-not$script:Session.IsDirty) "$($fixture.Type) project save did not flush and clear the entity draft."
        $reopened=Read-AIMangaProjectFile -Path $manifest -ProjectRoot $ProjectRoot
        $found=@($reopened.State.($fixture.Collection)|Where-Object{[string]$_.($fixture.Id)-eq[string]$item.($fixture.Id)})
        Assert-True ($found.Count-eq1-and$found[0].($fixture.Name)-eq$fixture.Value) "$($fixture.Type) draft did not survive saving and reopening."
    }
    $checks.Add('real TextChanged: character/scene/prop hydration, cancel, save and reload')

    # Execute actual page/category transitions with a live unsaved prop editor.
    $ui.PropNameInput.Text='铜制车票夹';Show-Page 'Home'
    Assert-True (-not$script:EntityEditorDirty-and$script:Session.State.props[0].name-eq'铜制车票夹') 'Page navigation lost the prop draft.'
    $ui.PropNameInput.Text='银色车票夹';Select-AssetCategory '人物'
    Assert-True (-not$script:EntityEditorDirty-and$script:Session.State.props[0].name-eq'银色车票夹') 'Category navigation lost the prop draft.'
    $checks.Add('page/category draft flush')

    # Run the real merge-confirmed branch after the two dialogs have returned.
    # The actual selection handler must hydrate the retained target, not leave
    # source text bound to the new target ID.
    $selectionRegistration=$entryAst.Find({param($node)$node-is[Management.Automation.Language.InvokeMemberExpressionAst]-and$node.Member.Value-eq'Add_SelectionChanged'-and$node.Expression.Extent.Text-eq'$ui.EntityList'},$true)
    Assert-True ($null-ne$selectionRegistration) 'Entity list selection handler is missing.'
    Invoke-Expression $selectionRegistration.Extent.Text
    $target=Add-WpfUnifiedEntity $script:Session.State '人物' '保留主人物'
    $source=Add-WpfUnifiedEntity $script:Session.State '人物' '待合并别名'
    $target.appearance='主人物外观';$source.appearance='别名外观'
    $script:AssetCategory='人物';$script:EntityEditorDirty=$false;$script:SelectedEntityId=''
    Update-AssetsUi;$ui.EntityList.SelectedIndex=@($script:EntityItems).Count-1
    Assert-True ($ui.CharacterNameInput.Text-eq'待合并别名'-and$script:SelectedEntityId-eq$source.character_id) 'Merge source did not hydrate from the real selection event.'
    $mergeBranch=$entryAst.Find({param($node)$node-is[Management.Automation.Language.IfStatementAst]-and$node.Clauses[0].Item1.Extent.Text-eq'$choice-eq''Merge'''},$true)
    Assert-True ($null-ne$mergeBranch) 'Production merge confirmation branch is missing.'
    $mergeText=$mergeBranch.Clauses[0].Item2.Extent.Text
    & ([scriptblock]::Create($mergeText.Substring(1,$mergeText.Length-2)))
    Assert-True ($script:SelectedEntityId-eq$target.character_id-and$ui.EntityList.SelectedIndex-ge0-and$ui.CharacterNameInput.Text-eq'保留主人物'-and$ui.CharacterPanel.IsEnabled) 'Merge leaves source fields attached to the target ID.'
    $ui.CharacterAppearanceInput.Text='合并后修改的外观'
    Assert-True (Save-EntityEditor -Quiet -NoRefresh) 'Cannot save the retained merged character.'
    Assert-True ($target.canonical_name-eq'保留主人物'-and$target.appearance-eq'合并后修改的外观') 'Editing after merge overwrote target identity with source fields.'
    $script:SelectedEntityId='missing-fixture-id';Update-AssetsUi
    Assert-True (-not$script:SelectedEntityId-and-not$ui.CharacterPanel.IsEnabled-and-not$ui.ScenePanel.IsEnabled-and-not$ui.PropPanel.IsEnabled) 'A missing entity ID leaves stale editors writable.'
    $checks.Add('merge target hydration and missing-ID editor guard')

    $script:Session.TextModelStatus='未启动';$script:CurrentTask=$null;$script:CurrentTaskKind='';$script:VisionPaused=$false;$script:PendingVisionStart=$false;$script:VisionQueue=@();$script:VisionQueueIndex=0
    Update-ModelUi
    Assert-True ($ui.RetryModelButton.Visibility-eq'Visible'-and$ui.RetryModelButton.IsEnabled-and$ui.RetryModelButton.Content-eq'启动') 'Cancelled text model has no enabled restart entry.'
    foreach($busyCase in @('Paused','Pending','Task','Remaining')){
        $script:VisionPaused=$busyCase-eq'Paused';$script:PendingVisionStart=$busyCase-eq'Pending';$script:CurrentTask=$(if($busyCase-eq'Task'){[pscustomobject]@{Name='fixture'}}else{$null});$script:VisionQueue=$(if($busyCase-eq'Remaining'){@('fixture')}else{@()});$script:VisionQueueIndex=0
        Update-ModelUi
        Assert-True (-not$ui.RetryModelButton.IsEnabled) "Text model restart is enabled during $busyCase vision work."
    }
    $script:VisionPaused=$false;$script:PendingVisionStart=$false;$script:CurrentTask=$null;$script:VisionQueue=@();$script:Session.TextModelStatus='启动失败';Update-ModelUi
    Assert-True ($ui.RetryModelButton.Visibility-eq'Visible'-and$ui.RetryModelButton.IsEnabled-and$ui.RetryModelButton.Content-eq'重试') 'Failed text model has no retry entry.'
    $checks.Add('text restart and single-model guards')

    $script:Session.VisionModelStatus='正在识别';$script:CurrentTaskKind='VisionImage';$script:VisionQueue=@('fixture');$script:VisionQueueIndex=1;$script:VisionCompletedCount=0;$script:VisionBatchStarted=Get-Date
    Update-VisionUi
    Assert-True ($ui.VisionProgressBar.Value-eq0-and$ui.VisionProgressText.Text-match'进度 0/1') 'An in-flight single image is incorrectly counted as completed.'
    $script:VisionCompletedCount=1;$script:CurrentTaskKind='';Update-VisionUi
    Assert-True ($ui.VisionProgressBar.Value-eq100-and$ui.VisionProgressText.Text-match'进度 1/1') 'A completed image is not reflected in progress.'
    $script:VisionCompletedCount=0;Update-VisionUi
    Assert-True ($ui.VisionProgressBar.Value-eq0) 'A cancelled in-flight image is inferred complete from its queue index.'
    $checks.Add('completed-count progress, not dispatched count')

    foreach($taskKind in @('Analysis','VisionScan')){
        $script:CurrentTask=[pscustomobject]@{Name='snapshot fixture'};$script:CurrentTaskKind=$taskKind;Set-TaskUi '测试任务' '测试快照阶段' $true
        Assert-True (-not$ui.ScriptPage.IsEnabled-and-not$ui.AssetsPage.IsEnabled) "$taskKind allows edits that could be overwritten by the background snapshot."
        $script:CurrentTask=$null;$script:CurrentTaskKind='';Set-TaskUi
        Assert-True ($ui.ScriptPage.IsEnabled-and$ui.AssetsPage.IsEnabled) 'Idle did not restore editable pages.'
    }
    $checks.Add('snapshot task edit gate and idle restore')

    # Execute the production completion callback in isolated PowerShell scopes.
    # Background results, model starts/stops and display updates are stubbed;
    # counter increments and cancellation/queue branching are the real code.
    $ticks=@($entryAst.FindAll({param($node)
        $node-is[Management.Automation.Language.InvokeMemberExpressionAst]-and$node.Member.Value-eq'Add_Tick'-and$node.Expression.Extent.Text-eq'$script:TaskTimer'
    },$true))
    Assert-True ($ticks.Count-eq1) 'Expected one production task completion callback.'
    $tickText=$ticks[0].Arguments[0].ScriptBlock.Extent.Text;$tickBody=$tickText.Substring(1,$tickText.Length-2)
    $nextNode=$entryAst.Find({param($node)$node-is[Management.Automation.Language.FunctionDefinitionAst]-and$node.Name-eq'Start-NextVisionItem'},$true)
    foreach($case in @('Success','ReturnedError','WorkerError','Cancelled','MissingFile')){
        $probe=[PowerShell]::Create()
        try{
            [void]$probe.AddScript({param($Callback,$NextFunction,$Case,$MissingPath)
                $ErrorActionPreference='Stop'
                function Set-TaskUi {}
                function Update-AssetsUi {}
                function Update-WorkflowUi {}
                function Update-ModelUi {}
                function Update-VisionUi {}
                function Register-WorkbenchVisionProcesses {}
                function Stop-OwnedVisionProcesses {$script:Stops++}
                function Start-ModelTask {throw 'A test attempted a real model startup.'}
                function Show-Toast {param($Text)}
                function Show-WpfNotice {throw 'Unexpected modal notice in queue test.'}
                function Set-Dirty {$script:Session.IsDirty=$true}
                function Get-SafeErrorSummary {param($Message);return $Message}
                function Receive-WorkbenchBackgroundTask {return $script:Received}
                function Start-NextVisionItem {$script:NextCalls++}
                function Update-WpfVisionFileRecord {}
                function Update-WpfVisionDuplicateLinks {}
                function Set-WpfVisionFailure {$script:Session.State.assets[0].vision_status='失败'}
                function Set-WpfVisionResult {$script:Session.State.assets[0].vision_status='成功'}
                $asset=[pscustomobject]@{asset_id='fixture';file_path=$MissingPath;vision_status='未识别';match_status='待确认';vision_error_code=''}
                $script:Session=[pscustomobject]@{State=[pscustomobject]@{assets=@($asset)};TextModelStatus='可用';VisionModelStatus='正在识别';LastErrorSummary='';IsDirty=$false}
                $ui=@{TaskElapsedText=[pscustomobject]@{Text=''};AnalysisStatusText=[pscustomobject]@{Text=''}}
                $script:VisionQueue=@('fixture');$script:VisionQueueIndex=1;$script:VisionCompletedCount=0;$script:NextCalls=0;$script:Stops=0;$script:VisionPaused=$false;$script:PendingVisionStart=$false;$script:VisionStopAfterCurrent=$false
                $script:CurrentTask=[pscustomobject]@{StartedAt=Get-Date;Async=[pscustomobject]@{IsCompleted=$true}};$script:CurrentTaskKind='VisionImage'
                $payload=[pscustomobject]@{AssetId='fixture';FileRecord=[pscustomobject]@{vision_error_code='FIXTURE'};Error=$(if($Case-eq'ReturnedError'){'fixture error'}else{''});Result=[pscustomobject]@{category='人物'};FromCache=$false}
                $script:Received=[pscustomobject]@{Cancelled=($Case-eq'Cancelled');Errors=$(if($Case-eq'WorkerError'){@('fixture worker error')}else{@()});Result=@($payload)}
                if($Case-eq'MissingFile'){$script:VisionQueueIndex=0;Invoke-Expression $NextFunction;Start-NextVisionItem}
                else{& ([scriptblock]::Create($Callback))}
                [pscustomobject]@{Completed=$script:VisionCompletedCount;NextCalls=$script:NextCalls;Stops=$script:Stops;AssetStatus=$asset.vision_status;CurrentTaskCleared=($null-eq$script:CurrentTask);StopRequested=$script:VisionStopAfterCurrent}
            }).AddArgument($tickBody).AddArgument($nextNode.Extent.Text).AddArgument($case).AddArgument((Join-Path $tempRoot 'nonexistent-fixture.png'))
            $results=@($probe.Invoke())
            Assert-True (-not$probe.HadErrors-and$results.Count-eq1) "Isolated queue callback failed for $case : $($probe.Streams.Error)"
            $result=$results[0]
            if($case-eq'Cancelled'){
                Assert-True ($result.Completed-eq0-and$result.AssetStatus-eq'未识别'-and$result.Stops-eq1-and$result.StopRequested-and$result.NextCalls-eq0-and$result.CurrentTaskCleared) 'Cancellation counted unfinished work or retained vision resources.'
            }elseif($case-eq'MissingFile'){
                Assert-True ($result.Completed-eq1-and$result.AssetStatus-eq'失败'-and$result.Stops-eq0) 'Missing file was not counted once or unnecessarily stopped the reusable vision service.'
            }else{
                $expectedStatus=$(if($case-eq'Success'){'成功'}else{'失败'})
                Assert-True ($result.Completed-eq1-and$result.AssetStatus-eq$expectedStatus-and$result.NextCalls-eq1-and$result.CurrentTaskCleared) "$case did not count one completed result and continue the queue."
            }
        }finally{$probe.Dispose()}
    }
    $checks.Add('real queue callback: success, returned/worker errors, cancel and missing file')

    # Real completion callback and model UI; only external/model operations and
    # the CPU decision dialog are stubbed. An unfinished queue is retained.
    function Register-WorkbenchVisionProcesses {}
    function Stop-OwnedVisionProcesses {$script:VisionStopCalls++}
    function Receive-WorkbenchBackgroundTask {return $script:VisionModelFixtureResult}
    function Show-WpfWorkbenchDialog {return 'Stop'}
    $script:OwnedVisionPids=[Collections.Generic.HashSet[int]]::new()
    foreach($case in @('StartupFailed','DeclineCpu')){
        $script:Session.TextModelStatus='未启动';$script:Session.VisionModelStatus='正在启动';$script:CurrentTaskKind='VisionModel';$script:CurrentTask=[pscustomobject]@{StartedAt=Get-Date;Async=[pscustomobject]@{IsCompleted=$true}}
        $script:VisionQueue=@('unprocessed-fixture');$script:VisionQueueIndex=0;$script:VisionCompletedCount=0;$script:VisionPaused=$false;$script:VisionStopAfterCurrent=$false;$script:PendingVisionStart=$true;$script:VisionStopCalls=0
        $payload=[pscustomobject]@{ProcessIds=@();Processor='100% CPU';GpuName='fixture'}
        $script:VisionModelFixtureResult=[pscustomobject]@{Cancelled=$false;Errors=$(if($case-eq'StartupFailed'){@('fixture startup failed')}else{@()});Result=@($payload)}
        & ([scriptblock]::Create($tickBody))
        $expectedStatus=$(if($case-eq'StartupFailed'){'启动失败'}else{'已停止'})
        Assert-True ($script:Session.VisionModelStatus-eq$expectedStatus-and-not$script:PendingVisionStart-and-not$script:VisionPaused-and$script:VisionStopAfterCurrent-and$script:VisionStopCalls-eq1) "$case did not terminate the vision batch safely."
        Assert-True ($ui.RetryModelButton.Visibility-eq'Visible'-and$ui.RetryModelButton.IsEnabled-and$script:VisionQueue.Count-eq1-and$script:VisionCompletedCount-eq0) "$case stranded text restart or discarded/counts unprocessed images."
    }
    $checks.Add('vision startup failure/declined CPU release text restart')

    $closing=$entryAst.Find({param($node)$node-is[Management.Automation.Language.InvokeMemberExpressionAst]-and$node.Member.Value-eq'Add_Closing'-and$node.Expression.Extent.Text-eq'$window'},$true)
    Assert-True ($null-ne$closing) 'Closing guard is missing.'
    $closingText=$closing.Arguments[0].ScriptBlock.Extent.Text;$closingBody=$closingText.Substring(1,$closingText.Length-2)
    foreach($case in @('SyncThrows','Cancel','Allow')){
        $probe=[PowerShell]::Create()
        try{
            [void]$probe.AddScript({param($Code,$Case)
                $ErrorActionPreference='Stop';$script:AllowClose=$false;$script:CurrentTask=$null;$script:CurrentTaskKind='';$script:StopCalls=0;$script:NoticeCount=0;$CapturePath='';$window=$null
                function Sync-StateFromUi {if($Case-eq'SyncThrows'){throw 'fixture sync failed'}}
                function Confirm-Unsaved {return ($Case-eq'Allow')}
                function Show-WpfNotice {$script:NoticeCount++}
                function Stop-OwnedTextProcesses {$script:StopCalls++}
                function Stop-OwnedVisionProcesses {$script:StopCalls++}
                function Stop-TextPreparationTask {}
                $event=[ComponentModel.CancelEventArgs]::new();$_=$event
                & ([scriptblock]::Create($Code))
                [pscustomobject]@{Cancel=$event.Cancel;Allowed=$script:AllowClose;StopCalls=$script:StopCalls;NoticeCount=$script:NoticeCount}
            }).AddArgument($closingBody).AddArgument($case)
            $results=@($probe.Invoke());Assert-True (-not$probe.HadErrors-and$results.Count-eq1) "Closing probe failed for $case."
            $result=$results[0]
            if($case-eq'Allow'){Assert-True (-not$result.Cancel-and$result.Allowed-and$result.StopCalls-eq2) 'Allowed close did not enter cleanup.'}
            else{Assert-True ($result.Cancel-and-not$result.Allowed-and$result.StopCalls-eq0) "$case did not preserve the active window and processes."}
            if($case-eq'SyncThrows'){Assert-True ($result.NoticeCount-eq1) 'Failed draft sync did not notify the user.'}
        }finally{$probe.Dispose()}
    }
    $checks.Add('closing: sync error/cancel preserve window; allow cleans up')
    # Exercise the new evidence bindings on the same WPF controls used for editing.
    function Get-VisibleEvidenceText($Node) {
        if ($Node -is [Windows.Controls.TextBlock]) { $Node.Text }
        for ($i=0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($Node); $i++) {
            Get-VisibleEvidenceText ([Windows.Media.VisualTreeHelper]::GetChild($Node,$i))
        }
    }
    $script:Session=New-WpfWorkbenchSession $ProjectRoot $recoveryRoot
    $q1='吴凌：我乃档案员吴凌。'
    $q2='方宁：阿凌，接电话。'
    $q3='贺桑（画外）：稍等！'
    $script:Session.State.source_text=@($q1,$q2,$q3) -join [Environment]::NewLine
    $actor=Add-WpfUnifiedEntity $script:Session.State '人物' '吴凌'
    $actor.identity='档案员'
    $identity=[pscustomobject]@{value='档案员';scene_id='1-1';source_evidence=@($q1)}
    $alias=[pscustomobject]@{name='阿凌';scene_id='1-1';source_evidence=@($q2)}
    $actor|Add-Member -Force NoteProperty identity_origin 'script'
    $actor|Add-Member -Force NoteProperty identity_evidence @($identity)
    $actor|Add-Member -Force NoteProperty alias_candidates @($alias)
    $scene=Add-WpfUnifiedEntity $script:Session.State '场景' '库房'
    $scene|Add-Member -Force NoteProperty legacy_scene_id '1-1'
    $scene|Add-Member -Force NoteProperty cast_evidence @(
        [pscustomobject]@{name='吴凌';kind='出镜';source_evidence=@($q1)}
        [pscustomobject]@{name='贺桑';kind='仅画外音';source_evidence=@($q3)}
    )
    $script:Session.IsDirty=$false;$script:EntityEditorDirty=$false
    $ui.HomePage.Visibility='Collapsed';$ui.AssetsPage.Visibility='Visible'
    Select-AssetCategory '人物';$ui.EntityList.SelectedIndex=0;Show-EntityDetail
    $window.ShowInTaskbar=$false;$window.ShowActivated=$false;$window.WindowStartupLocation='Manual';$window.Left=-20000;$window.Show();$window.UpdateLayout()
    Assert-True (@(Get-VisibleEvidenceText $ui.CharacterIdentityEvidenceList) -contains $q1) 'An original identity quote did not render inside the WPF item template.'
    Assert-True (@(Get-VisibleEvidenceText $ui.CharacterAliasEvidenceList) -contains $q2) 'A candidate alias quote did not render.'
    Assert-True (-not $script:Session.IsDirty) 'Reading original character evidence marked the project dirty.'
    $ui.CharacterIdentityInput.Text='店主'
    Assert-True ($ui.CharacterIdentityEvidenceList.Items[0].Heading -match '人工填写.*店主' -and -not $ui.CharacterIdentityEvidenceList.Items[0].Quote) 'Draft manual identity was assigned a script quote.'
    Select-AssetCategory '场景'
    Assert-True ($actor.identity_origin -eq 'manual' -and $actor.identity -eq '店主') 'Saving a manual identity lost its origin.'
    Assert-True ($ui.EntityList.Items[0] -match '1-1.*库房') 'The scene list hides the script scene number.'
    $script:Session.IsDirty=$false;$ui.EntityList.SelectedIndex=0;Show-EntityDetail;$window.UpdateLayout()
    Assert-True (@(Get-VisibleEvidenceText $ui.SceneCastEvidenceList) -contains $q3 -and $ui.SceneCastSummary.Text -match '仅画外音 1') 'The scene card did not render its voice-only evidence.'
    Assert-True (-not $script:Session.IsDirty) 'Reviewing cast types changed the project.'
    $script:Session.State.source_text=$q1;Show-EntityDetail
    Assert-True ($ui.SceneCastEvidenceList.Items[1].Quote -match '原文已更改' -and $ui.SceneCastEvidenceList.Items[1].Heading -match '旧分析') 'A stale quote was shown as evidence for the revised script.'
    Assert-True ($ui.SceneCastSummary.Text -match '上次分析') 'Stale cast counts were shown as current.'
    $script:Session.State.source_text=@('1-1 日 内 库房',$q1,"$q3 回声渐弱。",'1-2 夜 外 库房',$q2,$q3) -join [Environment]::NewLine
    Show-EntityDetail
    Assert-True ($ui.SceneCastEvidenceList.Items[1].Stale -and -not $ui.SceneCastEvidenceList.Items[0].Stale) 'Cast evidence accepted a substring in the old scene or a full line in a different scene.'
    Select-AssetCategory '人物';$ui.EntityList.SelectedIndex=0;Show-EntityDetail
    Assert-True ($ui.CharacterAliasEvidenceList.Items[0].Stale -and -not $ui.CharacterIdentityEvidenceList.Items[1].Stale) 'The character card did not distinguish moved alias evidence from unmoved identity evidence.'
    $script:Session.State.source_text=@('1-1 日 内 库房',$q2,'1-2 夜 外 库房',$q1,$q3) -join [Environment]::NewLine
    Show-EntityDetail
    Assert-True ($ui.CharacterIdentityEvidenceList.Items[1].Stale -and -not $ui.CharacterAliasEvidenceList.Items[0].Stale) 'The character card still accepted an identity line moved to another scene.'
    $checks.Add('WPF rendered source lines, voice-only scene types, alias candidates, manual identity, and clean browsing')

    foreach($check in $checks){'PASS '+$check}
    'WPF_CLOSEOUT_TESTS_OK'
}finally{
    if($window){$window.Close()};[void]$app.Resources.MergedDictionaries.Remove($theme)
    $resolved=[IO.Path]::GetFullPath($tempRoot).TrimEnd('\')
    if($resolved.StartsWith($tempBase,[StringComparison]::OrdinalIgnoreCase)-and[IO.Path]::GetFileName($resolved)-like'aimanga-closeout-*'-and(Test-Path -LiteralPath $resolved -PathType Container)){
        $links=@(Get-ChildItem -LiteralPath $resolved -Force -Recurse | Where-Object{($_.Attributes-band[IO.FileAttributes]::ReparsePoint)-ne0})
        if($links.Count){throw 'Refusing test cleanup because a reparse point was found.'}
        [IO.Directory]::Delete($resolved,$true)
    }
}
