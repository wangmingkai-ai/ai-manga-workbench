Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Test-QualityProperty {
    param($Object,[Parameter(Mandatory)][string]$Name)
    return ($null -ne $Object -and $null -ne $Object.PSObject.Properties[$Name])
}

function Get-QualityProperty {
    param($Object,[Parameter(Mandatory)][string]$Name,$Default=$null)
    if(Test-QualityProperty $Object $Name){return $Object.$Name}
    return $Default
}

function Set-QualityProperty {
    param($Object,[Parameter(Mandatory)][string]$Name,$Value)
    $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
}

function ConvertTo-QualityArray {
    param($Value)
    if($null -eq $Value){return @()}
    if($Value -is [string]){
        return @($Value -split '[、，,；;/]' | ForEach-Object{$_.Trim()} | Where-Object{$_})
    }
    return @($Value | ForEach-Object{if($null -ne $_){[string]$_}} | Where-Object{$_})
}

function Get-QualityStableId {
    param([Parameter(Mandatory)][string]$Prefix,[Parameter(Mandatory)][string]$Seed)
    $sha=[Security.Cryptography.SHA256]::Create()
    try{$bytes=[Text.Encoding]::UTF8.GetBytes($Seed);$hash=$sha.ComputeHash($bytes);$hex=($hash|ForEach-Object{$_.ToString('x2')})-join''}finally{$sha.Dispose()}
    return ($Prefix.ToUpperInvariant()+'-'+$hex.Substring(0,12))
}

function Test-VoiceOnlyLabel {
    param([string]$Name)
    if([string]::IsNullOrWhiteSpace($Name)){return $false}
    return ($Name.Trim() -match '^(系统(?:音|播报)?|旁白|画外音|广播(?:音)?|电话(?:音|另一端)?|内心独白|心声|VO|OS|环境音)$')
}

function Get-QualitySceneLines {
    param([string]$Text)
    return @($Text -replace "`r`n","`n" -replace "`r","`n" -split "`n" | ForEach-Object{$_.Trim()} | Where-Object{$_})
}

function New-StoryboardFactTable {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$State,[string]$ScriptText='')
    $created=(Get-Date).ToString('o')
    $facts=[System.Collections.Generic.List[object]]::new()
    $stateScenes=@(Get-QualityProperty $State 'scenes' @())
    $boardScenes=@(Get-QualityProperty (Get-QualityProperty $State 'storyboard' $null) 'scenes' @())
    foreach($scene in $stateScenes){
        $sceneId=[string](Get-QualityProperty $scene 'scene_id' '')
        if(-not $sceneId){continue}
        $source=[string](Get-QualityProperty $scene 'source_text' '')
        if(-not $source){
            $legacy=[string](Get-QualityProperty $scene 'legacy_scene_id' '')
            $match=@($boardScenes|Where-Object{[string](Get-QualityProperty $_ 'scene_id' '') -in @($sceneId,$legacy)}|Select-Object -First 1)
            if($match.Count){$source=[string](Get-QualityProperty $match[0] 'source_text' '')}
        }
        if(-not $source -and $stateScenes.Count -eq 1){$source=$ScriptText}
        $lines=Get-QualitySceneLines $source
        $visibleNames=[System.Collections.Generic.List[string]]::new()
        foreach($line in $lines){
            if($line -match '^人物\s*[：:]\s*(.+)$'){
                foreach($name in @(ConvertTo-QualityArray $Matches[1])){if(-not(Test-VoiceOnlyLabel $name) -and -not $visibleNames.Contains($name)){$visibleNames.Add($name)}}
            }
        }
        $allowedCharacters=[System.Collections.Generic.List[object]]::new()
        foreach($character in @(Get-QualityProperty $State 'characters' @())){
            $name=[string](Get-QualityProperty $character 'canonical_name' (Get-QualityProperty $character 'name' ''))
            $aliases=@(Get-QualityProperty $character 'aliases' @())
            $isNamed=$visibleNames.Contains($name)
            if(-not $isNamed){foreach($alias in $aliases){if($visibleNames.Contains([string]$alias)){$isNamed=$true;break}}}
            if($isNamed){$allowedCharacters.Add([PSCustomObject]@{character_id=[string](Get-QualityProperty $character 'character_id' '');name=$name;aliases=$aliases})}
        }
        $voiceOnly=[System.Collections.Generic.List[object]]::new()
        $dialogues=[System.Collections.Generic.List[object]]::new()
        $screenText=[System.Collections.Generic.List[string]]::new()
        $actions=[System.Collections.Generic.List[string]]::new()
        $props=[System.Collections.Generic.List[object]]::new()
        foreach($prop in @(Get-QualityProperty $State 'props' @())){
            $propName=[string](Get-QualityProperty $prop 'name' '')
            if($source -and $propName -and $source.Contains($propName)){$props.Add([PSCustomObject]@{prop_id=[string](Get-QualityProperty $prop 'prop_id' '');name=$propName;aliases=@(Get-QualityProperty $prop 'aliases' @())})}
        }
        foreach($line in $lines){
            if($line -match '^(?<speaker>[^：:]{1,20})\s*[：:]\s*(?<text>.+)$'){
                $speaker=$Matches['speaker'].Trim();$text=$Matches['text'].Trim()
                if($speaker -in @('人物','道具','关键道具')){continue}
                $type='dialogue'
                if($speaker -match '旁白'){$type='narration'}elseif($speaker -match '内心独白|心声'){$type='inner_monologue'}elseif($speaker -match '系统|广播'){$type='system_audio'}elseif($speaker -match '画外音|电话|VO|OS'){$type='voice_over'}
                $dialogues.Add([PSCustomObject]@{speaker=$speaker;text=$text;type=$type;source_evidence=$line})
                if(Test-VoiceOnlyLabel $speaker){$voiceOnly.Add([PSCustomObject]@{name=$speaker;type=$type;text=$text;source_evidence=$line})}
            }
            if($line -match '(?:手机屏幕|屏幕|界面|招牌|信件|字幕卡)[^。；;]*?(?:显示|写着|出现|内容为|文字为)\s*[“"''《]?([^”"''》。，；;]+)'){
                $value=$Matches[1].Trim();if($value -and -not $screenText.Contains($value)){$screenText.Add($value)}
            }
            if($line -notmatch '^(人物|(?:关键)?道具)\s*[：:]' -and $line -notmatch '^\d+\s*[-－—]\s*\d+' -and $line -notmatch '^[^：:]{1,20}\s*[：:]'){$actions.Add($line)}
        }
        $facts.Add([PSCustomObject]@{
            scene_id=$sceneId;scene_name=[string](Get-QualityProperty $scene 'name' $sceneId)
            location=[string](Get-QualityProperty $scene 'location' '');time_of_day=[string](Get-QualityProperty $scene 'time_of_day' '')
            source_text=$source;allowed_characters=@($allowedCharacters);voice_only=@($voiceOnly);allowed_props=@($props)
            dialogues=@($dialogues);narration=@($dialogues|Where-Object type -eq 'narration');inner_monologue=@($dialogues|Where-Object type -eq 'inner_monologue')
            voice_over=@($dialogues|Where-Object type -eq 'voice_over');system_audio=@($dialogues|Where-Object type -eq 'system_audio')
            allowed_screen_text=@($screenText);explicit_actions=@($actions);unknown_facts=@()
        })
    }
    return [PSCustomObject]@{version='1.0';created_at=$created;source_hash=Get-QualityStableId 'FACT' $ScriptText;scenes=@($facts)}
}

