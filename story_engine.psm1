Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'story_cast_evidence.ps1')
Import-Module (Join-Path $PSScriptRoot 'script_identity_evidence.psm1') -Scope Local

function Get-CleanAssetName {
    param([Parameter(Mandatory)][string]$FileName)
    $name = [IO.Path]::GetFileNameWithoutExtension($FileName)
    $name = $name -replace '^\d{3}_', ''
    $name = $name -replace '[（(][^）)]*[）)]$', ''
    $name = $name -replace '[_\-\s]*(半身|全身|正面|侧面|背面|三视图|立绘|参考图|角色图|设定图|头像)\d*$', ''
    return $name.Trim('_','-',' ')
}

function Get-ReferenceCharacters {
    param([Parameter(Mandatory)][string]$ReferenceRoot)
    if (-not (Test-Path -LiteralPath $ReferenceRoot -PathType Container)) { throw "参考图库不存在：$ReferenceRoot" }
    $personDir = Join-Path $ReferenceRoot '人物'
    if (-not (Test-Path -LiteralPath $personDir -PathType Container)) { throw "参考图库中缺少人物文件夹：$personDir" }
    $allowed = @('.png','.jpg','.jpeg','.webp','.bmp')
    return @(Get-ChildItem -LiteralPath $personDir -File -Force | Where-Object { $_.Extension.ToLowerInvariant() -in $allowed } | ForEach-Object { [PSCustomObject]@{name=Get-CleanAssetName $_.Name;fileName=$_.Name;fullPath=$_.FullName} })
}

function Get-CharacterDeclarations {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return }
    $clean=($Value -replace '^人物\s*[：:]\s*','') -replace '[。；;]$',''
    foreach($entry in [regex]::Matches($clean,'(?:[^（(、，,；;/()）]+|[（(][^）)]*[）)])+')){
        $name=$entry.Value.Trim();$aliases=@();$mark=''
        if($name -match '^(?<name>[^（(]+)[（(]\s*(?:别名|又名|原名|曾用名|化名|小名|绰号)\s*[：:]?\s*(?<aliases>[\p{IsCJKUnifiedIdeographs}·、，,\s]+)[）)]$'){
            $name=$Matches.name.Trim()
            $aliases=@($Matches.aliases -split '[、，,]' | ForEach-Object {$_.Trim()} | Where-Object {$_ -match '^[\p{IsCJKUnifiedIdeographs}·]{1,8}$'})
        }
        if ($name -match '^(?<base>[^（(]+)[（(](?<mark>[^）)]+)[）)]$' -and ($Matches.mark -match $script:StoryVoiceMark -or $Matches.mark -match '提及|提到|未出场')) {
            $label=[regex]::Match($name,'^(?<base>[^（(]+)[（(](?<mark>[^）)]+)[）)]$')
            $name=$label.Groups['base'].Value.Trim();$mark=$label.Groups['mark'].Value
        }
        if($name){[PSCustomObject]@{name=$name;aliases=$aliases;mark=$mark}}
    }
}

function Split-CharacterNames {
    param([string]$Value)
    return @(Get-CharacterDeclarations $Value | ForEach-Object name)
}

function Split-PropNames {
    param([string]$Value)
    if([string]::IsNullOrWhiteSpace($Value)){return @()}
    return @($Value -split '[、，,；;/]'|ForEach-Object{($_ -replace '^(关键)?道具\s*[：:]\s*','').Trim()}|Where-Object{$_})
}

function Get-AdjacentNamingDialogue {
    param([string[]]$Lines,[int]$Index,[int]$Step,[string]$SpeakerPattern)
    for($offset=1;$offset -le 3;$offset++){
        $position=$Index+$Step*$offset
        if($position -lt 0 -or $position -ge $Lines.Count){return}
        $line=$Lines[$position]
        if($line -match $SpeakerPattern){
            return [PSCustomObject]@{speaker=$Matches.speaker;speech=$Matches.speech;position=$position}
        }
        if($line -and $line -notmatch '^[△▲]'){return}
    }
}

