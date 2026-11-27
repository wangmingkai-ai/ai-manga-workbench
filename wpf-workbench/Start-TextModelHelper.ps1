[CmdletBinding()]
param([Parameter(Mandatory)][string]$ProjectRoot,[string]$Model='qwen3.5-local:4b',[Parameter(Mandatory)][string]$StatusPath,[string]$ResultPath='')

$ErrorActionPreference='Stop'
$startupWatch=[Diagnostics.Stopwatch]::StartNew()
$startupAt=(Get-Date).ToString('o')
function Write-TextHelperResult {param($Payload)
    $json=$Payload|ConvertTo-Json -Depth 8 -Compress
    if($ResultPath){
        $temp=$ResultPath+'.tmp'
        [IO.File]::WriteAllText($temp,$json,(New-Object Text.UTF8Encoding($false)))
        [IO.File]::Move($temp,$ResultPath)
    }
    return $json
}
try {
Import-Module (Join-Path $ProjectRoot 'production_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $ProjectRoot 'model_startup.psm1') -DisableNameChecking
Import-Module (Join-Path $ProjectRoot 'process_cleanup.psm1') -Force -DisableNameChecking
$helperProcess=Get-Process -Id $PID
try{$helperExecutable=$helperProcess.MainModule.FileName}finally{$helperProcess.Dispose()}
$helperIdentity=Get-WorkbenchProcessIdentity -ProcessId $PID -ExpectedExecutablePath $helperExecutable
$modelIdentity=$null
$statusRecord=[PSCustomObject]@{HelperProcessId=[int]$PID;HelperProcessIdentity=$helperIdentity;ModelProcessId=$null;ModelProcessIdentity=$null;CreatedAt=(Get-Date).ToString('o')}
[IO.File]::WriteAllText($StatusPath,($statusRecord|ConvertTo-Json -Depth 5 -Compress),(New-Object Text.UTF8Encoding($false)))
$launch=Start-LocalTextModelProcess -Model $Model
$preparationSeconds=[math]::Round($startupWatch.Elapsed.TotalSeconds,3)
if($launch.Started-and$launch.ProcessId){
    $modelExecutable=Join-Path $ProjectRoot '便携运行环境\llama.cpp\llama-server.exe'
    $modelIdentity=Get-WorkbenchProcessIdentity -ProcessId ([int]$launch.ProcessId) -ExpectedExecutablePath $modelExecutable
    $statusRecord.ModelProcessId=[int]$launch.ProcessId
    $statusRecord.ModelProcessIdentity=$modelIdentity
}
[IO.File]::WriteAllText($StatusPath,($statusRecord|ConvertTo-Json -Depth 5 -Compress),(New-Object Text.UTF8Encoding($false)))
$status=$(if($launch.AlreadyReady){$launch.Status}else{Wait-LocalTextModelService -Model $Model -WaitSeconds 420})
$totalSeconds=[math]::Round($startupWatch.Elapsed.TotalSeconds,3)
$timing=[PSCustomObject]@{Model='text';StartedAt=$startupAt;PreparationSeconds=$preparationSeconds;WaitSeconds=[math]::Round(($totalSeconds-$preparationSeconds),3);ReadySeconds=$totalSeconds;Reused=[bool]$launch.AlreadyReady;LoadMode=$(if($launch.PSObject.Properties['LoadMode']){$launch.LoadMode}else{'existing'});ProcessId=$launch.ProcessId}
Write-ModelStartupTiming -ProjectRoot $ProjectRoot -Record $timing
Write-TextHelperResult ([PSCustomObject]@{Status=$status;ModelProcessIdentity=$modelIdentity;NewProcessIds=@(if($modelIdentity){[int]$modelIdentity.ProcessId});Timings=$timing})
} catch {
    if($ResultPath){try{Write-TextHelperResult ([PSCustomObject]@{Error=$_.Exception.Message})|Out-Null}catch{}}
    throw
}