function Initialize-StoryboardQualityState {
    param([Parameter(Mandatory)]$State)
    if(-not(Test-QualityProperty $State 'story_facts')){Set-QualityProperty $State 'story_facts' ([PSCustomObject]@{version='1.0';created_at='';source_hash='';scenes=@()})}
    if(-not(Test-QualityProperty $State 'quality_history')){Set-QualityProperty $State 'quality_history' @()}else{$State.quality_history=@($State.quality_history)}
    foreach($shot in @((Get-QualityProperty (Get-QualityProperty $State 'storyboard' $null) 'shots' @()))){
        foreach($pair in @(
            @('quality_status','未检查'),@('quality_score',0),@('validation_issues',@()),@('validation_checked_at',''),@('repair_attempts',@()),
            @('manual_override',$false),@('source_evidence',[string](Get-QualityProperty $shot 'source_excerpt' '')),@('generation_mode','旧版兼容'),@('model_raw_output',$null)
        )){if(-not(Test-QualityProperty $shot $pair[0])){Set-QualityProperty $shot $pair[0] $pair[1]}}
        $shot.validation_issues=@($shot.validation_issues);$shot.repair_attempts=@($shot.repair_attempts)
    }
    return $State
}

function New-StoryboardQualityIssue {
    param([string]$Severity,[string]$RuleCode,[string]$ShotId,[string]$Field,[string]$Message,[string]$SourceEvidence,[string]$SuggestedFix)
    $seed="$ShotId|$RuleCode|$Field|$Message"
    [PSCustomObject]@{
        issue_id=Get-QualityStableId 'ISSUE' $seed;severity=$Severity;rule_code=$RuleCode;shot_id=$ShotId;field=$Field
        message=$Message;source_evidence=$SourceEvidence;suggested_fix=$SuggestedFix;detected_at=(Get-Date).ToString('o');status='open'
    }
}

