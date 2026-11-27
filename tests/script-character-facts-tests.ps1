[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'story_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'script_identity_evidence.psm1') -Force -DisableNameChecking
function Assert([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$emptyMap=Get-ScriptEvidenceLineMap -Text ''
Assert ($emptyMap -is [hashtable] -and $emptyMap.ContainsKey('未识别场次') -and $emptyMap['未识别场次'].Count -eq 0) '空剧本原句索引必须可读取'
$lines=Get-ScriptEvidenceLineMap -Text ("前言"+[Environment]::NewLine+"## 05－02 日 内 店"+[Environment]::NewLine+"  △有人搬箱。 ")
Assert ($lines['未识别场次'].Contains('前言') -and $lines['5-2'].Contains('  △有人搬箱。 ')) '引用核验需要原始行及标准场号'
function Read-Facts([string]$ScriptText){
    $a=Get-StoryAnalysis -Text $ScriptText -ReferenceRoot (Join-Path $root '素材库')
    $f=Get-ScriptCharacterFacts -Analysis $a -Text $ScriptText
    foreach($row in @($f.identities)+@($f.aliases)){
        Assert ($row.source_evidence.Count -gt 0) '缺失原句'
        $rawLines=@($ScriptText -split '\r?\n|\r')
        foreach($line in $row.source_evidence) {Assert ($rawLines -ccontains $line) '原句不是完整的原始行'}
    }
    return $f
}

$source=@"
1-1 日 外 码头
人物：沈青、贺川、顾夏、祁宁公主、小棠
沈青：我叫沈青，是船上的医师。
  △顾夏朝贺川挥手。
顾夏：川哥，快回来！
△贺川回头。
贺川：如果我是警察就好了。
顾夏：我是记者吗？
小棠：我是来找医生，不是看病的。
△顾夏不是护士。
小棠：听说她是公主？
△祁宁公主的脸出现在窗后。
1-2 夜 内 医院
人物：沈青、贺川
沈青：你听说过“川哥”吗？
贺川：我是外科医生？你认错人了。
"@
$first=Read-Facts $source
Assert (@($first.identities | Where-Object { $_.role -eq '沈青' -and $_.value -eq '船上的医师' }).Count -eq 1) '自报姓名和职业未提取'
Assert (@($first.identities | Where-Object { $_.role -eq '祁宁公主' -and $_.value -eq '公主' }).Count -eq 1) '姓名中的明示身份缺失'
Assert (@($first.identities | Where-Object { $_.role -in @('小棠','顾夏','贺川') }).Count -eq 0) '否定、传闻或疑问错误地成为身份'
$alias=@($first.aliases|Where-Object {$_.role -eq '贺川' -and $_.name -eq '川哥'})
Assert ($alias.Count -eq 1 -and $alias[0].status -eq '候选' -and $alias[0].scene_id -eq '1-1') '呼称误当成确定身份或丢失场次'
Assert ($alias[0].source_evidence -ccontains '  △顾夏朝贺川挥手。') '引文未保留原始文本'

$ambiguous=@"
7-1 夜 内 店
人物：罗宁、魏宁、赵山
△罗宁推门。
赵山：阿宁，来！
△魏宁回头。
罗宁：我是记者。
罗宁：我是警察。
7-2 日 内 车
人物：罗宁、赵山、温雨
赵山（向温雨喊）：阿宁！
△罗宁拿起钥匙。
"@
$second=Read-Facts $ambiguous
Assert ($second.aliases.Count -eq 0) '同名线索或不一致受话人不应强配'
Assert ($second.identities.Count -eq 0) '互相不能推出的身份不应自动择一'
$job=Read-Facts ("1-1 日 内 调度台"+[Environment]::NewLine+'人物：许安'+[Environment]::NewLine+'许安：我的职业是列车调度员。')
Assert (@($job.identities|Where-Object value -eq '列车调度员').Count -eq 1) '原文明示职业应能处理新岗位'
'SCRIPT_CHARACTER_FACTS_TESTS_OK'
