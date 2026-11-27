function Update-CoverageRows {
    if ($script:AssetCategory -ne '缺图核对' -or -not $script:AssetCoverage) { return }
    $previous = $ui.CoverageRows.SelectedItem
    $filter = Get-ComboText $ui.CoverageFilter
    $rows = @($script:AssetCoverage.rows | Where-Object { $filter -eq '全部' -or $_.status -eq $filter })
    $script:UpdatingCoverageRows = $true
    try {
        $ui.CoverageRows.ItemsSource = $rows
        $same = $rows | Where-Object { $previous -and $_.id -eq $previous.id -and $_.type -eq $previous.type } | Select-Object -First 1
        if ($same) { $ui.CoverageRows.SelectedItem = $same } else { $ui.CoverageRows.SelectedIndex = 0 }
    } finally { $script:UpdatingCoverageRows = $false }
    Show-CoverageEvidence
}

function Show-CoverageEvidence {
    $row = $ui.CoverageRows.SelectedItem
    $ui.CoverageEntityTitle.Text = if ($row) { $row.name } else { '配图核对' }
    $script:CoverageManualPool = $row -and $row.status -eq '尚未找到图片'
    $script:CoveragePage = 0
    Update-CoverageImages
}

function Update-CoverageImages {
    $row = $ui.CoverageRows.SelectedItem
    $manual = $script:CoverageManualPool
    $ui.CoveragePoolButton.IsEnabled = [bool]$row
    $ui.CoveragePoolButton.Content = if ($manual) { '查看匹配结果' } else { '从同类素材中选' }
    $assets = @{}
    foreach ($asset in $script:Session.State.assets) { $assets[[string]$asset.asset_id] = $asset }
    $entries = @(
        if ($row -and $manual) {
            $unavailable = @{}
            foreach ($item in $script:AssetCoverage.unavailable) { $unavailable[$item.asset_id] = $true }
            foreach ($asset in $script:Session.State.assets) {
                if ($asset.asset_type -ne $row.type -or $asset.linked_entity_id -or $asset.vision_status -eq '失败' -or $unavailable.ContainsKey($asset.asset_id)) { continue }
                [pscustomobject]@{asset_id=$asset.asset_id; file=$asset.file_name; reason='尚未关联'; confirmed=$false}
            }
        } elseif ($row) { $row.matches }
    )
    $page = Get-WpfVisionMediaPage -Assets $entries -PageIndex $script:CoveragePage -PageSize 8
    $script:CoveragePage = $page.PageIndex
    $ui.CoverageEvidence.Text = if (-not $row) { '当前筛选没有记录。' }
        elseif ($manual -and $entries.Count) { "可从 $($entries.Count) 张未关联的$($row.type)图中选择。" }
        elseif ($manual) { "没有可选的未关联$($row.type)图。可以跳过，或到素材页补图。" }
        elseif (-not $entries.Count) { '没有找到候选图片。可以从已登记的同类素材中选。' }
        else { '选中图片，核对它和剧本条目的对应关系。' }
    $cards = @(foreach ($entry in $page.Items) {
        $asset = $assets[[string]$entry.asset_id]
        if (-not $asset) { continue }
        # Bound decoding to this page. Typed thumbnail values work with WPF bindings.
        $preview = try { New-WpfMediaViewItem $asset 280 } catch { $null }
        $reason = if ($null -eq $preview.Thumbnail) { '图片无法预览，请检查源文件' } else { $entry.reason }
        [pscustomobject]@{
            asset_id=$entry.asset_id; file=$entry.file; reason=$reason; confirmed=$entry.confirmed
            visual_name=$(if ($asset.suggested_name) { $asset.suggested_name } else { $entry.file })
            preview=$preview
        }
    })
    $ui.CoverageMatches.ItemsSource = $cards
    if ($manual) { $ui.CoverageMatches.SelectedIndex = -1 } else { $ui.CoverageMatches.SelectedIndex = 0 }
    $ui.CoveragePageBar.Visibility = if ($page.PageCount -gt 1) { 'Visible' } else { 'Collapsed' }
    $ui.CoveragePageText.Text = "$($page.PageIndex + 1) / $($page.PageCount)"
    $ui.CoveragePreviousPage.IsEnabled = $page.CanPrevious
    $ui.CoverageNextPage.IsEnabled = $page.CanNext
    Update-CoverageActions
}

function Update-CoverageActions {
    $match = $ui.CoverageMatches.SelectedItem
    $ui.OpenCoverageMatch.IsEnabled = [bool]$match
    $ui.CoverageSkipButton.IsEnabled = [bool]$ui.CoverageRows.SelectedItem
    $ui.CoverageConfirmButton.IsEnabled = $match -and $match.preview.Thumbnail -and -not $match.confirmed -and -not (Test-VisionMutationBusy)
}

function Get-NextCoverageRow {
    $list = $ui.CoverageRows
    for ($i = $list.SelectedIndex + 1; $i -lt $list.Items.Count; $i++) {
        if ($list.Items[$i].status -ne '已有确认图片') { return $list.Items[$i] }
    }
}

function Move-ToNextCoverageRow {
    $next = Get-NextCoverageRow
    if (-not $next) { Show-Toast '已到当前筛选的末尾'; return }
    $ui.CoverageRows.SelectedItem = $next
    $ui.CoverageRows.ScrollIntoView($next)
}

function Confirm-CoverageMatch {
    if (Test-VisionMutationBusy) { Show-Toast '请先等待后台任务结束'; return }
    $row = $ui.CoverageRows.SelectedItem
    $match = $ui.CoverageMatches.SelectedItem
    if (-not $row -or -not $match -or $match.confirmed -or -not $match.preview.Thumbnail) { return }
    $asset = $script:Session.State.assets | Where-Object asset_id -eq $match.asset_id | Select-Object -First 1
    if (-not $asset -or ($asset.linked_entity_id -and ($asset.linked_entity_id -ne $row.id -or $asset.linked_entity_type -ne $row.type))) {
        Show-Toast '这张图的关联已变化，请重新核对'; Update-AssetsUi; return
    }
    $next = Get-NextCoverageRow
    try {
        Confirm-WpfVisionAsset $script:Session.State $asset.asset_id $row.type $asset.suggested_name $row.type $row.id | Out-Null
    } catch { Show-WpfNotice $window '配图未确认' (Get-SafeErrorSummary $_.Exception.Message); return }
    Set-Dirty $true
    Update-AssetsUi
    if ($next) {
        $target = $ui.CoverageRows.Items | Where-Object { $_.id -eq $next.id -and $_.type -eq $next.type } | Select-Object -First 1
        if ($target) { $ui.CoverageRows.SelectedItem = $target; $ui.CoverageRows.ScrollIntoView($target) }
    }
    Show-Toast "已为「$($row.name)」确认配图"
}
