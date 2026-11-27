Set-StrictMode -Version 2.0

function Test-ModelLoopbackPort {
    param([Parameter(Mandatory)][int]$Port,[int]$TimeoutMs=150)
    $client=New-Object Net.Sockets.TcpClient
    $waitHandle=$null
    try {
        $pending=$client.BeginConnect('127.0.0.1',$Port,$null,$null)
        $waitHandle=$pending.AsyncWaitHandle
        if(-not$waitHandle.WaitOne($TimeoutMs,$false)){return $false}
        $client.EndConnect($pending)
        return $true
    } catch {return $false} finally {
        $client.Dispose()
        if($waitHandle){$waitHandle.Dispose()}
    }
}

function Get-ModelVolumeInfo {
    param([string]$ModelPath)
    $drive=New-Object IO.DriveInfo ([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($ModelPath)))
    [PSCustomObject]@{Type=[string]$drive.DriveType;Format=[string]$drive.DriveFormat}
}

function Get-PortableTextLoadMode {
    param([Parameter(Mandatory)][string]$ModelPath)
    # Fixed NTFS supports the runner's normal mapped loading. Preserve the
    # measured non-mapped fallback on removable/FAT32/unknown volumes.
    try {
        $volume=Get-ModelVolumeInfo $ModelPath
        if($volume.Type-eq'Fixed'-and$volume.Format-eq'NTFS'){return 'auto'}
    } catch {}
    return 'none'
}

function Write-ModelStartupTiming {
    param([Parameter(Mandatory)][string]$ProjectRoot,[Parameter(Mandatory)]$Record)
    # Diagnostics must never turn a successful model launch into a failed task.
    try {
        $folder=Join-Path $ProjectRoot '便携运行环境\日志'
        [IO.Directory]::CreateDirectory($folder)|Out-Null
        [IO.File]::AppendAllText((Join-Path $folder 'model-startup-history.jsonl'),(($Record|ConvertTo-Json -Depth 8 -Compress)+[Environment]::NewLine),(New-Object Text.UTF8Encoding($false)))
    } catch {Write-Verbose "模型启动计时日志未写入：$($_.Exception.Message)"}
}

Export-ModuleMember -Function Test-ModelLoopbackPort,Get-PortableTextLoadMode,Write-ModelStartupTiming