function Add-StoryboardIssue {
    param([Collections.Generic.List[object]]$Issues,[string]$Severity,[string]$Rule,[string]$ShotId,[string]$Field,[string]$Message,[string]$Evidence,[string]$Fix)
    $Issues.Add((New-StoryboardQualityIssue $Severity $Rule $ShotId $Field $Message $Evidence $Fix))
}

function Get-FactSceneForShot {
    param($State,$Shot)
    $facts=Get-QualityProperty $State 'story_facts' $null
    if($null -eq $facts){return $null}
    $sceneId=[string](Get-QualityProperty $Shot 'scene_id' '')
    $matches=@((Get-QualityProperty $facts 'scenes' @())|Where-Object scene_id -eq $sceneId|Select-Object -First 1)
    if($matches.Count){return $matches[0]}
    return $null
}

function Test-StoryboardShotQuality {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)]$Shot,[switch]$DoNotUpdateState)
    Initialize-StoryboardQualityState $State|Out-Null
    $issues=[System.Collections.Generic.List[object]]::new()
    $shotId=[string](Get-QualityProperty $Shot 'shot_id' '')
    $factScene=Get-FactSceneForShot $State $Shot
    $required=@('shot_id','scene_id','shot_number','duration_seconds','shot_size','camera_angle','camera_movement','visual_description','main_action','character_ids','prop_ids','dialogue','voice_over','sound_effect','on_screen_text','continuity_notes','source_evidence')
    $nonEmptyRequired=@('shot_id','scene_id','shot_number','duration_seconds','visual_description','main_action')
    foreach($field in $required){
        $isMissing=-not(Test-QualityProperty $Shot $field)
        if(-not $isMissing -and $nonEmptyRequired -contains $field){$isMissing=[string]::IsNullOrWhiteSpace([string](Get-QualityProperty $Shot $field ''))}
        if($isMissing){Add-StoryboardIssue $issues 'error' 'MISSING_REQUIRED_FIELD' $shotId $field "缺少必填字段或字段为空：$field" '' '补齐字段；允许为空的文本字段也必须显式存在。'}
    }
    foreach($field in @('character_ids','prop_ids','asset_ids')){
        if(Test-QualityProperty $Shot $field){$value=Get-QualityProperty $Shot $field @();if($null -ne $value -and $value -isnot [string] -and $value -isnot [System.Collections.IEnumerable]){Add-StoryboardIssue $issues 'error' 'INVALID_FIELD_TYPE' $shotId $field "$field 必须是数组或兼容的单值文本。" '' '改为JSON数组。'}}
    }
    $duration=0.0;$validDuration=$true
    try{$duration=[double](Get-QualityProperty $Shot 'duration_seconds' 0)}catch{$validDuration=$false}
    if(-not $validDuration -or $duration -lt 0.5 -or $duration -gt 30){Add-StoryboardIssue $issues 'error' 'INVALID_DURATION' $shotId 'duration_seconds' '镜头时长必须是0.5到30秒之间的数字。' '' '填写可执行的镜头时长。'}
    $allShots=@(Get-QualityProperty (Get-QualityProperty $State 'storyboard' $null) 'shots' @())
    if($shotId -and @($allShots|Where-Object{[string](Get-QualityProperty $_ 'shot_id' '') -eq $shotId}).Count -gt 1){Add-StoryboardIssue $issues 'error' 'DUPLICATE_SHOT_ID' $shotId 'shot_id' '镜头ID重复。' '' '为每个镜头使用唯一ID。'}
    $shotNumber=[int](Get-QualityProperty $Shot 'shot_number' 0)
    if($shotNumber -gt 0 -and @($allShots|Where-Object{[int](Get-QualityProperty $_ 'shot_number' 0) -eq $shotNumber -and [string](Get-QualityProperty $_ 'scene_id' '') -eq [string](Get-QualityProperty $Shot 'scene_id' '')}).Count -gt 1){Add-StoryboardIssue $issues 'error' 'DUPLICATE_SHOT_NUMBER' $shotId 'shot_number' '同一场景的镜头序号重复。' '' '重新连续编号。'}
    if($null -eq $factScene){Add-StoryboardIssue $issues 'error' 'UNKNOWN_SCENE' $shotId 'scene_id' '场景ID不在剧本事实表中。' '' '改为事实表中存在的场景ID。'}

    $characterIds=@(ConvertTo-QualityArray (Get-QualityProperty $Shot 'character_ids' @()))
    $knownCharacterIds=@(Get-QualityProperty $State 'characters' @()|ForEach-Object{[string](Get-QualityProperty $_ 'character_id' '')})
    $allowedCharacters=@($(if($null -ne $factScene){Get-QualityProperty $factScene 'allowed_characters' @()}else{@()}))
    $allowedCharacterIds=@($allowedCharacters|ForEach-Object{[string](Get-QualityProperty $_ 'character_id' '')})
    $voiceNames=@($(if($null -ne $factScene){Get-QualityProperty $factScene 'voice_only' @()|ForEach-Object{[string](Get-QualityProperty $_ 'name' '')}}else{@()}))
    foreach($id in $characterIds){
        if($knownCharacterIds -notcontains $id){Add-StoryboardIssue $issues 'error' 'UNKNOWN_CHARACTER' $shotId 'character_ids' "人物ID不存在：$id" '' '只引用统一人物表中的ID。'}
        elseif($null -ne $factScene -and $allowedCharacterIds -notcontains $id){Add-StoryboardIssue $issues 'error' 'UNSUPPORTED_STORY_FACT' $shotId 'character_ids' "人物不属于当前场景事实：$id" $factScene.source_text '移除无原文依据的人物。'}
    }
    $visual=[string](Get-QualityProperty $Shot 'visual_description' (Get-QualityProperty $Shot 'picture' ''))
    foreach($voiceName in $voiceNames){if($voiceName -and $visual -match [regex]::Escape($voiceName)){Add-StoryboardIssue $issues 'error' 'VOICE_ONLY_AS_CHARACTER' $shotId 'visual_description' "只发声对象被写入画面：$voiceName" $factScene.source_text '从视觉主体移除，放入voice_over或sound_effect。'}}
    if($visual -match '(系统音|旁白|电话音|广播音).*(站在|走入|出现在|作为人物|位于画面)'){Add-StoryboardIssue $issues 'error' 'SOUND_AS_VISUAL_SUBJECT' $shotId 'visual_description' '纯声音内容被人物化为视觉主体。' $(if($null -ne $factScene){$factScene.source_text}else{''}) '只保留声音信息并移除虚构出镜主体。'}
    foreach($name in @(ConvertTo-QualityArray (Get-QualityProperty $Shot 'characters' @()))){if(Test-VoiceOnlyLabel $name){Add-StoryboardIssue $issues 'error' 'VOICE_ONLY_AS_CHARACTER' $shotId 'characters' "只发声标签不能作为出镜人物：$name" $(if($null -ne $factScene){$factScene.source_text}else{''}) '移出人物字段。'}}

    foreach($id in @(ConvertTo-QualityArray (Get-QualityProperty $Shot 'prop_ids' @()))){if(@(Get-QualityProperty $State 'props' @()|Where-Object prop_id -eq $id).Count -eq 0){Add-StoryboardIssue $issues 'error' 'UNKNOWN_PROP' $shotId 'prop_ids' "道具ID不存在：$id" '' '只引用统一道具表中的ID。'}}
    foreach($id in @(ConvertTo-QualityArray (Get-QualityProperty $Shot 'asset_ids' @()))){if(@(Get-QualityProperty $State 'assets' @()|Where-Object asset_id -eq $id).Count -eq 0){Add-StoryboardIssue $issues 'error' 'DANGLING_REFERENCE' $shotId 'asset_ids' "素材引用悬空：$id" '' '移除引用或重新关联已有素材。'}}

    $screen=[string](Get-QualityProperty $Shot 'on_screen_text' '')
    if($screen -and $null -ne $factScene){
        $supported=$false
        foreach($allowed in @(Get-QualityProperty $factScene 'allowed_screen_text' @())){if($screen.Contains([string]$allowed) -or ([string]$allowed).Contains($screen)){$supported=$true;break}}
        if(-not $supported){Add-StoryboardIssue $issues 'error' 'UNSUPPORTED_SCREEN_TEXT' $shotId 'on_screen_text' '屏幕文字没有剧本原文依据。' $factScene.source_text '清空on_screen_text，或仅保留原文明示文字。'}
    }
    $dialogue=[string](Get-QualityProperty $Shot 'dialogue' '')
    if($dialogue -match '^\s*([^：:]{1,20})\s*[：:]'){
        $speaker=$Matches[1].Trim();$knownDialogue=$false
        if($null -ne $factScene){foreach($entry in @(Get-QualityProperty $factScene 'dialogues' @())){if([string](Get-QualityProperty $entry 'speaker' '') -eq $speaker){$knownDialogue=$true;break}}}
        if(-not $knownDialogue){Add-StoryboardIssue $issues 'error' 'DIALOGUE_SPEAKER_MISMATCH' $shotId 'dialogue' "对白说话人不符合当前场景事实：$speaker" $(if($null -ne $factScene){$factScene.source_text}else{''}) '核对原文说话人；声音标签应放入voice_over。'}
    }
    $evidence=[string](Get-QualityProperty $Shot 'source_evidence' (Get-QualityProperty $Shot 'source_excerpt' ''))
    if(-not $evidence){Add-StoryboardIssue $issues 'warning' 'MISSING_SOURCE_EVIDENCE' $shotId 'source_evidence' '镜头没有记录原文依据。' $(if($null -ne $factScene){$factScene.source_text}else{''}) '填写对应原文短句。'}
    elseif($null -ne $factScene -and $factScene.source_text -and -not $factScene.source_text.Contains($evidence)){
        Add-StoryboardIssue $issues 'error' 'UNSUPPORTED_STORY_FACT' $shotId 'source_evidence' 'source_evidence不是当前场景原文的直接片段。' $factScene.source_text '引用当前场景中实际存在的原文片段。'
    }
    if([string]::IsNullOrWhiteSpace([string](Get-QualityProperty $Shot 'shot_size' '')) -or [string]::IsNullOrWhiteSpace([string](Get-QualityProperty $Shot 'camera_angle' '')) -or [string]::IsNullOrWhiteSpace([string](Get-QualityProperty $Shot 'camera_movement' ''))){Add-StoryboardIssue $issues 'warning' 'MISSING_CAMERA_FIELD' $shotId 'camera' '景别、机位或运镜存在空项。' '' '补齐一个明确景别、机位和主要运镜。'}
    $action=[string](Get-QualityProperty $Shot 'main_action' (Get-QualityProperty $Shot 'action' ''))
    $actionCount=[regex]::Matches($action,'然后|随后|接着|并且|同时|之后|再(?:走|跑|拿|转|说|看|进入|离开)|，').Count+1
    if($actionCount -ge 4){Add-StoryboardIssue $issues 'warning' 'MULTI_ACTION_SHOT' $shotId 'main_action' '单镜头包含多个连续动作，可能难以稳定生成。' $evidence '拆分为多个原子镜头。'}
    if($visual.Length -gt 260){Add-StoryboardIssue $issues 'warning' 'LONG_VISUAL_DESCRIPTION' $shotId 'visual_description' '画面描述过长。' $evidence '只保留构图、主体、动作与可见结果。'}
    if([string]::IsNullOrWhiteSpace([string](Get-QualityProperty $Shot 'continuity_notes' ''))){Add-StoryboardIssue $issues 'info' 'CONTINUITY_NOTE_RECOMMENDED' $shotId 'continuity_notes' '建议记录镜头结束时需要延续到下一镜的状态。' $evidence '补充人物位置、视线、道具归属或画面方向。'}
    if($duration -gt 0 -and $actionCount -gt [math]::Ceiling($duration/2.0)+1){Add-StoryboardIssue $issues 'warning' 'ACTION_DURATION_MISMATCH' $shotId 'duration_seconds' '动作数量与镜头时长不匹配。' $evidence '延长时长或拆镜。'}
    if($characterIds.Count -gt 5){Add-StoryboardIssue $issues 'warning' 'TOO_MANY_CHARACTERS' $shotId 'character_ids' '同一镜头人物过多。' $evidence '减少视觉主体或拆镜。'}
    if($null -ne $factScene){
        foreach($character in @($allowedCharacters)){
            $name=[string](Get-QualityProperty $character 'name' '');$id=[string](Get-QualityProperty $character 'character_id' '')
            if($name -and ($evidence.Contains($name) -or $action.Contains($name)) -and $characterIds -notcontains $id){Add-StoryboardIssue $issues 'warning' 'MISSING_KEY_CHARACTER' $shotId 'character_ids' "镜头依据中出现关键人物但人物引用缺失：$name" $evidence '核对并补充事实表中的人物ID。'}
        }
        if(@(Get-QualityProperty $factScene 'explicit_actions' @()|Where-Object{$_ -and $evidence -eq [string]$_}).Count -and -not $action){Add-StoryboardIssue $issues 'warning' 'MISSING_KEY_ACTION' $shotId 'main_action' '镜头遗漏原文明示的主要动作。' $evidence '从原文提取一个可见主要动作。'}
        $factTime=[string](Get-QualityProperty $factScene 'time_of_day' '')
        if(($factTime -match '日|晨|早|午' -and $visual -match '夜晚|深夜|月光') -or ($factTime -match '夜|深夜' -and $visual -match '白天|日光|正午')){Add-StoryboardIssue $issues 'error' 'LOCATION_TIME_CONFLICT' $shotId 'visual_description' '画面时段与场景事实明显冲突。' $factScene.source_text '改为事实表中的场景时段。'}
    }
    $movement=[string](Get-QualityProperty $Shot 'camera_movement' (Get-QualityProperty $Shot 'camera' ''))
    $movementTokens=@(@('固定','推','拉','摇','移','跟','升','降')|Where-Object{$movement -match $_})
    if(@($movementTokens).Count -gt 2 -or ($movement -match '固定' -and @($movementTokens).Count -gt 1)){Add-StoryboardIssue $issues 'warning' 'CONFLICTING_CAMERA_MOVEMENT' $shotId 'camera_movement' '运镜指令可能互相冲突。' '' '只保留一个主要运镜。'}
    if($visual -match '彼此|那里|这边|某处|身旁' -and $visual -notmatch '左|右|前|后|近|远|内|外|对面'){Add-StoryboardIssue $issues 'warning' 'UNCLEAR_SPATIAL_RELATION' $shotId 'visual_description' '人物或物体的空间关系不够明确。' $evidence '补充可见的相对位置。'}
    if($visual -match '悲伤|震惊|压抑|紧张|绝望|愤怒|开心|恐惧|气氛' -and $visual -notmatch '表情|眼神|皱眉|落泪|握拳|后退|颤抖|呼吸|光线|阴影|动作'){Add-StoryboardIssue $issues 'warning' 'ABSTRACT_VISUAL_DESCRIPTION' $shotId 'visual_description' '画面使用抽象情绪，但缺少可见表现。' $evidence '改为可见表情、动作、光线或环境变化，不新增剧情。'}
    foreach($id in $characterIds){
        $character=@(Get-QualityProperty $State 'characters' @()|Where-Object character_id -eq $id|Select-Object -First 1)
        if($character.Count){$clothing=[string](Get-QualityProperty $character[0] 'clothing' '');if($clothing -and $visual -match '(白衣|黑衣|红衣|蓝衣|西装|校服|盔甲|长裙)' -and -not $visual.Contains($clothing)){Add-StoryboardIssue $issues 'warning' 'CHARACTER_SETTING_CONFLICT' $shotId 'visual_description' '画面服装描述可能与统一人物设定冲突。' $clothing '以统一人物设定为准并人工核对。'}}
    }

    $errorCount=@($issues|Where-Object severity -eq 'error').Count
    $warningCount=@($issues|Where-Object severity -eq 'warning').Count
    $score=[math]::Max(0,100-($errorCount*20)-($warningCount*5))
    $status=$(if($errorCount){if(@(Get-QualityProperty $Shot 'repair_attempts' @()).Count -ge 2){'自动修复失败'}else{'阻塞错误'}}elseif($warningCount){'存在警告'}else{'检查通过'})
    if(-not $DoNotUpdateState){
        $Shot.validation_issues=@($issues);$Shot.quality_score=$score;$Shot.quality_status=$status;$Shot.validation_checked_at=(Get-Date).ToString('o');$Shot.manual_override=$false
        $State.validation_issues=@($State.storyboard.shots|ForEach-Object{@(Get-QualityProperty $_ 'validation_issues' @())})
    }
    return [PSCustomObject]@{shot_id=$shotId;quality_status=$status;quality_score=$score;issues=@($issues);error_count=$errorCount;warning_count=$warningCount;info_count=@($issues|Where-Object severity -eq 'info').Count;checked_at=(Get-Date).ToString('o')}
}

