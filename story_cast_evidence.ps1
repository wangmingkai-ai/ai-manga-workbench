# Cast evidence is scoped to one scene. A name spoken in dialogue does not put
# its owner on screen. Evidence values are whole source lines, not model prose.
$script:StoryVoiceMark = '画外|场外音|(?:^|[\s、，,；;])(?:电话|广播)(?:中|里|音|声|另一端|那头)?(?=$|[\s、，,；;])|画面外|屏外|仅声音|只闻其声|离屏|旁白|(?<![a-z])(?:V\.?O\.?|O\.?S\.?)(?![a-z])'
$script:StorySpeaker = '^(?<speaker>[\p{IsCJKUnifiedIdeographs}·A-Za-z][\p{IsCJKUnifiedIdeographs}·A-Za-z0-9]{0,14}?)(?:\s*[（(](?<mark>[^）)]{1,28})[）)]|(?<=[\p{IsCJKUnifiedIdeographs}])\s*(?<mark>(?i:V\.?O\.?|O\.?S\.?)|画外音|场外音|电话中))?\s*[：:](?<speech>.*)$'
$script:StoryNonPerson = '^(?:人物(?:表)?|场景|事件|地点|时间|道具|关键道具|出场人物|对白|对白内容|动作|旁白|心声|画外音|环境音|音效|系统(?:音|声)?|字幕|广播(?:音|声)?|电话音|电子音|提示音|分镜|黑场|切至|镜头(?:切换)?|特写|VO|OS)$'
$script:StoryAbsence = '^(?:(?:并未|不曾|尚未|还没(?:有)?|没(?:有)?|未)(?:出(?:现|场|镜)|露面|现身|到场|赶到|到达|到来|前来|来(?:到)?|到)|(?:并)?不在(?:场|这里|此处|现场|屋内|房内|家|店里)?)(?=$|[\s。！，、；？;?!,.…])'
$script:StoryManner = '(?:没有|并未|不曾|并不|毫不|丝毫不)(?:犹豫|迟疑|停顿)'
$script:StoryAction = '走进|走了?进来|推开门|走入|走出|跑进|跑出|快步|冲进|冲出|踏入|推门|入镜|出镜|现身|出现|露出脸|走近|转身|站在|站起|站到|拉住|抬手|点头|低头|拿起|抓起|望向|看向|站|抬眼|开口|挥手|挡住|挡在|拉着|上前|回头|眼神|眉头|眼眶|看着|冲上|蹲下|追上|快跑|走来|的(?:脸|面孔|背影|身影)(?:庞)?(?:一闪|出现|显现|映入|浮现|露出|进入|掠过|清晰)'
# Use structural name slots to discover unlisted people. Titles are cues, not
# aliases; ordinary unbounded Chinese noun phrases must not become character IDs.
$script:StorySurname = '[赵钱孙李周吴郑王冯陈褚卫蒋沈韩杨朱秦尤许何吕施张孔曹严华金魏陶姜谢邹柏窦苏潘范彭郎鲁韦昌马苗方任袁柳唐薛雷贺倪汤孟殷罗郝安傅齐康余顾穆萧尹姚邵汪祁毛狄米明成戴宋庞熊舒屈项董梁杜阮蓝闵季贾路江童颜郭梅林刁钟徐邱骆高夏蔡田胡霍程陆叶白丁段温凌邓洪黎卓武阎燕曾欧迟向厉郁虞闫俞墨]'
$script:StoryHan = '[\p{IsCJKUnifiedIdeographs}]'

function Get-StoryCastSpeaker([string]$Line) {
    # Both “某人（画外）：…” and “画外音（某人）：…” occur in scripts.
    $prefix = [regex]::Match($Line,'^(?:(?<mark>画外音|电话音|广播音|(?i:V\.?O\.?|O\.?S\.?))\s*[（(](?<speaker>[\p{IsCJKUnifiedIdeographs}·A-Za-z0-9]{1,14})[）)]|[（(](?<mark>画外音?|场外音|电话中|(?i:V\.?O\.?|O\.?S\.?))[）)]\s*(?<speaker>[\p{IsCJKUnifiedIdeographs}·A-Za-z0-9]{1,14}))\s*[：:](?<speech>.*)$')
    if ($prefix.Success) { return $prefix }
    return [regex]::Match($Line,$script:StorySpeaker)
}

$script:StoryPropHeading = '^(?:(?:主要|关键|重要|本场)\s*)?道具(?:清单|列表)?\s*[：:]\s*(?<props>.*)$'

