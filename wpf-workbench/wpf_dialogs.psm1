function Show-WpfWorkbenchDialog {
    param([Parameter(Mandatory)]$Owner,[Parameter(Mandatory)][string]$Title,[Parameter(Mandatory)][string]$Message,[Parameter(Mandatory)]$Choices,[string]$Default='Cancel')
    $dialog=New-Object Windows.Window
    $dialog.Title=$Title;$dialog.Width=[Math]::Min(560,[Math]::Max(400,$Owner.ActualWidth-64));$dialog.MinHeight=220;$dialog.SizeToContent='Height';$dialog.MaxHeight=[Math]::Max(240,$Owner.ActualHeight-40);$dialog.FontFamily=$Owner.FindResource('UiFont');$dialog.WindowStyle='None';$dialog.ResizeMode='NoResize';$dialog.WindowStartupLocation='CenterOwner';$dialog.Owner=$Owner;$dialog.ShowInTaskbar=$false;$dialog.Background=$Owner.FindResource('PageBrush');$dialog.Tag=$Default
    $outer=New-Object Windows.Controls.Border;$outer.BorderBrush=$Owner.FindResource('BorderBrush');$outer.BorderThickness=1;$outer.Background=$Owner.FindResource('PanelBrush');$outer.Padding=26;$outer.CornerRadius=8
    $grid=New-Object Windows.Controls.Grid;$null=$grid.RowDefinitions.Add((New-Object Windows.Controls.RowDefinition -Property @{Height='Auto'}));$null=$grid.RowDefinitions.Add((New-Object Windows.Controls.RowDefinition -Property @{Height='Auto'}));$null=$grid.RowDefinitions.Add((New-Object Windows.Controls.RowDefinition -Property @{Height='Auto'}))
    $heading=New-Object Windows.Controls.TextBlock;$heading.Text=$Title;$heading.FontSize=20;$heading.TextWrapping='Wrap';$heading.FontWeight='SemiBold';$heading.Foreground=$Owner.FindResource('TextBrush');[Windows.Controls.Grid]::SetRow($heading,0);$grid.Children.Add($heading)|Out-Null
    $body=New-Object Windows.Controls.TextBlock;$body.Text=$Message;$body.TextWrapping='Wrap';$body.FontSize=13;$body.LineHeight=22;$body.Foreground=$Owner.FindResource('SecondaryTextBrush');$body.Margin='0,18,0,18';$scroll=New-Object Windows.Controls.ScrollViewer;$scroll.VerticalScrollBarVisibility='Auto';$scroll.HorizontalScrollBarVisibility='Disabled';$scroll.MaxHeight=[Math]::Max(90,[Math]::Min(340,$Owner.ActualHeight-220));$scroll.Content=$body;[Windows.Controls.Grid]::SetRow($scroll,1);$grid.Children.Add($scroll)|Out-Null
    $buttons=New-Object Windows.Controls.WrapPanel;$buttons.Orientation='Horizontal';$buttons.HorizontalAlignment='Right';[Windows.Controls.Grid]::SetRow($buttons,2)
    foreach($choice in @($Choices)){$button=New-Object Windows.Controls.Button;$button.Content=$choice.Label;$button.Tag=$choice.Value;$button.MinWidth=94;$button.Margin='8,8,0,0';$button.Style=$Owner.FindResource($(if($choice.Primary){'PrimaryButton'}else{'SecondaryButton'}));$button.Add_Click({$dialog.Tag=$this.Tag;$dialog.Close()}.GetNewClosure());$buttons.Children.Add($button)|Out-Null}
    $grid.Children.Add($buttons)|Out-Null;$outer.Child=$grid;$dialog.Content=$outer
    $dialog.Add_KeyDown({if($_.Key-eq'Escape'){$dialog.Tag=$Default;$dialog.Close()}}.GetNewClosure())
    $dialog.ShowDialog()|Out-Null;return [string]$dialog.Tag
}

function Show-WpfUnsavedChoice {param($Owner,[string]$Action);return Show-WpfWorkbenchDialog $Owner '有未保存修改' "当前项目包含未保存修改。是否先保存，再$Action？" @([PSCustomObject]@{Label='保存';Value='Save';Primary=$true},[PSCustomObject]@{Label='不保存';Value='Discard';Primary=$false},[PSCustomObject]@{Label='取消';Value='Cancel';Primary=$false})}
function Show-WpfAnalysisChoice {param($Owner);return Show-WpfWorkbenchDialog $Owner '重新分析方式' '当前项目已有场景、人物或道具。请选择更新方式；取消不会改变现有数据。' @([PSCustomObject]@{Label='更新并保留';Value='Update';Primary=$true},[PSCustomObject]@{Label='完全重新分析';Value='Replace';Primary=$false},[PSCustomObject]@{Label='取消';Value='Cancel';Primary=$false})}
function Show-WpfRecoveryChoice {param($Owner,[string]$ProjectName,[datetime]$SavedAt);return Show-WpfWorkbenchDialog $Owner '检测到自动恢复记录' "项目：$ProjectName`r`n恢复时间：$SavedAt`r`n恢复后仍需主动保存到正式项目文件。" @([PSCustomObject]@{Label='恢复';Value='Recover';Primary=$true},[PSCustomObject]@{Label='忽略';Value='Ignore';Primary=$false},[PSCustomObject]@{Label='删除记录';Value='Delete';Primary=$false})}
function Show-WpfNotice {param($Owner,[string]$Title,[string]$Message);[void](Show-WpfWorkbenchDialog $Owner $Title $Message @([PSCustomObject]@{Label='知道了';Value='OK';Primary=$true}) 'OK')}