function Get-SceneAliasStatements {
    param($Scene)
    $nonNames='^(?:系统(?:音|声)?|字幕|旁白|画外音|环境音|音效|广播(?:音|声)?|电话音|电子音|提示音|声音|台词|事件|人物|场景|道具|我|你|他|她|他们|她们|自己|大家|某人|有人|无名|没名字|不知道)$'
    $rawLines=@($Scene.source_text -split '\r?\n')
    $lines=@($rawLines | ForEach-Object { ($_ -replace '^\s*#{1,6}\s*','').Trim() })
    $speakers=@($lines | ForEach-Object {
        if($_ -match '^(?<speaker>[\p{IsCJKUnifiedIdeographs}·]{1,12})[：:]'){ $Matches.speaker }
    } | Where-Object { $_ -notmatch $nonNames })
    $names=@(@($Scene.characters) + $speakers | Where-Object { $_ -and $_ -notmatch $nonNames } | Sort-Object -Unique | Sort-Object Length -Descending)
    if(-not $names.Count){return}
    $known=(@($names | ForEach-Object { [regex]::Escape($_) }) -join '|')
    $word='[\p{IsCJKUnifiedIdeographs}·]{1,8}'
    $nameEnd='(?=[。！；，、,.!;…\s）)」”]|$)'
    $speakerPattern="^(?<speaker>${known})[：:]\s*(?<speech>.+)"
    $cast=@($Scene.characters | Where-Object {$_ -notmatch $nonNames})
    for($index=0;$index -lt $lines.Count;$index++){
        $line=$lines[$index]
        $quote=$rawLines[$index]
        $left='';$right=''
        if($line -match '^人物\s*[：:]\s*(.+)$'){
            foreach($entry in @(Get-CharacterDeclarations $Matches[1])){
                foreach($alias in $entry.aliases){
                    if($entry.name -ne $alias -and $entry.name -notmatch $nonNames -and $alias -notmatch $nonNames){
                        [PSCustomObject]@{left=$entry.name;right=$alias;evidence=$quote}
                    }
                }
            }
            continue
        }
        if($line -match $speakerPattern){
            $left=$Matches.speaker;$speech=$Matches.speech
            if($speech -match '如果|假如|假设|开玩笑|冒充|假扮|[“「]'){continue}
            # Resolve “以后你叫…” only in a two-person exchange. The preceding
            # speaker must respond under the new cast name and accept it.
            if($cast.Count -eq 2 -and $cast -contains $left -and $speech -match "(?:^|[。！；…，,]\s*)(?:以后|从今以后|今后)你(?:就)?叫(?<named>${known})$nameEnd"){
                $named=$Matches.named
                if($named -ne $left -and $cast -contains $named){
                    $previous=Get-AdjacentNamingDialogue $lines $index -1 $speakerPattern
                    $reply=Get-AdjacentNamingDialogue $lines $index 1 $speakerPattern
                    if($previous -and $reply -and $cast -notcontains $previous.speaker -and $reply.speaker -eq $named -and
                       $reply.speech -match '^(?:是|好|嗯|记住了|明白了|多谢|谢谢)(?:[。！、，,!\s]|$)'){
                        [PSCustomObject]@{left=$previous.speaker;right=$named;evidence=@($rawLines[$previous.position],$quote,$rawLines[$reply.position])}
                    }
                }
            }
            foreach($clause in @($speech -split '[。！；…，,;]')){
                $clause=$clause.Trim()
                if($clause -match "^(?:(?:别人|大家|他们|乡亲们)(?:都)?叫我|我的(?:外号|绰号|小名|本名)是|我(?:本名|原名|名叫))(?<alias>$word)$"){
                    $right=$Matches.alias
                }elseif($clause -match "^我叫(?<alias>${known})$"){
                    $right=$Matches.alias
                }else{continue}
                if($right -ne $left -and $right -notmatch $nonNames){
                    [PSCustomObject]@{left=$left;right=$right;evidence=$quote}
                }
            }
            continue
        }
        # Narration may state an actual renaming. A question, conditional, quoted
        # utterance or a different speaker's dialogue is insufficient evidence.
        if($line -match '^(?:[^：:]+[：:])' -and $line -notmatch '^事件[：:]'){continue}
        foreach($sentence in @($line -split '[。；;！!]')){
            if($sentence -match '若|如果|假如|并非|并未|没有|不是|不要|拒绝|打算|计划|能否|是否|[？?“「]'){continue}
            if($sentence -match "(?<left>${known})[，,]\s*(?:赐名|取名)(?:为)?(?<right>${known})$nameEnd" -or
               $sentence -match "(?:给|为)(?<left>$word)(?:赐名|取名)(?:为)?(?<right>${known})$nameEnd" -or
               $sentence -match "(?:^|[△▲：:，,\s])(?<left>${known})(?:又名|本名(?:为|是)?|原名(?:为|是)?|改名为|更名为|化名为)(?<right>$word)$nameEnd"){
                $left=$Matches.left;$right=$Matches.right
                if($left -ne $right -and $right -notmatch $nonNames){
                    [PSCustomObject]@{left=$left;right=$right;evidence=$quote}
                }
            }
        }
    }
}

