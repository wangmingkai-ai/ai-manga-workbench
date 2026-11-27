[CmdletBinding()]
param()

$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Import-Module (Join-Path $root 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'story_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'unified_state.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'production_engine.psm1') -Force -DisableNameChecking

function Assert-True {
    param([bool]$Condition,[string]$Message)
    if(-not $Condition){throw "断言失败：$Message"}
}

function New-TestShot {
    param([string]$Id,[string]$Scene,[string[]]$Characters,[string[]]$Props,[string]$Picture)
    [PSCustomObject]@{shot_id=$Id;scene_id=$Scene;duration_seconds=5;shot_size='中景';picture=$Picture;characters=@($Characters);props=@($Props);required_references='';start_state='动作开始前';action=$Picture;end_state='动作完成';camera='固定中景';audio='自然环境声';dialogue='';risk_notes='';review_status='已确认';prompt_status='未生成';production_status='未开始';updated_at=(Get-Date).ToString('o')}
}

function New-TestPrompt {
    param($State,$Shot,[string]$Content)
    [PSCustomObject]@{prompt_id=(New-StableUnifiedId 'PROMPT' ($State.project_id+'|'+$Shot.shot_id));shot_id=$Shot.shot_id;scene_id=$Shot.scene_id;character_ids=@($Shot.character_ids);prop_ids=@($Shot.prop_ids);asset_ids=@($Shot.asset_ids);content=$Content;generation_mode='人工编辑';status='可用';generated_at=(Get-Date).ToString('o');source_updated_at=$Shot.updated_at;invalidation_reasons=@();surface='测试';result=$null}
}

