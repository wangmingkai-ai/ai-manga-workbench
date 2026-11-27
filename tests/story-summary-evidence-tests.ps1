[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'story_engine.psm1') -Force -DisableNameChecking

function Assert-Summary([bool]$Condition,[string]$Reason) {
    if (-not $Condition) {throw $Reason}
}
function New-Selection([string]$Scene,[string]$Line) {
    [pscustomobject]@{source_id=$Scene;source_line=$Line}
}
# Synthetic source-grounding fixture. The off-screen speaker and the passenger in
# the boat are deliberately represented in separate lines and scenes.
$scriptText=@'
5-1 日 外 海湾修理铺门前
人物：沈桥、陈霖、学徒甲、学徒乙、学徒丙、码头工人
△扳手从货箱边滑落。
学徒乙：铜铃该挂哪边？
学徒丙：先到船头试试！
5-4 日 内 海湾修理铺
人物：沈桥、陈霖、罗禾、工友甲、工友乙
△木门被人敲了三下。
顾青（画外）：留一下！
5-5 日 内 海湾修理铺
人物：沈桥、陈霖、罗禾、顾青、工友甲、工友乙
△顾青推开修理铺的侧门，放下工具箱。
顾青：罗师傅，留一下！
△小艇靠岸。舱灯忽然亮了一下。窗边，叶岚正在擦拭望远镜。她抬眼看向修理铺。
'@
$parsed=Get-StoryAnalysis -Text $scriptText -ReferenceRoot (Join-Path $root '素材库')

function Read-SummaryBlocks([object[]]$Selections) {
    $summary=Get-SourceGroundedStorySummary -Analysis $parsed -SelectedLines $Selections
    Assert-Summary ($summary -is [string]) '摘要接口应返回单个字符串'
    $blocks=@{}
    foreach ($scene in $parsed.scenes) {
        $sceneId=$scene.sourceId
        $at=$summary.IndexOf($sceneId,[StringComparison]::Ordinal)
        Assert-Summary ($at -ge 0) "摘要未显示场号 $sceneId"
        $end=$summary.Length
        foreach ($other in $parsed.scenes) {
            $next=$summary.IndexOf([string]$other.sourceId,[StringComparison]::Ordinal)
            if ($next -gt $at -and $next -lt $end) {$end=$next}
        }
        $block=$summary.Substring($at,$end-$at)
        $blocks[$sceneId]=$block
        $original=@($scene.source_text -split '\r?\n|\r' | Where-Object {$_ -match '^△|^.+?[：:]' -and $_ -notmatch '^人物[：:]'})
        $matches=@($original | Where-Object {$block.Contains($_)})
        Assert-Summary ($matches.Count -ge 1 -and $matches.Count -le 2) "$sceneId 应保留一至两条本场完整原句"
        # After removing complete valid lines, none of the substantive words
        # from remaining candidate or source lines may have leaked through.
        $remaining=$block
        foreach ($line in $matches) {$remaining=$remaining.Replace($line,'')}
        foreach ($line in $denied.GetEnumerator()) {
            Assert-Summary (-not $remaining.Contains([string]$line.Value)) "$sceneId 出现了没有原文根据的摘要片段：$($line.Key)"
        }
    }
    return $blocks
}

$denied=@{
    '编造身份'='顾青就是叶岚'
    '改换说话人'='叶岚（画外）：留一下！'
    '截断原文'='舱灯忽然亮了一下。'
    '无说话人对白'='留一下！'
    '标记错误'='吴工头'
    '前场台词'='铜铃该挂哪边？'
}
$valid=@(
    (New-Selection '5-1' '学徒乙：铜铃该挂哪边？')
    (New-Selection '5-1' '学徒丙：先到船头试试！')
    (New-Selection '5-4' '顾青（画外）：留一下！')
    (New-Selection '5-5' '顾青：罗师傅，留一下！')
)
$blocks=Read-SummaryBlocks $valid
foreach ($entry in $valid) {Assert-Summary ($blocks[$entry.source_id].Contains($entry.source_line)) "遗漏合法原句或更改了说话人：$($entry.source_line)"}
$bad=@(
    (New-Selection '5-1' '△顾青就是叶岚。')
    (New-Selection '5-4' '学徒乙：铜铃该挂哪边？')
    (New-Selection '5-4' '叶岚（画外）：留一下！')
    (New-Selection '5-5' '舱灯忽然亮了一下。')
    (New-Selection '5-5' '留一下！')
    (New-Selection '未知场次' '吴工头：打烊了。')
)
$blocks=Read-SummaryBlocks $bad
Assert-Summary (-not $blocks['5-4'].Contains('学徒乙：铜铃该挂哪边？')) '跨场的真实对白仍然不能当作本场原文'
$null=Read-SummaryBlocks @()
$overflow=@($valid)+@((New-Selection '5-1' '△扳手从货箱边滑落。'))
$null=Read-SummaryBlocks $overflow
'STORY_SUMMARY_EVIDENCE_TESTS_OK'
