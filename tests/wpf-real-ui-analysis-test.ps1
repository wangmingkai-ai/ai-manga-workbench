[CmdletBinding()]
param([string]$ProjectRoot='',[string]$CapturePath='')

$ErrorActionPreference='Stop'
if([string]::IsNullOrWhiteSpace($ProjectRoot)){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
if([string]::IsNullOrWhiteSpace($CapturePath)){$CapturePath=Join-Path $ProjectRoot 'docs\wpf-core-integration\09-real-analysis-complete-1440x900.png'}
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,System.Drawing
if(-not('WpfCaptureNative' -as[type])){Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class WpfCaptureNative {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hWnd, IntPtr hdc, uint flags);
}
'@}

$runner=Join-Path $ProjectRoot 'wpf-workbench\Start-Workbench.ps1'
$hostOut=Join-Path ([IO.Path]::GetTempPath()) ('wpf-real-ui-'+[guid]::NewGuid().ToString('N')+'.out.log')
$hostErr=Join-Path ([IO.Path]::GetTempPath()) ('wpf-real-ui-'+[guid]::NewGuid().ToString('N')+'.err.log')
$initialLlama=@(Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue|ForEach-Object{[int]$_.Id})
if($initialLlama.Count){throw '已有文本模型服务正在运行，本测试不会接管或终止它。'}
$ownedLlama=[Collections.Generic.HashSet[int]]::new();$wpfProcess=$null
function Find-ById {param($Root,[string]$Id);$c=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::AutomationIdProperty,$Id);$Root.FindFirst([Windows.Automation.TreeScope]::Descendants,$c)}
function Invoke-Button {param($Element,[string]$Label);if(-not$Element-or-not$Element.Current.IsEnabled){throw "$Label 不可用。"};$Element.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()}
function Refresh-Root {param($Process);$Process.Refresh();[Windows.Automation.AutomationElement]::FromHandle($Process.MainWindowHandle)}
function Capture-Window {param($Process,[string]$Path);$rect=New-Object WpfCaptureNative+RECT;[void][WpfCaptureNative]::GetWindowRect($Process.MainWindowHandle,[ref]$rect);$bitmap=New-Object Drawing.Bitmap ($rect.Right-$rect.Left),($rect.Bottom-$rect.Top);$graphics=[Drawing.Graphics]::FromImage($bitmap);try{$hdc=$graphics.GetHdc();try{[void][WpfCaptureNative]::PrintWindow($Process.MainWindowHandle,$hdc,2)}finally{$graphics.ReleaseHdc($hdc)};[void][IO.Directory]::CreateDirectory((Split-Path -Parent $Path));$bitmap.Save($Path,[Drawing.Imaging.ImageFormat]::Png)}finally{$graphics.Dispose();$bitmap.Dispose()}}

