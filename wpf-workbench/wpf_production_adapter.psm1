Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'asset_coverage.psm1') -DisableNameChecking

function Test-WpfProductionProperty {
    param($Object,[Parameter(Mandatory)][string]$Name)
    return ($null-ne$Object-and$null-ne$Object.PSObject.Properties[$Name])
}

function Get-WpfProductionValue {
    param($Object,[Parameter(Mandatory)][string]$Name,$Default=$null)
    if(Test-WpfProductionProperty $Object $Name){return $Object.$Name}
    return $Default
}

function Set-WpfProductionValue {
    param($Object,[Parameter(Mandatory)][string]$Name,$Value)
    $Object|Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
}

function Get-WpfPromptInvalidationText {
    param($Prompt)
    $parts=[Collections.Generic.List[string]]::new()
    foreach($item in @(Get-WpfProductionValue $Prompt 'invalidation_reasons' @())){
        $text=$(if($item -is[string]){$item}elseif($item.PSObject.Properties['reason']){[string]$item.reason}else{[string]$item})
        if($text-and-not$parts.Contains($text)){$parts.Add($text)}
    }
    $legacy=[string](Get-WpfProductionValue $Prompt 'invalidation_reason' '')
    if($legacy-and-not$parts.Contains($legacy)){$parts.Add($legacy)}
    return ($parts-join '；')
}

function Initialize-WpfProductionWorkflowState {
    param([Parameter(Mandatory)]$State)
    # Project loading already performs schema and unified-state migration.
    # Do not re-run that migration during every UI refresh: it rebuilds objects
    # and would invalidate live editor references.
    foreach($name in @('prompts','production_rows')){if(-not(Test-WpfProductionProperty $State $name)){Set-WpfProductionValue $State $name @()}else{$State.$name=@($State.$name)}}
    foreach($pair in @(@('product_version','1.0.0'),@('export_history',@()),@('last_export',$null))){if(-not(Test-WpfProductionProperty $State $pair[0])){Set-WpfProductionValue $State $pair[0] $pair[1]}}
    $State.export_history=@($State.export_history)
    foreach($prompt in @($State.prompts)){
        $text=[string](Get-WpfProductionValue $prompt 'prompt_text' (Get-WpfProductionValue $prompt 'content' ''))
        $method=[string](Get-WpfProductionValue $prompt 'generation_method' (Get-WpfProductionValue $prompt 'generation_mode' ''))
        $fallback=[bool](Get-WpfProductionValue $prompt 'fallback_used' $(if($prompt.result){[bool](Get-WpfProductionValue $prompt.result 'fallback_used' $false)}else{$false}))
        if(-not$method){$method=$(if($fallback){'模板降级'}elseif($prompt.result){'AI真实生成'}else{'人工编辑'})}
        $generated=[string](Get-WpfProductionValue $prompt 'generated_at' (Get-Date).ToString('o'))
        foreach($pair in @(@('prompt_text',$text),@('content',$text),@('generation_method',$method),@('generation_mode',$method),@('model_name',''),@('fallback_used',$fallback),@('updated_at',$generated),@('invalidation_reason',(Get-WpfPromptInvalidationText $prompt)),@('manual_edited',($method-eq'人工编辑')),@('error_detail',''),@('history',@()))){if(-not(Test-WpfProductionProperty $prompt $pair[0])){Set-WpfProductionValue $prompt $pair[0] $pair[1]}}
        $prompt.character_ids=@($prompt.character_ids);$prompt.prop_ids=@($prompt.prop_ids);$prompt.asset_ids=@($prompt.asset_ids);$prompt.invalidation_reasons=@($prompt.invalidation_reasons);$prompt.history=@($prompt.history)
    }
    $rows=[Collections.Generic.List[object]]::new()
    foreach($shot in @($State.storyboard.shots)){
        $existing=@($State.production_rows|Where-Object{[string]$_.shot_id-eq[string]$shot.shot_id}|Select-Object -First 1)
        if($existing.Count){$row=$existing[0]}else{$row=[PSCustomObject]@{shot_id=[string]$shot.shot_id}}
        $defaults=@{
            scene_id=[string]$shot.scene_id;shot_number=[int](Get-WpfProductionValue $shot 'shot_number' ($rows.Count+1));storyboard_status=[string](Get-WpfProductionValue $shot 'review_status' '待审核');reference_status='待检查';prompt_status=[string](Get-WpfProductionValue $shot 'prompt_status' '未生成');image_status='未开始';video_status='未开始';edit_status='未开始';current_version='';generation_count=0;failure_count=0;failure_reason='';tool='';start_time='';completed_time='';manual_minutes=0;note='';attempts=0;usable='待判断';elapsed_minutes=0;cost=$null
        }
        foreach($name in $defaults.Keys){if(-not(Test-WpfProductionProperty $row $name)){Set-WpfProductionValue $row $name $defaults[$name]}}
        $row.prompt_status=[string](Get-WpfProductionValue $shot 'prompt_status' $row.prompt_status)
        if([int]$row.generation_count-lt[int]$row.attempts){$row.generation_count=[int]$row.attempts}else{$row.attempts=[int]$row.generation_count}
        $rows.Add($row)
    }
    $State.production_rows=@($rows)
    return $State
}

