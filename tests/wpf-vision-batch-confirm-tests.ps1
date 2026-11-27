[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'unified_state.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'wpf-workbench\wpf_vision_adapter.psm1') -Force -DisableNameChecking
Add-Type -AssemblyName System.Drawing
function Assert-True {param([bool]$Condition,[string]$Message);if(-not$Condition){throw $Message}}
function Test-BatchReviewDialog {
    param($Owner, $Plan, [scriptblock]$Inspect)
    # Exercise the production modal and controls on their own WPF dispatcher.
    $check = @{ Error = $null; Ran = $false }
    $inspectDialog = {
        $dialog = $Owner.OwnedWindows[0]
        try { & $Inspect $dialog; $check.Ran = $true }
        catch { $check.Error = $_ }
        finally { if ($dialog -and $dialog.IsVisible) { $dialog.Close() } }
    }.GetNewClosure()
    [void]$Owner.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ApplicationIdle, [Action]$inspectDialog)
    $ids = @(Show-WpfVisionBatchReview $Owner $Plan)
    if ($check.Error) { throw $check.Error }
    Assert-True $check.Ran '未驱动批量核对窗口。'
    return $ids
}
$temp=Join-Path ([IO.Path]::GetTempPath()) ('aimanga-batch-confirm-'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($temp)|Out-Null
try {
    $source=Join-Path $temp 'source';[IO.Directory]::CreateDirectory($source)|Out-Null
    # Constructed results are unit fixtures only, not vision/performance evidence.
    $state=New-AIMangaProjectState -ProjectName '批量确认测试' -ReferenceLibrary (Join-Path $root '素材库')
    $state.characters=@((New-UnifiedCharacter 'CHAR-T' '测试人物'))
    $state.scenes=@((New-UnifiedScene 'SCENE-T' '测试场景' '' '' '' ''))
    $state.props=@((New-UnifiedProp 'PROP-T' '测试道具'))
    $assets=@{};$baseline=@{}
    foreach($name in @('人物','场景','道具','linked','low','failed','missing','conflict','duplicate','already','edited','returned','invalidLink')) {
        $path=Join-Path $source ($name+'.png');$image=[Drawing.Bitmap]::new(24,24)
        try {$image.Save($path,[Drawing.Imaging.ImageFormat]::Png)} finally {$image.Dispose()}
        $baseline[$path]=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
        $asset=Get-WpfVisionFileRecord $path $state.project_id $root
        $state.assets=@($state.assets)+@($asset);$assets[$name]=$asset
        $category=$(if($name-in@('人物','场景','道具')){$name}else{'人物'})
        Set-WpfVisionResult $state $asset.asset_id ([PSCustomObject]@{category=$category;confidence=.95;suggestedName=$name;description='单元测试构造';visualEvidence='单元测试';seconds=0})|Out-Null
    }
    $assets.linked.linked_entity_type='人物';$assets.linked.linked_entity_id='CHAR-T'
    $assets.linked.vision_status='已复用缓存'
    $assets.low.confidence=.4
    Set-WpfVisionFailure $state $assets.failed.asset_id 'controlled unit failure'|Out-Null
    $assets.missing.file_path=Join-Path $source '不存在.png'
    $assets.conflict.linked_entity_type='场景';$assets.conflict.linked_entity_id='SCENE-T'
    $assets.duplicate.duplicate_of_asset_id=$assets['人物'].asset_id
    $assets.already.confirmation_status='已确认';$assets.already.asset_type='道具';$assets.already.match_status='已确认'
    $assets.edited.asset_type='场景'
    $assets.returned.asset_type='待确认';$assets.returned.match_status='待确认'
    $assets.invalidLink.linked_entity_type='人物';$assets.invalidLink.linked_entity_id='不存在的ID'
    $before=$state|ConvertTo-Json -Depth 60 -Compress
    $plan=Get-WpfVisionBatchConfirmPlan $state
    Assert-True ($plan.Eligible.Count-eq4-and$plan.Unlinked-eq3) '三个未关联分类和一个有效关联应能批量确认。'
    Assert-True ($plan.Excluded.Count-eq9) '低置信度、失败、缺失、重复、人工修改/退回与关联冲突必须排除。'
    Assert-True (($state|ConvertTo-Json -Depth 60 -Compress)-eq$before) '预览不能修改状态，取消后应保留全部内容。'
    $culture=[Threading.Thread]::CurrentThread.CurrentCulture
    try {[Threading.Thread]::CurrentThread.CurrentCulture=[Globalization.CultureInfo]::GetCultureInfo('de-DE');Assert-True ((Get-WpfVisionBatchConfirmPlan $state).Eligible.Count-eq4) '小数点区域设置不应影响置信度判断。'} finally {[Threading.Thread]::CurrentThread.CurrentCulture=$culture}
    $excludedBefore=@{};foreach($item in $plan.Excluded){$asset=@($state.assets|Where-Object asset_id -eq $item.AssetId)[0];$excludedBefore[$item.AssetId]=$asset|ConvertTo-Json -Compress}
    $result=Confirm-WpfVisionBatch $state @($plan.Eligible|ForEach-Object asset_id)
    Assert-True ($result.Confirmed.Count-eq4-and$result.Failed.Count-eq0) '安全结果未全部通过。'
    foreach($name in @('人物','场景','道具')){Assert-True ($assets[$name].confirmation_status-eq'已确认'-and$assets[$name].asset_type-eq$name-and$assets[$name].linked_entity_type-eq'未关联'-and-not$assets[$name].linked_entity_id) '批量通过不应要求或创建实体关联。'}
    Assert-True ($assets.linked.linked_entity_id-eq'CHAR-T') '已有有效关联必须保持。'
    Assert-True ($state.characters.Count-eq1-and$state.scenes.Count-eq1-and$state.props.Count-eq1) '批量确认不应创建实体。'
    foreach($item in $plan.Excluded){$asset=@($state.assets|Where-Object asset_id -eq $item.AssetId)[0];Assert-True (($asset|ConvertTo-Json -Compress)-eq$excludedBefore[$item.AssetId]) ('排除项被修改：'+$item.FileName)}
    $again=Get-WpfVisionBatchConfirmPlan $state
    Assert-True ($again.Eligible.Count-eq0) '重复点击不应再确认已通过项。'
    $project=Join-Path $temp 'batch.aimanju.json'
    Save-AIMangaProjectFile $state $project $root|Out-Null
    $loaded=Read-AIMangaProjectFile $project $root
    foreach($id in $result.Confirmed){$asset=@($loaded.State.assets|Where-Object asset_id -eq $id)[0];Assert-True ($asset.confirmation_status-eq'已确认') '保存重读后批量确认丢失。'}
    $copyPlan=New-WpfVisionCopyPlan $loaded.State (Join-Path $temp 'output')
    foreach($name in @('人物','场景','道具')){Assert-True (@($copyPlan.items|Where-Object {$_.assetId-eq$assets[$name].asset_id-and$_.category-eq$name}).Count-eq1) '批量确认后复制计划应采用已确认分类。'}
    $invalidBefore=$assets.invalidLink|ConvertTo-Json -Compress
    $thrown=$false
    try {Confirm-WpfVisionAsset $state $assets.invalidLink.asset_id '人物' '不得写入' '人物' '不存在的ID'|Out-Null}catch{$thrown=$true}
    Assert-True ($thrown-and($assets.invalidLink|ConvertTo-Json -Compress)-eq$invalidBefore) '关联校验失败不能先改确认状态。'
    $assets.low.confidence=.95
    $preview=Get-WpfVisionBatchConfirmPlan $state
    Assert-True ($preview.Eligible.Count-eq1) '动态条件测试预览未包含目标。'
    $assets.low.file_path=Join-Path $source '预览后失效.png'
    $dynamic=Confirm-WpfVisionBatch $state @($preview.Eligible|ForEach-Object asset_id)
    Assert-True ($dynamic.Confirmed.Count-eq0-and$dynamic.Failed.Count-eq1-and$assets.low.confirmation_status-eq'未确认') '预览后失效的文件不能通过。'
    foreach($path in $baseline.Keys){Assert-True ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash-eq$baseline[$path]) '批量确认不能改动原图。'}
    Assert-True (-not(Test-Path -LiteralPath (Join-Path $temp 'output'))) '批量确认不能创建复制目录。'
    $legacy=[PSCustomObject]@{assets=@([PSCustomObject]@{asset_id='ASSET-LEGACY';file_name='旧素材.png';file_path='';linked_entity_type='未关联';linked_entity_id=''})}
    $legacyPlan=Get-WpfVisionBatchConfirmPlan $legacy
    Assert-True ($legacyPlan.Eligible.Count-eq0-and$legacyPlan.Excluded.Count-eq1) '旧素材缺少视觉字段应安全跳过，不能使批量确认崩溃。'

    Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
    Import-Module (Join-Path $root 'wpf-workbench\wpf_dialogs.psm1') -Force -DisableNameChecking
    Import-Module (Join-Path $root 'wpf-workbench\wpf_asset_adapter.psm1') -Force -DisableNameChecking
    $app = [Windows.Application]::new()
    $app.ShutdownMode = 'OnExplicitShutdown'
    $theme = [IO.File]::OpenRead((Join-Path $root 'ui-v2-prototype\Theme.xaml'))
    try { $app.Resources.MergedDictionaries.Add([Windows.Markup.XamlReader]::Load($theme)) } finally { $theme.Dispose() }
    $owner = [Windows.Window]::new()
    $owner.ShowInTaskbar = $false; $owner.ShowActivated = $false
    $owner.Top = -5000; $owner.Left = -5000
    $owner.Width = 830; $owner.Height = 630; $owner.Show()
    try {
        $testState = New-AIMangaProjectState -ProjectName '分页勾选' -ReferenceLibrary (Join-Path $root '素材库')
        foreach ($n in 1..13) {
            $path = Join-Path $source ("review-$n.png")
            $bitmap = [Drawing.Bitmap]::new(1, $n + 1)
            try { $bitmap.Save($path, [Drawing.Imaging.ImageFormat]::Png) } finally { $bitmap.Dispose() }
            $record = Get-WpfVisionFileRecord $path $testState.project_id $root
            $testState.assets += $record
            $outcome = [pscustomobject]@{category='人物'; confidence=.95; suggestedName="黑衣男子$n"; description='测试'; visualEvidence='测试'; seconds=0}
            [void](Set-WpfVisionResult $testState $record.asset_id $outcome)
        }
        $reviewPlan = Get-WpfVisionBatchConfirmPlan $testState
        # Recreate typical legacy records and simulate edits on isolated test files.
        $legacyRecognized = $testState.assets[0].PSObject.Copy()
        foreach ($name in 'fingerprint','file_size','modified_at') { $legacyRecognized.PSObject.Properties.Remove($name) }
        Assert-True ((Get-WpfVisionBatchConfirmPlan ([pscustomobject]@{assets=@($legacyRecognized)})).Eligible.Count -eq 1) '缺少文件元数据的旧识别记录无法审核。'
        $metaOnly = $testState.assets[1].PSObject.Copy()
        $metaOnly.fingerprint = ''
        Assert-True ((Get-WpfVisionBatchConfirmPlan ([pscustomobject]@{assets=@($metaOnly)})).Eligible.Count -eq 1) '仅保存大小和时间的旧记录被误排除。'
        $sample = $testState.assets[1]
        $writtenAt = [IO.File]::GetLastWriteTimeUtc($sample.file_path)
        try {
            [IO.File]::SetLastWriteTimeUtc($sample.file_path, $writtenAt.AddSeconds(30))
            $stale = Confirm-WpfVisionBatch $testState @($sample.asset_id)
            Assert-True ($stale.Confirmed.Count -eq 0 -and $stale.Failed.Count -eq 1) '预览后时间已变的源图被确认。'
            Assert-True ((Get-WpfVisionBatchConfirmPlan ([pscustomobject]@{assets=@($metaOnly)})).Eligible.Count -eq 0) '旧记录未比较扫描时的修改时间。'
        } finally { [IO.File]::SetLastWriteTimeUtc($sample.file_path, $writtenAt) }
        $sample = $testState.assets[2]
        $bytes = [IO.File]::ReadAllBytes($sample.file_path)
        $writtenAt = [IO.File]::GetLastWriteTimeUtc($sample.file_path)
        try {
            [IO.File]::WriteAllBytes($sample.file_path, [byte[]]@($bytes + [byte]0))
            [IO.File]::SetLastWriteTimeUtc($sample.file_path, $writtenAt)
            $recheck = Get-WpfVisionBatchConfirmPlan $testState
            Assert-True (@($recheck.Excluded | Where-Object {$_.AssetId -eq $sample.asset_id -and $_.Reason -match '源图已变更'}).Count -eq 1) '源图大小变化被忽略。'
        } finally { [IO.File]::WriteAllBytes($sample.file_path, $bytes); [IO.File]::SetLastWriteTimeUtc($sample.file_path, $writtenAt) }

        $beforeReview = $testState | ConvertTo-Json -Depth 60 -Compress
        $ids = @(Test-BatchReviewDialog $owner $reviewPlan {
            param($dialog)
            $cards = $dialog.FindName('BatchReviewCards')
            Assert-True ($cards.Children.Count -eq 12) '首页应只创建 12 个缩略图控件。'
            $first = $cards.Children[0]
            Assert-True ($first.IsChecked -and $first.FindName('BatchThumbnail').Source.IsFrozen) '真实缩略图或默认勾选丢失。'
            Assert-True ($first.FindName('BatchCardName').Text -eq '黑衣男子1' -and $first.FindName('BatchCardCategory').Text -match '人物') '缺少建议名称或分类。'
            $exclusive = [IO.File]::Open($reviewPlan.Eligible[0].file_path,'Open','ReadWrite','None')
            $exclusive.Dispose()
            $first.IsChecked = $false
            $dialog.FindName('BatchReviewNext').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            Assert-True ($cards.Children.Count -eq 1 -and $cards.Children[0].IsChecked) '末页素材未默认勾选。'
            $cards.Children[0].IsChecked = $false
            $dialog.FindName('BatchReviewPrevious').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            Assert-True (-not $cards.Children[0].IsChecked -and $dialog.FindName('BatchReviewCount').Text -match '11 / 13') '翻页后丢失已排除项。'
            $dialog.FindName('BatchReviewApply').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        })
        Assert-True ($ids.Count -eq 11 -and $ids -notcontains $testState.assets[0].asset_id -and $ids -notcontains $testState.assets[-1].asset_id) '未按跨页勾选的 ID 提交。'
        $sample = $testState.assets[0]
        $bytes = [IO.File]::ReadAllBytes($sample.file_path)
        $writtenAt = [IO.File]::GetLastWriteTimeUtc($sample.file_path)
        try {
            # Same-size/same-timestamp damage cannot be detected from metadata; decoding the visible card must catch it.
            [IO.File]::WriteAllBytes($sample.file_path, [byte[]]::new($bytes.Length))
            [IO.File]::SetLastWriteTimeUtc($sample.file_path, $writtenAt)
            $withoutBroken = @(Test-BatchReviewDialog $owner $reviewPlan {
                param($dialog)
                $cards = $dialog.FindName('BatchReviewCards')
                $broken = $cards.Children[0]
                Assert-True (-not $broken.IsEnabled -and -not $broken.IsChecked -and $broken.FindName('BatchNoPreview').Visibility -eq 'Visible') '预览失败仍可批量勾选。'
                $dialog.FindName('BatchReviewNext').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                $dialog.FindName('BatchReviewPrevious').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                Assert-True (-not $cards.Children[0].IsEnabled -and -not $cards.Children[0].IsChecked -and $dialog.FindName('BatchReviewCount').Text -match '12 / 13.*预览失败 1') '预览失败项翻页后被重新选中或计数错误。'
                $dialog.FindName('BatchReviewApply').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            })
            Assert-True ($withoutBroken.Count -eq 12 -and $withoutBroken -notcontains $sample.asset_id) '实际提交仍包含了预览失败的 ID。'
        } finally { [IO.File]::WriteAllBytes($sample.file_path, $bytes); [IO.File]::SetLastWriteTimeUtc($sample.file_path, $writtenAt) }
        $canceled = @(Test-BatchReviewDialog $owner ([pscustomobject]@{Eligible=@($testState.assets[0]);Excluded=@()}) {
            param($dialog)
            $dialog.FindName('BatchReviewCards').Children[0].IsChecked = $false
            Assert-True (-not $dialog.FindName('BatchReviewApply').IsEnabled) '清空勾选后仍可提交。'
            $dialog.FindName('BatchReviewCancel').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        })
        Assert-True (-not $canceled.Count -and ($testState | ConvertTo-Json -Depth 60 -Compress) -eq $beforeReview) '预览与取消不能修改任何素材。'
        $confirmed = Confirm-WpfVisionBatch $testState $ids
        Assert-True ($confirmed.Confirmed.Count -eq 11 -and $testState.assets[0].confirmation_status -eq '未确认' -and $testState.assets[-1].confirmation_status -eq '未确认') '取消勾选的素材被误确认。'
        'WPF_VISION_BATCH_REVIEW_DIALOG_OK'
    } finally { $owner.Close(); $app.Shutdown() }
    'WPF_VISION_BATCH_CONFIRM_TESTS_OK'
} finally {
    $resolved=[IO.Path]::GetFullPath($temp)
    $base=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')+'\'
    if($resolved.StartsWith($base,[StringComparison]::OrdinalIgnoreCase)-and(Test-Path -LiteralPath $resolved)){[IO.Directory]::Delete($resolved,$true)}
}
