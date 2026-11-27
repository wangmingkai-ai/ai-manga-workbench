Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'model_startup.psm1') -DisableNameChecking

$script:LocalApi = 'http://127.0.0.1:11434'
$script:DefaultModel = 'qwen3.5-local:4b'
$script:LlamaApi = 'http://127.0.0.1:11435'
$script:LlamaModel = 'qwen3.5-local:4b'
$script:LlamaModelFile = Join-Path $PSScriptRoot '本地模型\Qwen3.5-4B-q6_k_m.gguf'
$script:PortableLlamaDir = Join-Path $PSScriptRoot '便携运行环境\llama.cpp'
$script:LlamaServerExe = Join-Path $script:PortableLlamaDir 'llama-server.exe'

function Test-LlamaService {
    if(-not(Test-ModelLoopbackPort -Port 11435)){return $false}
    try {
        $health = Invoke-RestMethod -Uri "$script:LlamaApi/health" -TimeoutSec 3
        return ([string]$health.status -eq 'ok')
    } catch { return $false }
}

function Test-LocalTextGpu {
    $vulkan=Join-Path $script:PortableLlamaDir 'ggml-vulkan.dll'
    if(-not(Test-Path -LiteralPath $vulkan -PathType Leaf)){return $false}
    try{$names=@(& nvidia-smi --query-gpu=name --format=csv,noheader 2>$null);return @($names|Where-Object{-not[string]::IsNullOrWhiteSpace([string]$_)}).Count-gt0}catch{return $false}
}

function Start-LocalTextModelProcess {
    param([string]$Model = $script:LlamaModel)
    if($Model -ne $script:LlamaModel){return Get-LocalTextModelStatus -Model $Model}
    if(Test-LlamaService){return [PSCustomObject]@{Started=$false;AlreadyReady=$true;Existing=$true;ProcessId=$null;Status=(Get-LocalTextModelStatus -Model $Model)}}
    if(-not (Test-Path -LiteralPath $script:LlamaServerExe -PathType Leaf)){throw "找不到 llama.cpp 运行器：$script:LlamaServerExe"}
    if(-not (Test-Path -LiteralPath $script:LlamaModelFile -PathType Leaf)){throw "找不到 Qwen3.5 模型：$script:LlamaModelFile"}
    $existingServer=$false
    try{$existingServer=@(Get-CimInstance Win32_Process -Filter "Name='llama-server.exe'" -ErrorAction Stop|Where-Object{$_.CommandLine -match '(?:--port\s+|--port=)11435(?:\s|$)'}).Count -gt 0}catch{$existingServer=@(Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue).Count -gt 0}
    if($existingServer){return [PSCustomObject]@{Started=$false;AlreadyReady=$false;Existing=$true;ProcessId=$null;Status=(Get-LocalTextModelStatus -Model $Model)}}
    $logRoot=Join-Path $PSScriptRoot '便携运行环境\日志'
    if(-not(Test-Path -LiteralPath $logRoot -PathType Container)){[IO.Directory]::CreateDirectory($logRoot)|Out-Null}
    $stderr=Join-Path $logRoot 'llama-server.stderr.log'
    $memoryGB=0
    try{$memoryGB=[math]::Round((Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).TotalPhysicalMemory/1GB)}catch{}
    $useGpu=Test-LocalTextGpu
    $context=$(if($useGpu){8192}elseif($memoryGB -ge 24){16384}else{8192})
    $backendArguments=$(if($useGpu){@('-ngl','99','-np','1','-fa','on','-b','1024','-ub','512')}else{@('-ngl','0','-np','1','-b','512','-ub','512')})
    $loadMode=Get-PortableTextLoadMode -ModelPath $script:LlamaModelFile
    $argumentParts=@('-m',('"{0}"' -f $script:LlamaModelFile),'--host','127.0.0.1','--port','11435')+@($backendArguments)+@('-c',[string]$context,'--jinja','--no-webui','--reasoning','off','--load-mode',$loadMode,'--log-file',('"{0}"' -f $stderr))
    $arguments=$argumentParts-join' '
    # Keep the model detached from the short-lived helper's output pipes.
    $process=Start-Process -FilePath $script:LlamaServerExe -ArgumentList $arguments -WorkingDirectory $script:PortableLlamaDir -WindowStyle Hidden -PassThru
    return [PSCustomObject]@{Started=$true;AlreadyReady=$false;Existing=$false;ProcessId=[int]$process.Id;LoadMode=$loadMode;Status=(Get-LocalTextModelStatus -Model $Model)}
}

function Wait-LocalTextModelService {
    param([string]$Model = $script:LlamaModel,[int]$WaitSeconds = 420)
    if($Model -ne $script:LlamaModel){return Get-LocalTextModelStatus -Model $Model}
    if(Test-LlamaService){return Get-LocalTextModelStatus -Model $Model}
    $deadline=(Get-Date).AddSeconds($WaitSeconds)
    do {
        Start-Sleep -Milliseconds 500
        if(Test-LlamaService){return Get-LocalTextModelStatus -Model $Model}
    } while((Get-Date) -lt $deadline)
    $tail='';$stderr=Join-Path $PSScriptRoot '便携运行环境\日志\llama-server.stderr.log'
    if(Test-Path -LiteralPath $stderr){try{$tail=(Get-Content -LiteralPath $stderr -Tail 8 -Encoding UTF8 -ErrorAction Stop)-join "`n"}catch{$tail='模型日志暂不可读取。'}}
    throw "Qwen3.5 本地服务启动超时。`n$tail"
}

function Start-LocalTextModelService {
    param([string]$Model = $script:LlamaModel,[int]$WaitSeconds = 420)
    if($Model -ne $script:LlamaModel){return Get-LocalTextModelStatus -Model $Model}
    $launch=Start-LocalTextModelProcess -Model $Model
    if($launch.AlreadyReady){return $launch.Status}
    return Wait-LocalTextModelService -Model $Model -WaitSeconds $WaitSeconds
}

function Get-LocalTextModelStatus {
    param([string]$Model = $script:DefaultModel)
    if($Model -eq $script:LlamaModel){
        $online=Test-LlamaService
        $available=(Test-Path -LiteralPath $script:LlamaServerExe -PathType Leaf) -and (Test-Path -LiteralPath $script:LlamaModelFile -PathType Leaf)
        return [PSCustomObject]@{Online=$online;Version='llama.cpp b10679';ModelReady=($online -and $available);Models=@($script:LlamaModel);Model=$Model;Available=$available;Backend='llama.cpp'}
    }
    try {
        $version = Invoke-RestMethod -Uri "$script:LocalApi/api/version" -TimeoutSec 5
        $tags = Invoke-RestMethod -Uri "$script:LocalApi/api/tags" -TimeoutSec 10
        $models = @($tags.models | ForEach-Object name)
        [PSCustomObject]@{ Online=$true; Version=$version.version; ModelReady=($models -contains $Model); Models=$models; Model=$Model }
    } catch {
        [PSCustomObject]@{ Online=$false; Version=''; ModelReady=$false; Models=@(); Model=$Model; Error=$_.Exception.Message }
    }
}

