$ErrorActionPreference = 'Stop'
$prototypeRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$projectRoot = Split-Path -Parent $prototypeRoot
$entry = Join-Path $prototypeRoot 'Start-Concept.ps1'
$themePath = Join-Path $prototypeRoot 'Theme.xaml'
$windowPath = Join-Path $prototypeRoot 'MainWindow.xaml'

$tokens = $null
$parseErrors = $null
[Management.Automation.Language.Parser]::ParseFile($entry, [ref]$tokens, [ref]$parseErrors) | Out-Null
if ($parseErrors) { throw "PowerShell parser errors: $($parseErrors -join '; ')" }

[xml]$theme = [IO.File]::ReadAllText($themePath, [Text.Encoding]::UTF8)
[xml]$window = [IO.File]::ReadAllText($windowPath, [Text.Encoding]::UTF8)
$namespace = New-Object Xml.XmlNamespaceManager($window.NameTable)
$namespace.AddNamespace('wpf', 'http://schemas.microsoft.com/winfx/2006/xaml/presentation')
$namespace.AddNamespace('x', 'http://schemas.microsoft.com/winfx/2006/xaml')

$requiredNames = @('HomePage','ScriptPage','QualityPage','NavHome','NavScript','NavQuality','MinimizeButton','MaximizeButton','CloseButton','ScriptEditor','RepairButton')
foreach ($name in $requiredNames) {
    $node = $window.SelectSingleNode("//*[@x:Name='$name']", $namespace)
    if ($null -eq $node) { throw "Required prototype element missing: $name" }
}

$source = [IO.File]::ReadAllText($entry, [Text.Encoding]::UTF8)
if ($source -match 'Import-Module.+(project_lifecycle|unified_state|story_engine|production_engine|quality_engine)') {
    throw 'The concept prototype must not import formal business modules.'
}
if ($source -notmatch '仅用于UI原型展示，不代表真实功能运行结果') {
    throw 'Prototype disclaimer is missing from source.'
}

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('aimanga-ui-v2-' + [Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($tempRoot)
try {
    $cases = @(
        [PSCustomObject]@{Page='Home';Width=1366;Height=768;Scale=1.0;Name='home.png'},
        [PSCustomObject]@{Page='Script';Width=1440;Height=900;Scale=1.25;Name='script-125.png'},
        [PSCustomObject]@{Page='Quality';Width=1920;Height=1080;Scale=1.5;Name='quality-150.png'}
    )
    Add-Type -AssemblyName System.Drawing
    foreach ($case in $cases) {
        $capture = Join-Path $tempRoot $case.Name
        & powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File $entry `
            -PreviewPage $case.Page -PreviewWidth $case.Width -PreviewHeight $case.Height `
            -UiScale $case.Scale -CapturePath $capture
        if ($LASTEXITCODE -ne 0) { throw "Prototype runtime failed: $($case.Page)" }
        $image = [Drawing.Image]::FromFile($capture)
        try {
            if ($image.Width -ne $case.Width -or $image.Height -ne $case.Height) {
                throw "Unexpected capture size for $($case.Name): $($image.Width)x$($image.Height)"
            }
        } finally { $image.Dispose() }
    }
} finally {
    if (Test-Path -LiteralPath $tempRoot) { [IO.Directory]::Delete($tempRoot, $true) }
}

Write-Output 'UI_V2_CONCEPT_TESTS_OK'
