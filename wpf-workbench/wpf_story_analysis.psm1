$projectRoot=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $projectRoot 'project_lifecycle.psm1') -Force -DisableNameChecking -Global
Import-Module (Join-Path $projectRoot 'unified_state.psm1') -Force -DisableNameChecking -Global
Import-Module (Join-Path $projectRoot 'story_engine.psm1') -Force -DisableNameChecking -Global
Import-Module (Join-Path $projectRoot 'production_engine.psm1') -Force -DisableNameChecking -Global

function Get-WpfAnalysisValue {param($Object,[string]$Name,$Default=$null);if($null-ne$Object-and$null-ne$Object.PSObject.Properties[$Name]){return $Object.$Name};return $Default}

function Find-WpfPropActionQuote {
    param($Scenes,[string]$Name,[string]$ModelQuote)
    # A separate sentence is usable only as independent evidence: one cited scene,
    # one positive stage direction whose subject is exactly this object.
    $cited=@($Scenes | Where-Object { ([string]$_.source_text).Contains($ModelQuote) })
    if ($cited.Count -ne 1) { return }
    $subject='^[△▲]\s*'+[regex]::Escape($Name)+'(?=在|被|从|向|由|已|正|落|掉|滚|裂|断|碎|滑|亮|灭|升|降|摇|响|停|挂|摆|立|倒)'
    $lines=@($cited[0].source_text -split '\r\n|\r|\n' | Where-Object {
        $_.Trim() -match $subject -and $_ -notmatch '没有|未曾|并未|不曾|并不|未出现|不存在|如果|假如|仿佛|想象|梦中'
    })
    if ($lines.Count -eq 1) { [pscustomobject]@{scene_id=$cited[0].sourceId;line=$lines[0]} }
}

