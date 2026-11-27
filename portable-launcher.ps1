[CmdletBinding()]
param(
    [switch]$SelfTest,
    [switch]$NoVision,
    [switch]$LibraryOnly
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $root 'process_cleanup.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'model_startup.psm1') -DisableNameChecking
$app = Join-Path $root 'AI漫剧生产工作台.ps1'
$wpfApp = Join-Path $root 'wpf-workbench\Start-Workbench.ps1'
$runtime = Join-Path $root '便携运行环境'
$logs = Join-Path $runtime '日志'
$stateDir = Join-Path $runtime '状态'
$projects = Join-Path $root '项目输出'
$report = Join-Path $root '便携工作流状态.txt'
$errorLog = Join-Path $logs 'launcher-error.log'
$started = [System.Collections.Generic.List[int]]::new()
$mutex = $null
$ownsMutex = $false
$guiProcess = $null

function Add-ReportLine([System.Collections.Generic.List[string]]$Lines, [string]$Text) {
    $Lines.Add("$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Text")
}

function Get-PortableSelfTestChecks {
    param([Parameter(Mandatory=$true)][string]$ProjectRoot)
    $requirements = @(
        @{Name='WPF application';RelativePath='wpf-workbench\Start-Workbench.ps1';PathType='Leaf'},
        @{Name='Text helper runtime';RelativePath='便携运行环境\PowerShell7\pwsh.exe';PathType='Leaf'},
        @{Name='Text runtime';RelativePath='便携运行环境\llama.cpp\llama-server.exe';PathType='Leaf'},
        @{Name='Text model';RelativePath='本地模型\Qwen3.5-4B-q6_k_m.gguf';PathType='Leaf'},
        @{Name='Vision runtime';RelativePath='便携运行环境\视觉模型\Ollama\ollama.exe';PathType='Leaf'},
        @{Name='Vision model library';RelativePath='便携运行环境\视觉模型\OllamaModels';PathType='Container'},
        @{Name='Vision model manifest';RelativePath='便携运行环境\视觉模型\OllamaModels\manifests\registry.ollama.ai\library\qwen3-vl\4b';PathType='Leaf'}
    )
    foreach($requirement in $requirements){
        $path=Join-Path $ProjectRoot $requirement.RelativePath
        [PSCustomObject]@{Name=$requirement.Name;RelativePath=$requirement.RelativePath;PathType=$requirement.PathType;Exists=[bool](Test-Path -LiteralPath $path -PathType $requirement.PathType)}
    }
}

function Test-TcpPort([int]$Port, [int]$TimeoutMs = 400) {
    $client = New-Object Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect('127.0.0.1', $Port, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) { return $false }
        $client.EndConnect($async)
        return $true
    } catch { return $false } finally { $client.Dispose() }
}

function Test-Http([string]$Uri, [int]$TimeoutSec = 2) {
    $address=[uri]$Uri
    if($address.Host-eq'127.0.0.1'-and-not(Test-ModelLoopbackPort -Port $address.Port)){return $false}
    try { Invoke-RestMethod -Uri $Uri -TimeoutSec $TimeoutSec | Out-Null; return $true }
    catch { return $false }
}

function Register-ExistingPortableService([string]$Name, [string]$ExpectedPath) {
    $registered = $false
    foreach ($candidate in @(Get-Process -Name $Name -ErrorAction SilentlyContinue)) {
        $actualPath = ''
        try { $actualPath = $candidate.MainModule.FileName } catch { continue }
        if ($actualPath -and $actualPath.Equals($ExpectedPath, [StringComparison]::OrdinalIgnoreCase)) {
            if (-not $started.Contains([int]$candidate.Id)) { $started.Add([int]$candidate.Id) }
            $registered = $true
        }
    }
    return $registered
}