function Get-WpfPromptForShot {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$ShotId)
    return @($State.prompts|Where-Object{[string]$_.shot_id-eq$ShotId}|Select-Object -First 1)
}

function Test-WpfPromptGate {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)]$Shot)
    $quality=Test-StoryboardPromptGate -State $State -Shot $Shot
    $reasons=[Collections.Generic.List[string]]::new()
    if(-not$quality.allowed){$reasons.Add([string]$quality.message)}
    foreach($pair in @(@('shot_id','镜头ID'),@('scene_id','场景'),@('duration_seconds','时长'),@('visual_description','画面描述'),@('main_action','主要动作'))){if([string]::IsNullOrWhiteSpace([string](Get-WpfProductionValue $Shot $pair[0] ''))){$reasons.Add("必填字段缺失：$($pair[1])")}}
    if($Shot.scene_id-and-not@($State.scenes|Where-Object{[string]$_.scene_id-eq[string]$Shot.scene_id}).Count){$reasons.Add("场景引用不存在：$($Shot.scene_id)")}
    foreach($spec in @(@('character_ids',$State.characters,'character_id','人物'),@('prop_ids',$State.props,'prop_id','道具'),@('asset_ids',$State.assets,'asset_id','素材'))){foreach($id in @(Get-WpfProductionValue $Shot $spec[0] @())){if($id-and-not@($spec[1]|Where-Object{[string]$_.$($spec[2])-eq[string]$id}).Count){$reasons.Add("$($spec[3])引用不存在：$id")}}}
    [PSCustomObject]@{allowed=($reasons.Count-eq0);quality_status=[string]$Shot.quality_status;message=$(if($reasons.Count){$reasons-join '；'}else{'质量与引用门禁通过。'});reasons=@($reasons)}
}

function Get-WpfPromptContext {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)]$Shot)
    $scene=@($State.scenes|Where-Object{[string]$_.scene_id-eq[string]$Shot.scene_id}|Select-Object -First 1)
    $characters=@($State.characters|Where-Object{@($Shot.character_ids)-contains$_.character_id})
    $props=@($State.props|Where-Object{@($Shot.prop_ids)-contains$_.prop_id})
    $assets=@($State.assets|Where-Object{@($Shot.asset_ids)-contains$_.asset_id})
    $lines=@(
        "原文证据：$([string]$Shot.source_evidence)",
        "场景：$(if($scene.Count){$scene[0].name+'｜'+$scene[0].environment_description+'｜'+$scene[0].time_of_day}else{'缺失'})",
        "人物：$(@($characters|ForEach-Object{$_.canonical_name+'（别名：'+(@($_.aliases)-join'、')+'；外貌：'+$_.appearance+'；服装：'+$_.clothing+'）'})-join'；')",
        "道具：$(@($props|ForEach-Object{$_.name+'（'+$_.description+'）'})-join'；')",
        "关联素材：$(@($assets|ForEach-Object{$_.file_name+'→'+$_.linked_entity_type+' '+$_.linked_entity_id})-join'；')",
        "摄影：$($Shot.shot_size)｜$($Shot.camera_angle)｜$($Shot.camera_movement)",
        "画面：$($Shot.visual_description)","动作：$($Shot.main_action)","对白：$($Shot.dialogue)","声音：$($Shot.voice_over) $($Shot.sound_effect)","连续性：$($Shot.continuity_notes)"
    )
    return ($lines-join "`r`n")
}

function Invoke-WpfPromptGenerationWorker {
    param([Parameter(Mandatory)][string]$ProjectRoot,[Parameter(Mandatory)][string]$StateJson,[Parameter(Mandatory)][string]$ShotId,[string]$Surface='即梦',[string]$Model='qwen3.5-local:4b')
    Import-Module (Join-Path $ProjectRoot 'unified_state.psm1') -Force -DisableNameChecking -Global
    Import-Module (Join-Path $ProjectRoot 'quality_engine.psm1') -Force -DisableNameChecking -Global
    Import-Module (Join-Path $ProjectRoot 'production_engine.psm1') -Force -DisableNameChecking -Global
    $state=$StateJson|ConvertFrom-Json;Initialize-WpfProductionWorkflowState $state|Out-Null
    $shot=@($state.storyboard.shots|Where-Object{[string]$_.shot_id-eq$ShotId}|Select-Object -First 1)
    if(-not$shot.Count){throw "镜头不存在：$ShotId"}
    $gate=Test-WpfPromptGate $state $shot[0];if(-not$gate.allowed){return [PSCustomObject]@{ShotId=$ShotId;Success=$false;Blocked=$true;Gate=$gate;Error=$gate.message}}
    $context=Get-ShotAssetContext -State $state -Shot $shot[0]
    $safeShot=$shot[0]|ConvertTo-Json -Depth 30|ConvertFrom-Json;$safeShot.review_status='已确认'
    try{$result=Invoke-SeedancePromptDraft -Shot $safeShot -Surface $Surface -Model $Model -AssetContext $context;[PSCustomObject]@{ShotId=$ShotId;Success=$true;Blocked=$false;Gate=$gate;Result=$result;Error='';Model=$Model;Surface=$Surface}}
    catch{[PSCustomObject]@{ShotId=$ShotId;Success=$false;Blocked=$false;Gate=$gate;Result=$null;Error=$_.Exception.Message;Model=$Model;Surface=$Surface}}
}

