$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'story_engine.psm1') -Force -DisableNameChecking
function Parse-Sample([string]$Text) {
    Get-StoryAnalysis -Text $Text -ReferenceRoot (Join-Path $root '素材库')
}
function Check-Kind($Scene,[string]$Name,[string]$Kind) {
    $entry=@($Scene.cast_evidence | Where-Object name -ceq $Name)
    if ($entry.Count -ne 1 -or $entry[0].kind -cne $Kind) { throw "$($Scene.sourceId) $Name 应为 $Kind，实际：$($entry | ConvertTo-Json -Compress)" }
    foreach ($quote in $entry[0].source_evidence) {
        if (($Scene.source_text -split '\r?\n') -cnotcontains $quote) { throw "证据不是本场完整原句：$quote" }
    }
}
$source=@'
7-1 夜 内 车站
人物：张宁、林羽（画外音）、顾蓝
  △张宁推门走进车站。
林羽（电话中）：江程来了吗？
张宁：江程没来。
顾蓝OS：等我。
△顾蓝走进车站，抬手示意。
7-2 日 外 河岸
江程：我在这里。
△帘后，昭华郡主的脸一闪而现。
江程：我去找顾问，先去见队长苏北山。
7-3 夜 内 大厅
人物：顾蓝、林羽
顾蓝：王医生去哪里了？
△张宁的照片静静摆在桌上。
△林羽的声音从门外传来。
7-4 日 内 值班室
王医生：请慢走。
'@
$analysis=Parse-Sample $source
Check-Kind $analysis.scenes[0] '张宁' '出镜'
Check-Kind $analysis.scenes[0] '林羽' '仅画外音'
Check-Kind $analysis.scenes[0] '顾蓝' '出镜'
Check-Kind $analysis.scenes[0] '江程' '仅被提及'
Check-Kind $analysis.scenes[1] '昭华郡主' '出镜'
Check-Kind $analysis.scenes[1] '苏北山' '仅被提及'
Check-Kind $analysis.scenes[2] '张宁' '仅被提及'
Check-Kind $analysis.scenes[2] '王医生' '仅被提及'
Check-Kind $analysis.scenes[2] '林羽' '仅画外音'
if ($analysis.roles.role -contains '苏北山' -or $analysis.roles.role -contains '顾蓝OS') {throw '仅提及的人名或画外标记不应生成独立角色卡'}
if ((@($analysis.scenes[0].cast_evidence|Where-Object name -eq '张宁')[0]).source_evidence[0] -cne '  △张宁推门走进车站。') {throw '有缩进的动作原句丢失了原始文本'}

$legacy=Parse-Sample "人物：张宁、顾蓝"
if ($legacy.roles.Count -ne 2) {throw '只有名单的历史剧本应继续可用'}
$unlisted=Parse-Sample ("2-1 日 内 车站"+[Environment]::NewLine+'许平（电话中）：请稍等。')
Check-Kind $unlisted.scenes[0] '许平' '仅画外音'

$voice=Parse-Sample ("8-1 夜 外 广场"+[Environment]::NewLine+'画外音（乔云）：走吧。')
Check-Kind $voice.scenes[0] '乔云' '仅画外音'
$listed=Parse-Sample ("8-2 日 内 前厅"+[Environment]::NewLine+'人物：徐静、许平'+[Environment]::NewLine+'徐静：许平没来。')
Check-Kind $listed.scenes[0] '许平' '待核对'
$mentionOnly=Parse-Sample ("8-3 日 内 车站"+[Environment]::NewLine+'人物：林羽（仅提及）')
Check-Kind $mentionOnly.scenes[0] '林羽' '仅被提及'
if ($mentionOnly.roles.Count -ne 0) { throw '纯提及场次不应凭空生成可见人物卡' }
$aliasLines=@('9-1 日 内 花店','  人物：林夏、林晨','    卖花女：大家都叫我小梨。','    △林晨走近一点。','   林晨：以后你叫林夏，记得吗？','    △卖花女点头。','  林夏：是！我记住了。')
$sample=Parse-Sample ($aliasLines -join [Environment]::NewLine)
$alias=@($sample.character_alias_evidence | Where-Object { $_.role -eq '林夏' -and $_.name -eq '卖花女' })
$expected=@($aliasLines[2],$aliasLines[4],$aliasLines[6])
if ($alias.Count -ne 1 -or (@($alias[0].source_evidence) -join [Environment]::NewLine) -cne ($expected -join [Environment]::NewLine)) {throw '承接台词的别名证据应保留三条完整原行及各自缩进'}
$declLine='    # 人物：林夏（别名：小夏）、林晨  '
$sample=Parse-Sample ('9-2 日 外 花店'+[Environment]::NewLine+$declLine)
$alias=@($sample.character_alias_evidence | Where-Object { $_.role -eq '林夏' -and $_.name -eq '小夏' })
if ($alias.Count -ne 1 -or $alias[0].source_evidence[0] -cne $declLine) {throw '名单中的别名应保留完整原行'}
if (-not $sample.character_facts -or $null -eq $sample.character_facts.aliases) {throw '共享分析器必须随解析结果返回人物事实'}
$presence=@'
9-3 日 内 值班室
人物：许平
许平（拿起电话）：我来了。
9-4 日 内 门厅
人物：许平
△许平没有犹豫，推开门走了进来。
9-5 日 内 屋内
△许平没有出现。
9-6 夜 内 屋内
许平（电话那头）：我马上就到。
'@
$presenceAnalysis=Parse-Sample $presence
Check-Kind $presenceAnalysis.scenes[0] '许平' '出镜'
Check-Kind $presenceAnalysis.scenes[1] '许平' '出镜'
Check-Kind $presenceAnalysis.scenes[2] '许平' '仅被提及'
Check-Kind $presenceAnalysis.scenes[3] '许平' '仅画外音'
if ($presenceAnalysis.scenes[1].cast_evidence[0].source_evidence[0] -cne '△许平没有犹豫，推开门走了进来。') {throw '肯定动作应提供强于名单的出镜证据'}
$headingCase=Parse-Sample "8-1 日 内 仓库`n人物：道具师`n主要道具：木盒`n关键道具清单：钥匙`n道具师：请核对这两件。"
if (@($headingCase.roles | Where-Object role -in @('主要道具','关键道具清单')).Count) { throw '制作字段标题混入人物' }
if (@($headingCase.props | Where-Object name -in @('木盒','钥匙')).Count -ne 2) { throw '标题后的道具未收录' }
Check-Kind $headingCase.scenes[0] '道具师' '出镜'
'STORY_CAST_EVIDENCE_TESTS_OK'