function Invoke-WpfStoryAnalysis {
    param([Parameter(Mandatory)][string]$StateJson,[Parameter(Mandatory)][string]$ReferenceRoot,[string]$Model='qwen3.5-local:4b',[ValidateSet('Update','Replace')][string]$MergeMode='Update',[scriptblock]$ModelInvoker)
    $state=ConvertTo-AIMangaProjectState ($StateJson|ConvertFrom-Json)
    if([string]::IsNullOrWhiteSpace([string]$state.source_text)){throw '剧本文本为空，请先导入或输入剧本。'}
    $sourceName=$(if($state.source_file){[IO.Path]::GetFileName([string]$state.source_file)}else{'手工输入'})
    $parsed=Get-StoryAnalysis -Text $state.source_text -ReferenceRoot $ReferenceRoot -ProjectName $state.project_name -SourceName $sourceName
    $sceneNames=@($parsed.scenes|ForEach-Object{"$($_.sourceId):$($_.location)"})-join'；'
    $characters=@($parsed.roles|ForEach-Object role)-join'、';$props=@($parsed.props|ForEach-Object name)-join'、'
    $prompt=@"
你是影视剧本结构分析助手。按原文的时序和地点概括，仅概括实际发生的事件。区分不同说话者、画外发声与画面人物。概括人物关系和动作时须有直接描写。下令、打算、指控仅代表台词本身；是否执行以随后动作和本场结尾为准。遵循原文，不推测亲属、职业或隶属关系。
场景：$sceneNames
人物：$characters
道具：$props
每场选一到两条能看清说话人或动作主体、最能代表本场转折的完整剧本原行，保留人物名和动作标记。
请返回JSON：{"summary_evidence":[{"source_id":"1-1","source_line":"本场原文完整一行"}],"scene_notes":[{"source_id":"1-1","environment_description":"环境说明"}],"prop_notes":[{"name":"已列出道具名","description":"用途说明"}]}
所有说明保持简洁，必须返回完整闭合的JSON。正文中未列出的道具由下一步专用提取器处理，本次不要新增道具。
剧本原文：
$($state.source_text)
"@
    $modelAnalysis=$(if($ModelInvoker){& $ModelInvoker $prompt $Model}else{Invoke-LocalJsonChat -Prompt $prompt -Model $Model -Predict 1600 -Think $false -RequireExistingService})
    $propPrompt=@"
你是中文剧本道具提取器。完整检查下面的剧本，只提取原文中明确出现、能够被看见、拿取或直接影响剧情的具体物件。不要提取人物、身体部位、服装、地点、天气、声音或抽象概念。
只返回JSON：{"props":[{"name":"原文中的物件名称","source_evidence":"包含该名称的原文完整句子","description":"不超过20字的用途"}]}。
name须包含具体物件名称，不得仅返回数量与量词；不能从原句确定物件时略过。name必须是剧本原文连续出现的文字，不得改写；source_evidence必须逐字来自原文。没有符合条件的物件时返回空数组。保持描述简洁并确保JSON完整闭合。
剧本原文：
$($state.source_text)
"@
    # The previous 700-token ceiling cut valid prop arrays in half on ordinary episode scripts.
    $propAnalysis=$(if($ModelInvoker){& $ModelInvoker $propPrompt $Model}else{Invoke-LocalJsonChat -Prompt $propPrompt -Model $Model -Predict 4000 -Think $false -RequireExistingService})
    $knownProps=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach($known in @($parsed.props)){if($known.name){[void]$knownProps.Add(([string]$known.name).Trim())}}
    $propCandidates=@(Get-WpfAnalysisValue $propAnalysis 'props' (Get-WpfAnalysisValue $propAnalysis 'prop_candidates' @()))
    foreach($candidate in @($propCandidates)){
        $name=([string](Get-WpfAnalysisValue $candidate 'name' '')).Trim();$evidence=([string](Get-WpfAnalysisValue $candidate 'source_evidence' '')).Trim()
        if (-not $name -or -not $evidence -or (Test-StandalonePropQuantity $name) -or
            -not $state.source_text.Contains($evidence) -or $knownProps.Contains($name)) { continue }
        $definition=[string](Get-WpfAnalysisValue $candidate 'description' '剧本正文提取的道具')
        $status='已提取'
        if ($evidence.Contains($name)) {
            $sceneIds=@($parsed.scenes|Where-Object{([string]$_.source_text).Contains($name)}|ForEach-Object sourceId)
        } else {
            $action=Find-WpfPropActionQuote $parsed.scenes $name $evidence
            if (-not $action) { continue }
            $status='待确认'
            $sceneIds=@($action.scene_id)
            $definition="同场动作原文（$($action.scene_id)） $($action.line)`r`n模型初引 $evidence"
            $evidence=$action.line
        }
        $parsed.props=@($parsed.props)+@([PSCustomObject]@{name=$name;scenes=$sceneIds;description=$definition;status=$status;source_evidence=$evidence;extraction_source='本地模型候选（已核对原文）'})
        [void]$knownProps.Add($name)
    }
    Merge-StoryAnalysisIntoProject -State $state -StoryAnalysis $parsed -Mode $MergeMode|Out-Null
    foreach($note in @(Get-WpfAnalysisValue $modelAnalysis 'scene_notes' @())){$target=@($state.scenes|Where-Object{[string]$_.legacy_scene_id-eq[string]$note.source_id}|Select-Object -First 1);if($target.Count-and$note.environment_description){$target[0].environment_description=[string]$note.environment_description}}
    foreach($note in @(Get-WpfAnalysisValue $modelAnalysis 'prop_notes' @())){$target=@($state.props|Where-Object{[string]$_.name-eq[string]$note.name}|Select-Object -First 1);if($target.Count-and$note.description){$target[0].description=[string]$note.description}}
    $state.current_step=1;$state.model_info.selected_text_model=$Model;$state.updated_at=(Get-Date).ToString('o')
    [PSCustomObject]@{State=$state;Summary=(Get-SourceGroundedStorySummary -Analysis $parsed -SelectedLines @(Get-WpfAnalysisValue $modelAnalysis 'summary_evidence' @()));SceneCount=@($state.scenes).Count;CharacterCount=@($state.characters).Count;PropCount=@($state.props).Count;AnalyzedAt=(Get-Date).ToString('o')}
}

Export-ModuleMember -Function Invoke-WpfStoryAnalysis
