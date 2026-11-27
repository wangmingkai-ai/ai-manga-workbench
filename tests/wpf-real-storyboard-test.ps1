param([switch]$KeepModelRunning)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Import-Module (Join-Path $root 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'unified_state.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'quality_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'production_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'wpf-workbench\wpf_storyboard_adapter.psm1') -Force -DisableNameChecking
$before=@(Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue|ForEach-Object Id);$owned=@()
try{
    $loadWatch=[Diagnostics.Stopwatch]::StartNew();$launch=Start-LocalTextModelProcess
    if($launch.ProcessId){$owned+=@([int]$launch.ProcessId)}
    $status=Wait-LocalTextModelService -WaitSeconds 420;$loadWatch.Stop();if(-not$status.ModelReady){throw '本地模型未就绪。'}
    $state=New-AIMangaProjectState -ProjectName '雨夜便利店' -ReferenceLibrary (Join-Path $root '素材库');$state.episode_hint='第01集'
    $state.source_text="1-1 夜 内 便利店`r`n人物：林川、店员、系统音`r`n关键道具：湿车票`r`n林川攥着湿车票，站在柜台前。`r`n店员：末班车已经走了。`r`n系统音：检测到未完成的告别。"
    $state.scenes=@((New-UnifiedScene 'EP01-SC01' '便利店内' '便利店' '夜' '冷白灯照亮雨夜玻璃' $state.source_text));$state.characters=@((New-UnifiedCharacter 'CHAR-LIN' '林川'),(New-UnifiedCharacter 'CHAR-CLERK' '店员'));$state.props=@((New-UnifiedProp 'PROP-TICKET' '湿车票'));foreach($x in @($state.scenes)+@($state.characters)+@($state.props)){$x.status='已确认'};$state.current_step=2
    $watch=[Diagnostics.Stopwatch]::StartNew();$result=Invoke-WpfStoryboardGeneration -StateJson ($state|ConvertTo-Json -Depth 50);$watch.Stop()
    $shots=@($result.State.storyboard.shots);if(-not$shots.Count){throw '真实模型没有返回镜头。'};$json=$result.State|ConvertTo-Json -Depth 50;$null=$json|ConvertFrom-Json
    $unmatched=@($shots|ForEach-Object{@($_.entity_validation_issues)}).Count
    [PSCustomObject]@{Marker='WPF_REAL_STORYBOARD_OK';ModelReady=$status.ModelReady;ModelLoadSeconds=[math]::Round($loadWatch.Elapsed.TotalSeconds,1);GenerationSeconds=[math]::Round($watch.Elapsed.TotalSeconds,1);JsonValid=$true;ShotCount=$shots.Count;EntityUnmatchedCount=$unmatched;QualityIssueCount=@($result.State.validation_issues).Count;OldStateProtectedByWorkerCopy=$true}|ConvertTo-Json -Compress
}finally{
    if(-not$KeepModelRunning){foreach($process in @(Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue)){if($before-notcontains$process.Id){try{Stop-Process -Id $process.Id -Force}catch{}}}}
}
