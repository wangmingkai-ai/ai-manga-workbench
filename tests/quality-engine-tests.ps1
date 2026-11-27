$ErrorActionPreference='Stop'
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Import-Module (Join-Path $root 'quality_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'unified_state.psm1') -Force -DisableNameChecking

function Assert-True { param([bool]$Condition,[string]$Message) if(-not $Condition){throw $Message} }
function Assert-HasRule { param($Result,[string]$Code,[string]$Severity='') $items=@($Result.issues|Where-Object rule_code -eq $Code);Assert-True ($items.Count -gt 0) "缺少规则：$Code";if($Severity){Assert-True (@($items|Where-Object severity -eq $Severity).Count -gt 0) "规则 $Code 严重级别不正确"} }

function New-TestState {
    $state=New-AIMangaProjectState -ProjectName '质量治理测试'
    $state.scenes=@([PSCustomObject]@{scene_id='EP01-SC01';name='客厅';location='客厅';time_of_day='日';environment_description='';source_text="1-1 日 内 客厅`n人物：林然`n道具：手机`n林然：知道了。`n系统音：临时救助任务已完成。`n旁白：屋里恢复安静。`n电话音：请立刻回来。`n手机屏幕显示转账成功`n林然拿起手机。";status='已提取';created_at='';updated_at='';legacy_scene_id='1-1'})
    $state.characters=@([PSCustomObject]@{character_id='CHAR-LIN';canonical_name='林然';aliases=@('小林');identity='';age_range='';gender='';appearance='短发';hairstyle='短发';clothing='蓝衣';personality='';voice='';status='已提取';created_at='';updated_at=''})
    $state.props=@([PSCustomObject]@{prop_id='PROP-PHONE';name='手机';aliases=@();description='黑色手机';owner_character_id='CHAR-LIN';importance='重要';status='已提取';created_at='';updated_at=''})
    $state.assets=@([PSCustomObject]@{asset_id='ASSET-1';asset_type='人物';file_name='林然.png';file_path='';relative_path='';analysis_result='';confidence=1;linked_entity_type='人物';linked_entity_id='CHAR-LIN';match_status='已确认';source='测试';created_at='';updated_at=''})
    $state.storyboard=[PSCustomObject]@{episode_id='EP01';episode_title='测试';summary='';scenes=@();shots=@();missing_assets=@();open_questions=@();raw_result=$null;created_at=(Get-Date).ToString('o')}
    Initialize-UnifiedProjectState $state|Out-Null
    $state.story_facts=New-StoryboardFactTable -State $state -ScriptText $state.scenes[0].source_text
    Initialize-StoryboardQualityState $state|Out-Null
    return $state
}

function New-ValidShot {
    param([string]$Id='EP01-SC01-SH001',[int]$Number=1)
    [PSCustomObject]@{
        shot_id=$Id;scene_id='EP01-SC01';shot_number=$Number;duration_seconds=4;shot_size='中景';camera_angle='平视';camera_movement='固定'
        visual_description='林然在客厅拿起手机';main_action='林然拿起手机';character_ids=@('CHAR-LIN');prop_ids=@('PROP-PHONE');asset_ids=@('ASSET-1')
        dialogue='林然：知道了。';voice_over='系统音：临时救助任务已完成。';sound_effect='衣料摩擦声';on_screen_text='转账成功';continuity_notes='手机留在林然手中'
        source_evidence='林然拿起手机。';picture='林然在客厅拿起手机';action='林然拿起手机';characters='林然';props='手机';audio='衣料摩擦声';camera='固定';start_state='手机在桌上';end_state='手机在林然手中';required_references='';risk='无';source_excerpt='林然拿起手机。'
        review_status='已确认';prompt_status='未生成';production_status='未开始';quality_status='未检查';quality_score=0;validation_issues=@();validation_checked_at='';repair_attempts=@();manual_override=$false;generation_mode='测试';model_raw_output=$null;updated_at=(Get-Date).ToString('o')
    }
}

$state=New-TestState
$facts=$state.story_facts.scenes[0]
Assert-True (@($facts.allowed_characters).Count -eq 1) '事实表出镜人物数量不正确'
Assert-True (@($facts.allowed_characters|Where-Object name -in @('系统','系统音','旁白','电话音')).Count -eq 0) '纯声音标签被纳入出镜人物'
Assert-True (@($facts.system_audio).Count -eq 1) '系统音未归入系统播报'
Assert-True (@($facts.narration).Count -eq 1) '旁白未归入声音字段'
Assert-True (@($facts.voice_over).Count -eq 1) '电话音未归入画外音'
Assert-True (@($facts.allowed_screen_text|Where-Object{$_ -eq '转账成功'}).Count -eq 1) '明确屏幕文字未进入事实表'

$valid=New-ValidShot;$state.storyboard.shots=@($valid);Initialize-StoryboardQualityState $state|Out-Null
$result=Test-StoryboardShotQuality -State $state -Shot $valid
Assert-True ($result.error_count -eq 0) ('合法镜头不应出现阻塞错误：'+(($result.issues|ConvertTo-Json -Depth 6 -Compress)))

$systemShot=New-ValidShot;$systemShot.characters='系统';$systemShot.visual_description='系统站在画面中央，屏幕显示临时救助任务已完成。';$systemShot.picture=$systemShot.visual_description;$systemShot.on_screen_text='临时救助任务已完成。';$state.storyboard.shots=@($systemShot)
$result=Test-StoryboardShotQuality -State $state -Shot $systemShot
Assert-HasRule $result 'VOICE_ONLY_AS_CHARACTER' 'error'
Assert-HasRule $result 'UNSUPPORTED_SCREEN_TEXT' 'error'

$unknown=New-ValidShot;$unknown.character_ids=@('CHAR-FABRICATED');$unknown.prop_ids=@('PROP-FAKE');$unknown.asset_ids=@('ASSET-MISSING');$state.storyboard.shots=@($unknown)
$result=Test-StoryboardShotQuality -State $state -Shot $unknown
Assert-HasRule $result 'UNKNOWN_CHARACTER' 'error';Assert-HasRule $result 'UNKNOWN_PROP' 'error';Assert-HasRule $result 'DANGLING_REFERENCE' 'error'

$badSpeaker=New-ValidShot;$badSpeaker.dialogue='陌生人：知道了。';$state.storyboard.shots=@($badSpeaker);$result=Test-StoryboardShotQuality -State $state -Shot $badSpeaker;Assert-HasRule $result 'DIALOGUE_SPEAKER_MISMATCH' 'error'
$subtitle=New-ValidShot;$subtitle.on_screen_text='知道了。';$state.storyboard.shots=@($subtitle);$result=Test-StoryboardShotQuality -State $state -Shot $subtitle;Assert-HasRule $result 'UNSUPPORTED_SCREEN_TEXT' 'error'
$badEvidence=New-ValidShot;$badEvidence.source_evidence='原文不存在的反转';$state.storyboard.shots=@($badEvidence);$result=Test-StoryboardShotQuality -State $state -Shot $badEvidence;Assert-HasRule $result 'UNSUPPORTED_STORY_FACT' 'error'
$missing=New-ValidShot;$missing.PSObject.Properties.Remove('camera_angle');$missing.duration_seconds='abc';$state.storyboard.shots=@($missing);$result=Test-StoryboardShotQuality -State $state -Shot $missing;Assert-HasRule $result 'MISSING_REQUIRED_FIELD' 'error';Assert-HasRule $result 'INVALID_DURATION' 'error';Assert-HasRule $result 'MISSING_CAMERA_FIELD' 'warning'
$badType=New-ValidShot;$badType.character_ids=42;$state.storyboard.shots=@($badType);$result=Test-StoryboardShotQuality -State $state -Shot $badType;Assert-HasRule $result 'INVALID_FIELD_TYPE' 'error'
$badScene=New-ValidShot;$badScene.scene_id='EP01-SC99';$state.storyboard.shots=@($badScene);$result=Test-StoryboardShotQuality -State $state -Shot $badScene;Assert-HasRule $result 'UNKNOWN_SCENE' 'error'

$complex=New-ValidShot;$complex.main_action='林然起身，然后拿手机，随后走出客厅，并且下楼，再进入街道';$complex.visual_description='气氛非常压抑';$complex.camera_movement='固定并推拉摇移';$complex.duration_seconds=2;$state.storyboard.shots=@($complex);$result=Test-StoryboardShotQuality -State $state -Shot $complex
Assert-HasRule $result 'MULTI_ACTION_SHOT' 'warning';Assert-HasRule $result 'ACTION_DURATION_MISMATCH' 'warning';Assert-HasRule $result 'CONFLICTING_CAMERA_MOVEMENT' 'warning';Assert-HasRule $result 'ABSTRACT_VISUAL_DESCRIPTION' 'warning'
$long=New-ValidShot;$long.visual_description=('林然站在客厅。'*80);$state.storyboard.shots=@($long);$result=Test-StoryboardShotQuality -State $state -Shot $long;Assert-HasRule $result 'LONG_VISUAL_DESCRIPTION' 'warning'
$infoShot=New-ValidShot;$infoShot.continuity_notes='';$state.storyboard.shots=@($infoShot);$result=Test-StoryboardShotQuality -State $state -Shot $infoShot;Assert-HasRule $result 'CONTINUITY_NOTE_RECOMMENDED' 'info';Assert-True ($result.error_count -eq 0 -and $result.warning_count -eq 0) '提示级问题不应阻塞流程'
$clothing=New-ValidShot;$clothing.visual_description='林然穿红衣拿起手机';$state.storyboard.shots=@($clothing);$result=Test-StoryboardShotQuality -State $state -Shot $clothing;Assert-HasRule $result 'CHARACTER_SETTING_CONFLICT' 'warning'
$spatial=New-ValidShot;$spatial.visual_description='林然站在那里，手机在身旁';$state.storyboard.shots=@($spatial);$result=Test-StoryboardShotQuality -State $state -Shot $spatial;Assert-HasRule $result 'UNCLEAR_SPATIAL_RELATION' 'warning'
$crowd=New-ValidShot;$crowd.character_ids=@('CHAR-LIN','C2','C3','C4','C5','C6');$state.storyboard.shots=@($crowd);$result=Test-StoryboardShotQuality -State $state -Shot $crowd;Assert-HasRule $result 'TOO_MANY_CHARACTERS' 'warning'

$dup1=New-ValidShot -Id 'DUP' -Number 1;$dup2=New-ValidShot -Id 'DUP' -Number 1;$state.storyboard.shots=@($dup1,$dup2);Initialize-StoryboardQualityState $state|Out-Null;$all=Test-AllStoryboardQuality $state
Assert-True (@($state.validation_issues|Where-Object rule_code -eq 'DUPLICATE_SHOT_ID').Count -gt 0) '重复镜头ID未拦截'
Assert-True (@($state.validation_issues|Where-Object rule_code -eq 'DUPLICATE_SHOT_NUMBER').Count -gt 0) '重复镜头序号未拦截'
$gap1=New-ValidShot -Id 'S1' -Number 1;$gap2=New-ValidShot -Id 'S2' -Number 3;$state.storyboard.shots=@($gap1,$gap2);$null=Test-AllStoryboardQuality $state;Assert-True (@($state.validation_issues|Where-Object rule_code -eq 'SHOT_NUMBER_GAP').Count -gt 0) '镜头序号断裂未拦截'

$warning=New-ValidShot;$warning.camera_angle='';$state.storyboard.shots=@($warning);$null=Test-StoryboardShotQuality $state $warning;Assert-True ($warning.quality_status -eq '存在警告') '警告状态不正确';Confirm-StoryboardWarnings $state $warning|Out-Null;Assert-True ($warning.quality_status -eq '人工确认通过' -and $warning.manual_override) '人工确认警告未记录';Assert-True ((Test-StoryboardPromptGate $state $warning).allowed) '人工确认后门禁未放行'
$blocking=New-ValidShot;$blocking.character_ids=@('UNKNOWN');$state.storyboard.shots=@($blocking);$null=Test-StoryboardShotQuality $state $blocking;Assert-True (-not (Test-StoryboardPromptGate $state $blocking).allowed) '阻塞错误被错误放行'
$blocking.character_ids=@('CHAR-LIN');$rechecked=Test-StoryboardShotQuality $state $blocking;Assert-True ($rechecked.error_count -eq 0 -and $blocking.quality_status -eq '检查通过') '局部重新检查没有更新状态'

$state.prompts=@([PSCustomObject]@{shot_id=$blocking.shot_id;status='可用';invalidation_reasons=@()});$state.production_rows=@([PSCustomObject]@{shot_id=$blocking.shot_id;prompt_status='可用'});Reset-StoryboardShotQuality $state $blocking '测试修改'|Out-Null
Assert-True ($state.prompts[0].status -eq '需重新生成' -and $state.production_rows[0].prompt_status -eq '需重新生成') '人工修改后旧提示词未局部失效'

$repair=New-ValidShot;$repair.character_ids=@('UNKNOWN');$state.storyboard.shots=@($repair);Initialize-StoryboardQualityState $state|Out-Null
$fakeInvoker={param($prompt,$model) $copy=$repair|ConvertTo-Json -Depth 20|ConvertFrom-Json;return $copy}
$repairResult=Invoke-StoryboardShotRepair -State $state -Shot $repair -ModelInvoker $fakeInvoker -MaxAttempts 2
Assert-True (-not $repairResult.success -and $repairResult.attempts_used -eq 2 -and $repair.quality_status -eq '自动修复失败') '最多2次修复限制或失败状态不正确'
$regenerate=New-ValidShot;$state.storyboard.shots=@($regenerate);Initialize-StoryboardQualityState $state|Out-Null
$regenerateInvoker={param($prompt,$model) return ($regenerate|ConvertTo-Json -Depth 20|ConvertFrom-Json)}
$regenerated=Invoke-StoryboardShotRepair -State $state -Shot $regenerate -ModelInvoker $regenerateInvoker -MaxAttempts 2 -ForceRegenerate
Assert-True ($regenerated.success -and $regenerated.attempts_used -eq 1 -and $regenerate.generation_mode -eq 'AI定向修复') '只重新生成当前镜头流程失败'

$tmp=Join-Path ([IO.Path]::GetTempPath()) ('ai-manga-quality-'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($tmp)|Out-Null
try{
    foreach($version in @('1.0','1.1','1.2')){
        $legacy=[PSCustomObject]@{schema_version=$version;project_name='旧项目';storyboard=[PSCustomObject]@{shots=@(New-ValidShot);scenes=@();missing_assets=@();open_questions=@()}}
        $migrated=ConvertTo-AIMangaProjectState $legacy
        Assert-True ($migrated.schema_version -eq '1.3' -and $migrated.storyboard.shots[0].quality_status) "旧版 $version 迁移失败"
    }
    $saveState=New-TestState;$saveShot=New-ValidShot;$saveState.storyboard.shots=@($saveShot);Initialize-StoryboardQualityState $saveState|Out-Null;$null=Test-StoryboardShotQuality $saveState $saveShot
    $saveShot.repair_attempts=@([PSCustomObject]@{attempt_number=1;status='passed'});$path=Join-Path $tmp 'quality.aimanju.json';$null=Save-AIMangaProjectFile -State $saveState -Path $path -ProjectRoot $root;$loaded=Read-AIMangaProjectFile -Path $path -ProjectRoot $root
    Assert-True ($loaded.State.schema_version -eq '1.3' -and $loaded.State.storyboard.shots[0].quality_status -and @($loaded.State.storyboard.shots[0].repair_attempts).Count -eq 1) '质量记录保存关闭恢复失败'
}finally{if(Test-Path -LiteralPath $tmp){[IO.Directory]::Delete($tmp,$true)}}

Write-Output 'QUALITY_ENGINE_TESTS_OK'
