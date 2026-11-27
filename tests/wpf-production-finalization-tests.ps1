$ErrorActionPreference='Stop'
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Import-Module (Join-Path $root 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'unified_state.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'quality_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'wpf-workbench\wpf_production_adapter.psm1') -Force -DisableNameChecking

function Assert-True {param([bool]$Value,[string]$Message);if(-not$Value){throw $Message}}
function New-TestShot {param([string]$Id,[int]$Number,[string]$SceneId,[string[]]$Characters)
    [PSCustomObject]@{shot_id=$Id;shot_number=$Number;scene_id=$SceneId;duration_seconds=5;shot_size='中景';camera_angle='平视';camera_movement='缓慢推近';visual_description="镜头$Number画面";main_action='人物抬手';character_ids=@($Characters);prop_ids=@();asset_ids=@();dialogue='';voice_over='';sound_effect='环境声';on_screen_text='';continuity_notes='动作连续';source_evidence='测试原文';review_status='已确认';prompt_status='未生成';production_status='未开始';quality_status='检查通过';quality_score=100;validation_issues=@();repair_attempts=@();updated_at=(Get-Date).ToString('o')}
}

$state=New-AIMangaProjectState -ProjectName '第六阶段测试'
$scene=New-UnifiedScene (New-StableUnifiedId 'SCENE' ($state.project_id+'|测试场景')) '测试场景';$scene.status='已确认';$state.scenes=@($scene)
$char1=New-UnifiedCharacter (New-StableUnifiedId 'CHAR' ($state.project_id+'|甲')) '甲';$char1.status='已确认';$char2=New-UnifiedCharacter (New-StableUnifiedId 'CHAR' ($state.project_id+'|乙')) '乙';$char2.status='已确认';$state.characters=@($char1,$char2)
$shot1=New-TestShot 'SHOT-001' 1 $scene.scene_id @($char1.character_id)
$shot2=New-TestShot 'SHOT-002' 2 $scene.scene_id @($char2.character_id)
$shot3=New-TestShot 'SHOT-003' 3 $scene.scene_id @($char2.character_id);$shot3.quality_status='阻塞错误';$shot3.validation_issues=@([PSCustomObject]@{severity='error';status='open';message='阻塞测试'})
$state.storyboard.shots=@($shot1,$shot2,$shot3);$state.storyboard.episode_id='EP01';$state.episode_hint='EP01'
Initialize-WpfProductionWorkflowState $state|Out-Null
Assert-True (@($state.production_rows).Count-eq3) '生产记录没有与镜头一一对应。'
$empty=New-AIMangaProjectState -ProjectName '空项目统计';$emptyStats=Get-WpfProductionStats $empty;Assert-True ($emptyStats.generation_count-eq0-and$emptyStats.failure_count-eq0) '空项目统计没有显示明确的0。'
Assert-True ((Test-WpfPromptGate $state $shot1).allowed) '合格镜头被错误阻止。'
Assert-True (-not(Test-WpfPromptGate $state $shot3).allowed) '阻塞镜头错误通过提示词门禁。'

$ai=[PSCustomObject]@{ShotId='SHOT-001';Success=$true;Blocked=$false;Result=[PSCustomObject]@{prompt_en='真实AI测试提示词';fallback_used=$false};Model='test-model';Surface='测试入口';Error=''}
$fallback=[PSCustomObject]@{ShotId='SHOT-002';Success=$true;Blocked=$false;Result=[PSCustomObject]@{prompt_en='模板降级测试提示词';fallback_used=$true;fallback_reason='测试降级'};Model='test-model';Surface='测试入口';Error=''}
Set-WpfPromptGenerationResult $state $ai|Out-Null;Set-WpfPromptGenerationResult $state $fallback|Out-Null
$p1=@(Get-WpfPromptForShot $state 'SHOT-001')[0];$p2=@(Get-WpfPromptForShot $state 'SHOT-002')[0]
Assert-True ($p1.generation_method-eq'AI真实生成'-and-not$p1.fallback_used) '真实AI状态不准确。'
Assert-True ($p2.generation_method-eq'模板降级'-and$p2.fallback_used) '模板降级状态不准确。'
Set-WpfPromptManualEdit $state 'SHOT-001' '人工修订后的提示词'|Out-Null
Assert-True ($p1.generation_method-eq'人工编辑'-and$p1.manual_edited-and@($p1.history).Count-eq1) '人工编辑或历史版本未保存。'
Confirm-WpfPromptUsable $state 'SHOT-001'|Out-Null
Assert-True ($p1.status-eq'已确认可用') '人工确认状态没有写回。'

Set-DependentPromptsStale $state 'Character' $char1.character_id '人物甲设定变化'|Out-Null
Assert-True ($p1.status-eq'需重新生成'-and$p1.prompt_text-eq'人工修订后的提示词') '受影响提示词没有局部失效或旧内容丢失。'
Assert-True ($p2.status-ne'需重新生成') '无关提示词被错误失效。'

Set-WpfProductionRows $state @('SHOT-001','SHOT-002') @{image_status='已完成';generation_count=2;failure_count=1;tool='人工测试'}|Out-Null
Set-WpfProductionRows $state @('SHOT-001') @{video_status='已完成';edit_status='已完成';current_version='v2';manual_minutes=12}|Out-Null
$stats=Get-WpfProductionStats $state
Assert-True ($stats.total-eq3-and$stats.image_done-eq2-and$stats.edit_done-eq1-and$stats.generation_count-eq4-and$stats.failure_count-eq2) '生产统计不是从真实行数据计算。'

