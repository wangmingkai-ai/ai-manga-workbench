param([Parameter(Mandatory)]$Root,[Parameter(Mandatory)]$Fixture,[Parameter(Mandatory)]$Temp)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationCore,PresentationFramework,WindowsBase
foreach ($module in @('wpf_state_adapter','wpf_asset_adapter','wpf_navigation')) {
    Import-Module (Join-Path $Root "wpf-workbench\$module.psm1") -DisableNameChecking
}
function Import-ReviewXaml($path) {
    $stream=[IO.File]::OpenRead($path)
    try { [Windows.Markup.XamlReader]::Load($stream) } finally { $stream.Dispose() }
}
function Assert-Panel($condition,$message) { if (-not $condition) { throw $message } }
function Click-ReviewButton($button) {
    Assert-Panel $button.IsEnabled "按钮不可用 $($button.Name)"
    $button.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))
}
function Find-ReviewImage($node) {
    if ($node -is [Windows.Controls.Image]) { return $node }
    for ($i=0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($node); $i++) {
        $found=Find-ReviewImage ([Windows.Media.VisualTreeHelper]::GetChild($node,$i))
        if ($found) { return $found }
    }
}

$workbenchRoot=Join-Path $Root 'wpf-workbench'
$tokens=$null;$parseErrors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $workbenchRoot 'Start-Workbench.ps1'),[ref]$tokens,[ref]$parseErrors)
Assert-Panel (-not $parseErrors) 'WPF入口解析失败'
foreach ($s in $ast.EndBlock.Statements) {
    if ($s -is [Management.Automation.Language.FunctionDefinitionAst]) { Invoke-Expression $s.Extent.Text }
}
. (Join-Path $workbenchRoot 'Connect-CoverageReview.ps1')
$app=[Windows.Application]::Current
if (-not $app) { $app=[Windows.Application]::new();$app.ShutdownMode='OnExplicitShutdown' }
$app.Resources.MergedDictionaries.Add((Import-ReviewXaml (Join-Path $Root 'ui-v2-prototype\Theme.xaml')))
$window=Import-ReviewXaml (Join-Path $workbenchRoot 'MainWindow.xaml')
$ui=@{};$doc=[xml][IO.File]::ReadAllText((Join-Path $workbenchRoot 'MainWindow.xaml'))
$ns=[Xml.XmlNamespaceManager]::new($doc.NameTable);$ns.AddNamespace('x','http://schemas.microsoft.com/winfx/2006/xaml')
foreach ($e in $doc.SelectNodes('//*[@x:Name]',$ns)) { $n=$e.GetAttribute('Name','http://schemas.microsoft.com/winfx/2006/xaml');$ui[$n]=$window.FindName($n) }
foreach ($s in $ast.EndBlock.Statements) {
    if ($s.Extent.Text -match '^\$ui\.Coverage\w+\.Add_') { Invoke-Expression $s.Extent.Text }
}
$script:ToastTimer=[Windows.Threading.DispatcherTimer]::new()
$script:Session=New-WpfWorkbenchSession $Root (Join-Path $Temp 'review-recovery')
$script:VisionQueue=@();$script:VisionQueueIndex=0;$script:AssetCategory='缺图核对';$script:CurrentPage='Assets'
$ui.HomePage.Visibility='Collapsed';$ui.AssetsPage.Visibility='Visible'
$window.ShowInTaskbar=$false;$window.ShowActivated=$false;$window.WindowStartupLocation='Manual';$window.Left=-20000
try {
    $null=Open-WpfSessionProject $script:Session $Fixture
    Update-AssetsUi
    $window.Show();$window.UpdateLayout()
    Assert-Panel ($ui.CoverageRows.SelectedItem.id -eq 'CHAR-A' -and $ui.CoverageConfirmButton.IsEnabled) '未显示角色别名候选或确认入口'
    $actorId=$ui.CoverageMatches.SelectedItem.asset_id
    $container=$ui.CoverageMatches.ItemContainerGenerator.ContainerFromIndex(0)
    $image=Find-ReviewImage $container
    Assert-Panel ($image.Source -is [Windows.Media.Imaging.BitmapSource] -and $image.Source.IsFrozen) '实际WPF缩略图绑定未产生图像'
    Assert-Panel ($window.FindName('CoverageSelectedPreview').Source -is [Windows.Media.Imaging.BitmapSource]) '同页选图大预览未显示'
    $script:TextPreparationTask=[pscustomobject]@{name='fixture'}
    Set-TaskUi
    Assert-Panel (-not $ui.CoverageConfirmButton.IsEnabled) '运行任务时不能同时确认配图'
    $script:TextPreparationTask=$null
    Set-TaskUi
    Assert-Panel $ui.CoverageConfirmButton.IsEnabled '任务结束后配图按钮仍不可用'
    Click-ReviewButton $ui.CoverageSkipButton
    Assert-Panel ($ui.CoverageRows.SelectedItem.id -eq 'SCENE-A' -and -not $script:Session.IsDirty) '跳过应选中下一待核对项且不改项目'
    $ui.CoverageRows.SelectedIndex=0
    Click-ReviewButton $ui.CoverageConfirmButton
    $asset=$script:Session.State.assets | Where-Object asset_id -eq $actorId
    Assert-Panel ($asset.linked_entity_id -eq 'CHAR-A' -and $asset.suggested_name -eq '小方半身' -and $asset.link_origin -eq 'reviewed') '候选配图改名或未保存稳定角色ID'
    Assert-Panel ($script:Session.IsDirty -and $ui.CoverageSummary.Text -match '已有确认图片 2' -and $ui.CoverageRows.SelectedItem.id -eq 'SCENE-A') '确认后缺图数量、未保存提醒或推进错误'
    Set-ComboText $ui.CoverageFilter '尚未找到图片'
    $row=$ui.CoverageRows.Items | Where-Object id -eq 'PROP-D'
    $ui.CoverageRows.SelectedItem=$row
    Assert-Panel ($ui.CoverageMatches.Items.Count -eq 1 -and $ui.CoverageMatches.SelectedIndex -eq -1 -and -not $ui.CoverageConfirmButton.IsEnabled) '手选列表必须排除已关联和损坏的图片，且不能自动勾选'
    Click-ReviewButton $ui.CoveragePoolButton
    Assert-Panel ($ui.CoverageMatches.Items.Count -eq 0) '切回匹配结果时应显示空候选'
    Click-ReviewButton $ui.CoveragePoolButton
    $ui.CoverageMatches.SelectedIndex=0
    $propId=$ui.CoverageMatches.SelectedItem.asset_id
    Click-ReviewButton $ui.CoverageConfirmButton
    Assert-Panel ($ui.CoverageSummary.Text -match '已有确认图片 3' -and @($ui.CoverageRows.Items | Where-Object id -eq 'PROP-D').Count -eq 0) '手选关联后未更新筛选'
    $saved=Join-Path $Temp '核对后.aimanju.json'
    $null=Save-WpfSessionProject $script:Session $saved
    $script:Session=New-WpfWorkbenchSession $Root (Join-Path $Temp 'review-recovery')
    $null=Open-WpfSessionProject $script:Session $saved
    Set-ComboText $ui.CoverageFilter '全部'
    Update-AssetsUi
    $restoredActor=$script:Session.State.assets | Where-Object asset_id -eq $actorId
    $restoredProp=$script:Session.State.assets | Where-Object asset_id -eq $propId
    Assert-Panel ($restoredActor.linked_entity_id -eq 'CHAR-A' -and $restoredActor.suggested_name -eq '小方半身' -and $restoredProp.linked_entity_id -eq 'PROP-D' -and $restoredProp.link_origin -eq 'reviewed') '保存重开没有恢复两种配图'
    Assert-Panel (-not $script:Session.IsDirty -and $ui.CoverageSummary.Text -match '已有确认图片 3') '重开后核对页状态不正确'
    # Fill a second page from new temporary images and select the last one.
    for ($i=0;$i -lt 9;$i++) {
        $extraPath=Join-Path $Temp ("manual-review-{0:D2}.png" -f $i)
        [IO.File]::Copy($restoredProp.file_path,$extraPath)
        $extra=Get-WpfVisionFileRecord -Path $extraPath -ProjectId $script:Session.State.project_id -ProjectRoot $Root
        $extra.asset_type='场景';$extra.suggested_name="夜景 $i";$extra.vision_status='识别成功'
        $script:Session.State.assets += @($extra)
    }
    Update-AssetsUi
    $ui.CoverageRows.SelectedItem=($ui.CoverageRows.Items | Where-Object id -eq 'SCENE-A')
    Click-ReviewButton $ui.CoveragePoolButton
    Assert-Panel ($ui.CoverageMatches.Items.Count -eq 8 -and $ui.CoverageNextPage.IsEnabled) '同类素材应分批解码'
    Click-ReviewButton $ui.CoverageNextPage
    Assert-Panel ($ui.CoverageMatches.Items.Count -eq 2 -and -not $ui.CoverageNextPage.IsEnabled) '手选时无法看到最后一页的素材'
    $ui.CoverageMatches.SelectedIndex=1
    Click-ReviewButton $ui.CoverageConfirmButton
    Assert-Panel ($extra.linked_entity_id -eq 'SCENE-A' -and $extra.suggested_name -eq '夜景 8') '翻页后没有关联选中的图片'
    'WPF_COVERAGE_REVIEW_UI_OK'
} finally {
    $script:ToastTimer.Stop()
    if ($window.IsVisible) { $window.Close() }
}