function Invoke-LocalJsonChat {
    param(
        [Parameter(Mandatory)][string]$Prompt,
        [string]$Model = $script:DefaultModel,
        [int]$Context = 16384,
        [int]$Predict = 12000,
        [bool]$Think = $true,
        [switch]$RequireExistingService
    )
    if($Model -eq $script:LlamaModel){
        if($RequireExistingService){
            if(-not(Test-LlamaService)){throw '[TEXT_SERVICE_NOT_READY] 文本服务已退出或尚未就绪，请从工作台重新启动模型后再分析。'}
        }else{$status=Start-LocalTextModelService -Model $Model}
        $body=@{
            model='qwen3.5-local';stream=$false;temperature=0.2;max_tokens=$Predict
            messages=@(@{role='user';content=$Prompt})
            response_format=@{type='json_object'}
            reasoning='off'
        } | ConvertTo-Json -Depth 10 -Compress
        $response=Invoke-RestMethod -Method Post -Uri "$script:LlamaApi/v1/chat/completions" -ContentType 'application/json; charset=utf-8' -Body $body -TimeoutSec 600
        $content=([string]$response.choices[0].message.content).Trim()
        $content=$content -replace '^\s*```(?:json)?\s*','' -replace '\s*```\s*$',''
        try{$parsed=$content|ConvertFrom-Json}catch{
            $badJsonRoot=Join-Path $PSScriptRoot '便携运行环境\日志'
            if(-not(Test-Path -LiteralPath $badJsonRoot -PathType Container)){[IO.Directory]::CreateDirectory($badJsonRoot)|Out-Null}
            $badJsonPath=Join-Path $badJsonRoot '最近一次无效JSON.txt'
            try{[IO.File]::WriteAllText($badJsonPath,$content,(New-Object Text.UTF8Encoding($true)))}catch{}
            $looksTruncated=($content.Length -gt 1000 -and $content.TrimEnd() -notmatch '[}\]]\s*$')
            $reason=$(if($looksTruncated){'输出在结尾被截断'}else{'JSON格式不完整'})
            throw "Qwen3.5 $reason（输出长度 $($content.Length) 字符）。原始结果已保存到：$badJsonPath"
        }
        if($null -eq $parsed){throw 'Qwen3.5 返回了 null，请重试。'}
        return $parsed
    }
    $status = Get-LocalTextModelStatus -Model $Model
    if (-not $status.Online) { throw '本地模型服务没有启动。请先启动 Ollama。' }
    if (-not $status.ModelReady) { throw "本地模型尚未安装：$Model" }
    $body = @{
        model=$Model; stream=$false; think=$Think; format='json'
        messages=@(@{ role='user'; content=$Prompt })
        options=@{ temperature=0.2; num_predict=$Predict; num_ctx=$Context }
    } | ConvertTo-Json -Depth 10 -Compress
    $response = Invoke-RestMethod -Method Post -Uri "$script:LocalApi/api/chat" -ContentType 'application/json; charset=utf-8' -Body $body -TimeoutSec 300
    $content = ([string]$response.message.content).Trim()
    $content = $content -replace '^\s*```(?:json)?\s*','' -replace '\s*```\s*$',''
    try { $parsed=$content | ConvertFrom-Json }
    catch { throw "模型返回的不是有效 JSON：$($_.Exception.Message)" }
    if($null -eq $parsed){throw '本地模型返回了 null。请重试，或在顶部更换更强的 Ollama 模型。'}
    return $parsed
}

function Get-EpisodeCode {
    param([string]$Text,[string]$Hint='')
    if ($Hint -match 'EP\s*0*(\d+)') { return 'EP{0:D2}' -f [int]$Matches[1] }
    if ($Text -match '第\s*(\d+)\s*集') { return 'EP{0:D2}' -f [int]$Matches[1] }
    if ($Text -match '(?m)^\s*(\d+)\s*[-－—]\s*\d+') { return 'EP{0:D2}' -f [int]$Matches[1] }
    return 'EP待确认'
}

function Get-ObjectValue {
    param($Object,[string]$Name,$Default='')
    if ($null -eq $Object) { return $Default }
    if ($Object -is [System.Collections.IDictionary]) {
        if (-not $Object.Contains($Name) -or $null -eq $Object[$Name]) { return $Default }
        return $Object[$Name]
    }
    $member = Get-Member -InputObject $Object -Name $Name -MemberType NoteProperty,Property,AliasProperty,ScriptProperty,CodeProperty -ErrorAction SilentlyContinue
    if ($null -eq $member) { return $Default }
    $value = $Object.$Name
    if ($null -eq $value) { return $Default }
    return $value
}

function Find-NestedNamedValue {
    param($Object,[string[]]$Names,[int]$Depth=0)
    if($null -eq $Object -or $Depth -gt 6 -or $Object -is [string] -or $Object -is [ValueType]){return $null}
    if($Object -is [System.Collections.IDictionary]){
        foreach($name in $Names){if($Object.Contains($name) -and $null -ne $Object[$name]){return $Object[$name]}}
        foreach($value in $Object.Values){$found=Find-NestedNamedValue -Object $value -Names $Names -Depth ($Depth+1);if($null -ne $found){return $found}}
        return $null
    }
    if($Object -is [System.Collections.IEnumerable]){
        foreach($item in $Object){$found=Find-NestedNamedValue -Object $item -Names $Names -Depth ($Depth+1);if($null -ne $found){return $found}}
        return $null
    }
    $members=@(Get-Member -InputObject $Object -MemberType NoteProperty,Property -ErrorAction SilentlyContinue)
    foreach($name in $Names){$member=@($members|Where-Object Name -eq $name|Select-Object -First 1);if($member.Count){$value=$Object.$name;if($null -ne $value){return $value}}}
    foreach($member in $members){$value=$Object.($member.Name);$found=Find-NestedNamedValue -Object $value -Names $Names -Depth ($Depth+1);if($null -ne $found){return $found}}
    return $null
}

function Convert-PromptValueToText {
    param($Value)
    if($null -eq $Value){return ''}
    if($Value -is [string]){return $Value.Trim()}
    $lines=[System.Collections.Generic.List[string]]::new()
    $members=@(Get-Member -InputObject $Value -MemberType NoteProperty,Property -ErrorAction SilentlyContinue)
    foreach($member in $members){
        $part=$Value.($member.Name)
        if($null -eq $part){continue}
        if($part -is [System.Collections.IEnumerable] -and $part -isnot [string]){$text=@($part|ForEach-Object{[string]$_}) -join "`n"}else{$text=[string]$part}
        if(-not [string]::IsNullOrWhiteSpace($text)){$lines.Add("[$(($member.Name -replace '_',' ').ToUpperInvariant())]");$lines.Add($text.Trim());$lines.Add('')}
    }
    return ($lines -join "`n").Trim()
}

function Get-ProductionSoundText {
    param([string]$Audio)
    if ([string]::IsNullOrWhiteSpace($Audio)) { return '自然环境声与动作产生的拟音' }
    $parts = @($Audio -split '[；;。\r\n]+' | ForEach-Object { $_.Trim() } | Where-Object {
        $_ -and $_ -notmatch '(?i)(背景音乐|配乐|音乐|BGM|music\s*bed|background\s*score|soundtrack)'
    })
    if ($parts.Count -eq 0) { return '自然环境声与动作产生的拟音' }
    return ($parts -join '；')
}

