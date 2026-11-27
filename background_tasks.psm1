Set-StrictMode -Version 2.0

function Get-WorkbenchBackgroundErrorMessage {
    param($Exception)
    if($null-eq$Exception){return '后台任务失败，但没有返回错误详情。'}
    $current=$Exception
    $message=[string]$current.Message
    while($null-ne$current.InnerException){
        $current=$current.InnerException
        if(-not[string]::IsNullOrWhiteSpace([string]$current.Message)){$message=[string]$current.Message}
    }
    if([string]::IsNullOrWhiteSpace($message)){$message=$Exception.ToString()}
    return $message
}

function New-WorkbenchBackgroundTask {
    param([string]$Name,[scriptblock]$Script,[object[]]$Arguments=@())
    if([string]::IsNullOrWhiteSpace($Name)){throw '后台任务名称不能为空。'}
    if($null-eq$Script){throw '后台任务脚本不能为空。'}
    $ps=[PowerShell]::Create()
    [void]$ps.AddScript($Script.ToString())
    foreach($arg in @($Arguments)){[void]$ps.AddArgument($arg)}
    [PSCustomObject]@{Name=$Name;PowerShell=$ps;Async=$null;StartedAt=$null;CancelRequested=$false;Disposed=$false}
}

function Start-WorkbenchBackgroundTask {
    param([Parameter(Mandatory)]$Task)
    if($Task.Async){throw '该后台任务已经启动。'}
    $Task.StartedAt=Get-Date;$Task.Async=$Task.PowerShell.BeginInvoke();return $Task
}

function Stop-WorkbenchBackgroundTask {
    param([Parameter(Mandatory)]$Task)
    if($Task.Disposed){return}
    $Task.CancelRequested=$true
    if($Task.Async -and -not$Task.Async.IsCompleted){try{$Task.PowerShell.Stop()}catch{}}
}

function Receive-WorkbenchBackgroundTask {
    param([Parameter(Mandatory)]$Task)
    if(-not$Task.Async -or -not$Task.Async.IsCompleted){return $null}
    try{
        try{$result=@($Task.PowerShell.EndInvoke($Task.Async));$errors=@($Task.PowerShell.Streams.Error|ForEach-Object{$_.ToString()})}
        catch{
            if($Task.CancelRequested){$result=@();$errors=@()}
            else{
                $primary=Get-WorkbenchBackgroundErrorMessage $_.Exception
                $errors=@($primary)+@($Task.PowerShell.Streams.Error|ForEach-Object{$_.ToString()})
                $errors=@($errors|Where-Object{-not[string]::IsNullOrWhiteSpace([string]$_)}|Select-Object -Unique)
            }
        }
        [PSCustomObject]@{Completed=$true;Cancelled=[bool]$Task.CancelRequested;Result=$result;Errors=$errors;Elapsed=((Get-Date)-$Task.StartedAt)}
    } finally {Close-WorkbenchBackgroundTask $Task}
}

function Close-WorkbenchBackgroundTask {
    param($Task)
    if($null-eq$Task -or $Task.Disposed){return}
    try{if($Task.Async -and -not$Task.Async.IsCompleted){$Task.PowerShell.Stop()}}catch{}
    try{$Task.PowerShell.Dispose()}catch{}
    $Task.Disposed=$true
}

Export-ModuleMember -Function New-WorkbenchBackgroundTask,Start-WorkbenchBackgroundTask,Stop-WorkbenchBackgroundTask,Receive-WorkbenchBackgroundTask,Close-WorkbenchBackgroundTask