function Test-AllStoryboardQuality {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$State)
    Initialize-StoryboardQualityState $State|Out-Null
    $numbersByScene=@{}
    foreach($shot in @($State.storyboard.shots)){
        $sceneId=[string](Get-QualityProperty $shot 'scene_id' '')
        if(-not $numbersByScene.ContainsKey($sceneId)){$numbersByScene[$sceneId]=[System.Collections.Generic.List[int]]::new()}
        $n=[int](Get-QualityProperty $shot 'shot_number' 0);if($n -gt 0){$numbersByScene[$sceneId].Add($n)}
    }
    $results=@($State.storyboard.shots|ForEach-Object{Test-StoryboardShotQuality -State $State -Shot $_})
    foreach($sceneId in $numbersByScene.Keys){
        $nums=@($numbersByScene[$sceneId]|Sort-Object -Unique);if($nums.Count -and (($nums[0] -ne 1) -or $nums[-1] -ne $nums.Count)){
            foreach($shot in @($State.storyboard.shots|Where-Object scene_id -eq $sceneId)){
                $issue=New-StoryboardQualityIssue 'error' 'SHOT_NUMBER_GAP' ([string]$shot.shot_id) 'shot_number' '同一场景镜头序号不连续。' '' '从1开始连续编号。'
                $shot.validation_issues+=@($issue);$shot.quality_status='阻塞错误';$shot.quality_score=[math]::Max(0,[int]$shot.quality_score-20)
            }
        }
    }
    $State.validation_issues=@($State.storyboard.shots|ForEach-Object{@(Get-QualityProperty $_ 'validation_issues' @())})
    $State.quality_history+=@([PSCustomObject]@{checked_at=(Get-Date).ToString('o');scope='all';shot_count=@($State.storyboard.shots).Count;error_count=@($State.validation_issues|Where-Object severity -eq 'error').Count;warning_count=@($State.validation_issues|Where-Object severity -eq 'warning').Count})
    return [PSCustomObject]@{results=$results;issues=@($State.validation_issues);error_count=@($State.validation_issues|Where-Object severity -eq 'error').Count;warning_count=@($State.validation_issues|Where-Object severity -eq 'warning').Count;info_count=@($State.validation_issues|Where-Object severity -eq 'info').Count}
}

