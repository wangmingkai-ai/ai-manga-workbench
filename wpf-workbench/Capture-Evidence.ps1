[CmdletBinding()]
param([string]$OutputRoot='')

$ErrorActionPreference='Stop'
$workbenchRoot=$PSScriptRoot
$projectRoot=Split-Path -Parent $workbenchRoot
if([string]::IsNullOrWhiteSpace($OutputRoot)){$OutputRoot=Join-Path $projectRoot 'docs\wpf-assets-storyboard-quality'}
[void][IO.Directory]::CreateDirectory($OutputRoot)
$runner=Join-Path $workbenchRoot 'Start-Workbench.ps1'

$captures=@(
    @{File='01-assets-characters-1440x900.png';Scenario='Complete';Page='Assets';Category='人物';Select=$true;Width=1440;Height=900;Scale=1.0},
    @{File='02-assets-scenes-1366x768.png';Scenario='Complete';Page='Assets';Category='场景';Select=$true;Width=1366;Height=768;Scale=1.0},
    @{File='03-assets-media-link-1440x900.png';Scenario='Complete';Page='Assets';Category='素材';Select=$true;Width=1440;Height=900;Scale=1.0},
    @{File='04-storyboard-list-1366x768.png';Scenario='Complete';Page='Storyboard';Category='人物';Select=$false;Width=1366;Height=768;Scale=1.0},
    @{File='05-storyboard-detail-1440x900.png';Scenario='Complete';Page='Storyboard';Category='人物';Select=$true;Width=1440;Height=900;Scale=1.0},
    @{File='06-quality-pass-1440x900.png';Scenario='QualityPass';Page='Quality';Category='人物';Select=$false;Width=1440;Height=900;Scale=1.0},
    @{File='07-quality-warning-1366x768.png';Scenario='QualityWarning';Page='Quality';Category='人物';Select=$true;Width=1366;Height=768;Scale=1.0},
    @{File='08-quality-blocked-1440x900.png';Scenario='QualityBlocked';Page='Quality';Category='人物';Select=$true;Width=1440;Height=900;Scale=1.0},
    @{File='09-quality-repairing-1440x900.png';Scenario='Repairing';Page='Quality';Category='人物';Select=$true;Width=1440;Height=900;Scale=1.0},
    @{File='10-quality-repaired-1440x900.png';Scenario='Repaired';Page='Quality';Category='人物';Select=$false;Width=1440;Height=900;Scale=1.0}
)

foreach($capture in $captures){
    $path=Join-Path $OutputRoot $capture.File
    $arguments=@('-NoProfile','-ExecutionPolicy','Bypass','-File',$runner,'-NoModelStart','-PreviewScenario',$capture.Scenario,'-PreviewPage',$capture.Page,'-PreviewWidth',$capture.Width,'-PreviewHeight',$capture.Height,'-UiScale',$capture.Scale,'-PreviewAssetCategory',$capture.Category,'-CapturePath',$path)
    if($capture.Select){$arguments+=@('-PreviewSelectFirst')}
    & powershell.exe @arguments
    if($LASTEXITCODE-ne0-or-not(Test-Path -LiteralPath $path -PathType Leaf)){throw "截图失败：$($capture.File)"}
}

'WPF_ASSETS_STORYBOARD_QUALITY_CAPTURE_OK'