function Enforce-CleanSoundPrompt {
    param([string]$PromptText)
    $cleanLines = @($PromptText -split "`r?`n" | Where-Object {
        -not ($_ -match '(?i)(^\s*\(music\)|background\s+music\s*:|music\s+bed|background\s+score|soundtrack)' -and
              $_ -notmatch '(?i)(\bno\b|without|禁止|不得|strictly\s+only)')
    })
    $soundRule='[SOUND] Strictly only naturally occurring sound and foley, no music allowed.'
    $clean = ($cleanLines -join "`n").Trim()
    $clean=($clean -replace [regex]::Escape($soundRule),'')
    $clean=($clean -replace '(?i)No background music\.','').Trim()
    $clean += "`n`n$soundRule`nNo background music."
    return $clean.Trim()
}

function Test-SeedancePromptQuality {
    param([string]$PromptText)
    $issues=[System.Collections.Generic.List[string]]::new()
    $score=100
    foreach($section in @('[参考素材绑定]','[一句话生成目标]','[连续时间轴 / 镜头]','[全程恒定项与补充说明]')){
        if(-not $PromptText.Contains($section)){$issues.Add("缺少中文结构块：$section");$score-=8}
    }
    if([regex]::Matches($PromptText,'[\p{IsCJKUnifiedIdeographs}]').Count -lt 150){$issues.Add('中文正文信息量不足');$score-=25}
    $endStateCount=[regex]::Matches($PromptText,'(?i)(?:End state|结束状态)\s*[:：]').Count
    if($endStateCount -lt 2){$issues.Add('连续时间段没有分别写明 End state');$score-=15}
    if($PromptText -notmatch '(?i)(Use only for|仅参考|只参考)' -or $PromptText -notmatch '(?i)(Do not inherit|不要继承|不参考)'){$issues.Add('素材绑定缺少职责或排除项');$score-=12}
    if([regex]::Matches($PromptText,'(?i)\b\d+\s*-\s*\d+\s*(?:seconds|s|秒)\b').Count -lt 2){$issues.Add('缺少两个以上连续时间段');$score-=10}
    if($PromptText -notmatch '\[SOUND\] Strictly only naturally occurring sound and foley, no music allowed\.'){$issues.Add('缺少干净声轨强约束');$score-=15}
    if($PromptText -match '(?i)(cinematic|stunning|breathtaking|ethereal|majestic|hyper-realistic|masterpiece|award-winning|8K|ultra-detailed|epic|电影感|震撼|史诗|高级感|杰作)'){$issues.Add('仍含空泛或无效风格词');$score-=10}
    if($PromptText.Length -lt 500){$issues.Add('提示词信息量偏少');$score-=10}
    if($PromptText.Length -gt 10000){$issues.Add('超过建议的提示词长度');$score-=10}
    if($score -lt 0){$score=0}
    [PSCustomObject]@{score=$score;passed=($score -ge 85);issues=@($issues);checked_at=(Get-Date).ToString('o')}
}

function Convert-ToNormalizedShot {
    param($Shot,[string]$SceneId,[int]$ShotIndex)
    $shotId = [string](Get-ObjectValue $Shot 'shot_id' '')
    if ([string]::IsNullOrWhiteSpace($shotId)) { $shotId = "$SceneId-SH{0:D3}" -f $ShotIndex }
    $duration = 4.0
    try { $duration = [math]::Max(1,[double](Get-ObjectValue $Shot 'duration_seconds' 4)) } catch { $duration=4.0 }
    $visual=[string](Get-ObjectValue $Shot 'visual_description' (Get-ObjectValue $Shot 'picture' ''))
    $action=[string](Get-ObjectValue $Shot 'main_action' (Get-ObjectValue $Shot 'action' ''))
    $movement=[string](Get-ObjectValue $Shot 'camera_movement' (Get-ObjectValue $Shot 'camera' ''))
    $sound=[string](Get-ObjectValue $Shot 'sound_effect' (Get-ObjectValue $Shot 'audio' ''))
    $evidence=[string](Get-ObjectValue $Shot 'source_evidence' (Get-ObjectValue $Shot 'source_excerpt' ''))
    [PSCustomObject]@{
        shot_id=$shotId; scene_id=$SceneId; shot_number=[int](Get-ObjectValue $Shot 'shot_number' $ShotIndex);duration_seconds=$duration
        shot_size=[string](Get-ObjectValue $Shot 'shot_size' '待确认')
        camera_angle=[string](Get-ObjectValue $Shot 'camera_angle' '平视')
        camera_movement=$movement
        visual_description=$visual
        main_action=$action
        character_ids=@(Get-ObjectValue $Shot 'character_ids' @())
        prop_ids=@(Get-ObjectValue $Shot 'prop_ids' @())
        asset_ids=@(Get-ObjectValue $Shot 'asset_ids' @())
        dialogue=[string](Get-ObjectValue $Shot 'dialogue' '')
        voice_over=[string](Get-ObjectValue $Shot 'voice_over' '')
        sound_effect=$sound
        on_screen_text=[string](Get-ObjectValue $Shot 'on_screen_text' '')
        continuity_notes=[string](Get-ObjectValue $Shot 'continuity_notes' '')
        source_evidence=$evidence
        picture=$visual
        start_state=[string](Get-ObjectValue $Shot 'start_state' '')
        action=$action
        end_state=[string](Get-ObjectValue $Shot 'end_state' '')
        characters=(@((Get-ObjectValue $Shot 'characters' @())) -join '、')
        audio=$sound
        camera=$movement
        required_references=(@((Get-ObjectValue $Shot 'required_references' @())) -join '、')
        risk=[string](Get-ObjectValue $Shot 'risk' '待评估')
        source_excerpt=$evidence
        review_status='待审核'; prompt_status='未生成'; production_status='未开始'
        quality_status='未检查';quality_score=0;validation_issues=@();validation_checked_at='';repair_attempts=@();manual_override=$false
        generation_mode='AI生成';model_raw_output=($Shot|ConvertTo-Json -Depth 20|ConvertFrom-Json);updated_at=(Get-Date).ToString('o')
    }
}

