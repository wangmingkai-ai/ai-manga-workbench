# An explicit claim and a contextual form of address are different kinds of evidence.
# Only the former can populate an identity. Keep the full physical source lines.
$script:IdentityNouns = '中郎将|大将军|将军|公主|太子|亲王|王妃|皇后|皇帝|郡主|国公|侯爷|掌柜|伙计|打手|随从|百姓|侍卫|侍女|护卫|管家|商人|县令|知府|太守|侦探|警察|刑警|警官|队长|记者|编辑|老师|教师|教授|校长|主任|医生|医师|护士|院长|律师|法官|工程师|程序员|研究员|经理|厂长|局长|老板|店主|店长|店员|厨师|司机|邮递员|快递员|学生|学徒|工匠|画家|演员|导演|作家|馆长|船长|水手|士兵|军官|秘书|助理'
$script:UncertainClaim = '如果|假如|假设|要是|据说|听说|谣传|据传|假扮|冒充|佯称|自称|谎称|撒谎|撒了谎|说谎|骗|开玩笑|打趣|并非|其实不是|未必是|[？?]|[“「『]'

function Get-IdentityClaimValue {
    param([string]$Claim,[string]$Role,[string[]]$RoleNames,[switch]$OccupationField)
    $value=$Claim.Trim()
    if ($value.EndsWith($Role,[StringComparison]::Ordinal) -and $value.Length -gt $Role.Length) {
        $value=$value.Substring(0,$value.Length-$Role.Length)
    }
    if (-not $value -or $value -match '不是|不再|从前|曾经|好像|好比|以为|假装|扮作|或者|还是|那种|他们|不像|^(?:因为|为了|为了找|来找|来见|找|要找|请|去找|去见|说|问|听|见过|看见|听说)') {return}
    if ($RoleNames -contains $value -and $value -ne $Role) {return}
    # A labeled occupation can legitimately be outside the usual title vocabulary.
    if ($OccupationField -and $value -match '^[\p{IsCJKUnifiedIdeographs}·]{2,14}$' -and $value -notmatch '可能|据说') { return $value }
    if ($value -match "^[\p{IsCJKUnifiedIdeographs}·]{0,12}(?:$script:IdentityNouns)$" -or
        $value -match '^[\p{IsCJKUnifiedIdeographs}·]{1,6}的(?:姐姐|妹妹|哥哥|弟弟|母亲|父亲|女儿|儿子)$') {
        return $value
    }
}

function Get-ScriptEvidenceLineMap {
    [CmdletBinding()]
    param([AllowEmptyString()][string]$Text='')
    $section='未识别场次'
    $lineMap=@{$section=[Collections.Generic.List[string]]::new()}
    foreach ($raw in @($Text -split '\r?\n|\r')) {
        $header=[regex]::Match($raw,'^\s*(?:#{1,6}\s*)?(\d+)\s*[-－—]\s*(\d+)\s+')
        if ($header.Success) { $section='{0}-{1}' -f [int]$header.Groups[1].Value,[int]$header.Groups[2].Value }
        if (-not $lineMap.ContainsKey($section)) { $lineMap[$section]=[Collections.Generic.List[string]]::new() }
        if ($raw.Trim()) { $lineMap[$section].Add($raw) }
    }
    return $lineMap
}