function Register-ExistingCachedVisionService {
    if([string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)){return $false}
    $cacheRoot=[IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'AIMangaPortableWorkflow\OllamaCudaCache')).TrimEnd('\')+'\'
    $registered=$false
    foreach($candidate in @(Get-Process -Name 'ollama' -ErrorAction SilentlyContinue)){
        try{$actual=[IO.Path]::GetFullPath($candidate.MainModule.FileName)}catch{continue}
        if($actual.StartsWith($cacheRoot,[StringComparison]::OrdinalIgnoreCase)){
            if(-not$started.Contains([int]$candidate.Id)){$started.Add([int]$candidate.Id)}
            $registered=$true
        }
    }
    return $registered
}

function Get-VisionRuntimeFingerprint([string]$OllamaRoot) {
    $parts = [System.Collections.Generic.List[string]]::new()
    foreach ($path in @((Join-Path $OllamaRoot 'ollama.exe'),(Join-Path $OllamaRoot 'lib\ollama\llama-server.exe'),(Join-Path $OllamaRoot 'lib\ollama\cuda_v12\ggml-cuda.dll'),(Join-Path $OllamaRoot 'lib\ollama\cuda_v12\cublasLt64_12.dll'))) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return '' }
        $item = Get-Item -LiteralPath $path
        $parts.Add("$($item.Name):$($item.Length):$($item.LastWriteTimeUtc.Ticks)")
    }
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes(($parts -join '|'))
        return ([BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').Substring(0,16).ToLowerInvariant()
    } finally { $sha.Dispose() }
}

function Get-LocalVisionGpuRuntime([string]$SourceRoot,[System.Collections.Generic.List[string]]$Lines) {
    if (-not (Get-Command 'nvidia-smi.exe' -ErrorAction SilentlyContinue)) {
        Add-ReportLine $Lines 'Vision GPU cache: NVIDIA tools not found; portable CPU fallback will be used.'
        return ''
    }
    $fingerprint = Get-VisionRuntimeFingerprint $SourceRoot
    if (-not $fingerprint -or [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        Add-ReportLine $Lines 'Vision GPU cache: CUDA runtime is incomplete or LOCALAPPDATA is unavailable.'
        return ''
    }
    $cacheBase = Join-Path $env:LOCALAPPDATA 'AIMangaPortableWorkflow\OllamaCudaCache'
    try {
        New-Item -ItemType Directory -Path $cacheBase -Force | Out-Null
        $existing = @(Get-ChildItem -LiteralPath $cacheBase -Directory -Filter "$fingerprint-*" -ErrorAction SilentlyContinue | Where-Object {
            (Test-Path -LiteralPath (Join-Path $_.FullName '.ready') -PathType Leaf) -and
            (Test-Path -LiteralPath (Join-Path $_.FullName 'ollama.exe') -PathType Leaf) -and
            (Test-Path -LiteralPath (Join-Path $_.FullName 'lib\ollama\cuda_v12\ggml-cuda.dll') -PathType Leaf)
        } | Sort-Object LastWriteTime -Descending)
        if ($existing.Count) {
            Add-ReportLine $Lines "Vision GPU cache: ready at $($existing[0].FullName)."
            return $existing[0].FullName
        }
        $destination = Join-Path $cacheBase ("$fingerprint-"+[guid]::NewGuid().ToString('N'))
        $destinationLib = Join-Path $destination 'lib\ollama'
        New-Item -ItemType Directory -Path $destinationLib -Force | Out-Null
        $copy = [Diagnostics.Stopwatch]::StartNew()
        Copy-Item -LiteralPath (Join-Path $SourceRoot 'ollama.exe') -Destination $destination
        Get-ChildItem -LiteralPath (Join-Path $SourceRoot 'lib\ollama') -File | Copy-Item -Destination $destinationLib
        Copy-Item -LiteralPath (Join-Path $SourceRoot 'lib\ollama\cuda_v12') -Destination $destinationLib -Recurse
        [IO.File]::WriteAllText((Join-Path $destination '.ready'),$fingerprint,(New-Object Text.UTF8Encoding($false)))
        $copy.Stop()
        Add-ReportLine $Lines "Vision GPU cache: created in $([math]::Round($copy.Elapsed.TotalSeconds,1)) s at $destination. Models remain on the portable drive."
        return $destination
    } catch {
        Add-ReportLine $Lines "Vision GPU cache failed: $($_.Exception.Message); portable CPU fallback will be used."
        return ''
    }
}

function Test-PortableTextGpu {
    $vulkan = Join-Path $runtime 'llama.cpp\ggml-vulkan.dll'
    if (-not (Test-Path -LiteralPath $vulkan -PathType Leaf)) { return $false }
    try {
        $names = @(& nvidia-smi --query-gpu=name --format=csv,noheader 2>$null)
        return @($names | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) }).Count -gt 0
    } catch { return $false }
}

