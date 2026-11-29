[CmdletBinding()]
param([string]$ProjectRoot='')

$ErrorActionPreference='Stop'
if([string]::IsNullOrWhiteSpace($ProjectRoot)){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
$powerShellExe=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$tests=@(
    'background-task-tests.ps1',
    'unified-state-tests.ps1',
    'story-prop-extraction-tests.ps1',
    'story-alias-tests.ps1',
    'story-cast-evidence-tests.ps1',
    'script-character-facts-tests.ps1',
    'story-summary-evidence-tests.ps1',
    'unified-character-evidence-tests.ps1',
    'wpf-asset-coverage-tests.ps1',
    'wpf-core-integration-tests.ps1',
    'wpf-simplified-asset-flow-tests.ps1',
    'wpf-vision-integration-tests.ps1',
    'wpf-vision-pagination-tests.ps1',
    'wpf-vision-batch-confirm-tests.ps1',
    'wpf-vision-review-evidence-tests.ps1',
    'wpf-vision-cache-freshness-tests.ps1',
    'wpf-thumbnail-tests.ps1',
    'wpf-vision-selection-tests.ps1',
    'wpf-vision-background-scan-tests.ps1',
    'wpf-runtime-hardening-tests.ps1',
    'wpf-visual-polish-tests.ps1',
    'wpf-closeout-tests.ps1',
    'text-model-ownership-tests.ps1',
    'model-startup-tests.ps1',
    'wpf-model-session-tests.ps1',
    'text-service-guard-tests.ps1',
    'owned-process-cleanup-tests.ps1',
    'portable-self-test-contract-tests.ps1'
)

$results=@()
foreach($name in $tests){
    $path=Join-Path $PSScriptRoot $name
    $watch=[Diagnostics.Stopwatch]::StartNew()
    $output=@(& $powerShellExe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File $path 2>&1)
    $exitCode=$LASTEXITCODE
    $watch.Stop()
    $results+=[PSCustomObject]@{Test=$name;Passed=($exitCode-eq0);Seconds=[Math]::Round($watch.Elapsed.TotalSeconds,2);Output=(@($output)-join' | ')}
    if($exitCode-ne0){$results|Format-Table -AutoSize|Out-String|Write-Output;throw "发布回归失败：$name`r`n$(@($output)-join[Environment]::NewLine)"}
}
$results|Select-Object Test,Passed,Seconds|Format-Table -AutoSize
'AI_MANGA_RELEASE_SMOKE_TESTS_OK'
