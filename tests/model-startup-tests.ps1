[CmdletBinding()]
param([string]$ProjectRoot='')
$ErrorActionPreference='Stop'
if(-not$ProjectRoot){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
function Assert-True([bool]$Condition,[string]$Message){if(-not$Condition){throw $Message}}
$source=Join-Path $ProjectRoot 'model_startup.psm1'
Import-Module $source -Force -DisableNameChecking
$module=New-Module -ScriptBlock ([scriptblock]::Create([IO.File]::ReadAllText($source)))
try {
    & $module {
        $script:Volume=[PSCustomObject]@{Type='Fixed';Format='NTFS'}
        function script:Get-ModelVolumeInfo {param($ModelPath);if($script:Volume-eq'error'){throw 'unavailable'};return $script:Volume}
    }
    foreach($case in @(
        @{Type='Fixed';Format='NTFS';Expected='auto'},
        @{Type='Removable';Format='NTFS';Expected='none'},
        @{Type='Fixed';Format='FAT32';Expected='none'},
        @{Type='Removable';Format='exFAT';Expected='none'},
        @{Type='Network';Format='NTFS';Expected='none'}
    )){
        $actual=& $module {param($c);$script:Volume=[PSCustomObject]@{Type=$c.Type;Format=$c.Format};Get-PortableTextLoadMode 'model.gguf'} $case
        Assert-True ($actual-eq$case.Expected) "Unsafe load mode for $($case.Type)/$($case.Format)"
    }
    Assert-True ((& $module {$script:Volume='error';Get-PortableTextLoadMode 'model.gguf'})-eq'none') 'Unknown volume must retain portable fallback'
    $listener=New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Loopback),0
    try {
        $listener.Start();$port=$listener.LocalEndpoint.Port
        Assert-True (Test-ModelLoopbackPort $port) 'Listening loopback port was not detected'
        $listener.Stop();$timer=[Diagnostics.Stopwatch]::StartNew()
        for($i=0;$i-lt3;$i++){Assert-True (-not(Test-ModelLoopbackPort $port)) 'Closed port was treated as ready'}
        Assert-True ($timer.Elapsed.TotalSeconds-lt1.5) 'Closed-port probe waits for repeated HTTP connection retries'
    } finally {$listener.Stop()}
    # A listening TCP socket is not model readiness: HTTP health is still needed.
    $engine=[IO.File]::ReadAllText((Join-Path $ProjectRoot 'production_engine.psm1'))
    Assert-True ($engine.Contains('health.status')-and$engine.Contains('Test-ModelLoopbackPort')) 'TCP check replaced model readiness validation'
    Assert-True ($engine.Contains("'-c',[string]`$context")-and$engine.Contains("'-fa','on'")) 'Performance change removed context or GPU settings'
    Assert-True (-not$engine.Contains('--no-warmup')) 'Text warmup must not be silently deferred to first request'
    'MODEL_STARTUP_TESTS_OK'
} finally {Remove-Module $module -ErrorAction SilentlyContinue}
