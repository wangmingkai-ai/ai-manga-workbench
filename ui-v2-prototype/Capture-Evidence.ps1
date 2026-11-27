$ErrorActionPreference = 'Stop'
$prototypeRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$projectRoot = Split-Path -Parent $prototypeRoot
$outputRoot = Join-Path $projectRoot 'docs\ui-v2-concept'
$entry = Join-Path $prototypeRoot 'Start-Concept.ps1'
[void][IO.Directory]::CreateDirectory($outputRoot)

$captures = @(
    [PSCustomObject]@{ Name='01-welcome-overview-1440x900.png'; Page='Home'; Width=1440; Height=900; Scale=1.0 },
    [PSCustomObject]@{ Name='02-project-script-1440x900.png'; Page='Script'; Width=1440; Height=900; Scale=1.0 },
    [PSCustomObject]@{ Name='03-storyboard-quality-1440x900.png'; Page='Quality'; Width=1440; Height=900; Scale=1.0 },
    [PSCustomObject]@{ Name='04-welcome-overview-1366x768.png'; Page='Home'; Width=1366; Height=768; Scale=1.0 },
    [PSCustomObject]@{ Name='05-project-script-125-percent.png'; Page='Script'; Width=1440; Height=900; Scale=1.25 },
    [PSCustomObject]@{ Name='06-quality-150-percent-1920x1080.png'; Page='Quality'; Width=1920; Height=1080; Scale=1.5 }
)

foreach ($capture in $captures) {
    $path = Join-Path $outputRoot $capture.Name
    & powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File $entry `
        -PreviewPage $capture.Page -PreviewWidth $capture.Width -PreviewHeight $capture.Height `
        -UiScale $capture.Scale -CapturePath $path
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Failed to capture UI evidence: $($capture.Name)"
    }
    Write-Output "CAPTURED $($capture.Name)"
}

Write-Output 'UI_V2_EVIDENCE_CAPTURE_OK'
