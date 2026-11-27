[CmdletBinding()]
param([string]$OriginalProject='')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$reference=Join-Path $root '素材库'
Import-Module (Join-Path $root 'wpf-workbench\wpf_story_analysis.psm1') -Force -DisableNameChecking

function Assert([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
function Analyze($State,[string]$Source){
    $State.source_text=$Source
    # Alias detection uses original text. Stub the unrelated LLM summaries and props.
    $stub={ [PSCustomObject]@{} }
    (Invoke-WpfStoryAnalysis -StateJson ($State|ConvertTo-Json -Depth 50) -ReferenceRoot $reference -ModelInvoker $stub).State
}
$scriptText=@'
1-1 夜 内 店铺
人物：林夏、林晨、系统
事件：林晨收留卖花女，赐名林夏；众人鼓掌。
卖花女：我没名字……大家都叫我小梨。
林夏：你叫小花吗？
林晨：我不是卖花女。
系统音：我的本名是店主。
△如果林晨化名为飞燕，或许还能进城。
'@
$state=Analyze (New-AIMangaProjectState '称呼核对' $reference) $scriptText
$lin=Find-UnifiedCharacter $state '林夏'
$id=$lin.character_id
Assert ($lin.aliases.Count -eq 2 -and $lin.aliases -contains '卖花女' -and $lin.aliases -contains '小梨') '赐名和自称应解析到同一人物。'
Assert ($state.characters.Count -eq 2 -and (Find-UnifiedCharacter $state '林晨').aliases.Count -eq 0) '疑问、否定、声音标签和假设不得建立身份。'
Assert (@($lin.script_aliases|Where-Object name -eq '小梨')[0].source_evidence.Count -eq 2) '间接别名缺少原文证据链。'
foreach($alias in $lin.script_aliases){foreach($quote in $alias.source_evidence){Assert ($scriptText.Contains($quote)) '别名证据必须来自剧本原文。'}}

$dialogue=@'
1-1 夜 内 店铺
人物：林夏、林晨
卖花女：大家都叫我小梨。
△林晨走近一点。
林晨：我叫林晨。以后你叫林夏，记得吗？
△卖花女点头。
林夏：是！我记住了。
'@
$spoken=Analyze (New-AIMangaProjectState '双人对话' $reference) $dialogue
Assert ((Find-UnifiedCharacter $spoken '小梨').canonical_name -eq '林夏') '无事件摘要时应能从前后说话者及肯定答复核实别名。'
foreach($uncertain in @($dialogue.Replace('林夏、林晨','林夏、林晨、阿华'),$dialogue.Replace('是！我记住了。','才不是！'),$dialogue.Replace('以后你叫林夏，记得吗？','以后你叫林夏？'))){
    $unresolved=Analyze (New-AIMangaProjectState '对话证据不足' $reference) $uncertain
    Assert ((Find-UnifiedCharacter $unresolved '林夏').aliases.Count -eq 0) '多人场景、否定或疑问不得猜测受话者。'
}

# Simulate edits in the asset panel, including deliberate deletion of a script alias.
$lin.canonical_name='林夏（成年）'
$lin.aliases=@('卖花女','夏姐')
$state=Analyze $state $scriptText
$lin=Find-UnifiedCharacter $state '夏姐'
Assert ($lin.character_id -eq $id -and $lin.canonical_name -eq '林夏（成年）' -and $state.characters.Count -eq 2) '用户改名后重新分析不应创建同人的另一条记录。'
Assert ($lin.aliases -contains '卖花女' -and $lin.aliases -notcontains '小梨') '重新分析应保留人工删除选择。'
$tempFile=Join-Path ([IO.Path]::GetTempPath()) ('alias-test-'+[guid]::NewGuid().ToString('N')+'.aimanju.json')
try{
    Save-AIMangaProjectFile $state $tempFile $root|Out-Null
    $state=(Read-AIMangaProjectFile $tempFile $root).State
    $state=Analyze $state $scriptText
    $lin=Find-UnifiedCharacter $state '夏姐'
    Assert ($lin.aliases -notcontains '小梨' -and $lin.aliases -contains '卖花女' -and $lin.script_aliases.Count -eq 2) '保存重开后别名来源及人工删除选择应保留。'
    $state=Analyze $state ("1-1 夜 内 店铺"+[Environment]::NewLine+'人物：林夏、林晨')
    $lin=Find-UnifiedCharacter $state '夏姐'
    Assert ($lin.aliases.Count -eq 1 -and $lin.character_id -eq $id) '新版原文不再支持的自动别名应移除，人工别名应保留。'
    $state=Analyze $state $scriptText
    Assert ((Find-UnifiedCharacter $state '夏姐').aliases -notcontains '小梨') '改回先前剧本后，也应保留人工删除选择。'
}finally{if([IO.File]::Exists($tempFile)){[IO.File]::Delete($tempFile)}}

$ambiguous=@'
1-1 日 内 店
人物：林夏、林晨
林夏：大家都叫我小梨。
林晨：大家都叫我小梨。
林晨：我叫林夏。
2-1 日 外 路
人物：小青
小青：我的外号是小九。
2-2 夜 外 路
人物：小周
小周：我的外号是小九。
'@
$state=Analyze (New-AIMangaProjectState '别名冲突' $reference) $ambiguous
Assert (@($state.characters|Where-Object {$_.aliases.Count -ne 0}).Count -eq 0) '同一场、跨场冲突及另一角色的正名不应自动写入。'
$cast="1-1 夜 外 路"+[Environment]::NewLine+'人物：江雪（别名：小雪、阿雪）、严华'
$state=Analyze (New-AIMangaProjectState '明确人物表' $reference) $cast
Assert ($state.characters.Count -eq 2 -and (Find-UnifiedCharacter $state '阿雪').canonical_name -eq '江雪' -and (Find-UnifiedCharacter $state '小雪').canonical_name -eq '江雪') '含别名的名单不能拆成多个角色。'
$state=Analyze (New-AIMangaProjectState '人工归属' $reference) ("1-1 日 内 店"+[Environment]::NewLine+'人物：林夏、林晨')
(Find-UnifiedCharacter $state '林晨').aliases=@('小梨')
$state=Analyze $state $scriptText
Assert ((Find-UnifiedCharacter $state '林晨').aliases -contains '小梨' -and (Find-UnifiedCharacter $state '林夏').aliases -notcontains '小梨') '不得夺走其他角色的人工别名。'

if($OriginalProject){
    $state=(Read-AIMangaProjectFile $OriginalProject $root).State
    $state=Analyze $state $state.source_text
    $mo=Find-UnifiedCharacter $state '墨七'
    Assert ($mo.aliases -contains '小乞丐' -and $mo.aliases -contains '小乞儿') '演示剧本中的赐名未恢复。'
    $mo | Select-Object character_id,canonical_name,aliases,script_aliases | ConvertTo-Json -Depth 6
    $onlyDialogue=($state.source_text -split '\r?\n' | Where-Object {$_ -notmatch '^事件[：:]'}) -join [Environment]::NewLine
    $withoutSummary=Analyze (New-AIMangaProjectState '无摘要' $reference) $onlyDialogue
    $mo=Find-UnifiedCharacter $withoutSummary '墨七'
    Assert ($mo.aliases -contains '小乞丐' -and $mo.aliases -contains '小乞儿') '删除演示剧本的事件概述后，原始对话也应支持同一个人。'
}
'STORY_ALIAS_TESTS_OK'
