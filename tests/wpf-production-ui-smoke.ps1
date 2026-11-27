[CmdletBinding()]
param([string]$ProjectRoot='')
$ErrorActionPreference='Stop'
if(-not$ProjectRoot){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$runner=Join-Path $ProjectRoot 'wpf-workbench\Start-Workbench.ps1';$process=$null
function Find-Id($root,[string]$id){$root.FindFirst([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::AutomationIdProperty,$id))}
function Click($element,[string]$label){if(-not$element-or-not$element.Current.IsEnabled){throw "$label 不可用。"};$element.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()}
try{
    $process=Start-Process powershell.exe -ArgumentList @('-NoProfile','-STA','-WindowStyle','Hidden','-ExecutionPolicy','Bypass','-File',('"'+$runner+'"'),'-NoModelStart','-DisableRecoveryTimer','-SkipRecoveryPrompt','-PreviewScenario','Complete','-PreviewPage','Prompts') -WindowStyle Hidden -PassThru
    $deadline=(Get-Date).AddSeconds(8);do{Start-Sleep -Milliseconds 100;$process.Refresh()}while($process.MainWindowHandle-eq0-and-not$process.HasExited-and(Get-Date)-lt$deadline);if($process.MainWindowHandle-eq0){throw 'WPF窗口未出现。'}
    $root=[Windows.Automation.AutomationElement]::FromHandle($process.MainWindowHandle)
    $promptList=Find-Id $root 'PromptShotList';if(-not$promptList){throw '提示词镜头列表未连接。'};$items=$promptList.FindAll([Windows.Automation.TreeScope]::Children,[Windows.Automation.Condition]::TrueCondition);if($items.Count-lt1){throw '提示词页未显示真实统一状态中的镜头。'}
    Click (Find-Id $root 'NavProduction') '生产导航';Start-Sleep -Milliseconds 250;$root=[Windows.Automation.AutomationElement]::FromHandle($process.MainWindowHandle);$production=Find-Id $root 'ProductionShotList';$rows=$production.FindAll([Windows.Automation.TreeScope]::Children,[Windows.Automation.Condition]::TrueCondition);if($rows.Count-lt1){throw '生产页未显示镜头记录。'}
    $rows[0].GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select();Start-Sleep -Milliseconds 150
    (Find-Id $root 'ProductionAttemptsInput').GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('3');(Find-Id $root 'ProductionToolInput').GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('UI自动化测试');Click (Find-Id $root 'SaveProductionRowButton') '保存生产状态';Start-Sleep -Milliseconds 250
    $stats=(Find-Id $root 'ProductionStatsText').Current.Name;if($stats-notmatch'生成 3'){throw "生产统计没有实时更新：$stats"}
    Click (Find-Id $root 'NavExport') '导出导航';Start-Sleep -Milliseconds 200;$root=[Windows.Automation.AutomationElement]::FromHandle($process.MainWindowHandle);$assessment=(Find-Id $root 'ExportAssessmentText').Current.Name;if(-not$assessment){throw '导出检查没有连接项目状态。'}
    if(-not$process.Responding){throw '提示词/生产/导出切页后WPF无响应。'};Click (Find-Id $root 'CloseButton') '关闭窗口'
    $deadline=(Get-Date).AddSeconds(4);do{Start-Sleep -Milliseconds 100;$windows=[Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,[Windows.Automation.Condition]::TrueCondition);$discard=$null;foreach($w in $windows){if($w.Current.ProcessId-eq$process.Id){$discard=$w.FindFirst([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,'不保存'));if($discard){break}}}}while(-not$discard-and-not$process.HasExited-and(Get-Date)-lt$deadline);if($discard){Click $discard '不保存'};if(-not$process.WaitForExit(8000)){throw 'WPF未正常关闭。'}
    [PSCustomObject]@{Result='WPF_PRODUCTION_UI_SMOKE_OK';PromptRows=$items.Count;ProductionRows=$rows.Count;Stats=$stats;ExportAssessmentVisible=$true;Responsive=$true;Closed=$true}|ConvertTo-Json
}finally{if($process-and-not$process.HasExited){try{Stop-Process -Id $process.Id -Force}catch{}}}
