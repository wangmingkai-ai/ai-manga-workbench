$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'wpf-workbench/wpf_vision_adapter.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'unified_engine.psm1') -Force -DisableNameChecking

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

$temp = Join-Path ([IO.Path]::GetTempPath()) ('vision-review-' + [guid]::NewGuid().ToString('N'))
$source = Join-Path $temp 'source'
New-Item -ItemType Directory -Path $source -Force | Out-Null
try {
    $state = New-AIMangaProjectState -ProjectName '素材复核测试'
    $view = [pscustomobject]@{category='场景'; suggestedName='普通城门'; confidence=1; seconds=2}
    foreach ($id in @('edited','legacy','pending','batch')) {
        $path = Join-Path $source ($id + '.png')
        [IO.File]::WriteAllText($path, "copy fixture: $id")
        $hash = (Get-FileHash -LiteralPath $path).Hash
        $state.assets += [pscustomobject]@{
            asset_id=$id; file_path=$path; file_name=($id + '.png')
            content_sha256=$hash; fingerprint=$hash
        }
    }
    $state = ConvertTo-AIMangaProjectState $state
    Set-WpfVisionResult $state 'edited' $view -FromCache | Out-Null
    Confirm-WpfVisionAsset $state 'edited' '道具' '营寨门牌' | Out-Null
    Set-WpfVisionResult $state 'edited' ([pscustomobject]@{
        category='道具'; suggestedName='门牌'; confidence=.8; seconds=3
    }) -FromCache | Out-Null
    Confirm-WpfVisionAsset $state 'legacy' '场景' '旧版人工命名' | Out-Null
    Set-WpfVisionResult $state 'pending' $view -FromCache | Out-Null
    Set-WpfVisionResult $state 'batch' $view | Out-Null
    Assert-True ((Confirm-WpfVisionBatch $state @('batch')).Confirmed.Count -eq 1) '批量确认未成功。'

    $project = Join-Path $temp 'evidence.aimanju.json'
    Save-AIMangaProjectFile $state $project $root | Out-Null
    $reopened = (Read-AIMangaProjectFile $project $root).State
    $output = Join-Path $temp 'output'
    $plan = New-WpfVisionCopyPlan $reopened $output
    $item = $plan.items | Where-Object assetId -eq 'edited'
    Assert-True ($item.reviewModelName -eq '普通城门' -and $item.reviewModelCategory -eq '场景') '人工确认、再次识别及重开后应保留实际核对过的建议。'
    Assert-True ($item.reviewModelSource -eq '缓存' -and $item.reviewFinalName -eq '营寨门牌' -and $item.reviewChange -eq '改类及改名') '逐图复核明细不正确。'
    Assert-True (($plan.items | Where-Object assetId -eq 'batch').reviewModelSource -eq '新推理') '新推理来源未保留。'
    $result = Invoke-UnifiedCopy ($plan | ConvertTo-Json -Depth 30 | ConvertFrom-Json) $output
    $summary = Get-Content -Encoding UTF8 -Raw -LiteralPath (Join-Path $result.reportDir '整理报告摘要.json') | ConvertFrom-Json
    $review = $summary.vision_review
    Assert-True ($review.compared -eq 2 -and $review.changed -eq 1 -and $review.changed_at_model_confidence_100 -eq 1) '双改只计一张，且应计入高置信度修改。'
    Assert-True ($review.confirmed_without_baseline -eq 1 -and $review.pending -eq 1) '旧项目和待确认项应单列。'
    Assert-True ($result.copiedCount -eq 4 -and @($result.records | Where-Object checksum_verified).Count -eq 4) '复制校验应继续覆盖全部四张素材。'
    $csv = @(Import-Csv -LiteralPath (Join-Path $result.reportDir '素材整理清单.csv'))
    Assert-True (($csv | Where-Object assetId -eq 'edited').reviewChange -eq '改类及改名') '报告 CSV 缺少复核明细。'

    $asset = $reopened.assets | Where-Object asset_id -eq 'edited'
    $replacement = $asset | Select-Object *
    $replacement.content_sha256 = 'different'
    Assert-True (Update-WpfVisionFileRecord $reopened $asset $replacement) '未检测到文件内容更新。'
    Assert-True ($null -eq $asset.vision_review_baseline) '替换文件内容后不应保留旧建议。'
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force
}

'WPF_VISION_REVIEW_EVIDENCE_TESTS_OK'
