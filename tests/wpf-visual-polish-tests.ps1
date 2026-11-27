[CmdletBinding()]
param([string]$ProjectRoot='')

# Structural and off-screen WPF layout regression only. No application entry,
# model process, UI Automation, project write, or visible window is invoked.
$ErrorActionPreference='Stop'
if([string]::IsNullOrWhiteSpace($ProjectRoot)){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
function Assert-True {param([bool]$Condition,[string]$Message);if(-not$Condition){throw $Message}}
function Read-XamlXml {param([string]$Path);return [xml][IO.File]::ReadAllText($Path)}
function New-XamlNamespace {param($Document);$manager=[Xml.XmlNamespaceManager]::new($Document.NameTable);$manager.AddNamespace('p','http://schemas.microsoft.com/winfx/2006/xaml/presentation');$manager.AddNamespace('x','http://schemas.microsoft.com/winfx/2006/xaml');return ,$manager}
function Load-Xaml {param([string]$Path);$stream=[IO.File]::OpenRead($Path);try{return [Windows.Markup.XamlReader]::Load($stream)}finally{$stream.Dispose()}}
function Get-RelativeLuminance {param($Color);$values=@();foreach($channel in @($Color.R,$Color.G,$Color.B)){$v=[double]$channel/255;if($v-le0.04045){$values+=($v/12.92)}else{$values+=[math]::Pow((($v+0.055)/1.055),2.4)}};return 0.2126*$values[0]+0.7152*$values[1]+0.0722*$values[2]}
function Get-MinimumContrast {param($Foreground,$Background)
    Assert-True ($Foreground-is[Windows.Media.SolidColorBrush]) 'Text contrast check requires a solid foreground.'
    $backgrounds=@()
    if($Background-is[Windows.Media.SolidColorBrush]){$backgrounds=@($Background.Color)}
    elseif($Background-is[Windows.Media.GradientBrush]){$backgrounds=@($Background.GradientStops|ForEach-Object {$_.Color})}
    else{throw 'Unsupported button background in contrast check.'}
    $textLuminance=Get-RelativeLuminance $Foreground.Color;$minimum=[double]::PositiveInfinity
    foreach($color in $backgrounds){$backgroundLuminance=Get-RelativeLuminance $color;$ratio=([math]::Max($textLuminance,$backgroundLuminance)+0.05)/([math]::Min($textLuminance,$backgroundLuminance)+0.05);$minimum=[math]::Min($minimum,$ratio)}
    return $minimum
}

$themePath=Join-Path $ProjectRoot 'ui-v2-prototype\Theme.xaml'
$mainPath=Join-Path $ProjectRoot 'wpf-workbench\MainWindow.xaml'
$productionPath=Join-Path $ProjectRoot 'wpf-workbench\ProductionWorkspace.xaml'
$dialogPath=Join-Path $ProjectRoot 'wpf-workbench\wpf_dialogs.psm1'
$startPath=Join-Path $ProjectRoot 'wpf-workbench\Start-Workbench.ps1'
$themeXml=Read-XamlXml $themePath;$themeNs=New-XamlNamespace $themeXml
$mainXml=Read-XamlXml $mainPath;$mainNs=New-XamlNamespace $mainXml
$scriptText=[IO.File]::ReadAllText($startPath)
$dialogText=[IO.File]::ReadAllText($dialogPath)

# Names frozen before the visual change. Existing business handlers depend on
# these names, including hidden legacy controls retained for old project data.
$baselineNames=@'
WorkbenchWindow,TitleBarDrag,NavHome,NavScript,NavAssets,NavMedia,NavProduction,NavExport,MinimizeButton,MaximizeButton,CloseButton,TopProjectName,SaveStateText,ProjectPathText,ModelDot,ModelStateText,ModelElapsedText,RetryModelButton,ModelErrorButton,TopVisionStateText,NewButton,OpenButton,SaveButton,SaveAsButton,PageHost,HomePage,HomeNewButton,HomeOpenButton,HomeCoreStatus,ScriptPage,ProjectNameInput,EpisodeInput,ImportScriptButton,ScriptEditor,ScriptMetaText,SourceFileText,SceneCountText,CharacterCountText,PropCountText,ScriptAssetCountText,AnalysisStatusText,PageModelStateText,AnalysisSummaryText,AnalyzeButton,PageSaveButton,GoAssetsButton,AssetsPage,AssetsStatusText,ConfirmAssetsButton,GoOrganizerButton,AssetCharactersTab,AssetScenesTab,AssetPropsTab,AssetMediaTab,AssetIssuesTab,AddEntityButton,DeleteEntityButton,EntityList,CharacterPanel,CharacterNameInput,CharacterAliasesInput,CharacterIdentityInput,CharacterAgeInput,CharacterGenderInput,CharacterAppearanceInput,CharacterHairInput,CharacterClothingInput,CharacterPersonalityInput,CharacterVoiceInput,CharacterStatusInput,SaveEntityButton,MergeCharacterButton,ScenePanel,SceneNameInput,SceneLocationInput,SceneTimeInput,SceneEnvironmentInput,SceneSourceInput,SceneStatusInput,SaveSceneButton,PropPanel,PropNameInput,PropAliasesInput,PropDescriptionInput,PropOwnerInput,PropImportanceInput,PropStatusInput,SavePropButton,MediaPanel,ImportAssetsButton,ImportAssetFolderButton,ScanSubfoldersCheck,AssetCountText,OrganizerOutputInput,BrowseOrganizerOutputButton,VisionStatusText,StartVisionButton,PauseVisionButton,ResumeVisionButton,StopVisionButton,VisionProgressBar,VisionProgressText,MediaFilter,RetryFailedVisionButton,RecognizeSelectedButton,MediaList,PreviousMediaPageButton,MediaPageText,NextMediaPageButton,IssuesPanel,DataIssueList,JumpIssueButton,EntityInfoPanel,EntityIdText,EntityReferenceText,MediaDetailPanel,MediaPreview,MediaPathText,MediaAiText,MediaCategoryInput,MediaSuggestedNameInput,MediaLinkType,MediaLinkTarget,MediaLinkId,ConfirmMediaButton,ReturnPendingButton,BatchConfirmMediaButton,CopyOrganizedAssetsButton,OpenOrganizerReportButton,StoryboardPage,StoryboardStatusText,GenerateStoryboardButton,CheckStoryboardButton,DeleteShotButton,MoveShotUpButton,MoveShotDownButton,ShotList,ShotIdText,ShotQualityBadge,ShotDurationInput,ShotSizeInput,ShotAngleInput,ShotMovementInput,ShotVisualInput,ShotActionInput,ShotCharacterList,ShotPropList,ShotDialogueInput,ShotVoiceInput,ShotSoundInput,ShotScreenTextInput,ShotContinuityInput,ShotEvidenceInput,SaveShotButton,ShotReferenceHint,QualityPage,QualityStatusText,QualityFilter,CheckCurrentButton,CheckAllButton,QualityIssueList,QualitySourceText,QualityCurrentText,QualityGateText,JumpToShotButton,ConfirmWarningsButton,QualityRuleText,QualitySuggestionText,AutoRepairButton,RegenerateShotButton,RepairHistoryText,PlaceholderPage,PlaceholderEyebrow,PlaceholderTitle,PlaceholderMessage,BackToScriptButton,ToastPanel,ToastText,TaskDot,TaskNameText,TaskStageText,TaskElapsedText,CancelTaskButton
'@ -split ','
foreach($name in $baselineNames){Assert-True ($null-ne$mainXml.SelectSingleNode(('//*[@x:Name="{0}"]'-f$name),$mainNs)) "Original control removed: $name"}

$concept=$themeXml.SelectSingleNode('//p:Style[@x:Key="ConceptButton"]',$themeNs)
Assert-True ($null-ne$concept.SelectSingleNode('.//p:ContentPresenter[@Margin="{TemplateBinding Padding}"]',$themeNs)) 'Button padding is not forwarded to its content presenter.'
$primary=$themeXml.SelectSingleNode('//p:Style[@x:Key="PrimaryButton"]',$themeNs)
Assert-True ($null-ne$primary.SelectSingleNode('p:Setter[@Property="Template"]//p:ControlTemplate',$themeNs)) 'Primary button needs its own hover-safe template.'
$meta=$themeXml.SelectSingleNode('//p:Style[@x:Key="MetaText"]',$themeNs)
Assert-True ($meta.SelectSingleNode('p:Setter[@Property="FontFamily"]',$themeNs).Value-eq'{StaticResource UiFont}') 'Chinese metadata should use the UI font.'
Assert-True ([double]$meta.SelectSingleNode('p:Setter[@Property="FontSize"]',$themeNs).Value-ge12) 'Metadata font size is below 12.'
$combo=$themeXml.SelectSingleNode('//p:Style[@x:Key="ConceptComboBox"]',$themeNs)
$toggle=$combo.SelectSingleNode('.//p:ToggleButton',$themeNs)
$customToggle=$null-ne$toggle.SelectSingleNode('p:ToggleButton.Template/p:ControlTemplate',$themeNs)
if(-not$customToggle-and$toggle.GetAttribute('Style')-match'^\{StaticResource (.+)\}$'){$toggleStyle=$themeXml.SelectSingleNode(('//p:Style[@x:Key="{0}"]'-f$Matches[1]),$themeNs);if($toggleStyle){$customToggle=$null-ne$toggleStyle.SelectSingleNode('p:Setter[@Property="Template"]//p:ControlTemplate',$themeNs)}}
Assert-True $customToggle 'Combo toggle still depends on the default Windows template.'
$homeNode=$mainXml.SelectSingleNode('//*[@x:Name="HomePage"]',$mainNs)
Assert-True ($null-eq$homeNode.SelectSingleNode('.//p:Canvas',$mainNs)) 'Home page still uses a fixed-position canvas.'
Assert-True ($null-ne$homeNode.SelectSingleNode('.//p:ScrollViewer',$mainNs)-and$null-ne$homeNode.SelectSingleNode('.//p:Grid',$mainNs)) 'Home page needs scrollable grid-based content.'

# New layout hooks are verified once their final names are frozen.
Assert-True ($null-ne$mainXml.SelectSingleNode('//p:ColumnDefinition[@x:Name="AssetSidebarColumn"]',$mainNs)) 'Asset sidebar sizing hook is missing.'
Assert-True ($scriptText.Contains('AssetSidebarColumn')) 'Asset sidebar has no runtime layout update.'
$empty=$mainXml.SelectSingleNode('//*[@x:Name="MediaEmptyState"]',$mainNs)
Assert-True ($null-ne$empty) 'Media empty state is missing.'
Assert-True ($empty.OuterXml.Contains('MediaList')-and$empty.OuterXml.Contains('HasItems')) 'Media empty state is not driven by actual list contents.'
Assert-True ($dialogText.Contains('ScrollViewer')-and$dialogText.Contains('SizeToContent')) 'Long dialogs need scrolling and content-sized height.'

# Execute the actual two navigation handler bodies in isolated runspaces with
# only their two UI calls stubbed. This is handler logic, not a real click test.
$eventTokens=$null;$eventErrors=$null
$eventAst=[Management.Automation.Language.Parser]::ParseFile($startPath,[ref]$eventTokens,[ref]$eventErrors)
Assert-True (-not$eventErrors.Count) 'The workbench event script has parse errors.'
$navigationChecks=@()
foreach($buttonName in @('NavAssets','GoAssetsButton')){
    $handlers=@($eventAst.FindAll({param($node)
        $node-is[Management.Automation.Language.InvokeMemberExpressionAst]-and
        $node.Member.Value-eq'Add_Click'-and
        $node.Expression-is[Management.Automation.Language.MemberExpressionAst]-and
        $node.Expression.Member.Value-eq$buttonName
    },$true))
    Assert-True ($handlers.Count-eq1) "Expected one real handler for $buttonName."
    $handlerBlock=$handlers[0].Arguments[0].ScriptBlock
    foreach($command in @($handlerBlock.FindAll({param($node)$node-is[Management.Automation.Language.CommandAst]},$true))){
        Assert-True ($command.GetCommandName()-in@('Select-AssetCategory','Show-Page')) "Unexpected non-stubbed operation in $buttonName."
    }
    $blockText=$handlerBlock.Extent.Text;$handlerText=$blockText.Substring(1,$blockText.Length-2)
    foreach($initial in @('素材','场景')){
        $probeRunspace=[PowerShell]::Create()
        try{
            [void]$probeRunspace.AddScript({param($HandlerText,$Initial)
                $script:AssetCategory=$Initial;$script:Destination='';$script:SelectCalls=0;$script:ShowCalls=0
                function Select-AssetCategory {param([string]$Category);$script:AssetCategory=$Category;$script:SelectCalls++}
                function Show-Page {param([string]$Name);$script:Destination=$Name;$script:ShowCalls++}
                & ([scriptblock]::Create($HandlerText))
                [PSCustomObject]@{Category=$script:AssetCategory;Destination=$script:Destination;SelectCalls=$script:SelectCalls;ShowCalls=$script:ShowCalls}
            }).AddArgument($handlerText).AddArgument($initial)
            $results=@($probeRunspace.Invoke())
            Assert-True (-not$probeRunspace.HadErrors-and$results.Count-eq1) "Navigation handler probe failed: $buttonName."
            $result=$results[0];$expected=$(if($initial-eq'素材'){'人物'}else{'场景'})
            $expectedSelectCalls=$(if($initial-eq'素材'){1}else{0})
            Assert-True ($result.Category-eq$expected-and$result.SelectCalls-eq$expectedSelectCalls) "$buttonName did not preserve or reset the asset category correctly."
            Assert-True ($result.Destination-eq'Assets'-and$result.ShowCalls-eq1) "$buttonName did not navigate to Assets exactly once."
            $navigationChecks+=[PSCustomObject]@{Handler=$buttonName;Before=$initial;After=$result.Category;Destination=$result.Destination}
        }finally{$probeRunspace.Dispose()}
    }
}

Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
Assert-True ([Threading.Thread]::CurrentThread.ApartmentState-eq'STA') 'Run with powershell.exe -STA.'
$app=[Windows.Application]::Current
if($null-eq$app){$app=New-Object Windows.Application;$app.ShutdownMode='OnExplicitShutdown'}
$theme=Load-Xaml $themePath;$app.Resources.MergedDictionaries.Add($theme)
$window=$null
try{
    $window=Load-Xaml $mainPath
    $production=Load-Xaml $productionPath
    foreach($name in $baselineNames){Assert-True ($null-ne$window.FindName($name)) "XamlReader could not resolve: $name"}
    $hostPanel=$window.FindName('PageHost');$hostPanel.Children.Insert($hostPanel.Children.Count-1,$production)

    # Apply the real template, without showing a window or pumping an app loop.
    $button=New-Object Windows.Controls.Button;$button.Style=$theme['ConceptButton'];$button.Content='Padding test';$button.Padding='20,4';$button.ApplyTemplate()|Out-Null
    $button.Measure([Windows.Size]::new(600,100));$button.Arrange([Windows.Rect]::new(0,0,$button.DesiredSize.Width,$button.DesiredSize.Height))
    function Find-ContentPresenter {param($Node);if($Node-is[Windows.Controls.ContentPresenter]){return $Node};for($i=0;$i-lt[Windows.Media.VisualTreeHelper]::GetChildrenCount($Node);$i++){$found=Find-ContentPresenter ([Windows.Media.VisualTreeHelper]::GetChild($Node,$i));if($found){return $found}}}
    $presenter=Find-ContentPresenter $button
    Assert-True ($null-ne$presenter-and$presenter.Margin.Left-eq20-and$presenter.Margin.Right-eq20) 'Applied button template lost its horizontal padding.'

    function Find-GeneratedTextBlock {param($Node);if($Node-is[Windows.Controls.TextBlock]){return $Node};for($i=0;$i-lt[Windows.Media.VisualTreeHelper]::GetChildrenCount($Node);$i++){$found=Find-GeneratedTextBlock ([Windows.Media.VisualTreeHelper]::GetChild($Node,$i));if($found){return $found}}}
    $contrastChecks=@()
    foreach($styleName in @('ConceptButton','PrimaryButton')){
        $probe=New-Object Windows.Controls.Button;$probe.Style=$theme[$styleName];$probe.Content='Readable button text';$probe.ApplyTemplate()|Out-Null
        $probe.Measure([Windows.Size]::new(600,100));$probe.Arrange([Windows.Rect]::new(0,0,$probe.DesiredSize.Width,$probe.DesiredSize.Height));$probe.UpdateLayout()
        $textVisual=Find-GeneratedTextBlock $probe
        Assert-True ($null-ne$textVisual) "$styleName generated text visual is missing."
        Assert-True ($textVisual.Foreground.ToString()-eq$probe.Foreground.ToString()) "$styleName generated TextBlock overrides the button foreground."
        $normalContrast=Get-MinimumContrast $textVisual.Foreground $probe.Background
        Assert-True ($normalContrast-ge4.5) "$styleName normal text contrast is below 4.5:1."
        $hover=@($probe.Template.Triggers|Where-Object {$_-is[Windows.Trigger]-and$_.Property.Name-eq'IsMouseOver'-and[bool]$_.Value})
        Assert-True ($hover.Count-gt0) "$styleName has no hover state."
        $foreground=$textVisual.Foreground;$background=$probe.Background
        foreach($trigger in $hover){foreach($setter in $trigger.Setters){if($setter.Property.Name-eq'Foreground'){$foreground=$setter.Value};if($setter.Property.Name-eq'Background'){$background=$setter.Value}}}
        $hoverContrast=Get-MinimumContrast $foreground $background
        Assert-True ($hoverContrast-ge4.5) "$styleName hover text contrast is below 4.5:1."
        $contrastChecks+=[PSCustomObject]@{Style=$styleName;ActualText=$textVisual.Foreground.ToString();NormalRatio=[math]::Round($normalContrast,2);HoverRatio=[math]::Round($hoverContrast,2)}
    }

    # Exercise the real ElementName binding, not only the presence of a trigger.
    $mediaList=$window.FindName('MediaList');$emptyState=$window.FindName('MediaEmptyState')
    $window.Dispatcher.Invoke([Action]{},[Windows.Threading.DispatcherPriority]::DataBind)
    Assert-True ($emptyState.Visibility-eq'Visible') 'An empty list does not display the media empty state.'
    [void]$mediaList.Items.Add([PSCustomObject]@{Thumbnail=$null;FileName='fixture.png';Detail='structural test';Badge='fixture'})
    $window.Dispatcher.Invoke([Action]{},[Windows.Threading.DispatcherPriority]::DataBind)
    Assert-True ($emptyState.Visibility-eq'Collapsed') 'The empty state obscures a non-empty media list.'
    $mediaList.Items.Clear();$window.Dispatcher.Invoke([Action]{},[Windows.Threading.DispatcherPriority]::DataBind)
    Assert-True ($emptyState.Visibility-eq'Visible') 'The empty state did not return after the list was cleared.'

    $measurements=@()
    foreach($size in @(@(1120,700),@(1280,800),@(1440,900))){
        $content=$window.Content;$content.Measure([Windows.Size]::new($size[0],$size[1]));$content.Arrange([Windows.Rect]::new(0,0,$size[0],$size[1]));$content.UpdateLayout()
        Assert-True ($content.DesiredSize.Width-le($size[0]+1)) ('Home minimum width overflows {0}px.'-f$size[0])
        $measurements+=[PSCustomObject]@{Width=$size[0];Height=$size[1];DesiredWidth=[math]::Round($content.DesiredSize.Width,1);DesiredHeight=[math]::Round($content.DesiredSize.Height,1)}
    }
    $navigationChecks|Format-Table -AutoSize
    $contrastChecks|Format-Table -AutoSize
    $measurements|Format-Table -AutoSize
    'WPF_VISUAL_POLISH_TESTS_OK'
}finally{if($window){$window.Close()};[void]$app.Resources.MergedDictionaries.Remove($theme)}
