[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$reference=Join-Path $root '素材库'
Import-Module (Join-Path $root 'wpf-workbench\wpf_story_analysis.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'wpf-workbench\wpf_asset_adapter.psm1') -Force -DisableNameChecking

function Assert-Result([bool]$Condition,[string]$Message) { if (-not $Condition) { throw $Message } }
function Analyze-Revision($State,[string]$ScriptText) {
    $State.source_text=$ScriptText
    # Simulate the old false model identity to check the real merge path.
    $oldClaim={ [pscustomobject]@{character_notes=@([pscustomobject]@{name='江雪';identity='公主'})} }
    (Invoke-WpfStoryAnalysis -StateJson ($State|ConvertTo-Json -Depth 60) -ReferenceRoot $reference -MergeMode Update -ModelInvoker $oldClaim).State
}
function Get-CastId($State,[string]$Name) {
    $records=@($State.scenes[0].cast_evidence | Where-Object name -eq $Name)
    Assert-Result ($records.Count -eq 1) "场景应只有一条人物出场记录：$Name"
    return $records[0].character_id
}

$text=@"
1-1 日 内 书店
人物：江雪（别名：阿雪）、沈青、林夏
江雪：我是一名护士。
沈青：我是厨师。
林夏：我是教师。
"@
$work=[IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ('unified-character-proof-'+[guid]::NewGuid().ToString('N')))).FullName
$project=Join-Path $work '项目.aimanju.json'
$image=Join-Path $work '人物.png'
try {
    $old=New-AIMangaProjectState '身份核对兼容' $reference
    $historical=New-UnifiedCharacter 'CHAR-EXISTING' '江雪' @('小店主')
    $historical.identity='公主'
    $old.characters=@($historical)
    $state=Analyze-Revision $old $text
    $jiang=Find-UnifiedCharacter $state '江雪'
    $shen=Find-UnifiedCharacter $state '沈青'
    $lin=Find-UnifiedCharacter $state '林夏'
    $idJ=$jiang.character_id; $idS=$shen.character_id; $idL=$lin.character_id
    Assert-Result ($idJ -eq 'CHAR-EXISTING' -and $jiang.identity -eq '护士' -and $jiang.legacy_identity -eq '公主') '旧身份应保存在未核实字段，原稳定ID应沿用'
    Assert-Result ($jiang.identity_evidence.Count -eq 1 -and $jiang.identity_evidence[0].source_evidence -contains '江雪：我是一名护士。') '引用应指向护士，不能把历史公主当原文事实'
    Assert-Result ($jiang.aliases -contains '阿雪' -and $jiang.script_aliases[0].source_evidence -contains '人物：江雪（别名：阿雪）、沈青、林夏') '明确别名丢失原句'

    [IO.File]::WriteAllBytes($image,[Convert]::FromBase64String('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/iKsAAAAASUVORK5CYII='))
    $null=Import-WpfAssetFiles $state @($image) $root
    $assetId=$state.assets[0].asset_id
    $null=Set-UnifiedAssetLink $state $assetId '人物' $idJ
    $null=Update-WpfUnifiedEntity $state '人物' $idJ @{identity='';aliases=@('手填小名','小店主')}
    $null=Update-WpfUnifiedEntity $state '人物' $idS @{identity='戏服造型师'}
    $state=Analyze-Revision $state $text
    Assert-Result ((Find-UnifiedCharacter $state '江雪').identity -ceq '' -and (Find-UnifiedCharacter $state '江雪').identity_origin -eq 'manual') '重新分析覆盖了手动清空的身份'
    Assert-Result ((Find-UnifiedCharacter $state '沈青').identity -ceq '戏服造型师' -and (Find-UnifiedCharacter $state '沈青').identity_origin -eq 'manual') '重新分析覆盖了手改身份'
    $revised=$text.Replace('林夏：我是教师。','林夏：门开了。')
    $state=Analyze-Revision $state $revised
    $null=Save-AIMangaProjectFile $state $project $root
    $state=(Read-AIMangaProjectFile $project $root).State
    $jiang=Find-UnifiedCharacter $state '江雪';$lin=Find-UnifiedCharacter $state '林夏';$shen=Find-UnifiedCharacter $state '沈青'
    Assert-Result ($lin.character_id -eq $idL -and -not $lin.identity -and $lin.identity_evidence.Count -eq 0) '来源已删的自动身份和原句应同时清除'
    Assert-Result ($jiang.identity -ceq '' -and $jiang.identity_origin -eq 'manual' -and $jiang.legacy_identity -eq '公主') '人工清空和未核实记录未能分别保存'
    Assert-Result ($jiang.aliases -contains '手填小名' -and $jiang.aliases -contains '小店主' -and $jiang.aliases -notcontains '阿雪') '人工别名和主动删除的别名未正确恢复'
    Assert-Result ($shen.character_id -eq $idS -and $shen.identity -eq '戏服造型师' -and $shen.identity_evidence[0].value -eq '厨师') '人工身份与剧本证据应可分别还原'
    Assert-Result ($state.assets.Count -eq 1 -and $state.assets[0].asset_id -eq $assetId -and $state.assets[0].linked_entity_id -eq $idJ) '源图关联在更新重开后应继续指向同一人'
    foreach ($c in @($jiang,$shen,$lin)) { Assert-Result ((Get-CastId $state $c.canonical_name) -eq $c.character_id) '保存重开后每个出场记录的 ID 必须指向本人' }

    # A historical manually-entered alias later appears as another cast member.
    $initial="2-1 日 外 站台"+[Environment]::NewLine+'人物：周岚'+[Environment]::NewLine+'周岚：快走！'
    $separate=Analyze-Revision (New-AIMangaProjectState '同场别名碰撞' $reference) $initial
    $zhou=Find-UnifiedCharacter $separate '周岚'
    $null=Update-WpfUnifiedEntity $separate '人物' $zhou.character_id @{aliases=@('柳声')}
    $next=$initial.Replace('人物：周岚','人物：柳声、周岚')+[Environment]::NewLine+'△柳声向周岚招手。'
    $separate=Analyze-Revision $separate $next
    $liu=Find-UnifiedCharacter $separate '柳声'
    Assert-Result ($separate.characters.Count -eq 2 -and $liu.canonical_name -eq '柳声' -and $liu.character_id -ne $zhou.character_id) '历史别名不应吞并新出现的独立演员'
    Assert-Result ((Get-CastId $separate '周岚') -eq $zhou.character_id -and (Get-CastId $separate '柳声') -eq $liu.character_id) '两名独立人物的出场 ID 不能互换'
    # Only the explicit merge action can attach two different script names to one character.
    $twoScenes=$next+[Environment]::NewLine+"2-2 日 内 调度室"+[Environment]::NewLine+'人物：柳声'+[Environment]::NewLine+'柳声：到站了。'
    $separate=Analyze-Revision $separate $twoScenes
    $null=Merge-UnifiedCharacters -State $separate -PrimaryId $zhou.character_id -DuplicateId $liu.character_id
    $mergedProject=Join-Path $work '已合并.aimanju.json'
    $null=Save-AIMangaProjectFile $separate $mergedProject $root
    $separate=(Read-AIMangaProjectFile $mergedProject $root).State
    $separate=Analyze-Revision $separate $twoScenes
    Assert-Result ($separate.characters.Count -eq 1 -and $separate.characters[0].character_id -eq $zhou.character_id) '重新分析不应复活已由用户手动合并的人物'
    Assert-Result ($separate.scenes.Count -eq 2) '两个场次的原名引用均需保留'
    foreach ($scene in $separate.scenes) {
        $originalNames=@($scene.cast_evidence | Where-Object name -eq '柳声')
        Assert-Result ($originalNames.Count -eq 1 -and $originalNames[0].character_id -eq $zhou.character_id) '合并后每场应保留原始脚本称名，并指向用户选定的同一人物ID'
    }
    Assert-Result ((Get-CastId $separate '周岚') -eq $zhou.character_id) '主人物原名的场次引用不应变化'
    'UNIFIED_CHARACTER_EVIDENCE_TESTS_OK'
} finally {
    foreach ($owned in @($image,$project,($project+'.bak'),$mergedProject)) {
        if ([IO.File]::Exists($owned)) { [IO.File]::Delete($owned) }
    }
    [IO.Directory]::Delete($work)
}
