$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'story_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'unified_state.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'wpf-workbench\wpf_production_adapter.psm1') -Force -DisableNameChecking

function Assert-True([bool]$Condition,[string]$Message){if(-not$Condition){throw $Message}}

$main=[IO.File]::ReadAllText((Join-Path $root 'wpf-workbench\MainWindow.xaml'))
$start=[IO.File]::ReadAllText((Join-Path $root 'wpf-workbench\Start-Workbench.ps1'))
$workspace=[IO.File]::ReadAllText((Join-Path $root 'wpf-workbench\ProductionWorkspace.xaml'))
foreach($removed in @('x:Name="NavStoryboard"','x:Name="NavQuality"','x:Name="NavPrompts"')){Assert-True (-not$main.Contains($removed)) "正式导航仍包含被移除入口：$removed"}
[xml]$mainXml=$main
$ns=[Xml.XmlNamespaceManager]::new($mainXml.NameTable)
$ns.AddNamespace('p','http://schemas.microsoft.com/winfx/2006/xaml/presentation')
$ns.AddNamespace('x','http://schemas.microsoft.com/winfx/2006/xaml')
$homePageNode=$mainXml.SelectSingleNode('//p:Grid[@x:Name="HomePage"]',$ns)
Assert-True ($null-ne$homePageNode) '首页缺少项目入口页面。'
foreach($entry in @('HomeNewButton','HomeOpenButton')){Assert-True ($null-ne$homePageNode.SelectSingleNode(".//p:Button[@x:Name='$entry']",$ns)) "首页缺少项目入口：$entry"}
$sourceButton=$homePageNode.SelectSingleNode('.//p:Button[@x:Name="HomeNewButton"]',$ns)
$sourceLabel=$sourceButton.GetAttribute('Content').TrimStart([char[]]'＋+ ')
Assert-True ($start.Contains('【'+$sourceLabel+'】')) '打开失败提示与首页选择素材按钮名称不一致。'
Assert-True ($main.Contains('x:Name="GoOrganizerButton"')) '资产页没有素材整理入口。'
Assert-True ($main.Contains('x:Name="NavExport" Content="导出" Style="{StaticResource NavButton}" Margin="3,0" Visibility="Collapsed"')) '重复的独立导出入口仍然可见。'
Assert-True ($main.Contains('Content="确认并导出整理结果"')) '素材页没有明确标出最终导出动作。'
Assert-True (-not$start.Contains('$ui.NavStoryboard.Add_Click')) '分镜导航事件仍可触发。'
Assert-True (-not$start.Contains('$ui.NavQuality.Add_Click')) '质量导航事件仍可触发。'
Assert-True (-not$start.Contains('$ui.NavPrompts.Add_Click')) '提示词导航事件仍可触发。'
Assert-True ($start.Contains("if(`$Name-in@('Storyboard','Quality','Prompts')){`$Name='Assets'")) '旧步骤没有安全重定向到资产页。'
Assert-True ($start.Contains("{`$_-in2..8}{'Assets'}")) '旧导出步骤没有安全重定向回素材页。'
Assert-True ($workspace.Contains('Content="导出资产报告"')) '正式导出按钮没有切换为资产报告。'

$temp=Join-Path ([IO.Path]::GetTempPath()) ('aimanga-asset-report-'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($temp)|Out-Null
try{
    $state=New-AIMangaProjectState -ProjectName '精简资产流程测试' -ReferenceLibrary (Join-Path $root '素材库')
    $state.source_text="第1集《测试》`r`n1-1 日 内 客厅`r`n人物：林夏`r`n关键道具：手机`r`n林夏拿起手机。"
    $analysis=Get-StoryAnalysis -Text $state.source_text -ReferenceRoot (Join-Path $root '素材库') -ProjectName $state.project_name -SourceName '测试剧本'
    Merge-StoryAnalysisIntoProject $state $analysis 'Replace'|Out-Null
    $image=Join-Path $temp '黑衣男子.png';[IO.File]::WriteAllText($image,'temporary-test-image',[Text.UTF8Encoding]::new($false));$before=(Get-FileHash $image -Algorithm SHA256).Hash
    Merge-VisionAssetsIntoProject $state @([PSCustomObject]@{fullPath=$image;category='人物';confidence=.9;description='黑衣男子'}) $root|Out-Null
    $state.storyboard.shots=@([PSCustomObject]@{shot_id='LEGACY-SHOT-001';scene_id='LEGACY-SCENE-001';shot_number=1;review_status='待审核';quality_status='阻塞错误';prompt_status='未生成'})
    $state.prompts=@([PSCustomObject]@{prompt_id='LEGACY-PROMPT-001';shot_id='LEGACY-SHOT-001';prompt_text='历史提示词';content='历史提示词';generation_method='人工编辑';generation_mode='人工编辑';result=$null;character_ids=@();prop_ids=@();asset_ids=@();invalidation_reasons=@();history=@()})
    $result=Invoke-WpfAssetReportExport $state $temp 'Formal' -ProjectRoot $root -Timestamp '20990101-010101'
    $files=@($result.files)
    foreach($required in @('可编辑项目.json','人物清单.csv','场景清单.csv','道具清单.csv','缺失素材.csv','素材引用清单.csv','剧本资产摘要.json','素材整理摘要.json','项目摘要.json','README.md','导出清单.sha256')){Assert-True ($files-contains$required) "资产报告缺少：$required"}
    foreach($forbidden in @('分镜表.csv','全部提示词.md','提示词结构化.json','质量检查报告.json')){Assert-True (-not($files-contains$forbidden)) "资产报告错误包含已移除流程文件：$forbidden"}
    Assert-True ((Get-FileHash $image -Algorithm SHA256).Hash-eq$before) '导出资产报告修改了原始素材。'
    $loaded=Read-AIMangaProjectFile (Join-Path $result.root '可编辑项目.json') -ProjectRoot $root
    Assert-True (@($loaded.State.storyboard.shots).Count-eq1) '资产报告删除了旧项目的历史分镜数据。'
    Assert-True (@($loaded.State.prompts).Count-eq1) '资产报告删除了旧项目的历史提示词数据。'
    'WPF_SIMPLIFIED_ASSET_FLOW_TESTS_OK'
}finally{
    $resolved=[IO.Path]::GetFullPath($temp);$base=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')+'\'
    if($resolved.StartsWith($base,[StringComparison]::OrdinalIgnoreCase)-and(Test-Path -LiteralPath $resolved)){[IO.Directory]::Delete($resolved,$true)}
}