function Get-StorySourceLines($Scene) {
    foreach ($raw in ($Scene.source_text -split '\r?\n')) {
        $line = ($raw.Trim() -replace '^#{1,6}\s*','').Trim()
        if ($line -and $line -notmatch $script:StoryPropHeading) { [pscustomobject]@{raw=$raw; text=$line} }
    }
}

function Get-StoryCastVocabulary($Scenes,$Aliases) {
    $names = [ordered]@{}
    foreach ($scene in $Scenes) {
        foreach ($name in $scene.characters) { $names[$name]=$name }
    }
    foreach ($alias in $Aliases) {
        if (-not $names.Contains($alias.name)) { $names[$alias.name] = $alias.role }
    }
    $properName = "(?:欧阳|诸葛|司马|上官|阿|$script:StorySurname)$script:StoryHan{1,2}?"
    $title = '大将军|将军|队长|警官|医生|教授|主任|校长|老师|掌柜|船长|伯爵|总监'
    $titledName = "$script:StoryHan{1,4}?(?:公主|郡主|王子|伯爵|夫人|将军|医生|警官)"
    $discover = @(
        "(?:^|[△▲。！？；、，,\s])(?<name>$properName|$titledName)(?=(?:(?:$script:StoryManner)[，,]?\s*)?(?:正|也|又|缓缓|忽然|悄悄|快步|大步|轻轻)?(?:$script:StoryAction))",
        "(?:$title)\s*(?<name>$properName)(?=[。！？；，,：:…\s]|$)",
        "(?:提起|提到|说起|听说|去见|去找|问起|没见到|想起)(?<name>$properName)(?=[。！？；，,…\s]|$)"
    )
    foreach ($scene in $Scenes) {
        foreach ($item in (Get-StorySourceLines $scene)) {
            $line=$item.text
            $dialogue = Get-StoryCastSpeaker $line
            if ($dialogue.Success) {
                $name=$dialogue.Groups['speaker'].Value
                if ($name -match $script:StoryNonPerson) { continue }
                if (-not $names.Contains($name)) { $names[$name]=$name }
            }
            foreach ($pattern in $discover) {
                foreach ($m in [regex]::Matches($line,$pattern)) {
                    $name=$m.Groups['name'].Value
                    if ($names.Contains($name) -or $name -match $script:StoryNonPerson -or $name -match '^(?:画面|她的|他的|那个|那位|一名|一位|原来|有人|远处|只有|没有|并未|忽然|看见|听说|好像|若是|镜头)') { continue }
                    # When a known actor starts a clause, do not absorb the
                    # adverb/verb after their name as a second, longer name.
                    $prefixConflict=$false
                    foreach ($part in $names.Keys) {
                        if ($name.Length -gt $part.Length -and $name.StartsWith($part) -and
                            $name.Substring($part.Length) -notmatch '^(?:公主|郡主|王子|夫人|医生|警官|将军)$') {
                            $prefixConflict=$true; break
                        }
                    }
                    if (-not $prefixConflict) { $names[$name]=$name }
                }
            }
        }
    }
    return $names
}

function Add-StoryCastObservation($Rows,[string]$Name,[string]$Kind,[int]$Rank,[string]$Line) {
    if (-not $Rows.Contains($Name) -or $Rank -gt $Rows[$Name].rank) {
        $Rows[$Name] = [pscustomobject]@{name=$Name;kind=$Kind;rank=$Rank;source_evidence=@($Line)}
    } elseif ($Rank -eq $Rows[$Name].rank -and $Rows[$Name].source_evidence -cnotcontains $Line -and $Rows[$Name].source_evidence.Count -lt 2) {
        $Rows[$Name].source_evidence+=@($Line)
    }
}

