[CmdletBinding()]
param([string]$ProjectRoot='')
$ErrorActionPreference='Stop'
if([string]::IsNullOrWhiteSpace($ProjectRoot)){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
Import-Module (Join-Path $ProjectRoot 'background_tasks.psm1') -Force

function Wait-Task($Task,[int]$TimeoutSeconds=10){
    $deadline=(Get-Date).AddSeconds($TimeoutSeconds)
    while(-not$Task.Async.IsCompleted-and(Get-Date)-lt$deadline){Start-Sleep -Milliseconds 40}
    if(-not$Task.Async.IsCompleted){throw "后台任务超时：$($Task.Name)"}
    Receive-WorkbenchBackgroundTask $Task
}

$success=New-WorkbenchBackgroundTask -Name '成功测试' -Script {param($value);[PSCustomObject]@{Value=$value;Thread=[Threading.Thread]::CurrentThread.ManagedThreadId}} -Arguments @(42)
Start-WorkbenchBackgroundTask $success|Out-Null;$successResult=Wait-Task $success
if($successResult.Cancelled-or$successResult.Result[-1].Value-ne42-or-not$success.Disposed){throw'后台任务完成或释放测试失败。'}

$failure=New-WorkbenchBackgroundTask -Name '异常测试' -Script {throw'虚构后台异常'}
Start-WorkbenchBackgroundTask $failure|Out-Null;$failureResult=Wait-Task $failure
if(-not@($failureResult.Errors|Where-Object{$_-match'虚构后台异常'}).Count-or-not$failure.Disposed){throw'后台异常回传测试失败。'}
if(@($failureResult.Errors|Where-Object{$_-match'EndInvoke'}).Count){throw'后台错误仍向用户暴露EndInvoke包装信息。'}

$cancel=New-WorkbenchBackgroundTask -Name '取消测试' -Script {for($i=0;$i-lt200;$i++){Start-Sleep -Milliseconds 25};'不应合并'}
Start-WorkbenchBackgroundTask $cancel|Out-Null;Start-Sleep -Milliseconds 100;Stop-WorkbenchBackgroundTask $cancel;$cancelResult=Wait-Task $cancel
if(-not$cancelResult.Cancelled-or-not$cancel.Disposed){throw'后台取消或释放测试失败。'}

'BACKGROUND_TASK_TESTS_OK'
