$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'story_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'unified_state.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'wpf-workbench\wpf_story_analysis.psm1') -Force -DisableNameChecking

function Assert-True([bool]$Condition,[string]$Message){if(-not$Condition){throw $Message}}

$state=New-AIMangaProjectState -ProjectName '正文道具提取测试' -ReferenceLibrary (Join-Path $root '素材库')
$state.source_text="第1集《回家》`r`n1-1 夜 内 客厅`r`n人物：林夏`r`n林夏拿起桌上的手机，屏幕亮起。"
$script:modelCallCount=0
$model={param($Prompt,$Model)$script:modelCallCount++;[PSCustomObject]@{
    summary='林夏查看手机'
    scene_notes=@()
    character_notes=@()
    prop_notes=@()
    prop_candidates=@(
        [PSCustomObject]@{name='手机';description='推动剧情的通讯设备';source_evidence='林夏拿起桌上的手机，屏幕亮起。'},
        [PSCustomObject]@{name='戒指';description='模型虚构';source_evidence='她戴着戒指。'}
    )
}}
$result=Invoke-WpfStoryAnalysis -StateJson ($state|ConvertTo-Json -Depth 30) -ReferenceRoot (Join-Path $root '素材库') -MergeMode Replace -ModelInvoker $model
$props=@($result.State.props)
Assert-True ($props.Count-eq1) '只应保留能够在剧本原文中核验的正文道具。'
Assert-True ($props[0].name-eq'手机') '没有提取正文中的手机。'
Assert-True ($props[0].description-eq'推动剧情的通讯设备') '正文道具说明没有写入统一状态。'
Assert-True (-not @($props|Where-Object name -eq '戒指').Count) '没有原文证据的虚构道具未被过滤。'
Assert-True (-not [string]::IsNullOrWhiteSpace([string]$props[0].prop_id)) '正文道具没有稳定ID。'
Assert-True ($script:modelCallCount-eq2) '语义分析和专用道具提取没有分别执行。'

# Synthetic cases isolate model-output filtering from inference variability.
$caseState=New-AIMangaProjectState -ProjectName '正文依据测试' -ReferenceLibrary (Join-Path $root '素材库')
$caseState.source_text="1-1 日 内 工作室`n人物：林雪`n道具：一枝`n△林雪从篮中取出两枚，然后将三脚架、一串钥匙和一把手电筒放回柜中。`n△她又取走三张，留下信封。"
$caseModel={
    [PSCustomObject]@{props=@(
        [pscustomobject]@{name='两枚';source_evidence='△林雪从篮中取出两枚，然后将三脚架、一串钥匙和一把手电筒放回柜中。'},
        [pscustomobject]@{name='三张';source_evidence='△她又取走三张，留下信封。'},
        [pscustomobject]@{name='三脚架';source_evidence='△林雪从篮中取出两枚，然后将三脚架、一串钥匙和一把手电筒放回柜中。'},
        [pscustomobject]@{name='手电筒';source_evidence='△林雪从篮中取出两枚，然后将三脚架、一串钥匙和一把手电筒放回柜中。'},
        [pscustomobject]@{name='信封';source_evidence='△林雪从篮中取出两枚，然后将三脚架、一串钥匙和一把手电筒放回柜中。'}
    )}
}
$check=Invoke-WpfStoryAnalysis -StateJson ($caseState|ConvertTo-Json -Depth 30) -ReferenceRoot (Join-Path $root '素材库') -MergeMode Replace -ModelInvoker $caseModel
$kept=@($check.State.props|ForEach-Object name)
Assert-True (-not ($kept -contains '两枚' -or $kept -contains '三张' -or $kept -contains '信封')) '数量短语或只在另一句出现的名称被误收录'
Assert-True ($kept -contains '三脚架' -and $kept -contains '手电筒' -and $kept -contains '一枝') '物件或剧本明确列出的道具遭误删'
$historic=New-UnifiedProp 'PROP-HISTORY' '六件'
$check.State.props+=@($historic)
$issues=@(Test-UnifiedProjectState $check.State)
Assert-True (@($issues|Where-Object {$_.entity_id -eq $historic.prop_id -and $_.type -eq '道具名称待核'}).Count -eq 1) '旧自动记录应提醒复核'
Assert-True (@($check.State.props|Where-Object name -eq '六件').Count -eq 1) '浏览不应清理旧项目'

$repairState=New-AIMangaProjectState -ProjectName '同场动作引文' -ReferenceLibrary (Join-Path $root '素材库')
$repairState.source_text="2-1 日 内 工作间`n人物：林雪`n△她松开手。`n△水杯落在桌上。`n△陶罐没有出现在桌上。`n2-2 夜 外 天台`n人物：林雪`n△风铃轻轻摇动。"
$repairModel={ [pscustomobject]@{props=@(
    [pscustomobject]@{name='水杯';source_evidence='她松开手';description='错误归属'},
    [pscustomobject]@{name='风铃';source_evidence='她松开手';description='跨场错引'},
    [pscustomobject]@{name='陶罐';source_evidence='她松开手';description='原文否定'}
)} }
$repair=Invoke-WpfStoryAnalysis -StateJson ($repairState|ConvertTo-Json -Depth 30) -ReferenceRoot (Join-Path $root '素材库') -ModelInvoker $repairModel
$fixed=@($repair.State.props|Where-Object name -eq '水杯')
Assert-True ($fixed.Count -eq 1 -and $fixed[0].status -eq '待确认' -and $fixed[0].description.Contains('△水杯落在桌上。') -and $fixed[0].description.Contains('她松开手') -and -not $fixed[0].description.Contains('错误归属')) '同场唯一物件动作主语应可回查，不能沿用原错误说明'
Assert-True (@($repair.State.props|Where-Object name -in @('风铃','陶罐')).Count -eq 0) '不能借另一场或被否定的动作作配图依据'

'STORY_PROP_EXTRACTION_TESTS_OK'