$assessment=Get-WpfProductionExportAssessment $state
Assert-True (-not$assessment.can_formal-and@($assessment.blocked_shots).Count-eq1) '正式包质量门禁错误。'
$temp=Join-Path ([IO.Path]::GetTempPath()) ('aimanga-finalization-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temp)
try{
    $threw=$false;try{Invoke-WpfProductionExport $state $temp 'Formal'|Out-Null}catch{$threw=$true};Assert-True $threw '存在阻塞错误时仍导出了正式包。'
    $draft=Invoke-WpfProductionExport $state $temp 'Draft'
    $required=@('可编辑项目.json','分镜表.csv','生产进度.csv','缺失素材.csv','素材引用清单.csv','全部提示词.md','提示词结构化.json','质量检查报告.json','项目摘要.json','README.md','导出清单.sha256')
    foreach($name in $required){Assert-True (Test-Path -LiteralPath (Join-Path $draft.root $name) -PathType Leaf) "生产包缺少：$name"}
    Assert-True ((Split-Path -Leaf $draft.root)-match'草稿_非正式生产包') '草稿包没有明确标记为非正式。'
    $parsed=[IO.File]::ReadAllText((Join-Path $draft.root '可编辑项目.json'),[Text.Encoding]::UTF8)|ConvertFrom-Json
    Assert-True ($parsed.project_id-eq$state.project_id) '导出的项目JSON无法正确解析。'
    $shot3.quality_status='检查通过';$shot3.validation_issues=@();$formal=Invoke-WpfProductionExport $state $temp 'Formal' -Timestamp '20260914-220000'
    Assert-True ((Split-Path -Leaf $formal.root)-match'生产包'-and(Split-Path -Leaf $formal.root)-notmatch'非正式') '正式包命名不正确。'
    Assert-True (([IO.File]::ReadAllText((Join-Path $formal.root 'README.md'),[Text.Encoding]::UTF8))-match'不代表已接入任何外部') '导出说明夸大了外部平台能力。'
    $conflict=$false;try{Invoke-WpfProductionExport $state $temp 'Formal' -Timestamp '20260914-220000'|Out-Null}catch{$conflict=$_.Exception.Message-match'导出目录已存在'};Assert-True $conflict '同名生产包没有安全拒绝覆盖。'
    $occupied=Join-Path $temp '未完成_导出失败_已占用';[void][IO.Directory]::CreateDirectory($occupied);$preflight=$false;try{Invoke-WpfProductionExport $state $temp 'Draft' -WorkingDirectory $occupied -Timestamp '20260914-220001'|Out-Null}catch{$preflight=$_.Exception.Message-match'临时导出目录已存在'};Assert-True $preflight '导出未安全拒绝复用已有未完成目录。'
    $interrupted=Join-Path $temp '未完成_导出失败_中断测试';$interruptionCaught=$false;try{Invoke-WpfProductionExport $state $temp 'Draft' -WorkingDirectory $interrupted -Timestamp '20260914-220002' -TestInterruptAfterProjectFile|Out-Null}catch{$interruptionCaught=$_.Exception.Message-match'未完成目录保留'};Assert-True ($interruptionCaught-and(Test-Path -LiteralPath $interrupted -PathType Container)-and-not(Test-Path -LiteralPath (Join-Path $temp '第六阶段测试_EP01_草稿_非正式生产包_20260914-220002'))) '导出中断没有保留明确的未完成目录，或错误生成了完成包。'
    Register-WpfExportResult $state $formal $root|Out-Null
    $projectFile=Join-Path $temp '跨进程恢复.aimanju.json'
    Save-AIMangaProjectFile $state $projectFile $root|Out-Null
    $restored=(Read-AIMangaProjectFile $projectFile $root).State
    Initialize-WpfProductionWorkflowState $restored|Out-Null
    $restoredPrompt=@(Get-WpfPromptForShot $restored 'SHOT-001')[0]
    Assert-True ($restoredPrompt.prompt_text-eq'人工修订后的提示词'-and@($restoredPrompt.history).Count-eq1) '提示词或历史版本没有跨进程恢复。'
    Assert-True (@($restored.production_rows).Count-eq3-and$restored.production_rows[0].current_version-eq'v2') '生产状态没有跨进程恢复。'
    Assert-True ($null-ne$restored.last_export-and@($restored.export_history).Count-eq1) '最近导出记录没有跨进程恢复。'
    $beforeCount=@($restored.prompts).Count;Set-WpfPromptCancelled $restored 'SHOT-003'|Out-Null
    $cancelled=@(Get-WpfPromptForShot $restored 'SHOT-003')[0]
    Assert-True (@($restored.prompts).Count-eq($beforeCount+1)-and$restored.prompts[0].prompt_text-and$cancelled.status-eq'已取消') '取消任务没有留下明确状态，或破坏了已完成提示词。'
    $oldText=$restoredPrompt.prompt_text;$oldStatus=$restoredPrompt.status;Set-WpfPromptCancelled $restored 'SHOT-001'|Out-Null
    Assert-True ($restoredPrompt.prompt_text-eq$oldText-and$restoredPrompt.status-eq$oldStatus) '取消重新生成时破坏了上一版有效提示词。'
}finally{if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Recurse -Force}}

'WPF_PRODUCTION_FINALIZATION_TESTS_OK'