function Get-ScriptCharacterFacts {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Analysis,[Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $roles=@($Analysis.roles | ForEach-Object { [string]$_.role } | Where-Object { $_ })
    $lineMap=Get-ScriptEvidenceLineMap -Text $Text

    $facts=[Collections.Generic.List[object]]::new()
    $addresses=[Collections.Generic.List[object]]::new()
    foreach ($scene in $Analysis.scenes) {
        $sceneId=[string]$scene.sourceId
        if (-not $lineMap.ContainsKey($sceneId)) {continue}
        $lines=$lineMap[$sceneId]
        $cast=@($scene.characters)
        if ($scene.PSObject.Properties['cast_evidence']) {
            $cast+=@($scene.cast_evidence | Where-Object kind -eq '出镜' | ForEach-Object name)
        }
        $cast=@($cast | Where-Object { $roles -contains $_ } | Sort-Object -Unique)
        for ($i=0; $i -lt $lines.Count; $i++) {
            $raw=$lines[$i]
            $line=$raw.Trim()
            $speakerLine=[regex]::Match($line,'^(?<speaker>[\p{IsCJKUnifiedIdeographs}·]{1,18})(?:[（(](?<cue>[^）)]*)[）)])?\s*[：:]\s*(?<speech>.+)$')
            $speaker=$speakerLine.Groups['speaker'].Value
            $speech=$speakerLine.Groups['speech'].Value
            $action=$line -match '^[△▲]' -or (-not $speakerLine.Success -and $line -notmatch '^\d+\s*[-－—]')
            $roster=$line -match '^人物\s*[：:]'
            $unsafe=$line -match $script:UncertainClaim
            if (($action -or $roster) -and -not $unsafe) {
                foreach ($role in $cast) {
                    if (-not $line.Contains($role)) {continue}
                    $title=''
                    if ($role -match "(?<title>$script:IdentityNouns)(?:[甲乙丙丁]|群像)?$") { $title=$Matches.title }
                    if ($action) {
                        $namePattern=[regex]::Escape($role)
                        $statement=[regex]::Match($line,"(?:^[△▲]?\s*|[。；！]\s*)$($namePattern)(?:的(?:身份|职业)是|担任|是)(?:一名|一位|一个|名|位)?(?<claim>[\p{IsCJKUnifiedIdeographs}·]{1,18})(?=[，。！；,;!]|$)")
                        if ($statement.Success) {
                            $explicit=Get-IdentityClaimValue $statement.Groups['claim'].Value $role $roles -OccupationField:($statement.Value -match '的职业是|担任')
                            if ($explicit) { $title=$explicit }
                        }
                    }
                    if ($title) { $facts.Add([pscustomobject]@{role=$role;value=$title;scene_id=$sceneId;source_evidence=@($raw)}) }
                }
            }
            if ($roles -notcontains $speaker -or $unsafe) {continue}
            $intro=[regex]::Escape($speaker)
            $directSpeech=$speech -replace "^我(?:叫|名叫|是)$($intro)[，,。]\s*是",'我是'
            $self=[regex]::Match($directSpeech,'^(?:我乃|我是|我就是|我担任|我的职业是|我的身份是)(?:一名|一位|一个|名|位)?(?<claim>[\p{IsCJKUnifiedIdeographs}·]{1,20})(?=[，。！；,;!]|$)')
            if ($self.Success) {
                $explicit=Get-IdentityClaimValue $self.Groups['claim'].Value $speaker $roles -OccupationField:($self.Value -match '^我的职业是|^我担任')
                if ($explicit) { $facts.Add([pscustomobject]@{role=$speaker;value=$explicit;scene_id=$sceneId;source_evidence=@($raw)}) }
            }

            # A direct vocative needs both a unique lexical match and a nearby
            # on-screen action involving its possible addressee.
            $address=[regex]::Match($speech,'^(?<word>(?:[小老阿][\p{IsCJKUnifiedIdeographs}]{1,2}|[\p{IsCJKUnifiedIdeographs}]{1,2}(?:哥哥|姐姐|老师|师傅|先生|医生|将军|哥|姐)))(?=[，,！!。…]|$)')
            if (-not $address.Success) {continue}
            $alias=$address.Groups['word'].Value
            if ($roles -contains $alias -or $alias -match '^(?:小姐|老先生|小先生|老师|老哥|大哥|老姐|小姐姐|小心|小心点|老实|老实点)$') {continue}
            $stem=if ($alias -match '^(?:小|老|阿)(.+)$') {$Matches[1]} else {$alias -replace '(哥哥|姐姐|老师|师傅|先生|医生|将军|哥|姐)$',''}
            $targets=@($cast | Where-Object { $_ -ne $speaker -and ($_.StartsWith($stem,[StringComparison]::Ordinal) -or $_.EndsWith($stem,[StringComparison]::Ordinal)) })
            if ($targets.Count -ne 1) {continue}
            $target=$targets[0]
            $otherAddressee=$speakerLine.Groups['cue'].Value
            if ($otherAddressee -match '^(?:对着|向着|对|朝|向)(?<person>.+?)(?:喊|说|叫|笑|问|低语|低声道)?$' -and $Matches.person -ne $target) {continue}
            $context=@()
            foreach ($offset in @(-1,1,-2,2)) {
                $j=$i+$offset
                if ($j -lt 0 -or $j -ge $lines.Count) {continue}
                if ([Math]::Abs($offset) -eq 2 -and $lines[$i+[Math]::Sign($offset)] -match '^[^△▲：:]+\s*[：:]') {continue}
                $neighbor=$lines[$j]
                if ($neighbor.Trim() -match '^[△▲]' -and $neighbor.Contains($target)) {
                    $context+=@($j)
                    if ($context.Count -ge 2) {break}
                }
            }
            if ($context.Count) {
                $quoted=@($context + $i | Sort-Object | ForEach-Object {$lines[$_]})
                $addresses.Add([pscustomobject]@{role=$target;name=$alias;scene_id=$sceneId;source_evidence=@($quoted);status='候选'})
            }
        }
    }

    $identityRows=@(foreach ($group in $facts | Group-Object role) {
        $values=@($group.Group | Select-Object -ExpandProperty value -Unique | Sort-Object Length -Descending)
        # Incompatible statements need human review. Keep the most specific
        # wording only when it includes all less specific titles for this person.
        $mostSpecific=$values[0]
        if (@($values | Where-Object { -not $mostSpecific.EndsWith($_,[StringComparison]::Ordinal) }).Count) {continue}
        $group.Group | Where-Object value -eq $mostSpecific | Select-Object -First 1
    })
    $aliasRows=@(foreach ($group in $addresses | Group-Object name) {
        if (@($group.Group | Select-Object -ExpandProperty role -Unique).Count -eq 1) { $group.Group | Select-Object -First 1 }
    })
    [pscustomobject]@{identities=$identityRows;aliases=$aliasRows}
}
Export-ModuleMember -Function Get-ScriptCharacterFacts,Get-ScriptEvidenceLineMap