function Reset-StoryboardShotQuality {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)]$Shot,[string]$Reason='分镜内容已修改')
    Initialize-StoryboardQualityState $State|Out-Null
    $Shot.quality_status='未检查';$Shot.quality_score=0;$Shot.validation_issues=@();$Shot.validation_checked_at='';$Shot.manual_override=$false
    foreach($prompt in @($State.prompts|Where-Object shot_id -eq $Shot.shot_id)){
        $prompt.status='需重新生成'
        if(-not(Test-QualityProperty $prompt 'invalidation_reasons')){Set-QualityProperty $prompt 'invalidation_reasons' @()}
        $prompt.invalidation_reasons=@($prompt.invalidation_reasons)+@($Reason)|Select-Object -Unique
    }
    $Shot.prompt_status=$(if(@($State.prompts|Where-Object shot_id -eq $Shot.shot_id).Count){'需重新生成'}else{'未生成'})
    foreach($row in @($State.production_rows|Where-Object shot_id -eq $Shot.shot_id)){$row.prompt_status=$Shot.prompt_status}
    return $Shot
}

function Confirm-StoryboardWarnings {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)]$Shot)
    if([string](Get-QualityProperty $Shot 'quality_status' '') -ne '存在警告'){throw '只有“存在警告”且没有阻塞错误的镜头可以人工确认。'}
    if(@(Get-QualityProperty $Shot 'validation_issues' @()|Where-Object severity -eq 'error').Count){throw '阻塞错误不能人工忽略。'}
    foreach($issue in @($Shot.validation_issues|Where-Object severity -eq 'warning')){$issue.status='accepted'}
    $Shot.manual_override=$true;$Shot.quality_status='人工确认通过';$Shot.validation_checked_at=(Get-Date).ToString('o')
    return $Shot
}