function Get-StoryAliasEvidence {
    param($Scenes,$Roster)
    $candidates=foreach($scene in $Scenes){
        $statements=@(Get-SceneAliasStatements $scene)
        if(-not $statements.Count){continue}
        $ambiguous=@($statements | Group-Object right | Where-Object { @($_.Group.left | Sort-Object -Unique).Count -gt 1 } | ForEach-Object Name)
        $statements=@($statements | Where-Object { $ambiguous -notcontains $_.right })
        foreach($role in $scene.characters){
            # Follow explicit same-person statements within this scene only.
            $paths=@{};$paths[$role]=@()
            $queue=[Collections.Generic.Queue[string]]::new();$queue.Enqueue($role)
            while($queue.Count){
                $name=$queue.Dequeue()
                foreach($statement in $statements){
                    if($statement.left -eq $name){$next=$statement.right}
                    elseif($statement.right -eq $name){$next=$statement.left}
                    else{continue}
                    if(-not $paths.ContainsKey($next)){
                        $paths[$next]=@($paths[$name]) + @($statement.evidence)
                        $queue.Enqueue($next)
                    }
                }
            }
            $conflicting=@($paths.Keys | Where-Object { $_ -ne $role -and $Roster -contains $_ }).Count -gt 0
            foreach($name in $paths.Keys){
                if($name -ne $role){
                    [PSCustomObject]@{role=$role;name=$name;scene_id=$scene.sourceId;source_evidence=$paths[$name];conflict=$conflicting}
                }
            }
        }
    }
    foreach($group in @($candidates | Group-Object name)){
        $owners=@($group.Group | Select-Object -ExpandProperty role -Unique)
        if($owners.Count -eq 1 -and -not @($group.Group | Where-Object conflict).Count){
            $group.Group[0]
        }
    }
}