function Show-WpfVisionBatchReview {
    param([Parameter(Mandatory)]$Owner, [Parameter(Mandatory)]$Plan)

    $assets = @($Plan.Eligible)
    if (-not $assets.Count) { return }
    $stream = [IO.File]::OpenRead((Join-Path $PSScriptRoot 'VisionBatchReview.xaml'))
    try { $dialog = [Windows.Markup.XamlReader]::Load($stream) } finally { $stream.Dispose() }
    $dialog.Owner = $Owner
    $dialog.Width = [Math]::Min(860, [Math]::Max(380, $Owner.ActualWidth - 40))
    $dialog.Height = [Math]::Min(740, [Math]::Max(360, $Owner.ActualHeight - 40))
    $cards = $dialog.FindName('BatchReviewCards')
    if ($dialog.Width -lt 660) { $cards.Columns = 2 }
    $cardTemplate = $dialog.FindResource('BatchReviewCard')
    $selected = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $previewFailures = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($asset in $assets) { [void]$selected.Add([string]$asset.asset_id) }
    $categoryCounts = @($assets | Group-Object ai_category | ForEach-Object { "$($_.Name) $($_.Count)" })
    $dialog.FindName('BatchReviewSummary').Text = "$($assets.Count) 张待核对 · " + ($categoryCounts -join ' · ')
    $exclusions = @($Plan.Excluded | Group-Object Reason | ForEach-Object { "$($_.Name) $($_.Count)" })
    $excludedText = $dialog.FindName('BatchReviewExcluded')
    if ($exclusions.Count) { $excludedText.Text = "已排除 $($Plan.Excluded.Count) 张 · " + ($exclusions -join ' · ') }
    else { $excludedText.Visibility = 'Collapsed' }

    $apply = $dialog.FindName('BatchReviewApply')
    $countLabel = $dialog.FindName('BatchReviewCount')
    $previous = $dialog.FindName('BatchReviewPrevious')
    $next = $dialog.FindName('BatchReviewNext')
    $view = @{ PageIndex = 0 }
    $updateCount = {
        $countLabel.Text = "已勾选 $($selected.Count) / $($assets.Count) 张"
        if ($previewFailures.Count) { $countLabel.Text += " · 预览失败 $($previewFailures.Count) 张" }
        $apply.IsEnabled = $selected.Count -gt 0
    }.GetNewClosure()
    $onChange = {
        param($checkBox, $eventArgs)
        $id = [string]$checkBox.Tag
        if ($checkBox.IsChecked) { [void]$selected.Add($id) } else { [void]$selected.Remove($id) }
        & $updateCount
    }.GetNewClosure()
    $renderPage = {
        $page = Get-WpfVisionMediaPage $assets $view.PageIndex 12
        $cards.Children.Clear()
        foreach ($asset in $page.Items) {
            $card = $cardTemplate.LoadContent()
            $card.Tag = [string]$asset.asset_id
            $card.IsChecked = $selected.Contains($card.Tag)
            $card.FindName('BatchCardName').Text = $asset.suggested_name
            $card.FindName('BatchCardCategory').Text = "$($asset.ai_category) · $([math]::Round(100 * [double]$asset.confidence))%"
            $card.ToolTip = "$($asset.file_name)`n$($asset.suggested_name) · $($asset.ai_category)"
            [Windows.Automation.AutomationProperties]::SetName($card, "$($asset.suggested_name) · $($asset.ai_category) · $($asset.file_name)")
            $decodeWidth = 216
            if ($asset.width -gt 0 -and $asset.height -gt 0) {
                $scale = [Math]::Min(1.0, 216.0 / [Math]::Max($asset.width, $asset.height))
                $decodeWidth = [Math]::Max(1, [int][Math]::Round($asset.width * $scale))
            }
            $thumbnail = $null
            if (-not $previewFailures.Contains($card.Tag)) {
                try { $thumbnail = Get-WpfUnlockedThumbnail $asset.file_path $decodeWidth } catch { $thumbnail = $null }
            }
            if ($thumbnail) { $card.FindName('BatchThumbnail').Source = $thumbnail }
            else {
                [void]$previewFailures.Add($card.Tag)
                [void]$selected.Remove($card.Tag)
                $card.IsChecked = $false
                $card.IsEnabled = $false
                $card.FindName('BatchNoPreview').Visibility = 'Visible'
            }
            $card.Add_Checked($onChange)
            $card.Add_Unchecked($onChange)
            [void]$cards.Children.Add($card)
        }
        $dialog.FindName('BatchReviewPage').Text = $page.Text
        $previous.IsEnabled = $page.CanPrevious
        $next.IsEnabled = $page.CanNext
        $dialog.FindName('BatchReviewScroll').ScrollToTop()
        & $updateCount
    }.GetNewClosure()
    $previous.Add_Click({ $view.PageIndex--; & $renderPage }.GetNewClosure())
    $next.Add_Click({ $view.PageIndex++; & $renderPage }.GetNewClosure())
    $apply.Add_Click({ if ($selected.Count) { $dialog.DialogResult = $true } }.GetNewClosure())
    $dialog.FindName('BatchReviewCancel').Add_Click({ $dialog.DialogResult = $false }.GetNewClosure())
    & $renderPage
    if ($dialog.ShowDialog() -eq $true) {
        foreach ($asset in $assets) {
            if ($selected.Contains([string]$asset.asset_id)) { [string]$asset.asset_id }
        }
    }
}

Export-ModuleMember -Function Show-WpfWorkbenchDialog,Show-WpfUnsavedChoice,Show-WpfAnalysisChoice,Show-WpfRecoveryChoice,Show-WpfNotice,Show-WpfVisionBatchReview