function Start-PortableTextService([System.Collections.Generic.List[string]]$Lines) {
    $exe = Join-Path $runtime 'llama.cpp\llama-server.exe'
    $model = Join-Path $root '本地模型\Qwen3.5-4B-q6_k_m.gguf'
    if (Test-Http 'http://127.0.0.1:11435/health') {
        $adopted = Register-ExistingPortableService 'llama-server' $exe
        Add-ReportLine $Lines $(if ($adopted) { 'Text service: ready; existing portable process was adopted for cleanup.' } else { 'Text service: ready on 11435.' })
        return
    }
    if (Test-TcpPort 11435) {
        [void](Register-ExistingPortableService 'llama-server' $exe)
        Add-ReportLine $Lines 'Text service: port 11435 is occupied; no duplicate process was started.'
        return
    }
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { Add-ReportLine $Lines "Text runtime missing: $exe"; return }
    if (-not (Test-Path -LiteralPath $model -PathType Leaf)) { Add-ReportLine $Lines "Text model missing: $model"; return }
    $out = Join-Path $logs 'text.stdout.log'
    $err = Join-Path $logs 'text.stderr.log'
    $useGpu = Test-PortableTextGpu
    $backendArguments = $(if ($useGpu) {
        @('-ngl', '99', '-np', '1', '-fa', 'on', '-c', '8192', '-b', '1024', '-ub', '512')
    } else {
        @('-ngl', '0', '-np', '1', '-c', '8192', '-b', '512', '-ub', '512')
    })
    $loadMode=Get-PortableTextLoadMode -ModelPath $model
    $argumentParts = @('-m', ('"{0}"' -f $model), '--host', '127.0.0.1', '--port', '11435') + @($backendArguments) + @('--jinja', '--no-webui', '--reasoning', 'off', '--load-mode', $loadMode)
    $arguments = $argumentParts -join ' '
    $process = Start-Process -FilePath $exe -ArgumentList $arguments -WorkingDirectory (Split-Path $exe -Parent) -WindowStyle Hidden -RedirectStandardOutput $out -RedirectStandardError $err -PassThru
    $started.Add($process.Id)
    Add-ReportLine $Lines "Text service: starting in background (PID $($process.Id), backend=$(if($useGpu){'Vulkan GPU'}else{'CPU fallback'}))."
}