function Add-WpfPromptHistory {
    param($Prompt)
    if(-not$Prompt-or[string]::IsNullOrWhiteSpace([string]$Prompt.prompt_text)){return}
    $snapshot=[PSCustomObject]@{prompt_text=[string]$Prompt.prompt_text;generation_method=[string]$Prompt.generation_method;status=[string]$Prompt.status;fallback_used=[bool]$Prompt.fallback_used;generated_at=[string]$Prompt.generated_at;updated_at=[string]$Prompt.updated_at;invalidation_reason=(Get-WpfPromptInvalidationText $Prompt)}
    $Prompt.history=@($Prompt.history)+@($snapshot)
}

function Set-WpfPromptGenerationResult {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)]$Payload)
    Initialize-WpfProductionWorkflowState $State|Out-Null
    $shot=@($State.storyboard.shots|Where-Object{[string]$_.shot_id-eq[string]$Payload.ShotId}|Select-Object -First 1)[0]
    $existing=@($State.prompts|Where-Object{[string]$_.shot_id-eq[string]$Payload.ShotId}|Select-Object -First 1)
    if($existing.Count){$prompt=$existing[0];Add-WpfPromptHistory $prompt}else{$prompt=[PSCustomObject]@{prompt_id=(New-StableUnifiedId 'PROMPT' ($State.project_id+'|'+$Payload.ShotId));shot_id=[string]$Payload.ShotId;history=@()};$State.prompts=@($State.prompts)+@($prompt)}
    $now=(Get-Date).ToString('o')
    if($Payload.Success){$result=$Payload.Result;$fallback=[bool](Get-WpfProductionValue $result 'fallback_used' $false);$method=$(if($fallback){'模板降级'}else{'AI真实生成'});$text=[string](Get-WpfProductionValue $result 'prompt_en' '');$status=$(if($text){'可用'}else{'生成失败'});$error=$(if($text){''}else{'模型没有返回可用提示词'})}
    else{$result=$null;$fallback=$false;$method=$(if($Payload.Blocked){'生成失败'}else{'生成失败'});$text='';$status=$(if($Payload.Blocked){'门禁阻止'}else{'生成失败'});$error=[string]$Payload.Error}
    $values=@{scene_id=[string]$shot.scene_id;character_ids=@($shot.character_ids);prop_ids=@($shot.prop_ids);asset_ids=@($shot.asset_ids);prompt_text=$text;content=$text;generation_method=$method;generation_mode=$method;model_name=[string]$Payload.Model;status=$status;fallback_used=$fallback;generated_at=$now;updated_at=$now;source_updated_at=[string]$shot.updated_at;invalidation_reason='';invalidation_reasons=@();manual_edited=$false;error_detail=$error;surface=[string]$Payload.Surface;result=$result}
    foreach($name in $values.Keys){Set-WpfProductionValue $prompt $name $values[$name]}
    $shot.prompt_status=$status;$row=@($State.production_rows|Where-Object{[string]$_.shot_id-eq[string]$Payload.ShotId}|Select-Object -First 1);if($row.Count){$row[0].prompt_status=$status}
    return $prompt
}

function Set-WpfPromptManualEdit {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$ShotId,[Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    Initialize-WpfProductionWorkflowState $State|Out-Null;$prompt=@(Get-WpfPromptForShot $State $ShotId);if(-not$prompt.Count){throw '该镜头还没有可编辑的提示词记录。'};$prompt=$prompt[0];if([string]$prompt.prompt_text-ne$Text){Add-WpfPromptHistory $prompt};$now=(Get-Date).ToString('o');$prompt.prompt_text=$Text;$prompt.content=$Text;$prompt.generation_method='人工编辑';$prompt.generation_mode='人工编辑';$prompt.manual_edited=$true;$prompt.updated_at=$now;$prompt.status=$(if($Text){'可用'}else{'生成失败'});$prompt.error_detail=$(if($Text){''}else{'人工编辑后内容为空'});$shot=@($State.storyboard.shots|Where-Object shot_id -eq $ShotId|Select-Object -First 1);if($shot.Count){$shot[0].prompt_status=$prompt.status};$row=@($State.production_rows|Where-Object shot_id -eq $ShotId|Select-Object -First 1);if($row.Count){$row[0].prompt_status=$prompt.status};return $prompt
}

function Confirm-WpfPromptUsable {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$ShotId)
    $prompt=@(Get-WpfPromptForShot $State $ShotId)
    if(-not$prompt.Count-or[string]::IsNullOrWhiteSpace([string]$prompt[0].prompt_text)){throw '没有可确认的提示词。'}
    if($prompt[0].status-in@('需重新生成','生成失败','门禁阻止','已取消')){throw '请先重新生成或保存人工修改，不能直接确认失效或失败内容。'}
    $shot=@($State.storyboard.shots|Where-Object shot_id -eq $ShotId|Select-Object -First 1)
    if(-not$shot.Count-or-not(Test-WpfPromptGate $State $shot[0]).allowed){throw '当前镜头未通过质量与引用门禁。'}
    $prompt[0].status='已确认可用';$prompt[0].updated_at=(Get-Date).ToString('o');$shot[0].prompt_status='已确认可用'
    $row=@($State.production_rows|Where-Object shot_id -eq $ShotId|Select-Object -First 1);if($row.Count){$row[0].prompt_status='已确认可用'};return $prompt[0]
}