function Test-StoryboardPromptGate {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)]$Shot)
    $status=[string](Get-QualityProperty $Shot 'quality_status' '未检查')
    if($status -eq '未检查'){$null=Test-StoryboardShotQuality -State $State -Shot $Shot;$status=[string]$Shot.quality_status}
    if($status -in @('检查通过','人工确认通过')){return [PSCustomObject]@{allowed=$true;requires_confirmation=$false;status=$status;message='质量门禁通过。'}}
    if($status -eq '存在警告'){return [PSCustomObject]@{allowed=$false;requires_confirmation=$true;status=$status;message='镜头存在警告，需人工确认后才能生成提示词。'}}
    return [PSCustomObject]@{allowed=$false;requires_confirmation=$false;status=$status;message=('镜头质量状态为“{0}”，不能生成提示词。请先修复并重新检查。' -f $status)}
}

function Get-StoryboardRepairFailureKind {
    param([string]$Message)
    if($Message -match '没有启动|连接.*拒绝|actively refused'){return 'service_not_started'}
    if($Message -match '超时|timed out|timeout'){return 'timeout'}
    if($Message -match '没有返回|空|null'){return 'empty_response'}
    if($Message -match 'JSON|截断'){return 'invalid_json'}
    return 'model_error'
}

function New-StoryboardRepairPrompt {
    param([Parameter(Mandatory)]$Shot,[Parameter(Mandatory)]$FactScene,[Parameter(Mandatory)]$Issues)
    $blocking=@($Issues|Where-Object severity -eq 'error'|ForEach-Object{[PSCustomObject]@{rule_code=$_.rule_code;field=$_.field;message=$_.message;suggested_fix=$_.suggested_fix}})
    $shotJson=$Shot|ConvertTo-Json -Depth 20 -Compress
    $factJson=$FactScene|ConvertTo-Json -Depth 20 -Compress
    $errorJson=$blocking|ConvertTo-Json -Depth 10 -Compress
    return @"
你只修复一个AI漫剧分镜JSON。禁止改写没有报错的核心剧情，禁止新增事实。只返回修复后的单个镜头JSON对象，不要解释。
原始镜头：$shotJson
对应剧本事实表：$factJson
必须修复的错误：$errorJson
所有ID只能来自事实表或原镜头的有效引用；纯声音对象不能出现在character_ids或视觉主体；没有原文依据时on_screen_text必须为空。
"@
}