function Normalize-StoryboardResult {
    param([Parameter(Mandatory)]$Result,[Parameter(Mandatory)][string]$EpisodeCode)
    $wrapper=Get-ObjectValue $Result 'storyboard' $null
    if($null -eq $wrapper){$wrapper=Get-ObjectValue $Result 'data' $null}
    if($null -eq $wrapper){$wrapper=Get-ObjectValue $Result 'result' $null}
    if($null -ne $wrapper -and $null -ne (Get-ObjectValue $wrapper 'scenes' $null)){$Result=$wrapper}
    $scenes = @((Get-ObjectValue $Result 'scenes' @()))
    $shots = [System.Collections.Generic.List[object]]::new()
    $normalizedScenes = [System.Collections.Generic.List[object]]::new()
    $sceneIndex = 0
    $currentSceneId = "$EpisodeCode-SC01"
    $globalShotIndex = 0
    foreach ($scene in $scenes) {
        if (-not [string]::IsNullOrWhiteSpace([string](Get-ObjectValue $scene 'shot_id' '')) -and $null -eq (Get-ObjectValue $scene 'shots' $null)) {
            $globalShotIndex++
            $shots.Add((Convert-ToNormalizedShot -Shot $scene -SceneId $currentSceneId -ShotIndex $globalShotIndex))
            continue
        }
        $sceneIndex++
        $sceneId = [string](Get-ObjectValue $scene 'scene_id' '')
        if ([string]::IsNullOrWhiteSpace($sceneId)) { $sceneId = "$EpisodeCode-SC{0:D2}" -f $sceneIndex }
        $currentSceneId = $sceneId
        $normalizedScenes.Add($scene)
        $shotIndex = 0
        foreach ($shot in @((Get-ObjectValue $scene 'shots' @()))) {
            $shotIndex++
            $globalShotIndex++
            $shots.Add((Convert-ToNormalizedShot -Shot $shot -SceneId $sceneId -ShotIndex $shotIndex))
        }
    }
    foreach ($shot in @((Get-ObjectValue $Result 'shots' @()))) {
        $globalShotIndex++
        $sceneId=[string](Get-ObjectValue $shot 'scene_id' $currentSceneId)
        $shots.Add((Convert-ToNormalizedShot -Shot $shot -SceneId $sceneId -ShotIndex $globalShotIndex))
    }
    [PSCustomObject]@{
        episode_id=$EpisodeCode
        episode_title=[string](Get-ObjectValue $Result 'episode_title' '')
        summary=[string](Get-ObjectValue $Result 'summary' '')
        scenes=@($normalizedScenes); shots=@($shots)
        missing_assets=@((Get-ObjectValue $Result 'missing_assets' @()))
        open_questions=@((Get-ObjectValue $Result 'open_questions' @()))
        raw_result=$Result
        created_at=(Get-Date).ToString('o')
    }
}

function Invoke-StoryboardDraft {
    param(
        [Parameter(Mandatory)][string]$ScriptText,
        [string]$ProjectName='AI漫剧项目',
        [string]$EpisodeHint='',
        [string]$Model=$script:DefaultModel,
        $FactTable=$null
    )
    if ([string]::IsNullOrWhiteSpace($ScriptText)) { throw '剧本文本为空。' }
    $episodeCode = Get-EpisodeCode -Text $ScriptText -Hint $EpisodeHint
    $sceneChunks=[System.Collections.Generic.List[object]]::new()
    $normalizedText=$ScriptText -replace "`r`n","`n" -replace "`r","`n"
    $headingPattern='(?m)^(?<heading>\s*(?:#{1,6}\s*)?\d+\s*[-－—\.]\s*\d+\s+[^\n]+)$'
    $headingMatches=[regex]::Matches($normalizedText,$headingPattern)
    if($headingMatches.Count -gt 0){
        $firstIndex=$headingMatches[0].Index
        $preamble=$(if($firstIndex -gt 0 -and $firstIndex -le 800){$normalizedText.Substring(0,$firstIndex).Trim()}else{''})
        for($i=0;$i -lt $headingMatches.Count;$i++){
            $start=$headingMatches[$i].Index
            $end=$(if($i+1 -lt $headingMatches.Count){$headingMatches[$i+1].Index}else{$normalizedText.Length})
            $sceneText=$normalizedText.Substring($start,$end-$start).Trim()
            if($preamble){$sceneText="$preamble`n$sceneText"}
            $sceneChunks.Add([PSCustomObject]@{Index=$i+1;Text=$sceneText;Heading=$headingMatches[$i].Groups['heading'].Value.Trim()})
        }
    }else{
        $sceneChunks.Add([PSCustomObject]@{Index=1;Text=$normalizedText.Trim();Heading='场次标题待确认'})
    }

    $allScenes=[System.Collections.Generic.List[object]]::new()
    $allMissing=[System.Collections.Generic.List[object]]::new()
    $allQuestions=[System.Collections.Generic.List[string]]::new()
    $summaries=[System.Collections.Generic.List[string]]::new()
    $episodeTitle=''
    $rawOutputs=[System.Collections.Generic.List[object]]::new()

    foreach($chunk in $sceneChunks){
        $sceneId="$episodeCode-SC{0:D2}" -f [int]$chunk.Index
        $factScene=$null
        if($null -ne $FactTable){$factScene=@((Get-ObjectValue $FactTable 'scenes' @())|Where-Object scene_id -eq $sceneId|Select-Object -First 1)}
        $factJson=$(if(@($factScene).Count){$factScene[0]|ConvertTo-Json -Depth 15 -Compress}else{'{"note":"本场事实表不可用，只能逐字依据本场原文。"}'})
        $prompt = @"
你是一套中文AI漫剧剧本拆解与原子分镜系统。项目：$ProjectName，集数：$episodeCode。

当前只处理一个场次：$($chunk.Heading)。这是整集按场次分批处理的一部分。只输出本场，不复述其他场次。

必须忠实转换，不改剧情，不新增人物关系、证据、事件结果或反转。区分原文事实、视觉化和推断；不确定内容放入 open_questions。不要按句号或每句对白机械切镜。dialogue 字段专门填写人物台词、心声、VO、OS、旁白或系统播报，并保留说话者及类型；audio 字段只填写画面现场能够发生的环境声和动作音效，不得填写背景音乐、配乐或BGM。原文没有明确要求字幕时，禁止生成黑屏、字幕卡、屏幕文字镜头。纯声音对象不得当作出镜人物。

每个镜头必须是可拍摄的原子镜头：连续时空、一个主导景别、一个主要注意力中心、一个主要行动单元、明确开始状态、动作结果、结束状态和一个主要运镜。出现反打、景别跨级、关键道具特写、独立反应或新信息结果时拆镜。心理和氛围必须转成摄像机或麦克风能记录的动作、空间、光线或声音，但不得改变事实。

以下事实表是允许信息的上限。人物ID、道具ID、声音类型和屏幕文字必须服从事实表；不能因为“系统音、旁白、广播音、电话音”有说话内容就让它们出镜：
$factJson

只返回一个JSON对象，不要Markdown或解释。结构：
{
  "episode_title":"",
  "summary":"",
  "scenes":[{
    "scene_id":"$sceneId",
    "slugline":"",
    "event":"",
    "characters":[],
    "shots":[{
      "shot_id":"$sceneId-SH001",
      "shot_number":1,
      "duration_seconds":4,
      "shot_size":"全景/中景/近景/特写等",
      "camera_angle":"平视/俯视/仰视等",
      "camera_movement":"一个主要运镜或固定",
      "visual_description":"可见画面和构图",
      "main_action":"一个主要行动单元",
      "character_ids":[],
      "prop_ids":[],
      "dialogue":"现场人物对白；没有则为空字符串",
      "voice_over":"旁白/心声/VO/OS/系统播报；没有则为空字符串",
      "sound_effect":"仅环境声和动作音效",
      "on_screen_text":"仅原文明示可见文字；否则为空字符串",
      "continuity_notes":"与前后镜头衔接所需的可见状态",
      "source_evidence":"必须逐字摘自本场原文的短句",
      "picture":"与visual_description相同，兼容旧界面",
      "start_state":"可见开始状态",
      "action":"与main_action相同，兼容旧界面",
      "end_state":"可见结束状态",
      "characters":[],
      "audio":"与sound_effect相同，禁止背景音乐、配乐和BGM",
      "camera":"与camera_movement相同，兼容旧界面",
      "required_references":[],
      "risk":"生成风险",
      "source_excerpt":"与source_evidence相同，兼容旧界面"
    }]
  }],
  "missing_assets":[{"category":"人物/场景/道具","name":"","reason":"","need_separate_image":"待确认/是/否"}],
  "open_questions":["必须由用户决定的问题"]
}

本场原文：
$($chunk.Text)
"@
        try{
            $raw=Invoke-LocalJsonChat -Prompt $prompt -Model $Model -Predict 3200 -Think $false
        }catch{
            if($_.Exception.Message -notmatch '截断|JSON格式') { throw }
            $retryPrompt=$prompt+"`n上一轮输出过长或JSON未闭合。本轮保持剧情完整，但文字要简洁；每个字段只写完成拍摄所需的信息，确保JSON完整闭合。"
            $raw=Invoke-LocalJsonChat -Prompt $retryPrompt -Model $Model -Predict 4200 -Think $false
        }
        $rawOutputs.Add($raw)
        if(-not $episodeTitle){$episodeTitle=[string](Get-ObjectValue $raw 'episode_title' '')}
        $summary=[string](Get-ObjectValue $raw 'summary' '')
        if($summary){$summaries.Add($summary)}
        foreach($asset in @((Get-ObjectValue $raw 'missing_assets' @()))){$allMissing.Add($asset)}
        foreach($question in @((Get-ObjectValue $raw 'open_questions' @()))){if($question){$allQuestions.Add([string]$question)}}
        $sceneResults=@((Get-ObjectValue $raw 'scenes' @()))
        if($sceneResults.Count -eq 0){throw "场次 $sceneId 没有返回 scenes 数据。"}
        $scene=$sceneResults[0]
        if($scene -is [System.Collections.IDictionary]){$scene['scene_id']=$sceneId}else{
            if($null -eq $scene.PSObject.Properties['scene_id']){$scene|Add-Member -NotePropertyName scene_id -NotePropertyValue $sceneId}else{$scene.scene_id=$sceneId}
        }
        $shotIndex=0
        foreach($shot in @((Get-ObjectValue $scene 'shots' @()))){
            $shotIndex++;$shotId="$sceneId-SH{0:D3}" -f $shotIndex
            if($shot -is [System.Collections.IDictionary]){$shot['shot_id']=$shotId;$shot['scene_id']=$sceneId}else{
                if($null -eq $shot.PSObject.Properties['shot_id']){$shot|Add-Member -NotePropertyName shot_id -NotePropertyValue $shotId}else{$shot.shot_id=$shotId}
                if($null -eq $shot.PSObject.Properties['scene_id']){$shot|Add-Member -NotePropertyName scene_id -NotePropertyValue $sceneId}else{$shot.scene_id=$sceneId}
            }
        }
        $allScenes.Add($scene)
    }
    $missingUnique=@($allMissing|Group-Object {"$([string](Get-ObjectValue $_ 'category' ''))|$([string](Get-ObjectValue $_ 'name' ''))"}|ForEach-Object{$_.Group[0]})
    $questionUnique=@($allQuestions|Select-Object -Unique)
    $combined=[PSCustomObject]@{
        episode_title=$episodeTitle
        summary=($summaries -join ' ')
        scenes=@($allScenes)
        missing_assets=$missingUnique
        open_questions=$questionUnique
        scene_batch_count=$sceneChunks.Count
        raw_scene_results=@($rawOutputs)
    }
    return Normalize-StoryboardResult -Result $combined -EpisodeCode $episodeCode
}