$testRoot=Join-Path ([IO.Path]::GetTempPath()) ('ai-manga-unified-'+[guid]::NewGuid().ToString('N'))
try {
    $portableRoot=Join-Path $testRoot 'portable-root'
    $assetRoot=Join-Path $portableRoot '素材库\测试'
    [IO.Directory]::CreateDirectory($assetRoot)|Out-Null
    [IO.Directory]::CreateDirectory((Join-Path $portableRoot '素材库\人物'))|Out-Null

    $state=New-AIMangaProjectState -ProjectName '统一资产测试' -ReferenceLibrary (Join-Path $portableRoot '素材库') -SelectedModel 'qwen3-vl:4b'
    $story=@'
第1集《回家》
1-1 日 内 客厅
人物：林夏、阿辰
道具：铜钥匙
林夏：我们出发。
1-2 夜 外 巷口
人物：林夏、老周
道具：手电筒
老周：巷口见。
'@
    $analysis=Get-StoryAnalysis -Text $story -ReferenceRoot (Join-Path $portableRoot '素材库') -ProjectName $state.project_name
    $shots=@(
        (New-TestShot 'EP01-SC01-SH001' 'EP01-SC01' @('林夏') @('铜钥匙') '林夏拿起铜钥匙'),
        (New-TestShot 'EP01-SC01-SH002' 'EP01-SC01' @('阿辰') @() '阿辰走向门口'),
        (New-TestShot 'EP01-SC01-SH003' 'EP01-SC01' @('林夏','阿辰') @('铜钥匙') '两人离开客厅'),
        (New-TestShot 'EP01-SC02-SH001' 'EP01-SC02' @('老周') @('手电筒') '老周打开手电筒'),
        (New-TestShot 'EP01-SC02-SH002' 'EP01-SC02' @('林夏','老周') @('手电筒') '两人在巷口会合')
    )
    $state.source_text=$story
    $state.storyboard=[PSCustomObject]@{episode_id='EP01';episode_title='回家';summary='';scenes=@();shots=$shots;missing_assets=@();open_questions=@();raw_result=$null;created_at=(Get-Date).ToString('o')}
    Merge-StoryAnalysisIntoProject -State $state -StoryAnalysis $analysis -Mode Update|Out-Null
    $linxia=Find-UnifiedCharacter $state '林夏'
    $linxia.aliases=@('夏夏');$linxia.appearance='人工外貌设定';$linxia.clothing='人工服装设定'
    $shots[0].characters=@('夏夏')
    Resolve-AllShotEntityLinks -State $state|Out-Null
    $idsBefore=@($state.characters|ForEach-Object character_id|Sort-Object)
    Merge-StoryAnalysisIntoProject -State $state -StoryAnalysis $analysis -Mode Update|Out-Null
    $idsAfter=@($state.characters|ForEach-Object character_id|Sort-Object)
    $linxia=Find-UnifiedCharacter $state '林夏'
    Assert-True (@($state.scenes).Count -eq 2) '应建立2个统一场景'
    Assert-True (@($state.characters).Count -eq 3) '重复分析不应增加人物'
    Assert-True (@($state.props).Count -eq 2) '道具应成为正式实体'
    Assert-True (($idsBefore -join ',') -eq ($idsAfter -join ',')) '重复分析后人物ID必须稳定'
    Assert-True ($linxia.appearance -eq '人工外貌设定' -and $linxia.clothing -eq '人工服装设定' -and ($linxia.aliases -contains '夏夏')) '更新分析必须保留人工外貌、服装和别名'
    Assert-True ($shots[0].character_ids -contains $linxia.character_id) '人物别名应映射到同一人物ID'
    Assert-True ((@($state.scenes.scene_id|Sort-Object -Unique).Count -eq 2) -and (@($state.characters.character_id|Sort-Object -Unique).Count -eq 3) -and (@($state.props.prop_id|Sort-Object -Unique).Count -eq 2)) '统一实体ID必须唯一'

    $assetPaths=@(
        (Join-Path $assetRoot '林夏.png'),
        (Join-Path $assetRoot '客厅.png'),
        (Join-Path $assetRoot '铜钥匙.png')
    )
    foreach($path in $assetPaths){[IO.File]::WriteAllBytes($path,[byte[]](1,2,3,4))}
    $vision=@(
        [PSCustomObject]@{fullPath=$assetPaths[0];fileName='林夏.png';category='人物';description='林夏人物参考';confidence=.95},
        [PSCustomObject]@{fullPath=$assetPaths[1];fileName='客厅.png';category='场景';description='客厅空间参考';confidence=.91},
        [PSCustomObject]@{fullPath=$assetPaths[2];fileName='铜钥匙.png';category='道具';description='旧铜钥匙参考';confidence=.88}
    )
    Merge-VisionAssetsIntoProject -State $state -VisionResults $vision -ProjectRoot $portableRoot|Out-Null
    $linxia=Find-UnifiedCharacter $state '林夏'
    $scene1=@($state.scenes|Where-Object scene_id -eq 'EP01-SC01')[0]
    $key=Find-UnifiedProp $state '铜钥匙'
    Set-UnifiedAssetLink -State $state -AssetId $state.assets[0].asset_id -EntityType '人物' -EntityId $linxia.character_id|Out-Null
    Set-UnifiedAssetLink -State $state -AssetId $state.assets[1].asset_id -EntityType '场景' -EntityId $scene1.scene_id|Out-Null
    Set-UnifiedAssetLink -State $state -AssetId $state.assets[2].asset_id -EntityType '道具' -EntityId $key.prop_id|Out-Null
    Assert-True (@($state.assets|Where-Object linked_entity_type -eq '人物').Count -eq 1) '素材应能关联人物ID'
    Assert-True (@($state.assets|Where-Object linked_entity_type -eq '场景').Count -eq 1) '素材应能关联场景ID'
    Assert-True (@($state.assets|Where-Object linked_entity_type -eq '道具').Count -eq 1) '素材应能关联道具ID'
    Assert-True (@($shots[0].asset_ids).Count -eq 3) '镜头应汇总人物、场景和道具素材ID'
    $linxia.appearance='短发，圆脸';$linxia.clothing='浅色外套';$scene1.environment_description='暖色客厅，木桌靠窗';$key.description='磨损的旧铜钥匙'
    $assetContext=Get-ShotAssetContext -State $state -Shot $shots[0]
    $compiledPrompt=Invoke-SeedancePromptDraft -Shot $shots[0] -Surface '即梦' -Model 'qwen3-vl:4b' -AssetContext $assetContext
    Assert-True (([string]$compiledPrompt.prompt_en).Contains('短发，圆脸')) '提示词必须读取人物设定'
    Assert-True (([string]$compiledPrompt.prompt_en).Contains('暖色客厅')) '提示词必须读取场景设定'
    Assert-True (([string]$compiledPrompt.prompt_en).Contains('铜钥匙.png')) '提示词必须读取关联素材路径或文件名'
    $replaceState=($state|ConvertTo-Json -Depth 50|ConvertFrom-Json)
    Merge-StoryAnalysisIntoProject -State $replaceState -StoryAnalysis $analysis -Mode Replace|Out-Null
    Assert-True (-not (Find-UnifiedCharacter $replaceState '林夏').appearance) '完全重新生成应替换人工人物设定'
    Assert-True (@($replaceState.assets|Where-Object linked_entity_type -ne '未关联').Count -eq 0) '完全重新生成应解除旧素材实体关联'

    $unknown=New-TestShot 'EP01-SC02-SH003' 'EP01-SC02' @('未知人物') @() '未知人物经过巷口'
    Resolve-ShotEntityLinks -State $state -Shot $unknown|Out-Null
    Assert-True ($unknown.validation_status -eq '待处理') '无法映射的人物必须产生待处理状态'
    Assert-True ((@($unknown.validation_issues)-join '；') -match '人物名称无法映射') '无法映射名称必须保留问题说明'
    $shots[2].character_ids+=@('CHAR-MISSING')
    Resolve-ShotEntityLinks -State $state -Shot $shots[2]|Out-Null
    $danglingIssues=@(Test-UnifiedProjectState -State $state|Where-Object { $_.type -eq '人物引用不存在' -and $_.shot_id -eq $shots[2].shot_id })
    Assert-True ($danglingIssues.Count -eq 1 -and ($shots[2].character_ids -contains 'CHAR-MISSING')) '悬空人物ID必须保留并报告，不能静默丢失'
    $shots[2].character_ids=@($shots[2].character_ids|Where-Object { $_ -ne 'CHAR-MISSING' })
    Resolve-ShotEntityLinks -State $state -Shot $shots[2]|Out-Null

    $state.prompts=@(
        (New-TestPrompt $state $shots[0] '镜头一旧提示词'),
        (New-TestPrompt $state $shots[4] '镜头五旧提示词')
    )
    $linxia.clothing='蓝色风衣'
    Set-DependentPromptsStale -State $state -EntityType Character -EntityId $linxia.character_id -Reason '人物服装已修改'|Out-Null
    $prompt1=@($state.prompts|Where-Object shot_id -eq $shots[0].shot_id)[0]
    $prompt5=@($state.prompts|Where-Object shot_id -eq $shots[4].shot_id)[0]
    Assert-True ($prompt1.status -eq '需重新生成') '人物修改应仅使引用镜头提示词失效'
    Assert-True ($prompt5.status -eq '需重新生成') '同样引用林夏的镜头提示词也应失效'
    Assert-True ($prompt1.content -eq '镜头一旧提示词') '提示词失效时必须保留旧内容'
    $prompt1.status='可用';$prompt1.invalidation_reasons=@();$prompt5.status='可用';$prompt5.invalidation_reasons=@()
    Set-UnifiedAssetLink -State $state -AssetId $state.assets[0].asset_id -EntityType '未关联'|Out-Null
    Assert-True ($prompt1.status -eq '需重新生成' -and $prompt5.status -eq '需重新生成') '人物关联素材修改应只使引用该人物的提示词失效'
    Assert-True ($prompt1.content -eq '镜头一旧提示词') '素材关联修改不得删除旧提示词'
    Set-UnifiedAssetLink -State $state -AssetId $state.assets[0].asset_id -EntityType '人物' -EntityId $linxia.character_id|Out-Null
    $prompt1.status='可用';$prompt1.invalidation_reasons=@();$prompt5.status='可用';$prompt5.invalidation_reasons=@()
    Set-DependentPromptsStale -State $state -EntityType Scene -EntityId 'EP01-SC01' -Reason '客厅场景设定已修改'|Out-Null
    Assert-True ($prompt1.status -eq '需重新生成') '场景修改应使本场景提示词失效'
    Assert-True ($prompt5.status -eq '可用') '场景修改不应使其他场景提示词失效'
    Assert-True ((@($prompt1.invalidation_reasons|ForEach-Object reason)-join '；') -match '场景设定') '应记录失效原因'

    $deleteResult=Remove-UnifiedEntitySafely -State $state -EntityType '人物' -EntityId $linxia.character_id
    Assert-True (-not $deleteResult.removed) '被镜头引用的人物不得直接删除'
    $duplicate=New-UnifiedCharacter (New-StableUnifiedId 'CHAR' ($state.project_id+'|重复林夏')) '林小姐' @('林夏旧称') '待确认'
    $state.characters+=@($duplicate)
    $mergeAsset=$state.assets[0];$mergeAsset.linked_entity_id=$duplicate.character_id
    $shots[1].character_ids=@($duplicate.character_id)
    $mergePrompt=New-TestPrompt $state $shots[1] '合并迁移测试'
    $state.prompts+=@($mergePrompt)
    $impact=Get-UnifiedCharacterMergeImpact -State $state -PrimaryId $linxia.character_id -DuplicateId $duplicate.character_id
    Assert-True ($impact.shot_ids -contains $shots[1].shot_id -and $impact.asset_ids -contains $mergeAsset.asset_id -and $impact.prompt_ids -contains $mergePrompt.prompt_id) '合并前必须能展示分镜、素材和提示词影响范围'
    Merge-UnifiedCharacters -State $state -PrimaryId $linxia.character_id -DuplicateId $duplicate.character_id|Out-Null
    Assert-True (-not @($state.characters|Where-Object character_id -eq $duplicate.character_id).Count) '重复人物应被移除'
    Assert-True ($shots[1].character_ids -contains $linxia.character_id) '合并后分镜引用应迁移'
    Assert-True ($mergeAsset.linked_entity_id -eq $linxia.character_id) '合并后素材引用应迁移'
    Assert-True ($mergePrompt.character_ids -contains $linxia.character_id) '合并后提示词引用应迁移'

    $state.production_rows=@(New-ProductionRows -Shots $state.storyboard.shots)
    $projectPath=Join-Path $testRoot '统一资产测试.aimanju.json'
    $state=Save-AIMangaProjectFile -State $state -Path $projectPath -ProjectRoot $portableRoot
    $loaded=Read-AIMangaProjectFile -Path $projectPath -ProjectRoot $portableRoot
    Assert-True ($loaded.State.schema_version -eq '1.3') '保存后结构版本应为1.3'
    Assert-True (@($loaded.State.assets).Count -eq 3) '重新打开应恢复素材记录'
    Assert-True (@($loaded.State.assets|Where-Object linked_entity_type -eq '人物').Count -eq 1) '重新打开应恢复素材实体关联'
    Assert-True (@($loaded.State.storyboard.shots[0].asset_ids).Count -eq 3) '重新打开应恢复镜头素材引用'
    Assert-True (@($loaded.State.prompts).Count -eq 3) '重新打开应恢复提示词记录'
    $loaded.State.project_name='继续编辑测试'
    $sameId=$loaded.State.project_id
    $loaded.State=Save-AIMangaProjectFile -State $loaded.State -Path $projectPath -ProjectRoot $portableRoot
    Assert-True ((Read-AIMangaProjectFile -Path $projectPath -ProjectRoot $portableRoot).State.project_id -eq $sameId) '写回同一文件应保持项目ID'
    $saveAsPath=Join-Path $testRoot '另存为.aimanju.json'
    Save-AIMangaProjectFile -State $loaded.State -Path $saveAsPath -ProjectRoot $portableRoot|Out-Null
    Assert-True ((Test-Path -LiteralPath $saveAsPath -PathType Leaf) -and (Test-Path -LiteralPath $projectPath -PathType Leaf)) '另存为不得删除原项目文件'

    [IO.File]::Delete($assetPaths[2])
    $missingLoaded=Read-AIMangaProjectFile -Path $projectPath -ProjectRoot $portableRoot
    $missingAsset=@($missingLoaded.State.assets|Where-Object file_name -eq '铜钥匙.png')[0]
    Assert-True ($null -ne $missingAsset -and $missingAsset.match_status -eq '文件缺失') '素材路径失效时应保留记录并标记缺失'

    foreach($legacyVersion in @('1.0','1.1')){
        $legacyPath=Join-Path $testRoot ("legacy-$legacyVersion.aimanju.json")
        $legacy=[PSCustomObject]@{schema_version=$legacyVersion;project_id='legacy-stable-project';project_name='旧版项目';source_text='旧版中文剧本';storyboard=[PSCustomObject]@{scenes=@([PSCustomObject]@{scene_id='EP01-SC01';location='旧客厅';characters=@('旧人物')});shots=@([PSCustomObject]@{shot_id='EP01-SC01-SH001';scene_id='EP01-SC01';characters='旧人物';picture='旧画面'});missing_assets=@();open_questions=@()}}
        [IO.File]::WriteAllText($legacyPath,($legacy|ConvertTo-Json -Depth 20),(New-Object Text.UTF8Encoding($false)))
        $before=[IO.File]::ReadAllText($legacyPath)
        $migration1=Read-AIMangaProjectFile -Path $legacyPath -ProjectRoot $portableRoot
        $migration2=Read-AIMangaProjectFile -Path $legacyPath -ProjectRoot $portableRoot
        Assert-True ($migration1.OriginalSchema -eq $legacyVersion -and $migration1.State.schema_version -eq '1.3') "$legacyVersion 应只在内存迁移到1.3"
        Assert-True ([IO.File]::ReadAllText($legacyPath) -eq $before) "$legacyVersion 打开时不得覆盖原文件"
        Assert-True ($migration1.State.characters[0].character_id -eq $migration2.State.characters[0].character_id) "$legacyVersion 重复打开时迁移ID必须稳定"
        $upgraded=Join-Path $testRoot ("upgraded-$legacyVersion.aimanju.json")
        Save-AIMangaProjectFile -State $migration1.State -Path $upgraded -ProjectRoot $portableRoot|Out-Null
        Assert-True (([IO.File]::ReadAllText($upgraded)|ConvertFrom-Json).schema_version -eq '1.3') "$legacyVersion 主动保存后应写为1.3"
    }

    $recoveryRoot=Join-Path $testRoot 'recovery'
    $recovery=Save-AIMangaRecoveryFile -State $loaded.State -ProjectFilePath $projectPath -RecoveryRoot $recoveryRoot -ProjectRoot $portableRoot
    Assert-True (Test-Path -LiteralPath $recovery -PathType Leaf) '自动恢复记录应可创建'
    Assert-True (@(Get-AIMangaRecoveryFiles -RecoveryRoot $recoveryRoot).Count -eq 1) '应能发现自动恢复记录'
    Clear-AIMangaRecoveryFile -RecoveryRoot $recoveryRoot -ProjectId $loaded.State.project_id
    Assert-True (-not (Test-Path -LiteralPath $recovery)) '正常保存流程应能清理恢复记录'

    $exportRoot=Join-Path $testRoot 'export'
    $package=Save-ProductionPackage -State $loaded.State -OutputRoot $exportRoot
    Assert-True (Test-Path -LiteralPath $package.Json -PathType Leaf) '生产包应导出项目JSON'
    foreach($name in @('分镜表.csv','生产进度表.csv','缺失素材表.csv')){Assert-True (Test-Path -LiteralPath (Join-Path $package.Root $name) -PathType Leaf) "生产包缺少$name"}

    $issues=@(Test-UnifiedProjectState -State $loaded.State)
    Assert-True (-not @($issues|Where-Object level -eq '错误').Count) '完整统一状态不应产生悬空引用错误'
    Write-Output 'UNIFIED_STATE_TESTS_OK'
}
finally {
    if(Test-Path -LiteralPath $testRoot -PathType Container){[IO.Directory]::Delete($testRoot,$true)}
}
