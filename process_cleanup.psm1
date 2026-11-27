Set-StrictMode -Version 2.0

function Stop-WorkbenchOwnedProcessTree {
    [CmdletBinding()]
    param([Parameter(Mandatory)][Diagnostics.Process]$RootProcess)
    # Callers must supply a process they started/registered, never a name-based
    # search of all model processes. Keeping its handle prevents PID reuse.
    $RootProcess.Refresh()
    if($RootProcess.HasExited){return}
    $expectedStart=$RootProcess.StartTime
    $current=Get-Process -Id $RootProcess.Id -ErrorAction SilentlyContinue
    if(-not$current){return}
    try {
        if($current.StartTime-ne$expectedStart){throw '进程标识已变化，拒绝结束。'}
        # Stop the tree before the server parent disappears; otherwise Ollama's
        # GPU llama-server child becomes an orphan with no 11434 listener.
        & taskkill.exe /PID $RootProcess.Id /T /F 2>$null | Out-Null
        $exitCode=$LASTEXITCODE
        $RootProcess.Refresh()
        if($exitCode-ne0-and-not$RootProcess.HasExited){throw "无法结束自有模型进程树，退出码：$exitCode"}
        if(-not$RootProcess.WaitForExit(5000)){throw '自有模型进程退出超时。'}
    } finally {$current.Dispose()}
}

function Get-WorkbenchProcessIdentity {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateRange(1,2147483647)][int]$ProcessId,
        [Parameter(Mandatory)][string]$ExpectedExecutablePath
    )
    # Only call this for a PID returned by a launch this workbench owns.
    # Names and system-wide before/after PID differences are not ownership.
    $expected=[IO.Path]::GetFullPath($ExpectedExecutablePath)
    $process=Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
    if(-not$process){throw "自有进程已退出，无法记录标识：$ProcessId"}
    try {
        [void]$process.Handle
        $actual=[IO.Path]::GetFullPath($process.MainModule.FileName)
        if($process.Id-ne$ProcessId-or-not$actual.Equals($expected,[StringComparison]::OrdinalIgnoreCase)){
            throw '进程路径不符合本次启动记录，拒绝登记所有权。'
        }
        [PSCustomObject]@{
            ProcessId=$ProcessId
            ExecutablePath=$actual
            StartTimeTicks=$process.StartTime.ToUniversalTime().Ticks.ToString([Globalization.CultureInfo]::InvariantCulture)
        }
    } finally {$process.Dispose()}
}

function Get-WorkbenchMatchingProcess {
    param([Parameter(Mandatory)]$Identity)
    $process=$null
    try {
        if(-not$Identity.PSObject.Properties['ProcessId']-or-not$Identity.PSObject.Properties['ExecutablePath']-or-not$Identity.PSObject.Properties['StartTimeTicks']){return $null}
        $processId=[int]$Identity.ProcessId
        if($processId-le0-or[string]::IsNullOrWhiteSpace([string]$Identity.ExecutablePath)-or[string]::IsNullOrWhiteSpace([string]$Identity.StartTimeTicks)){return $null}
        $expected=[IO.Path]::GetFullPath([string]$Identity.ExecutablePath)
        $process=Get-Process -Id $processId -ErrorAction SilentlyContinue
        if(-not$process){return $null}
        # Open and retain this process handle before checking its identity.
        # Kill() below uses the same object rather than resolving a PID again.
        [void]$process.Handle
        $actual=[IO.Path]::GetFullPath($process.MainModule.FileName)
        $ticks=$process.StartTime.ToUniversalTime().Ticks.ToString([Globalization.CultureInfo]::InvariantCulture)
        if($process.Id-ne$processId-or-not$actual.Equals($expected,[StringComparison]::OrdinalIgnoreCase)-or$ticks-ne[string]$Identity.StartTimeTicks){
            $process.Dispose();return $null
        }
        return $process
    } catch {
        if($process){$process.Dispose()}
        return $null
    }
}

function Test-WorkbenchProcessIdentity {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Identity)
    $process=Get-WorkbenchMatchingProcess -Identity $Identity
    if(-not$process){return $false}
    try {return (-not$process.HasExited)} finally {$process.Dispose()}
}

function Stop-WorkbenchProcessIdentity {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Identity,[switch]$IncludeChildren)
    $process=Get-WorkbenchMatchingProcess -Identity $Identity
    if(-not$process){return $false}
    try {
        if($process.HasExited){return $false}
        if($IncludeChildren){
            # Launch helpers can be cancelled between creating a model child
            # and publishing its PID. The verified helper owns that subtree.
            Stop-WorkbenchOwnedProcessTree -RootProcess $process
        }else{$process.Kill()}
        if(-not$process.WaitForExit(5000)){throw '自有进程退出超时。'}
        return $true
    } finally {$process.Dispose()}
}

Export-ModuleMember -Function Stop-WorkbenchOwnedProcessTree,Get-WorkbenchProcessIdentity,Test-WorkbenchProcessIdentity,Stop-WorkbenchProcessIdentity
