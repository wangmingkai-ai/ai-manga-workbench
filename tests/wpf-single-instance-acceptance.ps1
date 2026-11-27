[CmdletBinding()]
param([string]$ProjectRoot='')

$ErrorActionPreference='Stop'
if([string]::IsNullOrWhiteSpace($ProjectRoot)){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class AiMangaNativeButton {
    [DllImport("user32.dll")]
    public static extern IntPtr SendMessage(IntPtr hWnd, int message, IntPtr wParam, IntPtr lParam);
}
'@
$exe=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$entry=Join-Path $ProjectRoot 'wpf-workbench\Start-Workbench.ps1'
$arguments=@('-NoLogo','-NoProfile','-STA','-WindowStyle','Hidden','-ExecutionPolicy','Bypass','-File',('"{0}"'-f$entry),'-NoModelStart','-DisableRecoveryTimer','-SkipRecoveryPrompt')
$first=$null;$second=$null

function Wait-Window {param($Process,[int]$Seconds=8);$deadline=(Get-Date).AddSeconds($Seconds);do{Start-Sleep -Milliseconds 100;$Process.Refresh()}while(-not$Process.HasExited-and$Process.MainWindowHandle-eq0-and(Get-Date)-lt$deadline);return(-not$Process.HasExited-and$Process.MainWindowHandle-ne0)}
function Find-Button {param($Root,[string]$Name);$condition=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,$Name);$Root.FindFirst([Windows.Automation.TreeScope]::Descendants,$condition)}
function Invoke-Button {param($Element);try{$Element.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()}catch{$handle=[IntPtr]$Element.Current.NativeWindowHandle;if($handle-eq[IntPtr]::Zero){throw};[void][AiMangaNativeButton]::SendMessage($handle,0x00F5,[IntPtr]::Zero,[IntPtr]::Zero)}}

try{
    $first=Start-Process -FilePath $exe -ArgumentList $arguments -WindowStyle Hidden -PassThru
    if(-not(Wait-Window $first)){throw '第一个工作台未显示。'}
    $second=Start-Process -FilePath $exe -ArgumentList $arguments -WindowStyle Hidden -PassThru
    if(-not(Wait-Window $second)){throw '重复启动没有显示单实例提示。'}
    $duplicateRoot=[Windows.Automation.AutomationElement]::FromHandle($second.MainWindowHandle)
    $ok=Find-Button $duplicateRoot '确定'
    if($null-eq$ok){$ok=Find-Button $duplicateRoot 'OK'}
    if($null-eq$ok){throw '单实例提示没有可关闭按钮。'}
    Invoke-Button $ok
    if(-not$second.WaitForExit(5000)){throw '重复实例提示关闭后进程没有退出。'}
    $first.Refresh();if(-not$first.Responding){throw '拦截重复启动后，第一个工作台失去响应。'}
    if(-not$first.CloseMainWindow()){
        $first.Refresh()
        if($first.MainWindowHandle-eq0){throw '无法取得第一个工作台窗口句柄。'}
        [void][AiMangaNativeButton]::SendMessage($first.MainWindowHandle,0x0010,[IntPtr]::Zero,[IntPtr]::Zero)
    }
    if(-not$first.WaitForExit(8000)){throw '第一个工作台没有正常关闭。'}
    [PSCustomObject]@{Result='WPF_SINGLE_INSTANCE_OK';DuplicateExited=$true;OriginalResponsive=$true;ClosedCleanly=$true}|ConvertTo-Json
}finally{
    if($second-and-not$second.HasExited){try{Stop-Process -Id $second.Id -Force -ErrorAction Stop}catch{}}
    if($first-and-not$first.HasExited){try{Stop-Process -Id $first.Id -Force -ErrorAction Stop}catch{}}
}
