param()
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'unified_state.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'wpf-workbench\wpf_vision_adapter.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'background_tasks.psm1') -Force -DisableNameChecking
Add-Type -AssemblyName System.Drawing
function Assert-True([bool]$Condition,[string]$Message){if(-not$Condition){throw $Message}}
function Write-Fixture([string]$Path,[Drawing.Color]$Color){$b=[Drawing.Bitmap]::new(120,80);try{$g=[Drawing.Graphics]::FromImage($b);try{$g.Clear($Color)}finally{$g.Dispose()};$b.Save($Path,[Drawing.Imaging.ImageFormat]::Png)}finally{$b.Dispose()}}
$temp=Join-Path ([IO.Path]::GetTempPath()) ('vision-cache-freshness-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temp)
try{
    $path=Join-Path $temp 'image.png';$duplicate=Join-Path $temp 'duplicate.png';$damaged=Join-Path $temp 'damaged.png'
    Write-Fixture $path ([Drawing.Color]::Purple);Copy-Item -LiteralPath $path -Destination $duplicate
    [IO.File]::WriteAllText($damaged,'broken fixture')
    $state=New-AIMangaProjectState -ProjectName '缓存单元测试，不是真实AI识别' -ReferenceLibrary (Join-Path $root '素材库')
    Register-WpfVisionAssets $state @($path,$duplicate,$damaged) $root|Out-Null
    $asset=@($state.assets|Where-Object file_path -eq $path)[0];$id=$asset.asset_id;$created=$asset.created_at;$oldHash=$asset.content_sha256
    # Constructed cache records test branching only, not model accuracy/speed.
    Set-WpfVisionResult $state $id ([PSCustomObject]@{category='人物';confidence=.9;description='UNIT FIXTURE';seconds=1})|Out-Null
    Confirm-WpfVisionAsset $state $id '人物' 'unit' '未关联' ''|Out-Null
    $asset.copy_status='已复制';$asset.copy_checksum=$oldHash
    Register-WpfVisionAssets $state @($path) $root|Out-Null
    Assert-True ($asset.confirmation_status-eq'已确认') '未变化文件不应失去人工确认。'
    $hit=Invoke-WpfVisionAssetWorker $root $duplicate $state.project_id 'duplicate-id' @($state.vision_cache)
    Assert-True ($hit.FromCache-and$hit.Result.description-eq'UNIT FIXTURE') '真实文件指纹匹配应缓存命中且不调用模型。'
    # Execute the actual main script's Runspace worker, including JSON decoding.
    # Two cache rows catch PS5.1 ConvertFrom-Json's non-enumerating pipeline array.
    $extra=$state.vision_cache[0]|ConvertTo-Json -Depth 10|ConvertFrom-Json;$extra.fingerprint='different';$state.vision_cache=@($state.vision_cache)+@($extra)
    $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'wpf-workbench\Start-Workbench.ps1'),[ref]$null,[ref]$null)
    $fn=$ast.FindAll({param($n)$n-is[Management.Automation.Language.FunctionDefinitionAst]-and$n.Name-eq'Start-NextVisionItem'},$true)[0]
    $assignment=$fn.FindAll({param($n)$n-is[Management.Automation.Language.AssignmentStatementAst]-and$n.Left.Extent.Text-eq'$worker'},$true)[0]
    $text=$assignment.Right.Expression.ScriptBlock.Extent.Text;$worker=[scriptblock]::Create($text.Substring(1,$text.Length-2))
    $task=New-WorkbenchBackgroundTask -Name '实际视觉缓存worker回归' -Script $worker -Arguments @($root,(Join-Path $root 'wpf-workbench\wpf_vision_adapter.psm1'),$duplicate,$state.project_id,'duplicate-id',(ConvertTo-Json -InputObject @($state.vision_cache) -Depth 20 -Compress),$false)
    try{
        Start-WorkbenchBackgroundTask $task|Out-Null;$deadline=(Get-Date).AddSeconds(10)
        while(-not$task.Async.IsCompleted-and(Get-Date)-lt$deadline){Start-Sleep -Milliseconds 50}
        if(-not$task.Async.IsCompleted){throw '实际缓存worker超时。'}
        $received=Receive-WorkbenchBackgroundTask $task
        Assert-True ($received.Errors.Count-eq0-and$received.Result[-1].FromCache) '实际Runspace缓存JSON形状不正确，意外调用模型。'
        Assert-True $task.Disposed '缓存命中未释放Runspace。'
    }finally{Close-WorkbenchBackgroundTask $task}
    $currentCache = $state.vision_cache[0]
    $wrongRecipe = $currentCache | ConvertTo-Json | ConvertFrom-Json
    $wrongRecipe.cache_key += '-other'
    $legacy = $currentCache | Select-Object * -ExcludeProperty cache_key
    foreach ($different in @($wrongRecipe, $legacy)) {
        $probe = Invoke-WpfVisionAssetWorker $root $duplicate $state.project_id 'duplicate-id' @($different) -CacheOnly
        Assert-True ($probe.NeedsModel -and -not $probe.FromCache) '旧模型或未知版本的图片结果不能冒充本版缓存。'
    }
    $foreign = [PSCustomObject]@{category='道具'; suggestedName='another model name'; confidence=.99;
        model='qwen3.5:4b'; cache_key='qwen3.5:4b|different-digest|another-recipe'}
    Set-WpfVisionResult $state $id $foreign | Out-Null
    Assert-True ($asset.confirmation_status -eq '已确认' -and $asset.asset_type -eq '人物' -and $asset.suggested_name -eq 'unit') '新识别覆盖了原有人工命名或分类。'
    $cachedNow = @(Get-WpfVisionCachedResult $state $asset)
    Assert-True ($cachedNow.Count -eq 1 -and $cachedNow[0].suggestedName -ne $foreign.suggestedName) '不同模型不能相互替换缓存。'
    $savePath = Join-Path $temp 'cache.aimanju.json'
    Save-AIMangaProjectFile $state $savePath $root | Out-Null
    $reopened = (Read-AIMangaProjectFile $savePath $root).State
    Assert-True (($reopened.assets | Where-Object asset_id -eq $id).link_origin -eq 'reviewed') '重新打开后未保留人工关联状态。'
    Write-Fixture $path ([Drawing.Color]::Green)
    Register-WpfVisionAssets $state @($path) $root|Out-Null
    Assert-True ($asset.content_sha256-ne$oldHash-and$asset.content_sha256-eq(Get-FileHash -LiteralPath $path).Hash) '重新扫描未刷新内容摘要。'
    Assert-True ($asset.asset_id-eq$id-and$asset.created_at-eq$created) '内容变化不应改变稳定素材ID/创建时间。'
    Assert-True ($asset.vision_status-eq'未识别'-and$asset.confirmation_status-eq'未确认'-and$asset.copy_checksum-eq''-and$asset.linked_entity_id-eq'') '旧AI结果、人工确认、关联或复制校验未失效。'
    Assert-True (@(Get-WpfVisionCachedResult $state $asset).Count-eq0) '变化图片错误复用旧缓存。'
    $same=@($state.assets|Where-Object file_path -eq $duplicate)[0]
    Assert-True ($same.duplicate_of_asset_id-eq'') '原图片变化后，旧副本不应继续指向不同内容。'
    Assert-True (@(Get-WpfVisionCachedResult $state $same).Count-eq1) '旧副本仍应保留原内容有效缓存。'
    $broken=Invoke-WpfVisionAssetWorker $root $damaged $state.project_id 'broken-id' @($state.vision_cache) $true
    Assert-True ($broken.Error-and$broken.FileRecord.vision_error_code-eq'DAMAGED_IMAGE') '损坏文件应返回明确错误而不调用模型。'
    Write-Fixture $damaged ([Drawing.Color]::Purple)
    Register-WpfVisionAssets $state @($damaged) $root|Out-Null
    $fixed=@($state.assets|Where-Object file_path -eq $damaged)[0]
    Assert-True ($fixed.vision_status-eq'未识别'-and$fixed.vision_error_code-eq''-and$fixed.width-eq120) '修复临时损坏图片后未刷新登记信息。'
    'WPF_VISION_CACHE_FRESHNESS_TESTS_OK'
}finally{
    $resolved=[IO.Path]::GetFullPath($temp);$tempBase=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')+'\'
    if($resolved.StartsWith($tempBase,[StringComparison]::OrdinalIgnoreCase)-and(Test-Path -LiteralPath $resolved)){[IO.Directory]::Delete($resolved,$true)}
}
