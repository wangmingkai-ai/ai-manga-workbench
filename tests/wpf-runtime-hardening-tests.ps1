[CmdletBinding()]
param([string]$ProjectRoot='')

$ErrorActionPreference='Stop'
if([string]::IsNullOrWhiteSpace($ProjectRoot)){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
function Assert-True {param([bool]$Condition,[string]$Message);if(-not$Condition){throw $Message}}

$module=Join-Path $ProjectRoot 'wpf-workbench\wpf_runtime.psm1'
Import-Module $module -Force -DisableNameChecking
$name='Local\AiMangaRuntimeTest_'+[guid]::NewGuid().ToString('N')
$first=$null;$third=$null;$probe=$null
$temp=Join-Path ([IO.Path]::GetTempPath()) ('aimanga-runtime-'+[guid]::NewGuid().ToString('N')+'.log')
try{
    $first=Enter-AiMangaSingleInstance -Name $name
    Assert-True $first.Acquired '首次实例没有取得互斥锁。'
    $probe=[PowerShell]::Create()
    [void]$probe.AddScript({param($modulePath,$mutexName);Import-Module $modulePath -Force -DisableNameChecking;$guard=Enter-AiMangaSingleInstance -Name $mutexName;$result=[bool]$guard.Acquired;Exit-AiMangaSingleInstance $guard;$result}).AddArgument($module).AddArgument($name)
    $probeResult=@($probe.Invoke())
    Assert-True ($probeResult.Count-eq1-and-not [bool]$probeResult[0]) '重复实例没有被互斥锁拦截。'
    $probe.Dispose();$probe=$null
    Exit-AiMangaSingleInstance $first;$first=$null
    $third=Enter-AiMangaSingleInstance -Name $name
    Assert-True $third.Acquired '首个实例释放后无法重新启动。'

    try{throw 'RUNTIME_TEST_MARKER'}catch{Write-AiMangaRuntimeError -LogPath $temp -ErrorRecord $_ -Context '测试'|Out-Null}
    $log=Get-Content -LiteralPath $temp -Raw
    Assert-True ($log.Contains('RUNTIME_TEST_MARKER')) '运行时错误没有写入诊断日志。'

    foreach($launcher in @('00_启动AI漫剧工作台.cmd','双击启动新版工作流.cmd','仅文本模式启动.cmd')){
        $text=Get-Content -LiteralPath (Join-Path $ProjectRoot $launcher) -Raw
        Assert-True ($text.Contains('WindowsPowerShell\v1.0\powershell.exe')) "$launcher 没有使用微软签名的系统 PowerShell。"
        Assert-True ($text.Contains('Launch-Workbench.ps1')) "$launcher 没有经过带错误日志的启动外壳。"
        Assert-True (-not$text.Contains('PowerShell7\pwsh.exe')) "$launcher 仍依赖可能无法启动的便携 PowerShell。"
    }
    $selfTest=Get-Content -LiteralPath (Join-Path $ProjectRoot '运行便携自检.cmd') -Raw
    Assert-True ($selfTest.Contains('WindowsPowerShell\v1.0\powershell.exe')) '便携自检没有使用系统签名 PowerShell。'
    $portable=Get-Content -LiteralPath (Join-Path $ProjectRoot 'portable-launcher.ps1') -Raw
    Assert-True ($portable.Contains("wpf-workbench\Start-Workbench.ps1")) '便携自检仍未验证正式 WPF 入口。'
    Assert-True ((Get-Content -LiteralPath (Join-Path $ProjectRoot 'VERSION') -Raw).Trim()-eq'1.1.1') 'VERSION 未更新为 1.1.1。'
    'WPF_RUNTIME_HARDENING_TESTS_OK'
}finally{
    Exit-AiMangaSingleInstance $third
    Exit-AiMangaSingleInstance $first
    if($probe){$probe.Dispose()}
    if(Test-Path -LiteralPath $temp -PathType Leaf){Remove-Item -LiteralPath $temp -Force}
}
