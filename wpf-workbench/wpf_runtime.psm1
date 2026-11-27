Set-StrictMode -Version 2.0

function Write-AiMangaRuntimeError {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$LogPath,
        [Parameter(Mandatory=$true)]$ErrorRecord,
        [string]$Context='运行时异常'
    )

    $directory=Split-Path -Parent $LogPath
    if($directory){[void][IO.Directory]::CreateDirectory($directory)}
    $exception=if($ErrorRecord-is[Management.Automation.ErrorRecord]){$ErrorRecord.Exception}elseif($ErrorRecord-is[Exception]){$ErrorRecord}else{[Exception]::new([string]$ErrorRecord)}
    $stack=if($ErrorRecord-is[Management.Automation.ErrorRecord]){[string]$ErrorRecord.ScriptStackTrace}else{[string]$exception.StackTrace}
    $text=@(
        ('[{0}] {1}'-f(Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff'),$Context),
        ('Type: '+$exception.GetType().FullName),
        ('Message: '+$exception.Message),
        ('Stack: '+$stack),
        ''
    )-join[Environment]::NewLine
    [IO.File]::AppendAllText($LogPath,$text,(New-Object Text.UTF8Encoding($true)))
    return $LogPath
}

function Enter-AiMangaSingleInstance {
    [CmdletBinding()]
    param([string]$Name='Local\AiMangaPortableWorkflow')

    $mutex=New-Object Threading.Mutex($false,$Name)
    $acquired=$false
    try{$acquired=$mutex.WaitOne(0,$false)}catch [Threading.AbandonedMutexException]{$acquired=$true}
    [PSCustomObject]@{Name=$Name;Mutex=$mutex;Acquired=[bool]$acquired}
}

function Exit-AiMangaSingleInstance {
    [CmdletBinding()]
    param($Guard)

    if($null-eq$Guard){return}
    try{if($Guard.Acquired-and$Guard.Mutex){$Guard.Mutex.ReleaseMutex()}}catch{}
    try{if($Guard.Mutex){$Guard.Mutex.Dispose()}}catch{}
}

function Register-AiMangaRuntimeErrorHandlers {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)]$Application,
        [Parameter(Mandatory=$true)][string]$LogPath
    )

    $Application.add_DispatcherUnhandledException({
        param($sender,$eventArgs)
        try{Write-AiMangaRuntimeError -LogPath $LogPath -ErrorRecord $eventArgs.Exception -Context 'WPF界面异常'|Out-Null}catch{}
        try{[Windows.MessageBox]::Show("操作没有完成，当前项目内容仍保留。`r`n`r`n$($eventArgs.Exception.Message)`r`n`r`n诊断日志：$LogPath",'操作失败','OK','Error')|Out-Null}catch{}
        $eventArgs.Handled=$true
    }.GetNewClosure())

    [AppDomain]::CurrentDomain.add_UnhandledException({
        param($sender,$eventArgs)
        try{Write-AiMangaRuntimeError -LogPath $LogPath -ErrorRecord $eventArgs.ExceptionObject -Context '未处理进程异常'|Out-Null}catch{}
    }.GetNewClosure())
}

Export-ModuleMember -Function Write-AiMangaRuntimeError,Enter-AiMangaSingleInstance,Exit-AiMangaSingleInstance,Register-AiMangaRuntimeErrorHandlers
