$ErrorActionPreference='Stop'
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Import-Module (Join-Path $root 'production_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'quality_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'unified_state.psm1') -Force -DisableNameChecking

function Get-TestTextProcessIds {
    return @(Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue|ForEach-Object{[int]$_.Id})
}

$before=@(Get-TestTextProcessIds)
$report=[ordered]@{model='qwen3.5-local:4b';model_start_seconds=0;first_generation_seconds=0;first_response_valid_json=$false;shot_count=0;first_error_count=0;first_warning_count=0;repair_attempt_count=0;final_error_count=0;final_warning_count=0;needs_manual_work=$true;qualified_prompt_generated=$false;prompt_used_fallback=$false;failure=''}
try{
    $source=@"
第1集《质量测试》
1-1 日 内 客厅
人物：林澈
关键道具：手机
林澈拿起桌上的手机。
林澈：我知道了。
系统音：临时救助任务已完成。
手机屏幕显示“转账成功”。
林澈把手机放回桌面。
"@
    $state=New-AIMangaProjectState -ProjectName '真实模型质量短测'
    $state.source_text=$source
    $state.scenes=@([PSCustomObject]@{scene_id='EP01-SC01';name='客厅';location='客厅';time_of_day='日';environment_description='普通客厅';source_text=$source;status='已提取';created_at='';updated_at='';legacy_scene_id='1-1'})
    $state.characters=@([PSCustomObject]@{character_id='CHAR-LINCHE';canonical_name='林澈';aliases=@();identity='';age_range='青年';gender='';appearance='短发';hairstyle='短发';clothing='蓝色家居服';personality='';voice='';status='已提取';created_at='';updated_at=''})
    $state.props=@([PSCustomObject]@{prop_id='PROP-PHONE';name='手机';aliases=@();description='黑色手机';owner_character_id='CHAR-LINCHE';importance='重要';status='已提取';created_at='';updated_at=''})
    Initialize-UnifiedProjectState $state|Out-Null
    $state.story_facts=New-StoryboardFactTable -State $state -ScriptText $source

    $watch=[Diagnostics.Stopwatch]::StartNew();$status=Start-LocalTextModelService -Model 'qwen3.5-local:4b';$watch.Stop();$report.model_start_seconds=[math]::Round($watch.Elapsed.TotalSeconds,2)
    if(-not $status.ModelReady){throw '真实文本模型未就绪。'}
    $watch.Restart();$board=Invoke-StoryboardDraft -ScriptText $source -ProjectName $state.project_name -EpisodeHint 'EP01' -Model 'qwen3.5-local:4b' -FactTable $state.story_facts;$watch.Stop()
    $report.first_generation_seconds=[math]::Round($watch.Elapsed.TotalSeconds,2);$report.first_response_valid_json=($null -ne $board -and @($board.shots).Count -gt 0);$report.shot_count=@($board.shots).Count
    $state.storyboard=$board;Initialize-UnifiedProjectState $state|Out-Null;Initialize-StoryboardQualityState $state|Out-Null
    $first=Test-AllStoryboardQuality $state;$report.first_error_count=$first.error_count;$report.first_warning_count=$first.warning_count
    $invoker={param($prompt,$model) Invoke-LocalJsonChat -Prompt $prompt -Model $model -Predict 1800 -Think $false}
    foreach($shot in @($state.storyboard.shots|Where-Object quality_status -eq '阻塞错误'|Select-Object -First 1)){
        $repair=Invoke-StoryboardShotRepair -State $state -Shot $shot -ModelInvoker $invoker -Model 'qwen3.5-local:4b' -MaxAttempts 2
        $report.repair_attempt_count+=@($shot.repair_attempts).Count
    }
    $final=Test-AllStoryboardQuality $state;$report.final_error_count=$final.error_count;$report.final_warning_count=$final.warning_count;$report.needs_manual_work=($final.error_count -gt 0 -or $final.warning_count -gt 0)
    $candidate=@($state.storyboard.shots|Where-Object quality_status -eq '检查通过'|Select-Object -First 1)
    if($candidate.Count){
        $candidate[0].review_status='已确认'
        $prompt=Invoke-SeedancePromptDraft -Shot $candidate[0] -Surface '即梦' -Model 'qwen3.5-local:4b'
        $report.prompt_used_fallback=[bool]$prompt.fallback_used
        $report.qualified_prompt_generated=(-not $prompt.fallback_used -and [string]$prompt.prompt_en)
    }
}catch{$report.failure=$_.Exception.Message}
finally{
    $after=@(Get-TestTextProcessIds);foreach($processId in @($after|Where-Object{$before -notcontains $_})){try{Stop-Process -Id $processId -Force -ErrorAction Stop}catch{}}
}
$reportObject=[PSCustomObject]$report
$reportObject|ConvertTo-Json -Depth 10
if($report.failure){exit 1}