function Merge-RepairedStoryboardShot {
    param([Parameter(Mandatory)]$Original,[Parameter(Mandatory)]$Candidate)
    $protected=@('shot_id','scene_id','shot_number','repair_attempts','model_raw_output','generation_mode','review_status','prompt_status','production_status','quality_status','quality_score','validation_issues','validation_checked_at','manual_override')
    foreach($property in @($Candidate.PSObject.Properties)){
        if($protected -notcontains $property.Name){Set-QualityProperty $Original $property.Name $property.Value}
    }
    if(Test-QualityProperty $Candidate 'visual_description'){$Original.picture=[string]$Candidate.visual_description}
    if(Test-QualityProperty $Candidate 'main_action'){$Original.action=[string]$Candidate.main_action}
    if(Test-QualityProperty $Candidate 'camera_movement'){$Original.camera=[string]$Candidate.camera_movement}
    if(Test-QualityProperty $Candidate 'sound_effect'){$Original.audio=[string]$Candidate.sound_effect}
    if(Test-QualityProperty $Candidate 'source_evidence'){$Original.source_excerpt=[string]$Candidate.source_evidence}
    $Original.generation_mode='AI定向修复';$Original.model_raw_output=$Candidate
    return $Original
}

function Invoke-StoryboardShotRepair {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)]$Shot,[Parameter(Mandatory)][scriptblock]$ModelInvoker,[string]$Model='qwen3.5-local:4b',[int]$MaxAttempts=2,[switch]$ForceRegenerate)
    Initialize-StoryboardQualityState $State|Out-Null
    if($MaxAttempts -gt 2){$MaxAttempts=2}
    $existing=@($Shot.repair_attempts).Count
    if($existing -ge $MaxAttempts){$Shot.quality_status='自动修复失败';return [PSCustomObject]@{success=$false;status='limit_reached';attempts_used=$existing;shot=$Shot}}
    $result=Test-StoryboardShotQuality -State $State -Shot $Shot
    if($ForceRegenerate -and $result.error_count -eq 0){
        $forced=New-StoryboardQualityIssue 'error' 'MANUAL_REGENERATION_REQUEST' ([string]$Shot.shot_id) 'all' '用户要求只重新生成当前镜头。' ([string](Get-QualityProperty $Shot 'source_evidence' '')) '依据事实表重新生成当前镜头，保持核心剧情不变。'
        $result=[PSCustomObject]@{shot_id=$Shot.shot_id;quality_status='阻塞错误';quality_score=$Shot.quality_score;issues=@($forced);error_count=1;warning_count=0;info_count=0;checked_at=(Get-Date).ToString('o')}
    }
    while($result.error_count -gt 0 -and @($Shot.repair_attempts).Count -lt $MaxAttempts){
        $fact=Get-FactSceneForShot $State $Shot
        if($null -eq $fact){break}
        $number=@($Shot.repair_attempts).Count+1;$started=Get-Date;$original=$Shot|ConvertTo-Json -Depth 30|ConvertFrom-Json
        $record=[PSCustomObject]@{attempt_number=$number;started_at=$started.ToString('o');completed_at='';duration_seconds=0;model=$Model;input_errors=@($result.issues|Where-Object severity -eq 'error'|ForEach-Object rule_code);original_shot=$original;result_shot=$null;remaining_errors=@();status='running';failure_kind='';error_message=''}
        $Shot.quality_status='自动修复中'
        try{
            $prompt=New-StoryboardRepairPrompt -Shot $Shot -FactScene $fact -Issues $result.issues
            $candidate=& $ModelInvoker $prompt $Model
            if($null -eq $candidate){throw '模型返回空内容。'}
            Merge-RepairedStoryboardShot -Original $Shot -Candidate $candidate|Out-Null
            $result=Test-StoryboardShotQuality -State $State -Shot $Shot
            $record.result_shot=$candidate;$record.remaining_errors=@($result.issues|Where-Object severity -eq 'error'|ForEach-Object rule_code);$record.status=$(if($result.error_count -eq 0){'passed'}else{'failed_validation'})
        }catch{
            $record.status='model_failed';$record.failure_kind=Get-StoryboardRepairFailureKind $_.Exception.Message;$record.error_message=$_.Exception.Message
            $result=Test-StoryboardShotQuality -State $State -Shot $Shot
        }finally{
            $record.completed_at=(Get-Date).ToString('o');$record.duration_seconds=[math]::Round(((Get-Date)-$started).TotalSeconds,3);$Shot.repair_attempts=@($Shot.repair_attempts)+@($record)
        }
        if($result.error_count -eq 0){break}
    }
    if($result.error_count -gt 0 -and @($Shot.repair_attempts).Count -ge $MaxAttempts){$Shot.quality_status='自动修复失败'}
    return [PSCustomObject]@{success=($result.error_count -eq 0);status=$Shot.quality_status;attempts_used=@($Shot.repair_attempts).Count;shot=$Shot;issues=@($result.issues)}
}

Export-ModuleMember -Function New-StoryboardFactTable,Initialize-StoryboardQualityState,Test-StoryboardShotQuality,Test-AllStoryboardQuality,Reset-StoryboardShotQuality,Confirm-StoryboardWarnings,Test-StoryboardPromptGate,New-StoryboardRepairPrompt,Invoke-StoryboardShotRepair,Test-VoiceOnlyLabel