function Start-PortableVisionService([System.Collections.Generic.List[string]]$Lines) {
    if ($NoVision) { Add-ReportLine $Lines 'Vision service: disabled for this launch.'; return }
    $visionRoot = Join-Path $runtime '视觉模型'
    $sourceRoot = Join-Path $visionRoot 'Ollama'
    $exe = Join-Path $sourceRoot 'ollama.exe'
    $models = Join-Path $visionRoot 'OllamaModels'
    if (Test-Http 'http://127.0.0.1:11434/api/version') {
        $adopted = Register-ExistingPortableService 'ollama' $exe
        if(-not$adopted){$adopted=Register-ExistingCachedVisionService}
        Add-ReportLine $Lines $(if ($adopted) { 'Vision service: ready; existing portable process was adopted for cleanup.' } else { 'Vision service: ready on 11434.' })
        return
    }
    if (Test-TcpPort 11434) {
        $adopted=Register-ExistingPortableService 'ollama' $exe
        if(-not$adopted){[void](Register-ExistingCachedVisionService)}
        Add-ReportLine $Lines 'Vision service: port 11434 is occupied; no duplicate process was started.'
        return
    }
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { Add-ReportLine $Lines "Vision runtime missing: $exe"; return }
    if (-not (Test-Path -LiteralPath $models -PathType Container)) { Add-ReportLine $Lines "Vision models missing: $models"; return }
    $env:OLLAMA_MODELS = $models
    $env:OLLAMA_HOST = '127.0.0.1:11434'
    $env:OLLAMA_NO_CLOUD = '1'
    $env:OLLAMA_KEEP_ALIVE = '15m'
    $env:OLLAMA_MAX_LOADED_MODELS = '1'
    $env:OLLAMA_NUM_PARALLEL = '1'
    $gpuRuntime = Get-LocalVisionGpuRuntime $sourceRoot $Lines
    $usingGpuCache = -not [string]::IsNullOrWhiteSpace($gpuRuntime)
    if($usingGpuCache){
        $exe = Join-Path $gpuRuntime 'ollama.exe'
        $env:OLLAMA_LLM_LIBRARY = 'cuda_v12'
    }else{
        $env:OLLAMA_LLM_LIBRARY = 'cpu_avx2'
    }
    $out = Join-Path $logs 'vision.stdout.log'
    $err = Join-Path $logs 'vision.stderr.log'
    Add-ReportLine $Lines 'Vision service: OLLAMA_NO_CLOUD=1; cloud features disabled for this portable process.'
    $process = Start-Process -FilePath $exe -ArgumentList 'serve' -WorkingDirectory (Split-Path $exe -Parent) -WindowStyle Hidden -RedirectStandardOutput $out -RedirectStandardError $err -PassThru
    $started.Add($process.Id)
    if($usingGpuCache){
        Add-ReportLine $Lines "Vision service: starting with local CUDA 12 runtime cache (PID $($process.Id)); models remain on portable drive."
        Add-ReportLine $Lines 'Vision model: service ready; model will load only when AI recognition starts.'
    }else{
        Add-ReportLine $Lines "Vision service: starting with portable CPU fallback (PID $($process.Id))."
    }
}

function Stop-StartedServices {
    foreach ($idToStop in $started) {
        $process = Get-Process -Id $idToStop -ErrorAction SilentlyContinue
        if ($process) {
            try {
                Stop-WorkbenchOwnedProcessTree -RootProcess $process
            } catch {
                Add-ReportLine $lines "Owned service cleanup failed (PID $idToStop): $($_.Exception.Message)"
            }
        }
    }
}

New-Item -ItemType Directory -Path $logs, $stateDir, $projects -Force | Out-Null
$lines = [System.Collections.Generic.List[string]]::new()
Add-ReportLine $lines "Portable root: $root"
Add-ReportLine $lines "Current drive: $([IO.Path]::GetPathRoot($root))"
Add-ReportLine $lines "Windows: $([Environment]::OSVersion.VersionString)"

if($LibraryOnly){return}

if (-not $SelfTest) {
    $mutex = New-Object Threading.Mutex($false, 'Local\AiMangaPortableWorkflow')
    try { $ownsMutex = $mutex.WaitOne(0, $false) } catch [Threading.AbandonedMutexException] { $ownsMutex = $true }
    if (-not $ownsMutex) {
        Add-Type -AssemblyName System.Windows.Forms
        $notice = New-Object Windows.Forms.Form
        $notice.TopMost = $true
        $notice.ShowInTaskbar = $false
        $notice.StartPosition = 'CenterScreen'
        $notice.Opacity = 0
        $notice.Show()
        [Windows.Forms.MessageBox]::Show($notice, 'AI漫剧便携工作流已经打开，请切换到任务栏中的工作台窗口。', 'AI漫剧便携工作流', 'OK', 'Information') | Out-Null
        $notice.Close()
        $notice.Dispose()
        $mutex.Dispose()
        exit 0
    }
}

