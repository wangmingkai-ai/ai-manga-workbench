param()
$ErrorActionPreference='Stop'
# Control-state unit regression only; this is not GPU or full-window acceptance.
$root=Split-Path -Parent $PSScriptRoot
$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'wpf-workbench\Start-Workbench.ps1'),[ref]$tokens,[ref]$errors)
if($errors.Count){throw 'Main script parse failed.'}
$fn=$ast.Find({param($node)$node-is[Management.Automation.Language.FunctionDefinitionAst]-and$node.Name-eq'Show-MediaDetail'},$true)
Invoke-Expression $fn.Extent.Text
function Get-SelectedIndex {param($control);return $control.SelectedIndex}
function Get-WpfUnlockedThumbnail {param($path,$width);return $null}
function Set-ComboText {param($control,$text)}
function Update-MediaEntityTargets {}
function Update-VisionUi {$script:RefreshCount++;$ui.RecognizeSelectedButton.IsEnabled=(-not($script:CurrentTaskKind-in@('VisionModel','VisionScan','VisionImage','VisionCopy'))-and[bool]$script:SelectedMediaId)}
$ui=@{}
foreach($name in @('MediaPreview','MediaPathText','MediaAiText','MediaSuggestedNameInput','MediaLinkId')){$ui[$name]=[PSCustomObject]@{Source=$null;Text='';ToolTip=''}}
$ui.MediaList=[PSCustomObject]@{SelectedIndex=0}
$ui.MediaCategoryInput=$null;$ui.MediaLinkType=$null
$ui.MediaLinkTarget=[PSCustomObject]@{Items=@();SelectedItem=$null}
$ui.RecognizeSelectedButton=[PSCustomObject]@{IsEnabled=$false}
$script:MediaViewItems=@([PSCustomObject]@{AssetId='UNIT-SELECTION'})
$script:Session=[PSCustomObject]@{State=[PSCustomObject]@{assets=@([PSCustomObject]@{asset_id='UNIT-SELECTION';file_path='';file_name='unit.png';width=1;height=1;file_size=1;duplicate_of_asset_id='';ai_category='';confidence=0;recognition_seconds=0;analysis_result='';visual_evidence='';vision_error_message='';asset_type='';suggested_name='';linked_entity_type='';linked_entity_id=''})}}
$script:RefreshCount=0;$script:CurrentTaskKind='';$script:SelectedMediaId=''
Show-MediaDetail
if($script:SelectedMediaId-ne'UNIT-SELECTION'-or-not$ui.RecognizeSelectedButton.IsEnabled-or$script:RefreshCount-ne1){throw 'Selecting an asset did not refresh the recognize button.'}
$script:CurrentTaskKind='VisionImage';Show-MediaDetail
if($ui.RecognizeSelectedButton.IsEnabled){throw 'Selection must not enable another recognition while busy.'}
'WPF_VISION_SELECTION_TESTS_OK'