function New-DeterministicSeedancePrompt {
    param([Parameter(Mandatory)]$Shot,[Parameter(Mandatory)][string]$Surface,[string]$Reason='',$AssetContext=$null)
    $duration=[int][math]::Max(4,[math]::Round([double](Get-ObjectValue $Shot 'duration_seconds' 6)))
    $actionStart=1
    $actionEnd=[math]::Max(2,$duration-1)
    $characters=[string](Get-ObjectValue $Shot 'characters' '主体待确认')
    $references=[string](Get-ObjectValue $Shot 'required_references' '待上传后绑定')
    $picture=[string](Get-ObjectValue $Shot 'picture' '')
    $start=[string](Get-ObjectValue $Shot 'start_state' '')
    $action=[string](Get-ObjectValue $Shot 'action' '')
    $end=[string](Get-ObjectValue $Shot 'end_state' '')
    $camera=[string](Get-ObjectValue $Shot 'camera' '固定机位')
    $audio=Get-ProductionSoundText -Audio ([string](Get-ObjectValue $Shot 'audio' ''))
    $dialogue=[string](Get-ObjectValue $Shot 'dialogue' '')
    $contextCharacters=@($(if($null -ne $AssetContext){@(Get-ObjectValue $AssetContext 'characters' @())}else{@()}))
    $contextProps=@($(if($null -ne $AssetContext){@(Get-ObjectValue $AssetContext 'props' @())}else{@()}))
    $contextAssets=@($(if($null -ne $AssetContext){@(Get-ObjectValue $AssetContext 'assets' @())}else{@()}))
    $contextScene=$(if($null -ne $AssetContext){Get-ObjectValue $AssetContext 'scene' $null}else{$null})
    $characterSettings=@($contextCharacters|ForEach-Object{"$([string](Get-ObjectValue $_ 'canonical_name' '未命名'))：外观=$([string](Get-ObjectValue $_ 'appearance' '待补充'))；服装=$([string](Get-ObjectValue $_ 'clothing' '待补充'))；补充=$([string](Get-ObjectValue $_ 'description' ''))"})-join '｜'
    $sceneSetting=$(if($null -ne $contextScene){"$([string](Get-ObjectValue $contextScene 'name' '未命名场景'))：$([string](Get-ObjectValue $contextScene 'environment_description' '设定待补充'))；时段=$([string](Get-ObjectValue $contextScene 'time_of_day' '待确认'))"}else{'场景设定缺失'})
    $propSettings=@($contextProps|ForEach-Object{"$([string](Get-ObjectValue $_ 'name' '未命名道具'))：$([string](Get-ObjectValue $_ 'description' '设定待补充'))"})-join '｜'
    $referenceItems=@($references -split '[、,，;；]+'|ForEach-Object{$_.Trim()}|Where-Object{$_})
    if($contextAssets.Count -gt 0){
        $bindingLines=@($contextAssets|ForEach-Object{
            $file=[string](Get-ObjectValue $_ 'file_name' '未命名素材');$path=[string](Get-ObjectValue $_ 'file_path' '');$type=[string](Get-ObjectValue $_ 'linked_entity_type' '未关联');$target=[string](Get-ObjectValue $_ 'linked_entity_id' '');$description=[string](Get-ObjectValue $_ 'analysis_result' '')
            "[实际素材：$file] 路径=$path；仅用于$type($target)的一致性参考；识别说明=$description；不要继承素材中的无关人物、背景、构图、光线、文字或水印。"
        })-join "`n"
    }elseif($referenceItems.Count -eq 0){
        $bindingLines="[待绑定参考] 当前镜头尚未填写实际素材标签。请在 $Surface 上传素材后，把这里替换为界面显示的真实标签。每个素材只承担一个明确职责；仅参考被指定的人物、场景或道具特征，不参考无关背景、构图、人物、文字或光线。"
    }else{$bindingLines=@($referenceItems|ForEach-Object{
        $item=$_
        if($item -match '(场景|门口|街|粮铺|超市|库房|屋|室|车内|街口|庭院|宫|店)'){
            "[待绑定参考：$item] 仅参考 $($item) 已经确认的建筑形制、空间布局、材质、时代细节和色彩关系；不参考其中的人物身份、原图构图、原图运镜、字幕或可读文字。"
        }elseif($item -match '(道具|价牌|汽水|麦粒|粮袋|铜镜|桌|锅|碗|炉|马车|招牌|辣条|挂面|面粉)'){
            "[待绑定参考：$item] 仅参考 $($item) 已经确认的形状、材质、颜色、比例和磨损状态；不参考其中的手、人物、背景、原图构图、光线、字幕或可读文字。"
        }else{
            "[待绑定参考：$item] 仅参考 $($item) 已经确认的身份、脸部、发型、服装、体型和年龄；不参考原图姿势、表情、背景、构图、光线、道具、字幕或可读文字。"
        }
    }) -join "`n"}
    $dialogueInstruction='本镜头没有现场台词。'
    if($dialogue){
        if($dialogue -match '(?i)(心声|旁白|VO|OS)'){$dialogueInstruction="以下内容留作后期配音，不生成口型：$dialogue"}
        else{$dialogueInstruction="如果当前入口的中文口型稳定，人物使用普通话清晰说出原句：{$dialogue}；如果口型不稳定，则只生成无声表演并在后期加入原句。"}
    }
    $promptText=@"
[参考素材绑定]
$bindingLines
把每个“待绑定参考”替换成 $Surface 界面实际显示的上传标签。严格保持上传顺序，不虚构、不重排素材编号。

[一句话生成目标]
生成一个9:16竖屏漫剧原子镜头：$picture；镜头内唯一的剧情变化是“$action”，使用“$camera”，最后明确落在“$end”。

[连续时间轴 / 镜头]
0-$actionStart 秒：建立“$start”。使用“$camera”，画面注意力保持在主要人物及关键道具上。沿用已确认的实际光源、入射方向、色温、空间布局和自然环境运动，不提前开始第二个剧情动作。
结束状态：人物起始站位、视线、道具归属和空间关系清楚、稳定、可读。

$actionStart-$actionEnd 秒：$action。清楚呈现动作的起因、接触、身体重心和可见后果，不增加另一个事件。现场声音仅包括：<$audio>。$dialogueInstruction
结束状态：主要动作完整落地，物理结果清楚可见，不在动作中途截断。

$actionEnd-$duration 秒：停留在“$end”。只允许呼吸、眨眼、布料回落、物体滚动、尘土飘落等符合物理逻辑的余势，为剪辑保留稳定尾部。
结束状态：“$end”作为尾帧保持清楚可读，并能直接承接下一个已确认镜头。

[全程恒定项与补充说明]
全程只保留这些人物：$characters。人物脸部、发型、服装、体型、道具归属、画面方向、空间布局、光线方向、色温和材质保持一致。一个连续空间、一个主导景别、一个主要运镜、一个注意力中心。用视线、呼吸、手部力度、身体重心和人物距离表现情绪，不直接写抽象情绪词。不增加内部切镜、反应插镜、第二个事件、额外人物、新道具、字幕或未经确认的屏幕文字。人物身份和最终物理状态一直保持到最后一帧。
人物统一设定：$characterSettings
场景统一设定：$sceneSetting
关键道具设定：$propSettings

[SOUND] Strictly only naturally occurring sound and foley, no music allowed.
No background music.
"@
    [PSCustomObject]@{
        director_note_zh="本镜先建立「$start」，再让「$action」成为唯一主要变化，最后稳定落在「$end」。技术约束只服务故事和氛围，不堆砌参数。"
        prompt_en=$promptText.Trim()
        prompt_language='zh-CN（仅保留末尾英文声音控制指令）'
        settings=[PSCustomObject]@{surface=$Surface;model='Seedance 2.5';duration="${duration}s";aspect='9:16';resolution='请在界面核对（模型上限720p）';audio='仅自然环境声、动作拟音和必要现场对白；禁止背景音乐；心声/VO/OS/旁白后期配音'}
        acceptance_criteria=@("主体数量与身份保持为：$characters","主要动作只发生一次并完成：$action","尾帧明确落在：$end",'声轨只含自然环境声、动作拟音和必要现场对白，不含任何背景音乐','无额外人物、道具、字幕或内部切镜')
        repair_suggestions=@('人物漂移：减少身份参考并明确每张图的唯一职责','阶段混乱：每次只缩短一个时间段或删除一个次要动作','结尾不稳：加强最后一段 End state，保留一秒稳定尾部')
        reference_questions=@("请按实际上传顺序确认这些参考：$references")
        raw_result=$null
        fallback_used=$true
        fallback_reason=$Reason
    }
}

