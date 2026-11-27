[CmdletBinding()]
param()

$ErrorActionPreference='Stop'
$workbenchRoot=Split-Path -Parent $MyInvocation.MyCommand.Path
$projectRoot=Split-Path -Parent $workbenchRoot
$logPath=Join-Path $projectRoot '便携运行环境\日志\wpf-runtime-error.log'
$runtimeModule=Join-Path $workbenchRoot 'wpf_runtime.psm1'

try{
    Import-Module $runtimeModule -Force -DisableNameChecking
    & (Join-Path $workbenchRoot 'Start-Workbench.ps1')
}catch{
    try{Write-AiMangaRuntimeError -LogPath $logPath -ErrorRecord $_ -Context '工作台启动失败'|Out-Null}catch{}
    try{
        Add-Type -AssemblyName PresentationFramework
        [Windows.MessageBox]::Show("AI漫剧工作台没有成功启动。`r`n`r`n$($_.Exception.Message)`r`n`r`n诊断日志：$logPath",'启动失败','OK','Error')|Out-Null
    }catch{}
    exit 1
}