function Get-StoryAnalysis {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Text,[Parameter(Mandatory)][string]$ReferenceRoot,[string]$ProjectName='AI漫剧项目',[string]$SourceName='粘贴文本')
    if ([string]::IsNullOrWhiteSpace($Text)) { throw '剧本文本为空。请粘贴剧本，或选择TXT/MD文件。' }
    $references = @(Get-ReferenceCharacters -ReferenceRoot $ReferenceRoot)
    $lines = @($Text -split "`r?`n")
    $episodeNumber = $null; $episodeTitle = ''
    if ($Text -match '第\s*(\d+)\s*集(?:\s*[《<]([^》>\r\n]+)[》>])?') { $episodeNumber=[int]$Matches[1];if($Matches.Count-gt2){$episodeTitle=$Matches[2].Trim()} }
    $sceneMap=[ordered]@{};$propMap=[ordered]@{};$currentSceneId=$null
    foreach($rawLine in $lines){
        $line=($rawLine-replace'^\s*#{1,6}\s*','').Trim();if(-not$line){continue}
        if($line-match'^(\d+)\s*[-－—]\s*(\d+)\s+(.*)$'){
            $ep=[int]$Matches[1];$sceneNo=[int]$Matches[2];$rest=$Matches[3].Trim();if($null-eq$episodeNumber){$episodeNumber=$ep};$sourceId="$ep-$sceneNo";$currentSceneId=$sourceId
            if(-not$sceneMap.Contains($sourceId)){$time='';$interiorExterior='';$location=$rest;if($rest-match'^(日|夜|晨|早|午|傍晚|黄昏|深夜)\s+(内|外|内外|内/外|外/内)\s+(.+)$'){$time=$Matches[1];$interiorExterior=$Matches[2];$location=$Matches[3].Trim()};$sceneMap[$sourceId]=[ordered]@{sourceId=$sourceId;sceneNumber=$sceneNo;time=$time;interiorExterior=$interiorExterior;location=$location;characters=[Collections.Generic.List[string]]::new();sourceLines=[Collections.Generic.List[string]]::new()}}
            $sceneMap[$sourceId].sourceLines.Add($rawLine);continue
        }
        if($currentSceneId-and$sceneMap.Contains($currentSceneId)){$sceneMap[$currentSceneId].sourceLines.Add($rawLine)}
        if($line-match'^人物\s*[：:]\s*(.+)$'){
            if(-not$currentSceneId){$currentSceneId='未识别场次';if(-not$sceneMap.Contains($currentSceneId)){$sceneMap[$currentSceneId]=[ordered]@{sourceId=$currentSceneId;sceneNumber=0;time='';interiorExterior='';location='';characters=[Collections.Generic.List[string]]::new();sourceLines=[Collections.Generic.List[string]]::new()}};$sceneMap[$currentSceneId].sourceLines.Add($rawLine)}
            foreach($character in @(Split-CharacterNames $Matches[1])){if(-not$sceneMap[$currentSceneId].characters.Contains($character)){$sceneMap[$currentSceneId].characters.Add($character)}};continue
        }
        if($line -match $script:StoryPropHeading){
            foreach($propName in @(Split-PropNames $Matches['props'])){if(-not$propMap.Contains($propName)){$propMap[$propName]=[ordered]@{name=$propName;scenes=[Collections.Generic.List[string]]::new();description='剧本明确列出的道具'}};if($currentSceneId-and-not$propMap[$propName].scenes.Contains($currentSceneId)){$propMap[$propName].scenes.Add($currentSceneId)}}
        }
    }
    if($sceneMap.Count-eq0){throw'没有识别到场次。场次标题建议使用“2-1 日 外 地点”这样的格式。'}
    $scenes=@($sceneMap.Values|ForEach-Object{[PSCustomObject]@{sourceId=$_.sourceId;scene=('SC{0:D2}'-f$_.sceneNumber);time=$_.time;interiorExterior=$_.interiorExterior;location=$_.location;environment_description='';source_text=(@($_.sourceLines)-join"`r`n");characters=@($_.characters);cast_evidence=@()}})
    $declared=@($scenes | ForEach-Object { $_.characters } | Sort-Object -Unique)
    $aliases=@(Get-StoryAliasEvidence $scenes $declared)
    Set-StorySceneCast $scenes $aliases
    $allCharacters=[Collections.Generic.List[string]]::new();foreach($scene in $scenes){foreach($character in $scene.characters){if(-not$allCharacters.Contains($character)){$allCharacters.Add($character)}}};if($allCharacters.Count -eq 0 -and -not @($scenes | Where-Object { $_.cast_evidence.Count }).Count){throw '识别到了场次，但没有找到可核实的人物。请检查人物名单或对白标记。'}
    $roleRows=@(foreach($role in $allCharacters){
        $exact=@($references|Where-Object { $_.name -eq $role });$candidates=@();if($exact.Count -eq 0 -and $role.Length -ge 2){$candidates=@($references|Where-Object{$_.name -ne $role -and ($_.name.Contains($role) -or $role.Contains($_.name))}|Select-Object -First 5)};$sceneIds=@($scenes|Where-Object{$_.characters -contains $role}|ForEach-Object sourceId);$isNonCharacter=$role -match '^(系统|系统音|字幕|旁白|画外音|环境音)$'
        if($exact.Count-gt0){$status='已有参考图';$suggestion='优先复用现有参考图';$decision='可复用现有参考图'}elseif($isNonCharacter){$status='非人物视觉元素';$suggestion='确认是否只做界面或特效';$decision='只出现在分镜中，不单独生图'}elseif($candidates.Count-gt0){$status='可能可复用';$suggestion='查看候选图片后人工决定';$decision='待决定'}else{$status='缺少专属参考图';$suggestion='由你判断是否需要单独生图';$decision='待决定'}
        [PSCustomObject]@{role=$role;scenes=($sceneIds-join'、');status=$status;existingFiles=(@($exact|ForEach-Object fileName)-join'；');candidateFiles=(@($candidates|ForEach-Object fileName)-join'；');aliasNote='';suggestion=$suggestion;decision=$decision;note=''}
    })
    $props=@($propMap.Values|ForEach-Object{[PSCustomObject]@{name=$_.name;scenes=@($_.scenes);description=$_.description}});$epCode=if($null-ne$episodeNumber){'EP{0:D2}'-f$episodeNumber}else{'EP待确认'}
    $analysis=[PSCustomObject]@{schemaVersion='1.1';projectName=$ProjectName;sourceName=$SourceName;episodeNumber=$episodeNumber;episode=$epCode;episodeTitle=$episodeTitle;referenceRoot=$ReferenceRoot;sceneCount=@($scenes).Count;characterCount=@($roleRows).Count;propCount=@($props).Count;missingCount=@($roleRows|Where-Object { $_.status -eq '缺少专属参考图' }).Count;reviewCount=@($roleRows|Where-Object{$_.decision -eq '待决定'}).Count;scenes=$scenes;roles=@($roleRows);character_alias_evidence=$aliases;props=$props;analyzedAt=(Get-Date).ToString('o');character_facts=$null}
    $analysis.character_facts=Get-ScriptCharacterFacts -Analysis $analysis -Text $Text
    $analysis
}