function Invoke-SeedancePromptDraft {
    param(
        [Parameter(Mandatory)]$Shot,
        [Parameter(Mandatory)][string]$Surface,
        [string]$Model=$script:DefaultModel,
        $AssetContext=$null
    )
    if ([string](Get-ObjectValue $Shot 'review_status' '') -ne '已确认') { throw '只有「已确认」的镜头才能生成正式提示词。' }
    if($Model -eq 'qwen3-vl:4b'){
        return New-DeterministicSeedancePrompt -Shot $Shot -Surface $Surface -Reason '当前4B视觉模型在长文本结构化提示词上容易长时间思考或返回null，已使用稳定模板编译；可切换更强文本模型获得英文润色。' -AssetContext $AssetContext
    }
    $shotJson = $Shot | ConvertTo-Json -Depth 8 -Compress
    $assetContextJson=$(if($null -ne $AssetContext){$AssetContext|ConvertTo-Json -Depth 10 -Compress}else{'{}'})
    $prompt = @"
你是Seedance 2.5资深视频导演和提示词编译师。使用入口：$Surface。当前只处理一个已经人工确认的原子镜头，不得生成同场其他镜头。
把镜头编译成精良、可直接复制的故事导演型提示词。先讲清这个镜头内唯一的小型行动弧线和情绪变化，再用必要的素材绑定、可见表演、摄影、光线、连续时间轴和声音保证可执行。精良不等于堆参数或写得冗长；每一句都必须改变摄像机、演员、光线、空间、动作结果或声音能够记录的内容。

规则：
1. 不新增或修改剧情事实。
2. 输出四块中文提示词，标题必须为：参考素材绑定、一句话生成目标、连续时间轴 / 镜头、全程恒定项与补充说明。
3. 时间轴连续无空档，每阶段只有一个主要变化并写 End state。
4. 氛围要落实成可见的表演、空间、光源、色温、声音和物理结果。
5. 参考素材编号未知时用占位符并标记需在界面核对，不得擅自编号。
6. 对中文长对白或精准口型给出后期配音降级方案。
7. audio 字段中的背景音乐、配乐、BGM、music、score 或 soundtrack 一律忽略，不得写入视频提示词；只保留自然环境声、人物动作产生的拟音和剧情明确要求的现场声音。
8. dialogue 字段中人物当场开口的台词可作为现场对白；心声、VO、OS和旁白标记为后期配音，不把它们伪装成环境声。
9. prompt_en 字段只是为兼容旧程序保留的字段名，字段内容必须使用中文；末尾仍须逐字包含：[SOUND] Strictly only naturally occurring sound and foley, no music allowed. 以及 No background music.
10. 人物名、素材标签和中文对白保持原样，不翻译、不改号。
11. 镜头必须只有一个主导景别和一个主要运镜；写明机位高度或角度、画面注意力中心、动作的物理结果和稳定尾帧。不得在同一生成任务里暗藏切镜、反打或第二个剧情事件。
12. 情绪只能通过视线、呼吸、眉眼、手部停顿、身体重心、人物距离和环境反应表达，禁止使用 cinematic、stunning、breathtaking、ethereal、majestic、epic、hyper-realistic、masterpiece、8K 等空泛词。
13. 每个素材引用只能承担一个职责，并写清 Use only for 与 Do not inherit；上传编号未知时保留可人工替换的占位符，不擅自伪造 @Image 编号。
14. settings 和待核对项必须服从当前入口；不确定的参数写 verify in UI，不把其他入口的功能当成当前入口能力。

只返回JSON：
{
 "director_note_zh":"",
 "prompt_en":"四块中文可复制提示词",
 "settings":{"surface":"$Surface","model":"Seedance 2.5","duration":"","aspect":"9:16","resolution":"720p或请在界面核对","audio":""},
 "acceptance_criteria":[],
 "repair_suggestions":[],
 "reference_questions":[]
}

已确认镜头：$shotJson
本镜头统一资产上下文：$assetContextJson
"@
    try{$raw=Invoke-LocalJsonChat -Prompt $prompt -Model $Model -Predict 2400 -Think $false}
    catch{return New-DeterministicSeedancePrompt -Shot $Shot -Surface $Surface -Reason $_.Exception.Message -AssetContext $AssetContext}
    $draftRaw=$raw
    $draftJson=$draftRaw|ConvertTo-Json -Depth 14 -Compress
    $reviewPrompt=@"
你是Seedance 2.5成片前质量总监。你只审查并重写一个原子镜头提示词，不扩写剧情，不生成其他镜头。

使用入口：$Surface
已确认分镜：$shotJson
统一资产上下文：$assetContextJson
第一轮导演稿：$draftJson

请先在内部逐项检查，再直接返回修订后的最终JSON：
- 剧情忠实度25分：人物、动作、结果、台词和因果不增不减。
- 可执行性20分：一个连续时空、一个主导景别、一个主要运镜、一个主要行动变化。
- 导演表达15分：主体、可见表演、机位/角度、明确光源、环境层次和物理后果具体，不用空泛风格词。
- 连续性15分：开始状态、连续整数时间段、每段End state和稳定尾帧互相承接。
- 素材绑定10分：每个素材一个职责，有Use only for和Do not inherit；未知编号不伪造。
- 声音10分：仅自然环境声、动作拟音和必要现场对白；心声/VO/OS/旁白后期配音；绝无背景音乐。
- 格式5分：中文四块提示词和入口设置完整；人物名、素材标签、中文台词保持原样。

发现问题必须直接修订，不只写建议。不得把第一轮内容机械加长。prompt_en 末尾逐字保留：
[SOUND] Strictly only naturally occurring sound and foley, no music allowed.
No background music.

只返回JSON：
{
 "director_note_zh":"说明镜头目的、开始状态、唯一变化、结束状态和剪辑承接",
 "prompt_en":"修订后的四块中文可复制提示词",
 "settings":{"surface":"$Surface","model":"Seedance 2.5","mode":"","duration":"","aspect":"9:16或继承素材","resolution":"480p/720p或verify in UI","audio":"natural sound and foley only; no music","output_format":"","verify_in_ui":[]},
 "acceptance_criteria":[],
 "repair_suggestions":[],
 "reference_questions":[],
 "quality_report":{"model_review_score":0,"fixed_issues":[],"remaining_questions":[]}
}
"@
    $reviewError=''
    try{
        $reviewRaw=Invoke-LocalJsonChat -Prompt $reviewPrompt -Model $Model -Predict 2600 -Think $false
        $reviewWrapper=Get-ObjectValue $reviewRaw 'result' $null
        if($null -eq $reviewWrapper){$reviewWrapper=Get-ObjectValue $reviewRaw 'data' $null}
        if($null -eq $reviewWrapper){$reviewWrapper=Get-ObjectValue $reviewRaw 'seedance_prompt' $null}
        if($null -ne $reviewWrapper){$reviewRaw=$reviewWrapper}
        $reviewPromptValue=Find-NestedNamedValue -Object $reviewRaw -Names @('prompt_en','final_prompt','english_prompt','video_prompt','prompt','英文提示词','最终提示词')
        if((Convert-PromptValueToText $reviewPromptValue)){$raw=$reviewRaw}else{$reviewError='质量复核没有返回可用提示词，保留第一轮导演稿。'}
    }catch{$reviewError="质量复核失败，保留第一轮导演稿：$($_.Exception.Message)"}
    $wrapper=Get-ObjectValue $raw 'result' $null
    if($null -eq $wrapper){$wrapper=Get-ObjectValue $raw 'data' $null}
    if($null -eq $wrapper){$wrapper=Get-ObjectValue $raw 'seedance_prompt' $null}
    if($null -ne $wrapper){$raw=$wrapper}
    $directorValue=Find-NestedNamedValue -Object $raw -Names @('director_note_zh','director_note','chinese_director_note','导演说明')
    $director=Convert-PromptValueToText $directorValue
    $promptValue=Find-NestedNamedValue -Object $raw -Names @('prompt_en','final_prompt','english_prompt','video_prompt','prompt','英文提示词','最终提示词')
    $finalPrompt=Convert-PromptValueToText $promptValue
    if (-not $finalPrompt) {
        $sectionValue=Find-NestedNamedValue -Object $raw -Names @('prompt_sections','sections','four_blocks','四块提示词')
        $finalPrompt=Convert-PromptValueToText $sectionValue
    }
    if (-not $finalPrompt) {$rawText=$raw|ConvertTo-Json -Depth 12 -Compress;throw "模型返回了JSON，但没有找到可用的英文提示词字段。返回结构：$($rawText.Substring(0,[Math]::Min(800,$rawText.Length)))"}
    $finalPrompt=Enforce-CleanSoundPrompt -PromptText $finalPrompt
    $fallbackApplied=$false
    $fallbackReason=''
    $ruleQuality=Test-SeedancePromptQuality -PromptText $finalPrompt
    $repairNote=''
    if(-not $ruleQuality.passed){
        $failedPrompt=$finalPrompt
        $issueText=(@($ruleQuality.issues)-join '；')
        $hardRepairPrompt=@"
你是Seedance 2.5提示词格式与执行性修复器。只修复一个镜头，不新增剧情，不解释过程。
使用入口：$Surface
已确认分镜：$shotJson
不合格提示词：$failedPrompt
硬规则问题：$issueText

返回一个JSON对象，只有 prompt_en 字段。prompt_en 是兼容字段名，内容必须为中文导演指令并严格复制以下四个标题，标题一个都不能少：
[参考素材绑定]
[一句话生成目标]
[连续时间轴 / 镜头]
[全程恒定项与补充说明]

要求：连续整数时间段无空档；每段只有一个主要变化并以 End state: 结尾；一个主导景别、一个主要运镜；可见表演、实际光源和物理动作结果具体；人物名、素材标签和中文对白保持原样；素材编号未知时用 [REFERENCE TO VERIFY]，不得伪造编号；不得使用 cinematic、stunning、breathtaking、ethereal、majestic、epic、hyper-realistic、masterpiece、8K；只保留自然环境声、动作拟音和必要现场对白；心声、VO、OS、旁白标为后期配音。
末尾逐字写：
[SOUND] Strictly only naturally occurring sound and foley, no music allowed.
No background music.
"@
        try{
            $repairRaw=Invoke-LocalJsonChat -Prompt $hardRepairPrompt -Model $Model -Predict 2000 -Think $false
            $repairValue=Find-NestedNamedValue -Object $repairRaw -Names @('prompt_en','final_prompt','english_prompt','video_prompt','prompt')
            $repairText=Convert-PromptValueToText $repairValue
            if($repairText){
                $repairText=Enforce-CleanSoundPrompt -PromptText $repairText
                $repairQuality=Test-SeedancePromptQuality -PromptText $repairText
                if($repairQuality.score -gt $ruleQuality.score){$finalPrompt=$repairText;$ruleQuality=$repairQuality;$repairNote="硬规则返修已应用，返修后得分 $($repairQuality.score)。"}
            }
        }catch{$repairNote="硬规则返修调用失败：$($_.Exception.Message)"}
        if(-not $ruleQuality.passed){
            $fallbackApplied=$true
            $fallbackReason="模型精修未通过硬规则：$(@($ruleQuality.issues)-join '；')"
            $safe=New-DeterministicSeedancePrompt -Shot $Shot -Surface $Surface -Reason $fallbackReason -AssetContext $AssetContext
            $finalPrompt=$safe.prompt_en
            $ruleQuality=Test-SeedancePromptQuality -PromptText $finalPrompt
            $repairNote="模型精修未通过硬规则，已切换为结构化保底稿。$repairNote"
        }
    }
    $criteriaValue=Find-NestedNamedValue -Object $raw -Names @('acceptance_criteria','验收标准')
    $criteria=@($criteriaValue)
    if(-not (@($criteria)-match '背景音乐|background music|no music')){$criteria+=,'声轨只含自然环境声、动作拟音和必要现场对白，不含任何背景音乐'}
    $repairsValue=Find-NestedNamedValue -Object $raw -Names @('repair_suggestions','失败修复','修复建议')
    $repairs=@($repairsValue)
    $questionsValue=Find-NestedNamedValue -Object $raw -Names @('reference_questions','待确认素材','reference_checks')
    $questions=@($questionsValue)
    $modelQuality=Find-NestedNamedValue -Object $raw -Names @('quality_report','质量报告','quality_review')
    [PSCustomObject]@{
        director_note_zh=$director
        prompt_en=$finalPrompt
        prompt_language='zh-CN（仅保留末尾英文声音控制指令）'
        settings=$(if($null -ne (Find-NestedNamedValue -Object $raw -Names @('settings','设置'))){Find-NestedNamedValue -Object $raw -Names @('settings','设置')}else{[PSCustomObject]@{surface=$Surface;model='Seedance 2.5';verify_in_ui=$true}})
        acceptance_criteria=$criteria
        repair_suggestions=$repairs
        reference_questions=$questions
        quality_report=[PSCustomObject]@{rule_score=$ruleQuality.score;passed=$ruleQuality.passed;rule_issues=$ruleQuality.issues;model_review=$modelQuality;review_note=(@($reviewError,$repairNote)|Where-Object{$_})-join ' ';mode='单镜双轮精修＋硬规则返修'}
        raw_result=$raw
        fallback_used=$fallbackApplied
        fallback_reason=$fallbackReason
    }
}

