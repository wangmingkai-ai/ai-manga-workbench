[CmdletBinding()]
param([string]$ProjectRoot='')

$ErrorActionPreference='Stop'
if([string]::IsNullOrWhiteSpace($ProjectRoot)){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$runner=Join-Path $ProjectRoot 'wpf-workbench\Start-Workbench.ps1';$process=$null
function Find-ById {param($Root,[string]$Id);$c=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::AutomationIdProperty,$Id);$Root.FindFirst([Windows.Automation.TreeScope]::Descendants,$c)}
function Find-ByName {param($Root,[string]$Name);$c=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,$Name);$Root.FindFirst([Windows.Automation.TreeScope]::Descendants,$c)}
function Invoke-Button {param($Element);$Element.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()}
function Refresh-Root {param($Process);$Process.Refresh();[Windows.Automation.AutomationElement]::FromHandle($Process.MainWindowHandle)}
function Cancel-Dialog {param($Process);Start-Sleep -Milliseconds 180;$root=Refresh-Root $Process;$cancel=Find-ByName $root '取消';if(-not$cancel){throw '未显示保存/不保存/取消对话框。'};Invoke-Button $cancel;Start-Sleep -Milliseconds 180}
function Get-EditorValue {param($Editor);$Editor.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value}

try{
    $process=Start-Process powershell.exe -ArgumentList @('-NoLogo','-NoProfile','-STA','-WindowStyle','Hidden','-ExecutionPolicy','Bypass','-File',('"{0}"'-f$runner),'-NoModelStart','-DisableRecoveryTimer') -WindowStyle Hidden -PassThru
    $deadline=(Get-Date).AddSeconds(5);do{Start-Sleep -Milliseconds 100;$process.Refresh()}while($process.MainWindowHandle-eq0-and-not$process.HasExited-and(Get-Date)-lt$deadline);if($process.HasExited-or$process.MainWindowHandle-eq0){throw 'WPF窗口未出现。'}
    $root=Refresh-Root $process;$ignore=Find-ByName $root '忽略';if($ignore){Invoke-Button $ignore;Start-Sleep -Milliseconds 250;$root=Refresh-Root $process}
    Invoke-Button (Find-ById $root 'NavScript');Start-Sleep -Milliseconds 180;$root=Refresh-Root $process
    $editor=Find-ById $root 'ScriptEditor';$value=$editor.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern);$value.SetValue('不能丢失的未保存正文')
    Invoke-Button (Find-ById $root 'NewButton');Cancel-Dialog $process;$root=Refresh-Root $process;$editor=Find-ById $root 'ScriptEditor';$afterNew=Get-EditorValue $editor;if($afterNew-ne'不能丢失的未保存正文'){throw "取消新建后正文丢失：$afterNew"}
    Invoke-Button (Find-ById $root 'OpenButton');Cancel-Dialog $process;$root=Refresh-Root $process;$editor=Find-ById $root 'ScriptEditor';$afterOpen=Get-EditorValue $editor;if($afterOpen-ne'不能丢失的未保存正文'){throw "取消打开后正文丢失：$afterOpen"}
    Invoke-Button (Find-ById $root 'CloseButton');Cancel-Dialog $process;if($process.HasExited){throw '取消关闭后窗口仍然退出。'}
    $root=Refresh-Root $process;Invoke-Button (Find-ById $root 'CloseButton');Start-Sleep -Milliseconds 180;$root=Refresh-Root $process;$discard=Find-ByName $root '不保存';if(-not$discard){throw '关闭时未显示不保存选项。'};Invoke-Button $discard
    if(-not$process.WaitForExit(5000)){throw '选择不保存后窗口未关闭。'}
    [PSCustomObject]@{Result='WPF_UNSAVED_DIALOGS_OK';NewCancelPreserved=$true;OpenCancelPreserved=$true;CloseCancelPreserved=$true;DiscardClosed=$true}|ConvertTo-Json
}finally{if($process-and-not$process.HasExited){try{Stop-Process -Id $process.Id -Force -ErrorAction Stop}catch{}}}