function Set-StorySceneCast($Scenes,$Aliases) {
    $names=Get-StoryCastVocabulary $Scenes $Aliases
    if (-not $names.Count) { return }
    $personPattern=(@($names.Keys | Where-Object { $_ -notmatch $script:StoryNonPerson } | Sort-Object Length -Descending | ForEach-Object { [regex]::Escape($_) }) -join '|')
    if (-not $personPattern) { return }
    $person=[regex]::new($personPattern)
    foreach ($scene in $Scenes) {
        $rows=[ordered]@{}
        foreach ($item in (Get-StorySourceLines $scene)) {
            $line=$item.text
            if ($line -match '^人物\s*[：:](?<cast>.+)$') {
                foreach ($entry in @(Get-CharacterDeclarations $Matches.cast)) {
                    if ($entry.name -match $script:StoryNonPerson) { continue }
                    $name=$names[$entry.name]
                    if ($entry.mark -match $script:StoryVoiceMark) { Add-StoryCastObservation $rows $name '仅画外音' 60 $item.raw }
                    elseif ($entry.mark -match '提及|提到|未出场') { Add-StoryCastObservation $rows $name '仅被提及' 35 $item.raw }
                    else { Add-StoryCastObservation $rows $name '出镜' 30 $item.raw }
                }
                continue
            }
            $dialogue=Get-StoryCastSpeaker $line
            if ($dialogue.Success) {
                $speaker=$dialogue.Groups['speaker'].Value
                if ($speaker -notmatch $script:StoryNonPerson) {
                    $mark=$dialogue.Groups['mark'].Value
                    if ($mark -match $script:StoryVoiceMark) { Add-StoryCastObservation $rows $names[$speaker] '仅画外音' 60 $item.raw }
                    elseif ($mark -match '心声|内心|心中') { Add-StoryCastObservation $rows $names[$speaker] '待核对' 25 $item.raw }
                    else { Add-StoryCastObservation $rows $names[$speaker] '出镜' 50 $item.raw }
                } elseif ($speaker -notin @('画外音','旁白','系统音','广播','广播音','电话音')) { continue }
                $speech=$dialogue.Groups['speech'].Value
                foreach ($m in $person.Matches($speech)) {
                    $target=$names[$m.Value]
                    $after=$speech.Substring($m.Index+$m.Length)
                    if ($scene.characters -contains $target -and $after -match $script:StoryAbsence) {
                        Add-StoryCastObservation $rows $target '待核对' 36 $item.raw
                    } else { Add-StoryCastObservation $rows $target '仅被提及' 15 $item.raw }
                }
                continue
            }
            if ($line -match '^\d+\s*[-—－]\s*\d+\s') { continue }
            # A brief manner phrase can share a subject with the action after its comma.
            $narration=$line -replace "($script:StoryManner)[，,]\s*", '$1'
            foreach ($clause in ($narration -split '[，,。！？；;]')) {
                foreach ($m in $person.Matches($clause)) {
                    $name=$names[$m.Value]
                    $before=$clause.Substring(0,$m.Index)
                    $after=$clause.Substring($m.Index+$m.Length)
                    if ($before -match '(?:想起|提(?:到|起)|听说|说起|呼唤|呼喊|谈论|呼叫|担心|寻找|想念|怀念|没有看见|没(?:有)?见到|不见|未见|如果|假如|要是|假设|[“「])[^。；，]{0,10}$' -or
                        $after -match $script:StoryAbsence -or $after -match '^的(?:照片|画像|名字|笔迹|信件|来信|日记|遗物)') {
                        Add-StoryCastObservation $rows $name '仅被提及' 35 $item.raw
                    } elseif ($after -match '^的(?:声音|话音|嗓音)(?:从|自|传|响|在)' -or ($after -match '^[（(](?<cue>[^）)]+)[）)]' -and $Matches.cue -match $script:StoryVoiceMark) -or
                              $before -match '(?:传来|响起|听见|听到).{0,8}$' -and $after -match '^的(?:声音|嗓音|喊声|回答|答复|话音)') {
                        Add-StoryCastObservation $rows $name '仅画外音' 60 $item.raw
                    } elseif ($after -match "^(?:(?:$script:StoryManner)\s*)?(?:正|又|也|已|缓缓|突然|忽然|快步|大步|悄悄|轻轻|冷冷|默默|迅速|猛地|猛然|刚要|侧身){0,3}(?:$script:StoryAction)" -or
                              $before -match '(?:看见|看向|望向|看着|盯着|拉着|扶住|抓住|遇见|护住|护着|搀扶|抱住|镜头切向|镜头转向)\s*$') {
                        Add-StoryCastObservation $rows $name '出镜' 80 $item.raw
                    } else { Add-StoryCastObservation $rows $name '待核对' 20 $item.raw }
                }
            }
        }
        $scene.cast_evidence=@($rows.Values | Select-Object name,kind,source_evidence)
        # Preserve non-character production cues in the legacy roster only.
        $legacyCues=@($scene.characters | Where-Object { $_ -match $script:StoryNonPerson })
        $scene.characters=@($rows.Values | Where-Object { $_.kind -in @('出镜','仅画外音') } | ForEach-Object name) + $legacyCues
    }
}