try {
    if ($SelfTest) {
        $checks=@(Get-PortableSelfTestChecks -ProjectRoot $root)
        foreach($check in $checks){Add-ReportLine $lines "$($check.Name): $($check.Exists)"}
        $missing=@($checks|Where-Object{-not $_.Exists})
        if($missing.Count){throw ('Portable self-test found missing required files: '+(($missing|ForEach-Object{$_.RelativePath}) -join '; '))}
        $systemPowerShell=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $selfTestProcess = Start-Process -FilePath $systemPowerShell -ArgumentList @('-NoLogo','-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $wpfApp),'-SelfTest','-NoModelStart','-SkipRecoveryPrompt') -Wait -PassThru -WindowStyle Hidden
        if ($selfTestProcess.ExitCode -ne 0) { throw "WPF application self-test failed with exit code $($selfTestProcess.ExitCode)." }
        Add-ReportLine $lines 'WPF application self-test: passed.'
        Add-ReportLine $lines 'Portable self-test: passed (required paths and WPF load only; model inference was not tested).'
        [IO.File]::WriteAllLines($report, $lines, (New-Object Text.UTF8Encoding($true)))
        $lines
        exit 0
    }

    if (-not (Test-Path -LiteralPath $app -PathType Leaf)) { throw "Legacy application missing: $app" }

    $guiArguments = @('-NoLogo','-NoProfile','-STA','-WindowStyle','Hidden','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $app))
    if ($NoVision) { $guiArguments += '-NoVision' }
    $guiProcess = Start-Process -FilePath 'powershell.exe' -ArgumentList $guiArguments -WindowStyle Hidden -PassThru
    Add-ReportLine $lines "Interface: opened before model startup (PID $($guiProcess.Id))."
    [IO.File]::WriteAllLines($report, $lines, (New-Object Text.UTF8Encoding($true)))
    Start-PortableTextService $lines
    Start-PortableVisionService $lines
    [IO.File]::WriteAllLines($report, $lines, (New-Object Text.UTF8Encoding($true)))
    [void]$guiProcess.WaitForExit()
    if ($guiProcess.ExitCode -ne 0) { throw "Application exited with code $($guiProcess.ExitCode)." }
} catch {
    if ($guiProcess -and -not $guiProcess.HasExited) {
        [void]$guiProcess.CloseMainWindow()
        if (-not $guiProcess.WaitForExit(3000)) { Stop-Process -Id $guiProcess.Id -Force -ErrorAction SilentlyContinue }
    }
    Add-ReportLine $lines "Launcher error: $($_.Exception.Message)"
    [IO.File]::WriteAllLines($report, $lines, (New-Object Text.UTF8Encoding($true)))
    $details = @(
        "Time: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')",
        "Error: $($_.Exception.Message)",
        "Location: $($_.InvocationInfo.PositionMessage)"
    ) -join [Environment]::NewLine
    [IO.File]::WriteAllText($errorLog, $details, (New-Object Text.UTF8Encoding($true)))
    if($SelfTest){
        $lines
        [Console]::Error.WriteLine("Portable self-test failed. See status report and log: $errorLog")
    }else{
        Add-Type -AssemblyName System.Windows.Forms
        [Windows.Forms.MessageBox]::Show("Portable workflow failed to start.`r`n`r`n$($_.Exception.Message)`r`n`r`nLog: $errorLog", 'Startup failed', 'OK', 'Error') | Out-Null
    }
    exit 1
} finally {
    if (-not $SelfTest) {
        Stop-StartedServices
        Add-ReportLine $lines 'Workflow closed; services started by this launcher were stopped.'
        try { [IO.File]::WriteAllLines($report, $lines, (New-Object Text.UTF8Encoding($true))) } catch {}
    }
    if ($ownsMutex -and $mutex) { $mutex.ReleaseMutex() }
    if ($mutex) { $mutex.Dispose() }
}
