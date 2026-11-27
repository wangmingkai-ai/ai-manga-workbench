$ErrorActionPreference='Stop'
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Import-Module (Join-Path $root 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'unified_state.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'quality_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'background_tasks.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'wpf-workbench\wpf_asset_adapter.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'wpf-workbench\wpf_storyboard_adapter.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'wpf-workbench\wpf_quality_adapter.psm1') -Force -DisableNameChecking

function Assert($Condition,[string]$Message){if(-not$Condition){throw "ASSERT: $Message"}}
$tempRoot=Join-Path ([IO.Path]::GetTempPath()) ('aimanju-wpf-5b-'+[guid]::NewGuid().ToString('N'));[IO.Directory]::CreateDirectory($tempRoot)|Out-Null
try{
    $state=New-AIMangaProjectState -ProjectName '雨夜便利店' -ReferenceLibrary (Join-Path $root '素材库')
    $state.episode_hint='第01集';$state.source_text="1-1 夜 内 便利店`r`n人物：林川、店员、系统音`r`n关键道具：湿车票、旧电视`r`n林川攥着湿车票。店员：末班车已经走了。系统音：检测到未完成的告别。`r`n1-2 夜 外 便利店门口`r`n人物：林川、店员`r`n旁白：雨仍在下。"
    $sceneOne="1-1 夜 内 便利店`r`n人物：林川、店员、系统音`r`n关键道具：湿车票、旧电视`r`n林川攥着湿车票。`r`n店员：末班车已经走了。`r`n系统音：检测到未完成的告别。";$sceneTwo="1-2 夜 外 便利店门口`r`n人物：林川、店员`r`n旁白：雨仍在下。";$state.scenes=@((New-UnifiedScene 'EP01-SC01' '便利店内' '便利店' '夜' '冷白灯与雨夜玻璃' $sceneOne),(New-UnifiedScene 'EP01-SC02' '便利店门口' '便利店门口' '夜' '雨幕与路灯' $sceneTwo))
    $state.characters=@((New-UnifiedCharacter 'CHAR-LIN' '林川'),(New-UnifiedCharacter 'CHAR-CLERK' '店员'),(New-UnifiedCharacter 'CHAR-LIN-ALIAS' '小林' @('林川')))
    $state.props=@((New-UnifiedProp 'PROP-TICKET' '湿车票'),(New-UnifiedProp 'PROP-TV' '旧电视'))
    foreach($x in @($state.scenes)+@($state.characters)+@($state.props)){$x.status='已确认'}
    $state.current_step=2

    Add-Type -AssemblyName System.Drawing,PresentationCore;$image=Join-Path $tempRoot '林川.png';$bitmap=New-Object Drawing.Bitmap 4,4;try{$bitmap.Save($image,[Drawing.Imaging.ImageFormat]::Png)}finally{$bitmap.Dispose()};$thumbnail=Get-WpfUnlockedThumbnail $image 64;Assert ($null-ne$thumbnail) '有效图片应生成内存缩略图';$exclusive=[IO.File]::Open($image,'Open','ReadWrite','None');$exclusive.Dispose()
    $assets=@(Import-WpfAssetFiles $state @($image) $root);Assert ($assets.Count-eq1) '素材应登记一次';Assert ($assets[0].asset_id-like'ASSET-*') '素材必须有稳定ID'
    Set-UnifiedAssetLink $state $assets[0].asset_id '人物' 'CHAR-LIN'|Out-Null
    $missing=[PSCustomObject]@{asset_id='ASSET-MISSING';asset_type='道具';file_name='丢失.png';file_path=(Join-Path $tempRoot '丢失.png');relative_path='';analysis_result='';confidence=0;linked_entity_type='未关联';linked_entity_id='';match_status='文件缺失';source='用户导入';created_at=(Get-Date).ToString('o');updated_at=(Get-Date).ToString('o')};$state.assets+=@($missing)

    $shot=[PSCustomObject]@{shot_id='EP01-SC01-SH001';scene_id='EP01-SC01';shot_number=1;duration_seconds=5;shot_size='中景';camera_angle='平视';camera_movement='固定';visual_description='林川在冷白灯下攥着湿车票，店员站在柜台后。';main_action='林川攥紧车票';character_ids=@('CHAR-LIN-ALIAS','CHAR-CLERK','CHAR-UNKNOWN');prop_ids=@('PROP-TICKET');asset_ids=@($assets[0].asset_id);dialogue='店员：末班车已经走了。';voice_over='系统音：检测到未完成的告别。';sound_effect='雨声';on_screen_text='未在原文出现的字幕';continuity_notes='车票保持湿润';source_evidence='林川攥着湿车票。店员：末班车已经走了。';picture='';start_state='';action='';end_state='';characters='';audio='';camera='';required_references='';risk='';source_excerpt='';review_status='待审核';prompt_status='未生成';production_status='未开始';quality_status='未检查';quality_score=0;validation_issues=@();validation_checked_at='';repair_attempts=@();manual_override=$false;generation_mode='测试构造';model_raw_output=$null;updated_at=(Get-Date).ToString('o')}
    $state.storyboard.shots=@($shot);$state.story_facts=New-StoryboardFactTable -State $state -ScriptText $state.source_text;Resolve-AllShotEntityLinks $state|Out-Null
    Update-WpfUnifiedEntity $state '人物' 'CHAR-LIN' @{aliases=@('阿川');appearance='黑发，神情疲惫';clothing='深色外套';status='已确认'}|Out-Null;Assert (@($state.characters[0].aliases)-contains'阿川') '人物别名编辑应写入统一状态'
    $impact=Get-UnifiedCharacterMergeImpact $state 'CHAR-LIN' 'CHAR-LIN-ALIAS';Assert (@($impact.shot_ids).Count-eq1) '合并预览应找到镜头引用';Merge-UnifiedCharacters $state 'CHAR-LIN' 'CHAR-LIN-ALIAS'|Out-Null;Assert (@($state.characters).Count-eq2) '合并后应剩两个人物';Assert (@($shot.character_ids)-contains'CHAR-LIN') '镜头引用应迁移到主人物ID'
    $blocked=Remove-UnifiedEntitySafely $state '人物' 'CHAR-LIN';Assert (-not$blocked.removed) '引用中的人物必须阻止删除'
    $new=Add-WpfUnifiedEntity $state '人物' '临时路人';$removed=Remove-UnifiedEntitySafely $state '人物' $new.character_id;Assert $removed.removed '未引用人物应可删除'

    $check=Invoke-WpfQualityCheck $state;Assert ($check.error_count-gt0) '未知人物或虚构屏幕文字应形成阻塞错误';$rules=@($state.validation_issues|ForEach-Object rule_code);Assert ($rules.Count-gt0) '质量问题必须包含稳定规则代码'
    $gate=Get-WpfPromptGate $state $shot.shot_id;Assert (-not$gate.allowed) '阻塞错误必须拦住提示词闸门'
    $warningState=ConvertTo-AIMangaProjectState ($state|ConvertTo-Json -Depth 50|ConvertFrom-Json);$warningShot=$warningState.storyboard.shots[0];$warningShot.character_ids=@('CHAR-LIN','CHAR-CLERK');$warningShot.on_screen_text='';$warningShot.source_evidence='';$warningShot.repair_attempts=@();$warningResult=Invoke-WpfQualityCheck $warningState $warningShot.shot_id;Assert ($warningResult.error_count-eq0-and$warningResult.warning_count-gt0) '缺少原文依据应形成可确认警告';Confirm-WpfShotWarnings $warningState $warningShot.shot_id|Out-Null;$warningGate=Get-WpfPromptGate $warningState $warningShot.shot_id;Assert $warningGate.allowed '确认无阻塞警告后闸门应放行'
    $invoker={param($prompt,$model)throw '模型返回空内容。'};$repair=Invoke-StoryboardShotRepair -State $state -Shot $shot -ModelInvoker $invoker -MaxAttempts 2;Assert (@($shot.repair_attempts).Count-eq2) '自动修复最多应记录两次';$again=Invoke-StoryboardShotRepair -State $state -Shot $shot -ModelInvoker $invoker -MaxAttempts 2;Assert ($again.status-eq'limit_reached') '第三次应明确到达上限'

    $projectFile=Join-Path $tempRoot '雨夜便利店.aimanju.json';Save-AIMangaProjectFile $state $projectFile $root|Out-Null;$loaded=Read-AIMangaProjectFile $projectFile $root
    Assert ($loaded.State.project_id-eq$state.project_id) '保存重开后project_id应保持';Assert (@($loaded.State.scenes).Count-eq2) '应恢复2个场景';Assert (@($loaded.State.characters).Count-eq2) '应恢复合并后的2个人物';Assert (@($loaded.State.props).Count-eq2) '应恢复2个道具';Assert (@($loaded.State.assets).Count-eq2) '应恢复素材与缺失素材';Assert (@($loaded.State.storyboard.shots).Count-eq1) '应恢复镜头';Assert (@($loaded.State.storyboard.shots[0].repair_attempts).Count-eq2) '应恢复修复历史'

    $task=New-WorkbenchBackgroundTask -Name 'cancel-test' -Script {1..100000|ForEach-Object{Start-Sleep -Milliseconds 2};'late'};Start-WorkbenchBackgroundTask $task|Out-Null;Start-Sleep -Milliseconds 50;Stop-WorkbenchBackgroundTask $task;$cancelled=Receive-WorkbenchBackgroundTask $task;Assert $cancelled.Cancelled '后台取消必须被记录';Close-WorkbenchBackgroundTask $task
    Write-Output 'WPF_ASSETS_STORYBOARD_QUALITY_TESTS_OK'
}finally{
    $resolved=[IO.Path]::GetFullPath($tempRoot);$tempBase=[IO.Path]::GetFullPath([IO.Path]::GetTempPath());if($resolved.StartsWith($tempBase,[StringComparison]::OrdinalIgnoreCase)-and(Test-Path -LiteralPath $resolved)){[IO.Directory]::Delete($resolved,$true)}
}
