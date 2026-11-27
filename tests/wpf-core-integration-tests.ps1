[CmdletBinding()]
param([string]$ProjectRoot='')

$ErrorActionPreference='Stop'
if([string]::IsNullOrWhiteSpace($ProjectRoot)){$ProjectRoot=Split-Path -Parent $PSScriptRoot}

Import-Module (Join-Path $ProjectRoot 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $ProjectRoot 'background_tasks.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $ProjectRoot 'wpf-workbench\wpf_state_adapter.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $ProjectRoot 'wpf-workbench\wpf_story_analysis.psm1') -Force -DisableNameChecking

function Assert-True {param([bool]$Condition,[string]$Message);if(-not $Condition){throw $Message}}
function Write-Utf8NoBom {param([string]$Path,[string]$Text);[IO.File]::WriteAllText($Path,$Text,(New-Object Text.UTF8Encoding($false)))}

$tempRoot=Join-Path ([IO.Path]::GetTempPath()) ('aimanga-wpf-core-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($tempRoot)
$recoveryRoot=Join-Path $tempRoot 'recovery'
[void][IO.Directory]::CreateDirectory($recoveryRoot)

try{
    # 初始空工作台不应触发未保存提示；文件夹项目创建后立即落盘。
    $emptySession=New-WpfWorkbenchSession -ProjectRoot $ProjectRoot -RecoveryRoot $recoveryRoot
    Assert-True (-not $emptySession.IsDirty) '刚启动的空工作台被误标记为未保存。'
    $folderProject=Join-Path $tempRoot '文件夹项目A'
    New-WpfSessionProjectFolder -Session $emptySession -Folder $folderProject -ProjectName '文件夹项目A'|Out-Null
    $folderManifest=Join-Path $folderProject '项目.aimanju.json'
    Assert-True (Test-Path -LiteralPath $folderManifest -PathType Leaf) '新建文件夹项目没有立即生成项目文件。'
    Assert-True (-not $emptySession.IsDirty) '新建项目首次落盘后仍被标记为未保存。'
    Assert-True ([IO.Path]::GetFullPath([string]$emptySession.State.asset_organizer.output_root)-eq[IO.Path]::GetFullPath($folderProject)) '素材整理目录没有绑定当前项目文件夹。'
    Assert-True ((Get-WpfProjectFileFromFolder $folderProject)-eq$folderManifest) '无法从项目文件夹定位项目文件。'
    $folderReopen=New-WpfWorkbenchSession -ProjectRoot $ProjectRoot -RecoveryRoot $recoveryRoot
    Open-WpfSessionProjectFolder -Session $folderReopen -Folder $folderProject|Out-Null
    Assert-True ([string]$folderReopen.State.project_name-eq'文件夹项目A'-and-not$folderReopen.IsDirty) '文件夹项目无法干净重新打开。'

    # 新建、首次保存、继续编辑、另存为：始终沿用同一 project_id。
    $session=New-WpfWorkbenchSession -ProjectRoot $ProjectRoot -RecoveryRoot $recoveryRoot
    New-WpfSessionProject $session|Out-Null
    $projectId=[string]$session.State.project_id
    $scriptText="第1集《雨夜便利店》`r`n1-1 夜 内 便利店`r`n人物：林川、店员`r`n关键道具：湿车票`r`n店员：末班车已经走了。"
    Update-WpfSessionScriptFields -Session $session -ProjectName '测试项目A' -EpisodeHint '第01集' -SourceFile '' -SourceText $scriptText -MarkDirty|Out-Null
    $projectA=Join-Path $tempRoot '测试项目A.aimanju.json'
    Save-WpfSessionProject -Session $session -Path $projectA|Out-Null
    Assert-True (Test-Path -LiteralPath $projectA -PathType Leaf) '首次保存没有生成项目文件。'
    Assert-True (-not $session.IsDirty) '保存成功后仍被标记为未保存。'
    $raw=[IO.File]::ReadAllText($projectA,(New-Object Text.UTF8Encoding($false)))
    Assert-True ($raw.Contains('雨夜便利店')) '项目JSON中文发生乱码。'
    $parsed=$raw|ConvertFrom-Json
    Assert-True ([string]$parsed.schema_version-eq'1.3') 'WPF保存的项目不是schema 1.3。'
    Assert-True ([string]$parsed.project_id-eq$projectId) '首次保存改变了project_id。'

    Update-WpfSessionScriptFields -Session $session -ProjectName '测试项目A' -EpisodeHint '第01集' -SourceFile '' -SourceText ($scriptText+"`r`n旁白：雨仍在下。") -MarkDirty|Out-Null
    Save-WpfSessionProject -Session $session -Path $projectA|Out-Null
    $reopened=Read-AIMangaProjectFile -Path $projectA -ProjectRoot $ProjectRoot
    Assert-True ([string]$reopened.State.project_id-eq$projectId) '继续保存改变了project_id。'
    Assert-True ([string]$reopened.State.source_text-like'*雨仍在下*') '继续编辑的剧本没有写回。'
    $projectB=Join-Path $tempRoot '测试项目A-副本.aimanju.json'
    Save-WpfSessionProject -Session $session -Path $projectB|Out-Null
    Assert-True ([string]$session.State.project_id-eq$projectId) '另存为改变了project_id。'
    Assert-True ([string]$session.ProjectFilePath-eq$projectB) '另存为后当前路径未更新。'

    # WinForms 与 WPF 共用 project_lifecycle：双向文件互读。
    $wpfRead=Open-WpfSessionProject -Session (New-WpfWorkbenchSession -ProjectRoot $ProjectRoot -RecoveryRoot $recoveryRoot) -Path $projectA
    Assert-True ([string]$wpfRead.State.project_name-eq'测试项目A') 'WPF无法读取生命周期模块保存的文件。'
    $legacyWriter=New-AIMangaProjectState -ProjectName '生命周期模块项目' -ReferenceLibrary (Join-Path $ProjectRoot '素材库')
    $sharedFile=Join-Path $tempRoot 'shared.aimanju.json'
    Save-AIMangaProjectFile -State $legacyWriter -Path $sharedFile -ProjectRoot $ProjectRoot|Out-Null
    $sharedSession=New-WpfWorkbenchSession -ProjectRoot $ProjectRoot -RecoveryRoot $recoveryRoot
    Open-WpfSessionProject -Session $sharedSession -Path $sharedFile|Out-Null
    Assert-True ([string]$sharedSession.State.project_id-eq[string]$legacyWriter.project_id) 'WPF与旧工作台项目文件不兼容。'

    # 自动恢复写入、读取与正式保存后的清理。
    Update-WpfSessionScriptFields -Session $session -ProjectName '恢复项目' -EpisodeHint '第01集' -SourceFile '' -SourceText '恢复内容' -MarkDirty|Out-Null
    $recoveryPath=Save-WpfSessionRecovery $session
    Assert-True (Test-Path -LiteralPath $recoveryPath -PathType Leaf) '未生成自动恢复文件。'
    $recovery=Read-WpfSessionRecovery -Session $session -Path $recoveryPath
    Assert-True ([string]$recovery.State.source_text-eq'恢复内容') '自动恢复内容不正确。'
    Save-WpfSessionProject -Session $session -Path $projectB|Out-Null
    Assert-True (-not(Test-Path -LiteralPath $recoveryPath -PathType Leaf)) '正式保存后未清理恢复文件。'

    # 1.0–1.3 缺字段项目在内存迁移，不覆盖原文件。
    foreach($version in @('1.0','1.1','1.2','1.3')){
        $legacy=[PSCustomObject]@{schema_version=$version;project_name="旧项目$version";source_text='旧剧本文本';storyboard=[PSCustomObject]@{scenes=@();shots=@()}}
        $legacyPath=Join-Path $tempRoot ("legacy-$version.json")
        Write-Utf8NoBom $legacyPath ($legacy|ConvertTo-Json -Depth 20)
        $before=[IO.File]::ReadAllText($legacyPath)
        $loaded=Read-AIMangaProjectFile -Path $legacyPath -ProjectRoot $ProjectRoot
        Assert-True ([string]$loaded.OriginalSchema-eq$version) "未保留$version原始版本信息。"
        Assert-True ([string]$loaded.State.schema_version-eq'1.3') "$version没有在内存迁移到1.3。"
        Assert-True (-not[string]::IsNullOrWhiteSpace([string]$loaded.State.project_id)) "$version没有补齐project_id。"
        Assert-True ([IO.File]::ReadAllText($legacyPath)-eq$before) "$version在仅打开时被覆盖。"
    }

    # 损坏/不兼容文件失败时，活动状态保持不变。
    $guard=New-WpfWorkbenchSession -ProjectRoot $ProjectRoot -RecoveryRoot $recoveryRoot
    Update-WpfSessionScriptFields -Session $guard -ProjectName '不能丢失' -EpisodeHint '' -SourceFile '' -SourceText '当前未保存正文' -MarkDirty|Out-Null
    $guardId=[string]$guard.State.project_id
    $broken=Join-Path $tempRoot 'broken.json';Write-Utf8NoBom $broken '{not json'
    try{Open-WpfSessionProject -Session $guard -Path $broken|Out-Null;throw '损坏JSON被错误接受。'}catch{if($_.Exception.Message-eq'损坏JSON被错误接受。'){throw}}
    Assert-True ([string]$guard.State.project_id-eq$guardId-and[string]$guard.State.source_text-eq'当前未保存正文') '损坏JSON清空或替换了活动项目。'
    $unsupported=Join-Path $tempRoot 'unsupported.json';Write-Utf8NoBom $unsupported '{"schema_version":"9.9","project_name":"错误版本"}'
    try{Open-WpfSessionProject -Session $guard -Path $unsupported|Out-Null;throw '不兼容版本被错误接受。'}catch{if($_.Exception.Message-eq'不兼容版本被错误接受。'){throw}}
    Assert-True ([string]$guard.State.project_id-eq$guardId) '不兼容版本改变了活动项目。'

    # TXT/MD导入与错误编码保护。
    $txt=Join-Path $tempRoot '中文剧本.txt';Write-Utf8NoBom $txt '中文导入测试'
    $imported=Import-WpfScriptFile -Session $guard -Path $txt
    Assert-True ($imported-eq'中文导入测试'-and$guard.IsDirty) 'UTF-8 TXT导入失败。'
    $md=Join-Path $tempRoot '剧本.md';Write-Utf8NoBom $md '# 第一场'
    Assert-True ((Import-WpfScriptFile -Session $guard -Path $md)-eq'# 第一场') 'UTF-8 MD导入失败。'
    $invalid=Join-Path $tempRoot 'invalid.txt';[IO.File]::WriteAllBytes($invalid,[byte[]](0xC3,0x28))
    $beforeInvalid=[string]$guard.State.source_text
    try{Import-WpfScriptFile -Session $guard -Path $invalid|Out-Null;throw '错误编码被错误接受。'}catch{if($_.Exception.Message-eq'错误编码被错误接受。'){throw}}
    Assert-True ([string]$guard.State.source_text-eq$beforeInvalid) '导入失败后覆盖了原剧本。'

    # 分析成功只写入结果副本；模型失败时调用者原状态不变。
    $analysisState=New-AIMangaProjectState -ProjectName '分析测试' -ReferenceLibrary (Join-Path $ProjectRoot '素材库')
    $analysisState.source_text="1-1 夜 内 便利店`r`n人物：林川、店员`r`n关键道具：湿车票`r`n店员：末班车已经走了。"
    $mockModel={param($Prompt,$Model)[PSCustomObject]@{summary='一场雨夜告别';scene_notes=@([PSCustomObject]@{source_id='1-1';environment_description='雨夜便利店内'});character_notes=@([PSCustomObject]@{name='林川';identity='迟到的乘客'});prop_notes=@([PSCustomObject]@{name='湿车票';description='离开的线索'})}}
    $analysisResult=Invoke-WpfStoryAnalysis -StateJson ($analysisState|ConvertTo-Json -Depth 50) -ReferenceRoot (Join-Path $ProjectRoot '素材库') -MergeMode Replace -ModelInvoker $mockModel
    Assert-True ($analysisResult.SceneCount-ge1-and$analysisResult.CharacterCount-ge1-and$analysisResult.PropCount-ge1) '结构分析没有生成真实场景、人物或道具。'
    Assert-True (@($analysisState.scenes).Count-eq0) '分析过程提前修改了调用者当前状态。'
    $failureModel={param($Prompt,$Model)throw '虚构模型失败'}
    try{Invoke-WpfStoryAnalysis -StateJson ($analysisState|ConvertTo-Json -Depth 50) -ReferenceRoot (Join-Path $ProjectRoot '素材库') -ModelInvoker $failureModel|Out-Null;throw '模型失败未向上报告。'}catch{if($_.Exception.Message-eq'模型失败未向上报告。'){throw}}
    Assert-True (@($analysisState.scenes).Count-eq0) '模型失败覆盖了调用者当前结果。'

    $cancelTask=New-WorkbenchBackgroundTask -Name '剧本分析取消测试' -Script {param($module,$json,$reference);Start-Sleep -Seconds 4;Import-Module $module -Force -DisableNameChecking;Invoke-WpfStoryAnalysis -StateJson $json -ReferenceRoot $reference -ModelInvoker {param($p,$m)[PSCustomObject]@{summary='不应合并'}}} -Arguments @((Join-Path $ProjectRoot 'wpf-workbench\wpf_story_analysis.psm1'),($analysisState|ConvertTo-Json -Depth 50),(Join-Path $ProjectRoot '素材库'))
    Start-WorkbenchBackgroundTask $cancelTask|Out-Null;Start-Sleep -Milliseconds 150;Stop-WorkbenchBackgroundTask $cancelTask
    $cancelDeadline=(Get-Date).AddSeconds(5);while(-not$cancelTask.Async.IsCompleted-and(Get-Date)-lt$cancelDeadline){Start-Sleep -Milliseconds 40}
    $cancelResult=Receive-WorkbenchBackgroundTask $cancelTask
    Assert-True ($cancelResult.Cancelled-and$cancelTask.Disposed-and@($analysisState.scenes).Count-eq0) '剧本分析取消后产生半成品或残留Runspace。'

    'WPF_CORE_INTEGRATION_TESTS_OK'
}finally{
    $resolved=[IO.Path]::GetFullPath($tempRoot)
    $systemTemp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    if($resolved.StartsWith($systemTemp,[StringComparison]::OrdinalIgnoreCase)-and(Test-Path -LiteralPath $resolved)){
        [IO.Directory]::Delete($resolved,$true)
    }
}
