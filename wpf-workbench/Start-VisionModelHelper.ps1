[CmdletBinding()]
param([Parameter(Mandatory)][string]$ProjectRoot,[Parameter(Mandatory)][string]$StatusPath)

$ErrorActionPreference='Stop'
$startupWatch=[Diagnostics.Stopwatch]::StartNew()
$startupAt=(Get-Date).ToString('o')
$launcher=Join-Path $ProjectRoot 'portable-launcher.ps1';$failed=$true
. $launcher -LibraryOnly
try{
    if(Test-ModelLoopbackPort -Port 11434){throw '视觉端口已被其他服务占用；请先释放该服务，本次不会接管或关闭它。'}
    Start-PortableVisionService $lines
    $preparationSeconds=[math]::Round($startupWatch.Elapsed.TotalSeconds,3)
    $processIdentities=@(foreach($ownedId in @($started)){
        $owned=Get-Process -Id $ownedId -ErrorAction Stop
        try{Get-WorkbenchProcessIdentity -ProcessId $ownedId -ExpectedExecutablePath $owned.MainModule.FileName}finally{$owned.Dispose()}
    })
    $record=[PSCustomObject]@{HelperProcessId=[int]$PID;ModelProcessIds=@($started);ModelProcessIdentities=$processIdentities;CreatedAt=(Get-Date).ToString('o')}
    [IO.File]::WriteAllText($StatusPath,($record|ConvertTo-Json -Depth 6 -Compress),(New-Object Text.UTF8Encoding($false)))
    $version=$null
    $deadline=(Get-Date).AddSeconds(90);do{if(Test-ModelLoopbackPort -Port 11434){try{$version=Invoke-RestMethod -Uri 'http://127.0.0.1:11434/api/version' -TimeoutSec 2;break}catch{}};Start-Sleep -Milliseconds 100}while((Get-Date)-lt$deadline)
    if($null-eq$version){throw '便携视觉服务未在90秒内启动。'}
    $serviceReadySeconds=[math]::Round($startupWatch.Elapsed.TotalSeconds,3)
    # Keep a short real warmup: the empty-preload A/B increased startup plus
    # first-image latency on the tested GPU. Do not shift that work to image 1.
    $warmModel='qwen3-vl:4b'
    $warmBody=@{model=$warmModel;stream=$false;keep_alive='15m';think=$false;prompt='只回复：就绪';options=@{temperature=0;num_predict=8;num_ctx=4096}}|ConvertTo-Json -Depth 5 -Compress
    $loadResponse=Invoke-RestMethod -Method Post -Uri 'http://127.0.0.1:11434/api/generate' -ContentType 'application/json; charset=utf-8' -Body $warmBody -TimeoutSec 360
    $modelReadySeconds=[math]::Round($startupWatch.Elapsed.TotalSeconds,3)
    $modelProcess=@(Get-Process -Name 'ollama' -ErrorAction SilentlyContinue|Where-Object{$started-contains[int]$_.Id}|Select-Object -First 1)
    if(-not$modelProcess.Count){throw '视觉服务进程已退出。'}
    $exe=$modelProcess[0].MainModule.FileName
    $processor='未知'
    $psText=''
    try {
        $running=Invoke-RestMethod -Uri 'http://127.0.0.1:11434/api/ps' -TimeoutSec 2
        $active=$running.models | Where-Object name -eq $warmModel | Select-Object -First 1
        if ($active -and $active.PSObject.Properties['size'] -and $active.PSObject.Properties['size_vram'] -and [long]$active.size -gt 0) {
            $bytes=[long]$active.size
            $vram=[long]$active.size_vram
            if ($vram -ge $bytes) { $processor='100% GPU' }
            elseif ($vram -le 0) { $processor='100% CPU' }
            else { $processor='CPU/GPU混合' }
            $psText="$($active.name) | $processor | VRAM $vram / $bytes bytes"
        }
    } catch { Write-Verbose "无法读取视觉模型状态：$($_.Exception.Message)" }
    if ($processor -eq '未知') {
        $psText=[string]((&$exe ps 2>&1)-join [Environment]::NewLine)
        if ($psText -match '100%\s+GPU') { $processor='100% GPU' }
        elseif ($psText -match '100%\s+CPU') { $processor='100% CPU' }
        elseif ($psText -match 'CPU' -and $psText -match 'GPU') { $processor='CPU/GPU混合' }
    }
    $gpuName=''
    $memory=''
    if ($processor -ne '100% CPU') {
        try {
            $sample=& nvidia-smi.exe --query-gpu=name,memory.used,memory.total --format=csv,noheader 2>$null | Select-Object -First 1
            if ($sample) {
                $fields=$sample -split ',\s*'
                if ($fields.Count -eq 3) { $gpuName=$fields[0]; $memory="$($fields[1]), $($fields[2])" }
            }
        } catch { Write-Verbose "无法读取显卡信息：$($_.Exception.Message)" }
    }
    $timing=[PSCustomObject]@{Model='vision';StartedAt=$startupAt;PreparationSeconds=$preparationSeconds;ServiceReadySeconds=$serviceReadySeconds;LoadAndWarmupSeconds=[math]::Round(($modelReadySeconds-$serviceReadySeconds),3);ModelLoadSeconds=$(if($loadResponse.PSObject.Properties['load_duration']){[math]::Round(($loadResponse.load_duration/1e9),3)}else{$null});ReadySeconds=[math]::Round($startupWatch.Elapsed.TotalSeconds,3);Processor=$processor;Preload='text-warmup';ProcessIds=@($started)}
    Write-ModelStartupTiming -ProjectRoot $ProjectRoot -Record $timing
    $failed=$false
    [PSCustomObject]@{Online=$true;ModelReady=$true;Version=[string]$version.version;Processor=$processor;GpuName=$gpuName;GpuMemory=$memory;ProcessIds=@($started);ModelProcessIdentities=$processIdentities;RuntimeExe=$exe;OllamaPs=$psText;Report=@($lines);Timings=$timing}|ConvertTo-Json -Depth 6 -Compress
}finally{
    if($failed){Stop-StartedServices}
}
