[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'process_cleanup.psm1') -Force -DisableNameChecking
$temp=Join-Path ([IO.Path]::GetTempPath()) ('aimanga-owned-process-'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($temp)|Out-Null
$parent=$null;$unrelated=$null;$childId=0
try {
    $childScript=@'
param([string]$Directory)
[IO.File]::WriteAllText((Join-Path $Directory 'child-ready.txt'),[string]$PID)
$deadline=(Get-Date).AddSeconds(45)
while((Get-Date)-lt$deadline){Start-Sleep -Milliseconds 50}
'@
    $parentScript=@'
param([string]$Directory)
$exe=Join-Path $PSHOME 'powershell.exe'
$child=Start-Process -FilePath $exe -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+(Join-Path $Directory 'child.ps1')+'"'),'-Directory',('"'+$Directory+'"')) -WindowStyle Hidden -PassThru
[IO.File]::WriteAllText((Join-Path $Directory 'child-pid.txt'),[string]$child.Id)
$deadline=(Get-Date).AddSeconds(45)
while((Get-Date)-lt$deadline){Start-Sleep -Milliseconds 50}
'@
    [IO.File]::WriteAllText((Join-Path $temp 'child.ps1'),$childScript,[Text.UTF8Encoding]::new($true))
    [IO.File]::WriteAllText((Join-Path $temp 'parent.ps1'),$parentScript,[Text.UTF8Encoding]::new($true))
    $exe=Join-Path $PSHOME 'powershell.exe'
    $unrelated=Start-Process -FilePath $exe -ArgumentList @('-NoProfile','-Command','Start-Sleep -Seconds 45') -WindowStyle Hidden -PassThru
    $parent=Start-Process -FilePath $exe -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+(Join-Path $temp 'parent.ps1')+'"'),'-Directory',('"'+$temp+'"')) -WindowStyle Hidden -PassThru
    $deadline=(Get-Date).AddSeconds(10)
    while(-not(Test-Path -LiteralPath (Join-Path $temp 'child-ready.txt'))-and(Get-Date)-lt$deadline){Start-Sleep -Milliseconds 50}
    if(-not(Test-Path -LiteralPath (Join-Path $temp 'child-ready.txt'))){throw '测试子进程未启动。'}
    $childId=[int][IO.File]::ReadAllText((Join-Path $temp 'child-pid.txt'))
    $child=Get-CimInstance Win32_Process -Filter "ProcessId=$childId"
    if($child.ParentProcessId-ne$parent.Id){throw '测试父子关系不正确。'}
    Stop-WorkbenchOwnedProcessTree -RootProcess $parent
    Start-Sleep -Milliseconds 300
    if((Get-Process -Id $parent.Id -ErrorAction SilentlyContinue)-or(Get-Process -Id $childId -ErrorAction SilentlyContinue)){throw '自有父子进程未全部清理。'}
    $unrelated.Refresh();if($unrelated.HasExited){throw '无关同名PowerShell进程被错误清理。'}
    Stop-WorkbenchOwnedProcessTree -RootProcess $parent
    'OWNED_PROCESS_CLEANUP_TESTS_OK'
} finally {
    # Fixture cleanup is not a model/UI cleanup acceptance result.
    foreach($process in @($parent,$unrelated)){if($process){try {if(-not$process.HasExited){Stop-WorkbenchOwnedProcessTree $process}}catch{};$process.Dispose()}}
    if($childId){$child=Get-Process -Id $childId -ErrorAction SilentlyContinue;if($child){try {Stop-WorkbenchOwnedProcessTree $child}finally{$child.Dispose()}}}
    $resolved=[IO.Path]::GetFullPath($temp);$base=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')+'\'
    if($resolved.StartsWith($base,[StringComparison]::OrdinalIgnoreCase)-and(Test-Path -LiteralPath $resolved)){[IO.Directory]::Delete($resolved,$true)}
}
