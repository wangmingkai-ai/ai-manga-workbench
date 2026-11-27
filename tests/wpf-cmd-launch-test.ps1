[CmdletBinding()]
param([string]$ProjectRoot='')

$ErrorActionPreference='Stop'
if([string]::IsNullOrWhiteSpace($ProjectRoot)){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$launcher=Join-Path $ProjectRoot '双击启动新版工作流.cmd'
if(-not(Test-Path -LiteralPath $launcher -PathType Leaf)){throw '唯一正式启动入口不存在。'}
$initialPowerShell=@(Get-Process -Name 'powershell','pwsh' -ErrorAction SilentlyContinue|ForEach-Object{[int]$_.Id})
$initialLlama=@(Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue|ForEach-Object{[int]$_.Id})
$wpfProcess=$null;$ownedLlama=@();$watch=[Diagnostics.Stopwatch]::StartNew()
function Find-ById {param($Root,[string]$Id);$c=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::AutomationIdProperty,$Id);$Root.FindFirst([Windows.Automation.TreeScope]::Descendants,$c)}
function Invoke-Button {param($Element);$Element.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()}
try{
    Start-Process cmd.exe -ArgumentList @('/d','/c',('"{0}"'-f$launcher)) -WindowStyle Hidden|Out-Null
    $deadline=(Get-Date).AddSeconds(20);do{Start-Sleep -Milliseconds 100;$wpfProcess=@(Get-Process -Name 'powershell','pwsh' -ErrorAction SilentlyContinue|Where-Object{$initialPowerShell -notcontains [int]$_.Id-and$_.MainWindowHandle-ne0-and$_.MainWindowTitle-like'AI漫剧工作台*'}|Select-Object -First 1)}while(-not$wpfProcess-and(Get-Date)-lt$deadline)
    $watch.Stop();if(-not$wpfProcess){throw 'CMD入口未在20秒内显示WPF窗口。'}
    $runtimeName=$wpfProcess.ProcessName
    $taskbarWindow=($wpfProcess.MainWindowHandle-ne0-and$wpfProcess.MainWindowTitle-like'AI漫剧工作台*')
    $root=[Windows.Automation.AutomationElement]::FromHandle($wpfProcess.MainWindowHandle)
    $ignoreCondition=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,'忽略');$ignore=$root.FindFirst([Windows.Automation.TreeScope]::Descendants,$ignoreCondition);if($ignore){Invoke-Button $ignore;Start-Sleep -Milliseconds 300;$wpfProcess.Refresh();$root=[Windows.Automation.AutomationElement]::FromHandle($wpfProcess.MainWindowHandle)}
    $ownedLlama=@(Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue|Where-Object{$initialLlama -notcontains [int]$_.Id}|ForEach-Object{[int]$_.Id})
    Invoke-Button (Find-ById $root 'CloseButton')
    if(-not$wpfProcess.WaitForExit(8000)){throw 'CMD入口启动的WPF没有正常关闭。'}
    Start-Sleep -Milliseconds 600;$remaining=@($ownedLlama|Where-Object{Get-Process -Id $_ -ErrorAction SilentlyContinue});if($remaining.Count){throw 'CMD入口关闭后残留模型进程。'}
    [PSCustomObject]@{Result='WPF_CMD_LAUNCH_OK';Runtime=$runtimeName;AppearSeconds=[Math]::Round($watch.Elapsed.TotalSeconds,2);TaskbarWindow=$taskbarWindow;ClosedCleanly=$true;ModelResidue=0}|ConvertTo-Json
}finally{
    if($wpfProcess-and-not$wpfProcess.HasExited){try{Stop-Process -Id $wpfProcess.Id -Force -ErrorAction Stop}catch{}}
    foreach($id in $ownedLlama){try{Stop-Process -Id $id -Force -ErrorAction Stop}catch{}}
}
