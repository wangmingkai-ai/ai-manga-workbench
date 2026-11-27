[CmdletBinding()]
param([string]$ProjectRoot='')

$ErrorActionPreference='Stop'
if([string]::IsNullOrWhiteSpace($ProjectRoot)){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes

$runner=Join-Path $ProjectRoot 'wpf-workbench\Start-Workbench.ps1'
$initialLlama=@(Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue|ForEach-Object{[int]$_.Id})
$ownedLlama=[Collections.Generic.HashSet[int]]::new()
$wpfProcess=$null
$watch=[Diagnostics.Stopwatch]::StartNew()

function Find-AutomationElement {
    param($Root,[string]$AutomationId)
    $condition=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::AutomationIdProperty,$AutomationId)
    return $Root.FindFirst([Windows.Automation.TreeScope]::Descendants,$condition)
}
function Invoke-AutomationButton {param($Element,[string]$Label='按钮');if(-not$Element.Current.IsEnabled){throw "$Label 当前未启用。"};$pattern=$Element.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern);$pattern.Invoke()}
function Refresh-Root {param($Process);$Process.Refresh();[Windows.Automation.AutomationElement]::FromHandle($Process.MainWindowHandle)}

try{
    $wpfProcess=Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoLogo','-NoProfile','-STA','-WindowStyle','Hidden','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $runner),'-DisableRecoveryTimer') -WindowStyle Hidden -PassThru
    $deadline=(Get-Date).AddSeconds(5)
    do{
        Start-Sleep -Milliseconds 100
        $wpfProcess.Refresh()
    }while($wpfProcess.MainWindowHandle-eq0-and-not$wpfProcess.HasExited-and(Get-Date)-lt$deadline)
    $watch.Stop()
    if($wpfProcess.HasExited-or$wpfProcess.MainWindowHandle-eq0){throw 'WPF主窗口未在5秒内出现。'}
    $root=[Windows.Automation.AutomationElement]::FromHandle($wpfProcess.MainWindowHandle)
    if($null-eq$root-or-not$wpfProcess.Responding){throw 'WPF主窗口出现后未响应。'}

    $ignoreCondition=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,'忽略')
    $ignoreRecovery=$root.FindFirst([Windows.Automation.TreeScope]::Descendants,$ignoreCondition)
    if($ignoreRecovery){Invoke-AutomationButton $ignoreRecovery '忽略恢复';Start-Sleep -Milliseconds 80}
    $handleDeadline=(Get-Date).AddSeconds(3)
    do{$wpfProcess=Get-Process -Id $wpfProcess.Id -ErrorAction Stop;$wpfProcess.Refresh();if($wpfProcess.MainWindowHandle-eq0){Start-Sleep -Milliseconds 100}}while($wpfProcess.MainWindowHandle-eq0-and(Get-Date)-lt$handleDeadline)
    if($wpfProcess.MainWindowHandle-eq0){throw '关闭恢复提示后没有重新取得WPF主窗口。'}
    $root=[Windows.Automation.AutomationElement]::FromHandle($wpfProcess.MainWindowHandle)
    $scriptButton=Find-AutomationElement $root 'NavScript'
    if($null-eq$scriptButton){throw '无法找到项目导航控件。'}
    Invoke-AutomationButton $scriptButton '项目导航'
    Start-Sleep -Milliseconds 100
    $wpfProcess=Get-Process -Id $wpfProcess.Id -ErrorAction Stop;$wpfProcess.Refresh();$root=[Windows.Automation.AutomationElement]::FromHandle($wpfProcess.MainWindowHandle)
    foreach($process in @(Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue)){if($initialLlama-notcontains[int]$process.Id){[void]$ownedLlama.Add([int]$process.Id)}}
    $projectName=Find-AutomationElement $root 'ProjectNameInput'
    $assetButton=Find-AutomationElement $root 'NavAssets'
    $cancelButton=Find-AutomationElement $root 'CancelTaskButton'
    if($null-eq$projectName-or$null-eq$assetButton-or$null-eq$scriptButton-or$null-eq$cancelButton){throw "无法找到WPF自动化测试控件：ProjectName=$($null-ne$projectName)，Assets=$($null-ne$assetButton)，Script=$($null-ne$scriptButton)，Cancel=$($null-ne$cancelButton)。"}
    $valuePattern=$projectName.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
    $valuePattern.SetValue('UI响应测试')
    $editor=Find-AutomationElement $root 'ScriptEditor';$editor.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue("1-1 夜 内 测试场景`r`n人物：测试人物`r`n对白：测试。")
    Invoke-AutomationButton $assetButton '资产导航'
    Invoke-AutomationButton $scriptButton '项目导航'
    $taskDeadline=(Get-Date).AddSeconds(8)
    do{$root=Refresh-Root $wpfProcess;$cancelButton=Find-AutomationElement $root 'CancelTaskButton';$analyze=Find-AutomationElement $root 'AnalyzeButton';if(-not$cancelButton.Current.IsEnabled-and-not$analyze.Current.IsEnabled){Start-Sleep -Milliseconds 100}}while(-not$cancelButton.Current.IsEnabled-and-not$analyze.Current.IsEnabled-and(Get-Date)-lt$taskDeadline)
    $cancelExercised=$false;$cancelReason=''
    if($cancelButton.Current.IsEnabled){Invoke-AutomationButton $cancelButton '取消任务';$cancelExercised=$true}
    elseif($analyze.Current.IsEnabled){Invoke-AutomationButton $analyze '分析当前剧本';Start-Sleep -Milliseconds 120;$root=Refresh-Root $wpfProcess;$cancelButton=Find-AutomationElement $root 'CancelTaskButton';if($cancelButton.Current.IsEnabled){Invoke-AutomationButton $cancelButton '取消任务';$cancelExercised=$true}else{$cancelReason='任务结束过快，未进入可取消窗口。'}}
    else{$cancelReason='文本模型尚未可用且当前无活动任务；响应测试不把模型状态误判为界面故障。'}
    Start-Sleep -Seconds 2
    $respondingAfterCancel=[bool]$wpfProcess.Responding
    if(-not$respondingAfterCancel){throw '后台任务取消后WPF无响应。'}

    $closeButton=Find-AutomationElement $root 'CloseButton'
    Invoke-AutomationButton $closeButton '关闭窗口'
    $discardDeadline=(Get-Date).AddSeconds(4)
    do{
        Start-Sleep -Milliseconds 150
        $discard=$null
        foreach($window in @([Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,[Windows.Automation.Condition]::TrueCondition))){
            if($window.Current.ProcessId-eq$wpfProcess.Id){
                $nameCondition=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,'不保存')
                $discard=$window.FindFirst([Windows.Automation.TreeScope]::Descendants,$nameCondition)
                if($discard){break}
            }
        }
    }while(-not$discard-and-not$wpfProcess.HasExited-and(Get-Date)-lt$discardDeadline)
    if($discard){Invoke-AutomationButton $discard '不保存'}
    if(-not$wpfProcess.WaitForExit(8000)){throw 'WPF关闭流程没有正常结束。'}
    Start-Sleep -Milliseconds 700
    $remainingOwned=@($ownedLlama|Where-Object{Get-Process -Id $_ -ErrorAction SilentlyContinue})
    if($remainingOwned.Count){throw 'WPF关闭后残留了本次启动的模型进程。'}
    [PSCustomObject]@{Result='WPF_LAUNCH_RESPONSIVE_OK';WpfAppearSeconds=[Math]::Round($watch.Elapsed.TotalSeconds,2);Editable=$true;PageSwitch=$true;CancelExercised=$cancelExercised;CancelNote=$cancelReason;RespondingAfterCancel=$respondingAfterCancel;ClosedCleanly=$true;ModelResidue=0}|ConvertTo-Json
}finally{
    if($wpfProcess-and-not$wpfProcess.HasExited){try{Stop-Process -Id $wpfProcess.Id -Force -ErrorAction Stop}catch{}}
    foreach($id in @($ownedLlama)){try{Stop-Process -Id $id -Force -ErrorAction Stop}catch{}}
}
