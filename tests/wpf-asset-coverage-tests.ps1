$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach ($module in @('project_lifecycle.psm1','unified_state.psm1','asset_coverage.psm1','unified_engine.psm1','wpf-workbench\wpf_vision_adapter.psm1','wpf-workbench\wpf_production_adapter.psm1')) {
    Import-Module (Join-Path $root $module) -DisableNameChecking -Force
}
function Assert-Coverage([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$temp=[IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ('asset-coverage-'+[guid]::NewGuid().ToString('N')))).FullName
try {
    $inputs=[IO.Directory]::CreateDirectory((Join-Path $temp 'images')).FullName
    $output=[IO.Directory]::CreateDirectory((Join-Path $temp 'reports')).FullName
    $state=New-AIMangaProjectState -ProjectName '核对测试'
    $state.characters=@(New-UnifiedCharacter 'CHAR-A' '林方' @('小方'))
    $state.scenes=@(New-UnifiedScene 'SCENE-A' '南城库房' '南城库房')
    $state.props=@(New-UnifiedProp 'PROP-A' '黄铜镜'; New-UnifiedProp 'PROP-B' '抹布'; New-UnifiedProp 'PROP-C' '茶罐'; New-UnifiedProp 'PROP-D' '书简')
    $png=[Convert]::FromBase64String('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/iKsAAAAASUVORK5CYII=')
    function Add-TestAsset([string]$File,[string]$Kind,[string]$Name) {
        $path=Join-Path $inputs $File
        [IO.File]::WriteAllBytes($path,$png)
        $asset=Get-WpfVisionFileRecord -Path $path -ProjectId $state.project_id -ProjectRoot $root
        $asset.asset_type=$Kind;$asset.ai_category=$Kind;$asset.suggested_name=$Name;$asset.vision_status='识别成功';$asset.confirmation_status='已确认'
        $state.assets=@($state.assets)+@($asset)
        $asset
    }
    $actor=Add-TestAsset 'photo1.png' '人物' '小方半身'
    $scene=Add-TestAsset 'photo2.png' '场景' '古风仓库'
    $mirror=Add-TestAsset 'photo3.png' '道具' '铜镜'
    $mirror.linked_entity_type='道具';$mirror.linked_entity_id='PROP-A';$mirror.link_origin='suggested'
    $cloth=Add-TestAsset 'photo4.png' '道具' '旧布';$cloth.linked_entity_type='道具';$cloth.linked_entity_id='PROP-B';$cloth.link_origin='reviewed'
    $tea=Add-TestAsset 'photo5.png' '道具' '茶罐';$tea.linked_entity_type='道具';$tea.linked_entity_id='PROP-C';$tea.link_origin='reviewed';[IO.File]::Delete($tea.file_path)
    $unlinked=Add-TestAsset 'photo6.png' '道具' '书简';$unlinked.link_origin='reviewed'
    $damaged=Add-TestAsset 'photo7.png' '道具' '书简';$damaged.vision_status='失败';$damaged.vision_error_code='DAMAGED_IMAGE'
    $before=$state|ConvertTo-Json -Depth 50 -Compress
    $cov=Get-AssetImageCoverage $state
    Assert-Coverage ($before -ceq ($state|ConvertTo-Json -Depth 50 -Compress)) '核对不应写回项目或改动人工决策'
    Assert-Coverage ($cov.summary.confirmed -eq 1 -and $cov.summary.candidate -eq 3 -and $cov.summary.unmatched -eq 2 -and $cov.summary.unavailable -eq 2) '三类核对状态或不可用源图计数错误'
    Assert-Coverage ((@($cov.rows|Where-Object name -eq '林方')[0].matches)[0].reason -match '小方') '别名候选缺少依据'
    Assert-Coverage ((@($cov.rows|Where-Object id -eq 'SCENE-A')[0].matches)[0].reason -match '仓库') '场景类型线索没有给出'
    Assert-Coverage (@($cov.rows|Where-Object { $_.id -eq 'PROP-A' -and $_.status -eq '有候选待核对' }).Count -eq 1) '批量确认分类不能自动确认实体身份'
    Assert-Coverage (@($cov.rows|Where-Object { $_.id -eq 'PROP-D' -and $_.status -eq '尚未找到图片' }).Count -eq 1) '手工选择暂不关联或损坏图片不应产生候选'
    $path=Join-Path $temp '项目.aimanju.json';Save-AIMangaProjectFile $state $path $root|Out-Null
    $loaded=(Read-AIMangaProjectFile $path $root).State
    $again=Get-AssetImageCoverage $loaded
    Assert-Coverage (($again|ConvertTo-Json -Depth 10 -Compress) -ceq ($cov|ConvertTo-Json -Depth 10 -Compress)) '保存再打开后核对或依据发生变化'
    $batch=New-WpfVisionCopyPlan $loaded $output
    $copy=Invoke-UnifiedCopy ($batch|ConvertTo-Json -Depth 30|ConvertFrom-Json) $output
    $export=Invoke-WpfAssetReportExport $loaded $output -ProjectRoot $root
    foreach ($report in @($copy.reportDir,$export.root)) {
        $rows=@(Import-Csv -Encoding UTF8 -LiteralPath (Join-Path $report '剧本配图核对.csv'))
        Assert-Coverage ($rows.Count -eq 6 -and @($rows|Where-Object 核对状态 -eq '有候选待核对').Count -eq 3) '导出的配图核对与当前项目不一致'
        $issues=@(Import-Csv -Encoding UTF8 -LiteralPath (Join-Path $report '不可用图片.csv'))
        Assert-Coverage ($issues.Count -eq 2) '报告缺失失效引用或损坏图片'
    }
    Assert-Coverage (@(Import-Csv -Encoding UTF8 -LiteralPath (Join-Path $copy.reportDir '剧本角色缺图清单.csv')).Count -eq 1) '整理流程沿用的角色缺图文件不应为空'
    $empty=Get-AssetImageCoverage (New-AIMangaProjectState -ProjectName '无剧本')
    Assert-Coverage ($empty.rows.Count -eq 0 -and $empty.summary.unmatched -eq 0) '空项目不应显示缺图'
    Write-AssetImageCoverageReport $empty $temp
    Assert-Coverage ((Get-Item -LiteralPath (Join-Path $temp '剧本配图核对.csv')).Length -gt 3) '空清单应有列名'
    & (Join-Path $PSScriptRoot 'wpf-coverage-review-ui-tests.ps1') -Root $root -Fixture $path -Temp $temp
    'WPF_ASSET_IMAGE_COVERAGE_TESTS_OK'
} finally {
    # Remove only explicit test files under the isolated directory, then empty directories.
    $resolved=[IO.Path]::GetFullPath($temp)
    $prefix=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')+'\asset-coverage-'
    if ($resolved.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)) {
        Get-ChildItem -LiteralPath $resolved -Recurse -File | ForEach-Object { [IO.File]::Delete($_.FullName) }
        Get-ChildItem -LiteralPath $resolved -Recurse -Directory | Sort-Object { $_.FullName.Length } -Descending | ForEach-Object { [IO.Directory]::Delete($_.FullName) }
        [IO.Directory]::Delete($resolved)
    }
}