function Set-WpfPromptCancelled {
    param([Parameter(Mandatory)]$State,[string]$ShotId)
    if(-not$ShotId){return}
    Initialize-WpfProductionWorkflowState $State|Out-Null
    $prompt=@(Get-WpfPromptForShot $State $ShotId)
    $now=(Get-Date).ToString('o')
    if($prompt.Count-and-not[string]::IsNullOrWhiteSpace([string]$prompt[0].prompt_text)){
        # Cancelling a regeneration must not destroy the last usable result.
        $prompt[0].error_detail='用户取消本次生成；上一版有效提示词已保留。'
        $prompt[0].updated_at=$now
        return $prompt[0]
    }
    if(-not$prompt.Count){
        $shot=@($State.storyboard.shots|Where-Object shot_id -eq $ShotId|Select-Object -First 1)
        $prompt=[PSCustomObject]@{prompt_id=(New-StableUnifiedId 'PROMPT' ($State.project_id+'|'+$ShotId));shot_id=$ShotId;scene_id=$(if($shot.Count){[string]$shot[0].scene_id}else{''});character_ids=$(if($shot.Count){@($shot[0].character_ids)}else{@()});prop_ids=$(if($shot.Count){@($shot[0].prop_ids)}else{@()});asset_ids=$(if($shot.Count){@($shot[0].asset_ids)}else{@()});invalidation_reasons=@();history=@()}
        $State.prompts=@($State.prompts)+@($prompt)
    }else{$prompt=$prompt[0]}
    foreach($pair in @(@('prompt_text',''),@('content',''),@('generation_method','已取消'),@('generation_mode','已取消'),@('model_name',''),@('fallback_used',$false),@('generated_at',$now),@('updated_at',$now),@('invalidation_reason',''),@('invalidation_reasons',@()),@('manual_edited',$false),@('error_detail','用户取消生成；没有覆盖任何既有结果。'),@('status','已取消'))){Set-WpfProductionValue $prompt $pair[0] $pair[1]}
    $shot=@($State.storyboard.shots|Where-Object shot_id -eq $ShotId|Select-Object -First 1);if($shot.Count){$shot[0].prompt_status='已取消'}
    $row=@($State.production_rows|Where-Object shot_id -eq $ShotId|Select-Object -First 1);if($row.Count){$row[0].prompt_status='已取消'}
    return $prompt
}

function Get-WpfPromptBatchPlan {
    param([Parameter(Mandatory)]$State,[ValidateSet('All','Stale')][string]$Mode='All')
    Initialize-WpfProductionWorkflowState $State|Out-Null;$eligible=[Collections.Generic.List[object]]::new();$skipped=[Collections.Generic.List[object]]::new()
    foreach($shot in @($State.storyboard.shots)){$prompt=@(Get-WpfPromptForShot $State $shot.shot_id);$stale=($prompt.Count-and$prompt[0].status-eq'需重新生成');if($Mode-eq'Stale'-and-not$stale){$skipped.Add([PSCustomObject]@{shot_id=$shot.shot_id;reason='提示词未失效'});continue};if($Mode-eq'All'-and$prompt.Count-and$prompt[0].status-in@('可用','已确认可用')-and-not$stale){$skipped.Add([PSCustomObject]@{shot_id=$shot.shot_id;reason='现有提示词仍可用'});continue};$gate=Test-WpfPromptGate $State $shot;if($gate.allowed){$eligible.Add($shot)}else{$skipped.Add([PSCustomObject]@{shot_id=$shot.shot_id;reason=$gate.message})}}
    [PSCustomObject]@{Eligible=@($eligible);Skipped=@($skipped)}
}

function Set-WpfProductionRows {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string[]]$ShotIds,[Parameter(Mandatory)]$Values)
    Initialize-WpfProductionWorkflowState $State|Out-Null;$allowed=@('image_status','video_status','edit_status','current_version','generation_count','failure_count','failure_reason','tool','start_time','completed_time','manual_minutes','note')
    foreach($row in @($State.production_rows|Where-Object{$ShotIds-contains[string]$_.shot_id})){foreach($name in $allowed){if($Values.ContainsKey($name)){Set-WpfProductionValue $row $name $Values[$name]}};$row.attempts=[int]$row.generation_count;$row.elapsed_minutes=[double]$row.manual_minutes}
    return @($State.production_rows|Where-Object{$ShotIds-contains[string]$_.shot_id})
}