try{
    $wpfProcess=Start-Process powershell.exe -ArgumentList @('-NoLogo','-NoProfile','-STA','-WindowStyle','Hidden','-ExecutionPolicy','Bypass','-File',('"{0}"'-f$runner),'-DisableRecoveryTimer','-SkipRecoveryPrompt') -WindowStyle Hidden -RedirectStandardOutput $hostOut -RedirectStandardError $hostErr -PassThru
    $deadline=(Get-Date).AddSeconds(5);do{Start-Sleep -Milliseconds 100;$wpfProcess.Refresh()}while($wpfProcess.MainWindowHandle-eq0-and-not$wpfProcess.HasExited-and(Get-Date)-lt$deadline)
    if($wpfProcess.HasExited-or$wpfProcess.MainWindowHandle-eq0){throw 'WPF主窗口未出现。'}
    $root=Refresh-Root $wpfProcess
    $ignoreCondition=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,'忽略');$ignore=$root.FindFirst([Windows.Automation.TreeScope]::Descendants,$ignoreCondition);if($ignore){Invoke-Button $ignore '忽略恢复';Start-Sleep -Milliseconds 400;$root=Refresh-Root $wpfProcess}
    Invoke-Button (Find-ById $root 'NavScript') '项目导航';Start-Sleep -Milliseconds 400;$root=Refresh-Root $wpfProcess
    $editor=Find-ById $root 'ScriptEditor';$name=Find-ById $root 'ProjectNameInput'
    $name.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('雨夜便利店')
    $script="第1集《雨夜便利店》`r`n1-1 夜 内 便利店`r`n人物：林川、店员、系统音`r`n关键道具：湿车票、旧电视`r`n林川攥着湿车票。`r`n店员：末班车已经走了。`r`n系统音：检测到未完成的告别。`r`n1-2 夜 外 便利店门口`r`n人物：林川、店员`r`n关键道具：湿车票、旧电视`r`n旁白：雨仍在下。"
    $editor.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($script)
    $modelWatch=[Diagnostics.Stopwatch]::StartNew();$modelDeadline=(Get-Date).AddSeconds(240);do{Start-Sleep -Milliseconds 250;$root=Refresh-Root $wpfProcess;foreach($process in @(Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue)){[void]$ownedLlama.Add([int]$process.Id)};$modelState=Find-ById $root 'ModelStateText'}while($modelState.Current.Name-notlike'*可用*'-and(Get-Date)-lt$modelDeadline)
    $modelWatch.Stop();if($modelState.Current.Name-notlike'*可用*'){throw "文本模型未在240秒内可用，最终状态：$($modelState.Current.Name)。"}
    $analysisWatch=[Diagnostics.Stopwatch]::StartNew();Invoke-Button (Find-ById $root 'AnalyzeButton') '分析当前剧本'
    Start-Sleep -Milliseconds 500;if(-not$wpfProcess.Responding){throw '分析期间WPF失去响应。'}
    $analysisDeadline=(Get-Date).AddSeconds(120);do{Start-Sleep -Milliseconds 300;$root=Refresh-Root $wpfProcess;$analysisState=Find-ById $root 'AnalysisStatusText'}while($analysisState.Current.Name-ne'分析完成'-and(Get-Date)-lt$analysisDeadline)
    $analysisWatch.Stop();if($analysisState.Current.Name-ne'分析完成'){throw 'WPF真实剧本分析未在120秒内完成。'}
    $sceneCount=(Find-ById $root 'SceneCountText').Current.Name;$characterCount=(Find-ById $root 'CharacterCountText').Current.Name;$propCount=(Find-ById $root 'PropCountText').Current.Name
    if([int]$sceneCount-lt1-or[int]$characterCount-lt1-or[int]$propCount-lt1){throw 'WPF界面未显示真实分析数量。'}
    Capture-Window $wpfProcess $CapturePath
    Invoke-Button (Find-ById $root 'CloseButton') '关闭窗口'
    $discardDeadline=(Get-Date).AddSeconds(4);do{Start-Sleep -Milliseconds 150;$discard=$null;foreach($window in @([Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,[Windows.Automation.Condition]::TrueCondition))){if($window.Current.ProcessId-eq$wpfProcess.Id){$c=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,'不保存');$discard=$window.FindFirst([Windows.Automation.TreeScope]::Descendants,$c);if($discard){break}}}}while(-not$discard-and-not$wpfProcess.HasExited-and(Get-Date)-lt$discardDeadline)
    if($discard){Invoke-Button $discard '不保存'};if(-not$wpfProcess.WaitForExit(8000)){throw 'WPF没有正常关闭。'};Start-Sleep -Milliseconds 700
    $remaining=@($ownedLlama|Where-Object{Get-Process -Id $_ -ErrorAction SilentlyContinue});if($remaining.Count){$hostError=$(if(Test-Path -LiteralPath $hostErr){[IO.File]::ReadAllText($hostErr)}else{''});throw "WPF关闭后残留模型进程。宿主错误：$hostError"}
    [PSCustomObject]@{Result='WPF_REAL_UI_ANALYSIS_OK';ModelReadySeconds=[Math]::Round($modelWatch.Elapsed.TotalSeconds,1);AnalysisSeconds=[Math]::Round($analysisWatch.Elapsed.TotalSeconds,1);SceneCount=[int]$sceneCount;CharacterCount=[int]$characterCount;PropCount=[int]$propCount;Responding=$true;CapturePath=$CapturePath;ModelResidue=0}|ConvertTo-Json
}finally{
    if($wpfProcess-and-not$wpfProcess.HasExited){try{Stop-Process -Id $wpfProcess.Id -Force -ErrorAction Stop}catch{}}
    foreach($id in @($ownedLlama)){try{Stop-Process -Id $id -Force -ErrorAction Stop}catch{}}
    foreach($path in @($hostOut,$hostErr)){if(Test-Path -LiteralPath $path -PathType Leaf){try{[IO.File]::Delete($path)}catch{}}}
}