function Get-SourceGroundedStorySummary {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Analysis,[AllowNull()][AllowEmptyCollection()][object[]]$SelectedLines=@())
    # The model may select a source line. It cannot rewrite the speaker or the action.
    $sections=foreach($scene in $Analysis.scenes){
        $sceneId=[string]$scene.sourceId
        $rawLines=@($scene.source_text -split '\r\n|\r|\n' | Where-Object { $_.Trim() })
        $storyLines=@($rawLines | Where-Object {
            $line=$_.Trim() -replace '^#{1,6}\s*',''
            $line -notmatch $script:StoryPropHeading -and $line -notmatch '^(?:\d+\s*[-－—]\s*\d+\s|(?:人物|出场人物)\s*[：:])'
        })
        $requested=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach($choice in $SelectedLines){
            if($choice -and $choice.PSObject.Properties['source_id'] -and $choice.PSObject.Properties['source_line'] -and $choice.source_id -ceq $sceneId){
                [void]$requested.Add(([string]$choice.source_line).Trim())
            }
        }
        $selected=@($storyLines | Where-Object { $requested.Remove($_.Trim()) } | Select-Object -First 2)
        if(-not $selected.Count){
            $selected=@($storyLines | Select-Object -First 1)
            if(-not $selected.Count){$selected=@($rawLines | Select-Object -First 1)}
        }
        (@($sceneId)+$selected) -join [Environment]::NewLine
    }
    $sections -join ([Environment]::NewLine+[Environment]::NewLine)
}

function Export-StoryAnalysisJson {
    param([Parameter(Mandatory)]$Analysis,[Parameter(Mandatory)][string]$Path)
    [IO.File]::WriteAllText($Path,($Analysis|ConvertTo-Json -Depth 10),(New-Object Text.UTF8Encoding($false)))
}

Export-ModuleMember -Function Get-CleanAssetName,Get-ReferenceCharacters,Split-CharacterNames,Split-PropNames,Get-StoryAnalysis,Get-SourceGroundedStorySummary,Export-StoryAnalysisJson