function Get-WpfProductionStats {
    param([Parameter(Mandatory)]$State)
    Initialize-WpfProductionWorkflowState $State|Out-Null;$rows=@($State.production_rows);$total=$rows.Count;$redo=@($rows|Where-Object{$_.image_status-eq'需重做'-or$_.video_status-eq'需重做'-or$_.edit_status-eq'需重做'}).Count;$missing=@($State.missing_assets).Count+@($State.assets|Where-Object{-not[string]::IsNullOrWhiteSpace([string]$_.file_path)-and-not(Test-Path -LiteralPath ([string]$_.file_path) -PathType Leaf)}).Count
    $generationCount=[int]$(if($rows.Count){($rows|Measure-Object generation_count -Sum).Sum}else{0});$failureCount=[int]$(if($rows.Count){($rows|Measure-Object failure_count -Sum).Sum}else{0})
    [PSCustomObject]@{total=$total;prompt_done=@($rows|Where-Object{$_.prompt_status-in@('可用','已确认可用')}).Count;image_done=@($rows|Where-Object{$_.image_status-eq'已完成'}).Count;video_done=@($rows|Where-Object{$_.video_status-eq'已完成'}).Count;edit_done=@($rows|Where-Object{$_.edit_status-eq'已完成'}).Count;redo=$redo;missing_assets=$missing;generation_count=$generationCount;failure_count=$failureCount;completion_rate=$(if($total){[math]::Round(100*@($rows|Where-Object{$_.edit_status-eq'已完成'}).Count/$total,1)}else{0})}
}

function Get-WpfAssetExportAssessment {
    param([Parameter(Mandatory)]$State,[string]$ProjectRoot=(Split-Path -Parent $PSScriptRoot))
    $coverage=Get-AssetImageCoverage $State $ProjectRoot
    Initialize-WpfProductionWorkflowState $State|Out-Null;$blocked=@($State.storyboard.shots|Where-Object{-not(Test-WpfPromptGate $State $_).allowed});$stale=@($State.storyboard.shots|Where-Object{$_.prompt_status-in@('未生成','需重新生成','生成失败','门禁阻止')});$incomplete=@($State.production_rows|Where-Object{$_.edit_status-ne'已完成'});$missing=@($State.missing_assets)+@($State.assets|Where-Object{$_.file_path-and-not(Test-Path -LiteralPath $_.file_path -PathType Leaf)});$fallback=@($State.prompts|Where-Object fallback_used)
    [PSCustomObject]@{coverage=$coverage;can_formal=$true;blocked_shots=$blocked;stale_prompts=$stale;incomplete_rows=$incomplete;missing_assets=$missing;fallback_prompts=$fallback;message='配图核对按剧本实体逐项列出。不可用源文件单独列出。'}
}

function ConvertTo-WpfCsvRow {
    param($Item)
    $row=[ordered]@{};foreach($property in $Item.PSObject.Properties){$value=$property.Value;if($value-is[array]){$value=@($value)-join'；'}elseif($value-and-not($value-is[string])-and$value.PSObject.Properties.Count){$value=$value|ConvertTo-Json -Depth 8 -Compress};$row[$property.Name]=$value};return [PSCustomObject]$row
}

function Write-WpfUtf8File {
    param([string]$Path,[string]$Text)
    [IO.File]::WriteAllText($Path,$Text,(New-Object Text.UTF8Encoding($false)))
}

function Get-WpfFileSha256 {
    param([Parameter(Mandatory=$true)][string]$LiteralPath)
    $stream = $null
    $sha256 = $null
    try {
        $stream = [System.IO.File]::OpenRead($LiteralPath)
        $sha256 = [System.Security.Cryptography.SHA256]::Create()
        return ([System.BitConverter]::ToString($sha256.ComputeHash($stream))).Replace('-', '')
    }
    finally {
        if ($null -ne $sha256) { $sha256.Dispose() }
        if ($null -ne $stream) { $stream.Dispose() }
    }
}

