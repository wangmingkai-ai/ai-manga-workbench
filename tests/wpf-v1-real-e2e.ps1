[CmdletBinding()]
param([string]$ProjectRoot='',[string]$EvidencePath='')
$ErrorActionPreference='Stop'
if(-not$ProjectRoot){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
if(-not$EvidencePath){$EvidencePath=Join-Path ([IO.Path]::GetTempPath()) ('aimanga-v1-e2e-'+[guid]::NewGuid().ToString('N')+'.json')}
Import-Module (Join-Path $ProjectRoot 'production_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $ProjectRoot 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $ProjectRoot 'unified_state.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $ProjectRoot 'quality_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $ProjectRoot 'wpf-workbench\wpf_story_analysis.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $ProjectRoot 'wpf-workbench\wpf_storyboard_adapter.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $ProjectRoot 'wpf-workbench\wpf_quality_adapter.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $ProjectRoot 'wpf-workbench\wpf_production_adapter.psm1') -Force -DisableNameChecking

$before=@(Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue|ForEach-Object{[int]$_.Id})
$temp=Join-Path ([IO.Path]::GetTempPath()) ('aimanga-v1-real-e2e-'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($temp)|Out-Null
$record=[ordered]@{result='STARTED';cold_start=($before.Count-eq0);model_start_seconds=0;analysis_seconds=0;storyboard_seconds=0;prompt_seconds=@();scene_count=0;character_count=0;prop_count=0;shot_count=0;model_prompt_attempts=0;ai_prompt_count=0;fallback_count=0;manual_edit=$false;localized_invalidation=$false;regenerated_stale=$false;package_files=0;save_restore=$false;project_file='';package_root=''}
function Save-E2eRecord {param([string]$Stage,[string]$Error='');$record.stage=$Stage;if($Error){$record.error=$Error};[IO.File]::WriteAllText($EvidencePath,($record|ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($true))}
Save-E2eRecord 'STARTED'
try{
    $modelWatch=[Diagnostics.Stopwatch]::StartNew();$status=Start-LocalTextModelService -Model 'qwen3.5-local:4b';$modelWatch.Stop();if(-not$status.ModelReady){throw '文本模型未就绪。'};$record.model_start_seconds=[math]::Round($modelWatch.Elapsed.TotalSeconds,1);Save-E2eRecord 'MODEL_READY'
    $state=New-AIMangaProjectState -ProjectName 'v1真实闭环测试' -ReferenceLibrary (Join-Path $ProjectRoot '素材库');$state.episode_hint='EP01'
    $state.source_text="第1集《雨夜车票》`r`n1-1 夜 内 便利店`r`n人物：林川、店员`r`n关键道具：湿车票`r`n林川攥着湿车票站在柜台前。`r`n店员：末班车已经走了。`r`n1-2 夜 外 便利店门口`r`n人物：林川`r`n关键道具：湿车票`r`n林川走到雨棚下，低头看着车票。`r`n旁白：雨仍在下。"
    $analysisWatch=[Diagnostics.Stopwatch]::StartNew();$analysis=Invoke-WpfStoryAnalysis -StateJson ($state|ConvertTo-Json -Depth 60) -ReferenceRoot (Join-Path $ProjectRoot '素材库') -Model 'qwen3.5-local:4b' -MergeMode Replace;$analysisWatch.Stop();$state=$analysis.State;$record.analysis_seconds=[math]::Round($analysisWatch.Elapsed.TotalSeconds,1);$record.scene_count=@($state.scenes).Count;$record.character_count=@($state.characters).Count;$record.prop_count=@($state.props).Count;Save-E2eRecord 'ANALYSIS_COMPLETE'
    foreach($entity in @($state.scenes)+@($state.characters)+@($state.props)){$entity.status='已确认'}
    $boardWatch=[Diagnostics.Stopwatch]::StartNew();$board=Invoke-WpfStoryboardGeneration -StateJson ($state|ConvertTo-Json -Depth 60) -Model 'qwen3.5-local:4b';$boardWatch.Stop();$state=$board.State;$record.storyboard_seconds=[math]::Round($boardWatch.Elapsed.TotalSeconds,1);$record.shot_count=@($state.storyboard.shots).Count;if($record.shot_count-lt3){throw '真实分镜少于3个镜头。'};Save-E2eRecord 'STORYBOARD_COMPLETE'
    foreach($shot in @($state.storyboard.shots)){if($shot.quality_status-eq'存在警告'){Confirm-StoryboardWarnings $state $shot|Out-Null}}
    foreach($blocked in @($state.storyboard.shots|Where-Object{-not(Test-WpfPromptGate $state $_).allowed-and$_.quality_status-ne'存在警告'})){$repair=Invoke-WpfShotRepairWorker -StateJson ($state|ConvertTo-Json -Depth 60) -ShotId $blocked.shot_id -Model 'qwen3.5-local:4b';$state=$repair.State}
    foreach($shot in @($state.storyboard.shots)){if($shot.quality_status-eq'存在警告'){Confirm-StoryboardWarnings $state $shot|Out-Null}}
    $eligible=@($state.storyboard.shots|Where-Object{(Test-WpfPromptGate $state $_).allowed}|Select-Object -First 3);if($eligible.Count-lt3){throw "通过质量门禁的真实镜头不足3个；总镜头 $($record.shot_count)。"}
    Initialize-WpfProductionWorkflowState $state|Out-Null
    foreach($shot in $eligible){$watch=[Diagnostics.Stopwatch]::StartNew();$payload=Invoke-WpfPromptGenerationWorker -ProjectRoot $ProjectRoot -StateJson ($state|ConvertTo-Json -Depth 60) -ShotId $shot.shot_id -Model 'qwen3.5-local:4b';$watch.Stop();$record.model_prompt_attempts++;$record.prompt_seconds+=@([math]::Round($watch.Elapsed.TotalSeconds,1));if(-not$payload.Success){throw "提示词生成失败：$($payload.Error)"};$prompt=Set-WpfPromptGenerationResult $state $payload;if($prompt.fallback_used){$record.fallback_count++}elseif($prompt.generation_method-eq'AI真实生成'){$record.ai_prompt_count++};Save-E2eRecord "PROMPT_$($record.model_prompt_attempts)_COMPLETE"}
    if(($record.ai_prompt_count+$record.fallback_count)-ne3){throw '提示词生成方式没有被准确分类。'}
    $first=$eligible[0];$prompt=@(Get-WpfPromptForShot $state $first.shot_id)[0];Set-WpfPromptManualEdit $state $first.shot_id ($prompt.prompt_text+"`r`n人工补充：保持湿车票在右手。")|Out-Null;$record.manual_edit=$true
    $characterId=@($first.character_ids|Select-Object -First 1);if($characterId.Count){Set-DependentPromptsStale $state 'Character' $characterId[0] '真实闭环测试：人物设定变化'|Out-Null;$correct=$true;foreach($candidate in $eligible){$candidatePrompt=@(Get-WpfPromptForShot $state $candidate.shot_id)[0];$shouldStale=@($candidate.character_ids)-contains$characterId[0];if($shouldStale-ne($candidatePrompt.status-eq'需重新生成')){$correct=$false}};$record.localized_invalidation=$correct;$regenPayload=Invoke-WpfPromptGenerationWorker -ProjectRoot $ProjectRoot -StateJson ($state|ConvertTo-Json -Depth 60) -ShotId $first.shot_id -Model 'qwen3.5-local:4b';if(-not$regenPayload.Success){throw "失效提示词重新生成失败：$($regenPayload.Error)"};$regen=Set-WpfPromptGenerationResult $state $regenPayload;$record.regenerated_stale=($regen.status-eq'可用')}
    Set-WpfProductionRows $state @($eligible|ForEach-Object shot_id) @{image_status='待审核';video_status='未开始';edit_status='未开始';generation_count=1;tool='人工状态测试'}|Out-Null
    $assessment=Get-WpfProductionExportAssessment $state;if(-not$assessment.can_formal){throw "真实质量流程后仍有 $(@($assessment.blocked_shots).Count) 个阻塞镜头，不能生成正式生产包。"}
    $package=Invoke-WpfProductionExport $state $temp 'Formal' -ProjectRoot $ProjectRoot;Register-WpfExportResult $state $package $ProjectRoot|Out-Null;$record.package_root=$package.root;$record.package_files=@($package.files).Count
    $projectFile=Join-Path $temp 'v1真实闭环.aimanju.json';Save-AIMangaProjectFile $state $projectFile $ProjectRoot|Out-Null;$restored=(Read-AIMangaProjectFile $projectFile $ProjectRoot).State;Initialize-WpfProductionWorkflowState $restored|Out-Null;$record.project_file=$projectFile;$record.save_restore=(@($restored.prompts).Count-eq3-and@($restored.production_rows).Count-eq@($state.storyboard.shots).Count-and$null-ne$restored.last_export);$record.result='WPF_V1_REAL_E2E_OK'
    Save-E2eRecord 'COMPLETE';$record|ConvertTo-Json -Depth 12
}catch{Save-E2eRecord 'FAILED' $_.Exception.Message;throw
}finally{
    foreach($process in @(Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue)){if($before-notcontains[int]$process.Id){try{Stop-Process -Id $process.Id -Force -ErrorAction Stop}catch{}}}
    if(Test-Path -LiteralPath $temp){try{[IO.Directory]::Delete($temp,$true)}catch{}}
}