function New-ProductionRows {
    param([Parameter(Mandatory)][array]$Shots)
    foreach ($shot in $Shots) {
        [PSCustomObject]@{
            shot_id=$shot.shot_id; scene_id=$shot.scene_id
            storyboard_status=$shot.review_status
            reference_status='待检查'; prompt_status=$shot.prompt_status
            image_status='未开始'; video_status='未开始'; edit_status='未开始'
            attempts=0; usable='待判断'; elapsed_minutes=0; cost=0; note=''
        }
    }
}

function Save-ProductionPackage {
    param(
        [Parameter(Mandatory)]$State,
        [Parameter(Mandatory)][string]$OutputRoot
    )
    if (-not (Test-Path -LiteralPath $OutputRoot -PathType Container)) { [IO.Directory]::CreateDirectory($OutputRoot) | Out-Null }
    $projectSafe = ([string]$State.project_name -replace '[<>:"/\\|?*]','_').Trim()
    $episode = [string]$State.storyboard.episode_id
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $root = Join-Path $OutputRoot "${projectSafe}_${episode}_${stamp}"
    [IO.Directory]::CreateDirectory($root) | Out-Null
    $jsonPath = Join-Path $root '项目状态.json'
    [IO.File]::WriteAllText($jsonPath,($State|ConvertTo-Json -Depth 20),(New-Object Text.UTF8Encoding($false)))
    @($State.storyboard.shots) | Export-Csv -LiteralPath (Join-Path $root '分镜表.csv') -NoTypeInformation -Encoding UTF8
    @($State.production_rows) | Export-Csv -LiteralPath (Join-Path $root '生产进度表.csv') -NoTypeInformation -Encoding UTF8
    @($State.storyboard.missing_assets) | Export-Csv -LiteralPath (Join-Path $root '缺失素材表.csv') -NoTypeInformation -Encoding UTF8
    [PSCustomObject]@{ Root=$root; Json=$jsonPath }
}

Export-ModuleMember -Function Get-LocalTextModelStatus,Start-LocalTextModelProcess,Wait-LocalTextModelService,Start-LocalTextModelService,Invoke-LocalJsonChat,Get-EpisodeCode,Normalize-StoryboardResult,Invoke-StoryboardDraft,Invoke-SeedancePromptDraft,New-ProductionRows,Save-ProductionPackage