function Invoke-WpfAssetReportExport {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$OutputRoot,[ValidateSet('Formal','Draft')][string]$Mode='Formal',[string]$WorkingDirectory='',[string]$ProjectRoot=(Split-Path -Parent $PSScriptRoot),[string]$Timestamp='',[switch]$TestInterruptAfterProjectFile)
    Initialize-WpfProductionWorkflowState $State|Out-Null;$assessment=Get-WpfAssetExportAssessment $State $ProjectRoot;if($Mode-eq'Formal'-and-not$assessment.can_formal){throw $assessment.message}
    if(-not(Test-Path -LiteralPath $OutputRoot -PathType Container)){[void][IO.Directory]::CreateDirectory($OutputRoot)}
    $safe=(([string]$State.project_name)-replace'[<>:"/\\|?*]','_').Trim();if(-not$safe){$safe='未命名项目'};$episode=$(if($State.episode_hint){[string]$State.episode_hint}elseif($State.storyboard.episode_id){[string]$State.storyboard.episode_id}else{'EP00'});$stamp=$(if($Timestamp){$Timestamp}else{Get-Date -Format 'yyyyMMdd-HHmmss'});if($stamp-notmatch'^\d{8}-\d{6}$'){throw '导出时间戳格式无效。'};$label=$(if($Mode-eq'Draft'){'资产检查副本'}else{'资产报告'});$final=Join-Path $OutputRoot ("${safe}_${episode}_${label}_${stamp}");if(Test-Path -LiteralPath $final){throw "导出目录已存在：$final"};$working=$(if($WorkingDirectory){$WorkingDirectory}else{Join-Path $OutputRoot ("未完成_导出失败_${safe}_${stamp}_"+[guid]::NewGuid().ToString('N').Substring(0,6))});if(Test-Path -LiteralPath $working){throw "临时导出目录已存在：$working"};[void][IO.Directory]::CreateDirectory($working)
    try{
        Save-AIMangaProjectFile -State $State -Path (Join-Path $working '可编辑项目.json') -ProjectRoot $ProjectRoot|Out-Null
        if($TestInterruptAfterProjectFile){throw '测试注入：首个文件写入后中断。'}
        Write-AssetImageCoverageReport $assessment.coverage $working
        @($State.characters|ForEach-Object{ConvertTo-WpfCsvRow $_})|Export-Csv -LiteralPath (Join-Path $working '人物清单.csv') -NoTypeInformation -Encoding UTF8
        @($State.scenes|ForEach-Object{ConvertTo-WpfCsvRow $_})|Export-Csv -LiteralPath (Join-Path $working '场景清单.csv') -NoTypeInformation -Encoding UTF8
        @($State.props|ForEach-Object{ConvertTo-WpfCsvRow $_})|Export-Csv -LiteralPath (Join-Path $working '道具清单.csv') -NoTypeInformation -Encoding UTF8
        @($State.production_rows|ForEach-Object{ConvertTo-WpfCsvRow $_})|Export-Csv -LiteralPath (Join-Path $working '历史生产记录.csv') -NoTypeInformation -Encoding UTF8
        @($assessment.missing_assets|ForEach-Object{ConvertTo-WpfCsvRow $_})|Export-Csv -LiteralPath (Join-Path $working '缺失素材.csv') -NoTypeInformation -Encoding UTF8
        @($State.assets|ForEach-Object{[PSCustomObject]@{asset_id=$_.asset_id;file_name=$_.file_name;asset_type=$_.asset_type;relative_path=$_.relative_path;linked_entity_type=$_.linked_entity_type;linked_entity_id=$_.linked_entity_id;confirmation_status=$_.confirmation_status;file_exists=(Test-Path -LiteralPath $_.file_path -PathType Leaf);sha256=$_.content_sha256}})|Export-Csv -LiteralPath (Join-Path $working '素材引用清单.csv') -NoTypeInformation -Encoding UTF8
        Write-WpfUtf8File (Join-Path $working '剧本资产摘要.json') ([PSCustomObject]@{project_id=$State.project_id;project_name=$State.project_name;episode=$episode;source_file=$State.source_file;characters=@($State.characters|ForEach-Object character_id);scenes=@($State.scenes|ForEach-Object scene_id);props=@($State.props|ForEach-Object prop_id);generated_at=(Get-Date).ToString('o')}|ConvertTo-Json -Depth 20)
        Write-WpfUtf8File (Join-Path $working '素材整理摘要.json') ([PSCustomObject]@{source_roots=@($State.asset_organizer.source_roots);output_root=$State.asset_organizer.output_root;last_report_dir=$State.asset_organizer.last_report_dir;last_batch_summary=$State.asset_organizer.last_batch_summary;asset_count=@($State.assets).Count;missing_count=@($assessment.missing_assets).Count}|ConvertTo-Json -Depth 20)
        Write-WpfUtf8File (Join-Path $working '项目摘要.json') ([PSCustomObject]@{product_version='1.1.0';schema_version=$State.schema_version;project_id=$State.project_id;project_name=$State.project_name;episode=$episode;export_mode=$Mode;generated_at=(Get-Date).ToString('o');report_type='剧本资产与素材整理';script_image_coverage=$assessment.coverage.summary;characters=@($State.characters).Count;scenes=@($State.scenes).Count;props=@($State.props).Count;assets=@($State.assets).Count;missing_assets=@($assessment.missing_assets).Count}|ConvertTo-Json -Depth 20)
        $readme=@("# $($State.project_name) $(if($Mode-eq'Formal'){'资产报告'}else{'资产检查副本'})",'',"产品版本：v1.1.0；项目数据 schema：$($State.schema_version)。",'',"本报告来自本地AI漫剧资产工作流，包含剧本提取的人物、场景、道具、素材引用和缺失项。",'',"本报告不生成分镜、质量检查结果或图片/视频提示词，也不复制、移动、删除或修改原始素材。",'',"请查看《剧本配图核对.csv》和《不可用图片.csv》。已有确认图片 $($assessment.coverage.summary.confirmed) 项，有候选待核对 $($assessment.coverage.summary.candidate) 项，尚未找到图片 $($assessment.coverage.summary.unmatched) 项。核对范围是本项目已登记的源图，尚未找到也包括尚未关联的情况。历史缺失记录和失效引用保存在《缺失素材.csv》。")-join"`r`n";Write-WpfUtf8File (Join-Path $working 'README.md') $readme
        $manifest=[Collections.Generic.List[string]]::new();foreach($file in @(Get-ChildItem -LiteralPath $working -File|Sort-Object Name)){$manifest.Add("$(Get-WpfFileSha256 -LiteralPath $file.FullName)  $($file.Name)")};Write-WpfUtf8File (Join-Path $working '导出清单.sha256') ($manifest-join"`r`n")
        [IO.Directory]::Move($working,$final)
        [PSCustomObject]@{success=$true;mode=$Mode;root=$final;assessment=$assessment;files=@(Get-ChildItem -LiteralPath $final -File|ForEach-Object Name);generated_at=(Get-Date).ToString('o')}
    }catch{throw "资产报告导出失败，未完成目录保留为：$working。$($_.Exception.Message)"}
}

function Get-WpfProductionExportAssessment {
    param([Parameter(Mandatory)]$State)
    Initialize-WpfProductionWorkflowState $State|Out-Null;$blocked=@($State.storyboard.shots|Where-Object{-not(Test-WpfPromptGate $State $_).allowed});$stale=@($State.storyboard.shots|Where-Object{$_.prompt_status-in@('未生成','需重新生成','生成失败','门禁阻止')});$incomplete=@($State.production_rows|Where-Object{$_.edit_status-ne'已完成'});$missing=@($State.missing_assets)+@($State.assets|Where-Object{$_.file_path-and-not(Test-Path -LiteralPath $_.file_path -PathType Leaf)});$fallback=@($State.prompts|Where-Object fallback_used)
    [PSCustomObject]@{can_formal=($blocked.Count-eq0);blocked_shots=$blocked;stale_prompts=$stale;incomplete_rows=$incomplete;missing_assets=$missing;fallback_prompts=$fallback;message=$(if($blocked.Count){"存在 $($blocked.Count) 个质量阻塞镜头，只能导出草稿检查包。"}else{'允许导出正式生产包；未完成项会在报告中如实列出。'})}
}

function Invoke-WpfProductionExport {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$OutputRoot,[ValidateSet('Formal','Draft')][string]$Mode='Formal',[string]$WorkingDirectory='',[string]$ProjectRoot=(Split-Path -Parent $PSScriptRoot),[string]$Timestamp='',[switch]$TestInterruptAfterProjectFile)
    Initialize-WpfProductionWorkflowState $State|Out-Null;$assessment=Get-WpfProductionExportAssessment $State;if($Mode-eq'Formal'-and-not$assessment.can_formal){throw $assessment.message}
    if(-not(Test-Path -LiteralPath $OutputRoot -PathType Container)){[void][IO.Directory]::CreateDirectory($OutputRoot)}
    $safe=(([string]$State.project_name)-replace'[<>:"/\\|?*]','_').Trim();if(-not$safe){$safe='未命名项目'};$episode=$(if($State.episode_hint){[string]$State.episode_hint}elseif($State.storyboard.episode_id){[string]$State.storyboard.episode_id}else{'EP00'});$stamp=$(if($Timestamp){$Timestamp}else{Get-Date -Format 'yyyyMMdd-HHmmss'});if($stamp-notmatch'^\d{8}-\d{6}$'){throw '导出时间戳格式无效。'};$label=$(if($Mode-eq'Draft'){'草稿_非正式生产包'}else{'生产包'});$final=Join-Path $OutputRoot ("${safe}_${episode}_${label}_${stamp}");if(Test-Path -LiteralPath $final){throw "导出目录已存在：$final"};$working=$(if($WorkingDirectory){$WorkingDirectory}else{Join-Path $OutputRoot ("未完成_导出失败_${safe}_${stamp}_"+[guid]::NewGuid().ToString('N').Substring(0,6))});if(Test-Path -LiteralPath $working){throw "临时导出目录已存在：$working"};[void][IO.Directory]::CreateDirectory($working)
    try{
        Save-AIMangaProjectFile -State $State -Path (Join-Path $working '可编辑项目.json') -ProjectRoot $ProjectRoot|Out-Null
        if($TestInterruptAfterProjectFile){throw '测试注入：首个文件写入后中断。'}
        @($State.storyboard.shots|ForEach-Object{ConvertTo-WpfCsvRow $_})|Export-Csv -LiteralPath (Join-Path $working '分镜表.csv') -NoTypeInformation -Encoding UTF8
        @($State.production_rows|ForEach-Object{ConvertTo-WpfCsvRow $_})|Export-Csv -LiteralPath (Join-Path $working '生产进度.csv') -NoTypeInformation -Encoding UTF8
        @($assessment.missing_assets|ForEach-Object{ConvertTo-WpfCsvRow $_})|Export-Csv -LiteralPath (Join-Path $working '缺失素材.csv') -NoTypeInformation -Encoding UTF8
        @($State.assets|ForEach-Object{[PSCustomObject]@{asset_id=$_.asset_id;file_name=$_.file_name;asset_type=$_.asset_type;relative_path=$_.relative_path;linked_entity_type=$_.linked_entity_type;linked_entity_id=$_.linked_entity_id;confirmation_status=$_.confirmation_status;file_exists=(Test-Path -LiteralPath $_.file_path -PathType Leaf);sha256=$_.content_sha256}})|Export-Csv -LiteralPath (Join-Path $working '素材引用清单.csv') -NoTypeInformation -Encoding UTF8
        $promptMd=@("# $($State.project_name) 全部提示词",'',"导出类型：$(if($Mode-eq'Formal'){'正式生产包'}else{'草稿检查包（非正式生产包）'})",'')+@($State.storyboard.shots|ForEach-Object{$p=@(Get-WpfPromptForShot $State $_.shot_id);if($p.Count){"## 镜头 $($_.shot_number) · $($_.shot_id)`r`n`r`n状态：$($p[0].status)｜方式：$($p[0].generation_method)｜模板降级：$($p[0].fallback_used)`r`n`r`n$($p[0].prompt_text)`r`n"}else{"## 镜头 $($_.shot_number) · $($_.shot_id)`r`n`r`n未生成提示词。`r`n"}});Write-WpfUtf8File (Join-Path $working '全部提示词.md') ($promptMd-join"`r`n")
        Write-WpfUtf8File (Join-Path $working '提示词结构化.json') (@($State.prompts)|ConvertTo-Json -Depth 40)
        Write-WpfUtf8File (Join-Path $working '质量检查报告.json') ([PSCustomObject]@{export_mode=$Mode;generated_at=(Get-Date).ToString('o');blocked_shots=@($assessment.blocked_shots);validation_issues=@($State.validation_issues);fallback_prompt_ids=@($assessment.fallback_prompts|ForEach-Object prompt_id)}|ConvertTo-Json -Depth 30)
        $stats=Get-WpfProductionStats $State;Write-WpfUtf8File (Join-Path $working '项目摘要.json') ([PSCustomObject]@{product_version='1.0.0';schema_version=$State.schema_version;project_id=$State.project_id;project_name=$State.project_name;episode=$episode;export_mode=$Mode;generated_at=(Get-Date).ToString('o');formal=($Mode-eq'Formal');statistics=$stats;quality_blocked=@($assessment.blocked_shots).Count;missing_assets=@($assessment.missing_assets).Count;stale_prompts=@($assessment.stale_prompts).Count;incomplete_tasks=@($assessment.incomplete_rows).Count}|ConvertTo-Json -Depth 20)
        $readme=@("# $($State.project_name) $(if($Mode-eq'Formal'){'正式生产包'}else{'草稿检查包（非正式生产包）'})",'',"产品版本：v1.0.0；项目数据 schema：$($State.schema_version)。",'',"本包由本地工作台导出，不包含原始素材副本，也不代表已接入任何外部生图、视频或剪辑平台。",'',"质量阻塞：$(@($assessment.blocked_shots).Count)；失效/缺失提示词：$(@($assessment.stale_prompts).Count)；缺失素材：$(@($assessment.missing_assets).Count)；未完成生产任务：$(@($assessment.incomplete_rows).Count)；模板降级提示词：$(@($assessment.fallback_prompts).Count)。",'',"生成方式必须以提示词结构化 JSON 中的 generation_method、fallback_used 和 status 为准。")-join"`r`n";Write-WpfUtf8File (Join-Path $working 'README.md') $readme
        $manifest=[Collections.Generic.List[string]]::new();foreach($file in @(Get-ChildItem -LiteralPath $working -File|Sort-Object Name)){$manifest.Add("$(Get-WpfFileSha256 -LiteralPath $file.FullName)  $($file.Name)")};Write-WpfUtf8File (Join-Path $working '导出清单.sha256') ($manifest-join"`r`n")
        [IO.Directory]::Move($working,$final)
        [PSCustomObject]@{success=$true;mode=$Mode;root=$final;assessment=$assessment;files=@(Get-ChildItem -LiteralPath $final -File|ForEach-Object Name);generated_at=(Get-Date).ToString('o')}
    }catch{throw "生产包导出失败，未完成目录保留为：$working。$($_.Exception.Message)"}
}

function Register-WpfExportResult {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)]$Result,[Parameter(Mandatory)][string]$ProjectRoot)
    $path=[string]$Result.root;try{$root=[IO.Path]::GetFullPath($ProjectRoot).TrimEnd('\\');$full=[IO.Path]::GetFullPath($path);if($full.StartsWith($root+'\\',[StringComparison]::OrdinalIgnoreCase)){$path=$full.Substring($root.Length+1)}}catch{}
    $record=[PSCustomObject]@{path=$path;mode=[string]$Result.mode;generated_at=[string]$Result.generated_at;file_count=@($Result.files).Count;status='完整'}
    $State.last_export=$record;$State.export_history=@($State.export_history)+@($record);$State.export_output_root=Split-Path -Parent ([string]$Result.root);$State.current_step=8;$State.updated_at=(Get-Date).ToString('o');return $record
}

Export-ModuleMember -Function Initialize-WpfProductionWorkflowState,Get-WpfPromptInvalidationText,Get-WpfPromptForShot,Test-WpfPromptGate,Get-WpfPromptContext,Invoke-WpfPromptGenerationWorker,Set-WpfPromptGenerationResult,Set-WpfPromptManualEdit,Confirm-WpfPromptUsable,Set-WpfPromptCancelled,Get-WpfPromptBatchPlan,Set-WpfProductionRows,Get-WpfProductionStats,Get-WpfProductionExportAssessment,Invoke-WpfProductionExport,Get-WpfAssetExportAssessment,Invoke-WpfAssetReportExport,Register-WpfExportResult
