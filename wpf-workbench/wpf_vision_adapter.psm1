Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
# Get-FileHash is a script function, not a default runspace cmdlet in Windows
# PowerShell 5.1. Import the matching runtime's utility module explicitly.
Import-Module (Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Utility\Microsoft.PowerShell.Utility.psd1') -ErrorAction Stop

$workflowRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $workflowRoot 'vision_engine.psm1') -DisableNameChecking
Import-Module (Join-Path $workflowRoot 'asset_coverage.psm1') -DisableNameChecking

function Get-VisionValue {param($Object,[string]$Name,$Default=$null);if($null-ne$Object-and$null-ne$Object.PSObject.Properties[$Name]){return $Object.$Name};return $Default}
function Set-VisionValue {param($Object,[string]$Name,$Value);$Object|Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force}

function Get-WpfVisionMediaPage {
    param([AllowEmptyCollection()][object[]]$Assets=@(),[int]$PageIndex=0,[ValidateRange(1,500)][int]$PageSize=24)
    $count=$Assets.Count
    $pageCount=[int][math]::Max(1,[math]::Ceiling($count/[double]$PageSize))
    $index=[int][math]::Max(0,[math]::Min($PageIndex,$pageCount-1))
    $offset=$index*$PageSize
    $items=@($Assets|Select-Object -Skip $offset -First $PageSize)
    $first=$(if($items.Count){$offset+1}else{0});$last=$(if($items.Count){$offset+$items.Count}else{0})
    [PSCustomObject]@{
        Items=$items;PageIndex=$index;PageCount=$pageCount;Count=$count
        First=$first;Last=$last;CanPrevious=($index-gt0);CanNext=($index-lt($pageCount-1))
        Text="第 $($index+1)/$pageCount 页 · 显示 $first–$last / $count 张"
    }
}

function Reset-WpfVisionMediaScroll {
    param([Parameter(Mandatory)]$List)
    # Replacing ItemsSource retains the old logical offset. Reset only for
    # explicit navigation, not for every per-image recognition refresh.
    $List.UpdateLayout()
    $pending=[Collections.Generic.Queue[object]]::new();$pending.Enqueue($List)
    while($pending.Count){
        $node=$pending.Dequeue()
        if($node-is[Windows.Controls.ScrollViewer]){$node.ScrollToTop();$List.UpdateLayout();return}
        for($i=0;$i-lt[Windows.Media.VisualTreeHelper]::GetChildrenCount($node);$i++){
            $pending.Enqueue([Windows.Media.VisualTreeHelper]::GetChild($node,$i))
        }
    }
}

function Get-WpfVisionScanPaths {
    param([string[]]$Files=@(),[string[]]$Folders=@(),[bool]$Recurse=$false)
    $allowed=@('.png','.jpg','.jpeg','.webp','.bmp');$candidates=[Collections.Generic.List[string]]::new();$skipped=[Collections.Generic.List[object]]::new()
    foreach($path in @($Files)){if(Test-Path -LiteralPath $path -PathType Leaf){$candidates.Add([IO.Path]::GetFullPath($path))}else{$skipped.Add([PSCustomObject]@{path=$path;reason='文件不存在'})}}
    foreach($folder in @($Folders)){
        if(-not(Test-Path -LiteralPath $folder -PathType Container)){$skipped.Add([PSCustomObject]@{path=$folder;reason='文件夹不存在'});continue}
        $arguments=@{LiteralPath=$folder;File=$true;Force=$true};if($Recurse){$arguments.Recurse=$true}
        foreach($file in @(Get-ChildItem @arguments)){if($file.Extension.ToLowerInvariant()-in$allowed){$candidates.Add($file.FullName)}else{$skipped.Add([PSCustomObject]@{path=$file.FullName;reason='不支持的格式'})}}
    }
    [PSCustomObject]@{Paths=@($candidates|Sort-Object -Unique);Skipped=@($skipped)}
}

function Get-WpfVisionFileRecord {
    param([Parameter(Mandatory)][string]$Path,[Parameter(Mandatory)][string]$ProjectId,[string]$ProjectRoot='')
    if(-not(Test-Path -LiteralPath $Path -PathType Leaf)){throw "文件不存在：$Path"}
    $item=Get-Item -LiteralPath $Path;$hash=(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash;$width=0;$height=0;$damaged=$false;$damageMessage=''
    try{Add-Type -AssemblyName System.Drawing;$stream=[IO.File]::Open($Path,'Open','Read','ReadWrite');try{$image=[Drawing.Image]::FromStream($stream);try{$width=$image.Width;$height=$image.Height}finally{$image.Dispose()}}finally{$stream.Dispose()}}catch{$damaged=$true;$damageMessage=$_.Exception.Message}
    $fingerprint=('{0}|{1}|{2}'-f$item.Length,$item.LastWriteTimeUtc.Ticks,$hash);$relative=''
    try{$root=[IO.Path]::GetFullPath($ProjectRoot).TrimEnd('\');$full=[IO.Path]::GetFullPath($Path);if($root-and$full.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase)){$relative=$full.Substring($root.Length+1)}}catch{}
    [PSCustomObject]@{asset_id=New-StableUnifiedId 'ASSET' ($ProjectId+'|'+$Path.ToLowerInvariant());asset_type='未确认';file_name=$item.Name;file_path=$item.FullName;relative_path=$relative;analysis_result='';confidence=0;linked_entity_type='未关联';linked_entity_id='';link_origin='';match_status=$(if($damaged){'识别失败'}else{'未识别'});source='WPF素材扫描';created_at=(Get-Date).ToString('o');updated_at=(Get-Date).ToString('o');file_size=[long]$item.Length;modified_at=$item.LastWriteTimeUtc.ToString('o');width=[int]$width;height=[int]$height;fingerprint=$fingerprint;content_sha256=$hash;vision_status=$(if($damaged){'失败'}else{'未识别'});ai_category='';suggested_name=[IO.Path]::GetFileNameWithoutExtension($item.Name);visual_evidence='';recognition_seconds=0;confirmation_status='未确认';duplicate_of_asset_id='';vision_error_code=$(if($damaged){'DAMAGED_IMAGE'}else{''});vision_error_message=$damageMessage;copy_status='未复制';copy_target='';copy_checksum=''}
}

function Register-WpfVisionAssets {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Paths,[Parameter(Mandatory)][string]$ProjectRoot)
    $added=[Collections.Generic.List[object]]::new();$skipped=[Collections.Generic.List[object]]::new()
    foreach($path in @($Paths|Sort-Object -Unique)){
        try{
            $record=Get-WpfVisionFileRecord $path $State.project_id $ProjectRoot
            $existing=@($State.assets|Where-Object{[string]$_.file_path-eq$path}|Select-Object -First 1)
            if($existing.Count){Update-WpfVisionFileRecord $State $existing[0] $record|Out-Null;$added.Add($existing[0])}
            else{$State.assets=@($State.assets)+@($record);$added.Add($record)}
        }catch{$skipped.Add([PSCustomObject]@{path=$path;reason=$_.Exception.Message})}
    }
    Update-WpfVisionDuplicateLinks $State
    [PSCustomObject]@{Added=@($added);Skipped=@($skipped)}
}

function Update-WpfVisionDuplicateLinks {
    param([Parameter(Mandatory)]$State)
    $firstByHash=@{}
    foreach($asset in @($State.assets)){
        $hash=[string](Get-VisionValue $asset 'content_sha256' '')
        $duplicate=''
        if($hash){if($firstByHash.ContainsKey($hash)){$duplicate=$firstByHash[$hash]}else{$firstByHash[$hash]=[string]$asset.asset_id}}
        Set-VisionValue $asset 'duplicate_of_asset_id' $duplicate
    }
}

function Update-WpfVisionFileRecord {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)]$Asset,[Parameter(Mandatory)]$Record)
    $changed=([string](Get-VisionValue $Asset 'content_sha256' '')-ne[string]$Record.content_sha256)
    foreach($field in @('file_name','file_path','relative_path','file_size','modified_at','width','height','fingerprint','content_sha256')){Set-VisionValue $Asset $field $Record.$field}
    if($changed){
        # The ID and creation timestamp belong to the registered asset, not its
        # current bytes. Never carry AI, human confirmation or copy checksums
        # forward to different content. Keep old cache entries for other copies.
        foreach($field in @('asset_type','analysis_result','confidence','linked_entity_type','linked_entity_id','link_origin','match_status','vision_status','ai_category','suggested_name','visual_evidence','recognition_seconds','confirmation_status','vision_error_code','vision_error_message','copy_status','copy_target','copy_checksum')){Set-VisionValue $Asset $field $Record.$field}
        Set-VisionValue $Asset 'vision_review_baseline' $null
        Set-VisionValue $Asset 'updated_at' ((Get-Date).ToString('o'))
    }
    return $changed
}

function Invoke-WpfVisionAssetWorker {
    param([string]$ProjectRoot,[string]$Path,[string]$ProjectId,[string]$AssetId,[AllowEmptyCollection()][object[]]$Cache=@(),[bool]$Force=$false,[switch]$CacheOnly)
    # Revalidate bytes off the UI thread even for cache hits and failed retries.
    $record=Get-WpfVisionFileRecord $Path $ProjectId $ProjectRoot
    if($record.vision_error_code){return [PSCustomObject]@{AssetId=$AssetId;FileRecord=$record;Result=$null;FromCache=$false;Error=$record.vision_error_message}}
    $cached=@();if(-not$Force){$cached=@(Get-WpfVisionCachedResult ([PSCustomObject]@{vision_cache=$Cache}) $record)}
    if($cached.Count){$result=$cached[0];$fromCache=$true}
    else{
        # Probe current bytes before booting the model. A cache miss is not a
        # failed recognition and must not replace the asset's saved result.
        if($CacheOnly){return [PSCustomObject]@{AssetId=$AssetId;FileRecord=$record;Result=$null;FromCache=$false;Error='';NeedsModel=$true}}
        try{Import-Module (Join-Path $ProjectRoot 'vision_engine.psm1') -Force -DisableNameChecking;$result=Invoke-LocalImageAnalysis $Path;$fromCache=$false}
        catch{return [PSCustomObject]@{AssetId=$AssetId;FileRecord=$record;Result=$null;FromCache=$false;Error=$_.Exception.Message}}
    }
    [PSCustomObject]@{AssetId=$AssetId;FileRecord=$record;Result=$result;FromCache=$fromCache;Error=''}
}

function Get-WpfVisionCachedResult {
    param([Parameter(Mandatory)]$State, [Parameter(Mandatory)]$Asset)
    $key = (Get-LocalVisionRecipe).CacheKey
    if (-not $key) { return }
    $State.vision_cache | Where-Object {
        (Get-VisionValue $_ 'cache_key' '') -eq $key -and $_.fingerprint -eq $Asset.fingerprint -and
        $_.content_sha256 -eq $Asset.content_sha256 -and $_.status -eq '有效'
    } | Select-Object -First 1
}

function Find-WpfVisionEntitySuggestion {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)]$Asset,[string]$Category,[string]$SuggestedName='')
    $text = [IO.Path]::GetFileNameWithoutExtension([string]$Asset.file_name) + ' ' + $SuggestedName
    $items = switch ($Category) {
        '人物' { $State.characters }
        '场景' { $State.scenes }
        '道具' { $State.props }
    }
    $matchesFound = @(foreach ($item in $items) {
        if ($Category -eq '人物') { $name=$item.canonical_name; $id=$item.character_id }
        elseif ($Category -eq '道具') { $name=$item.name; $id=$item.prop_id }
        else { $name=$item.name; $id=$item.scene_id }
        $labels = @($name) + @(Get-VisionValue $item 'aliases' @()) + @(Get-VisionValue $item 'location' '')
        foreach ($label in $labels) {
            if ($id -and -not [string]::IsNullOrWhiteSpace($label) -and $text.IndexOf($label,[StringComparison]::OrdinalIgnoreCase) -ge 0) {
                [PSCustomObject]@{Type=$Category;Id=$id;Name=$name}
                break
            }
        }
    })
    if ($matchesFound.Count -eq 1) { return $matchesFound[0] }
    [PSCustomObject]@{Type='未关联';Id='';Name=''}
}

function Set-WpfVisionResult {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$AssetId,[Parameter(Mandatory)]$Result,[switch]$FromCache)
    $asset = $State.assets | Where-Object asset_id -eq $AssetId | Select-Object -First 1
    if (-not $asset) { throw "找不到素材：$AssetId" }
    $category = [string](Get-VisionValue $Result 'category' '待确认')
    $confidence = [double](Get-VisionValue $Result 'confidence' 0)
    $name = [string](Get-VisionValue $Result 'suggestedName' ([IO.Path]::GetFileNameWithoutExtension($asset.file_name)))
    # Earlier project files recorded a human return as a high-confidence category
    # paired with pending review, without a separate origin field.
    $wasReturned = $asset.asset_type -eq '待确认' -and $asset.match_status -eq '待确认' -and
        $asset.ai_category -in @('人物','场景','道具') -and $asset.confidence -ge .75
    $keepDecision = $asset.confirmation_status -eq '已确认' -or (Get-VisionValue $asset 'link_origin' '') -eq 'reviewed' -or $wasReturned
    if ($wasReturned) { Set-VisionValue $asset 'link_origin' 'reviewed' }
    $asset.ai_category = $category
    $asset.analysis_result = [string](Get-VisionValue $Result 'description' '')
    $asset.visual_evidence = [string](Get-VisionValue $Result 'visualEvidence' '')
    $asset.confidence = $confidence
    $asset.recognition_seconds = [double](Get-VisionValue $Result 'seconds' 0)
    $asset.vision_status = if ($FromCache) { '已复用缓存' } else { '识别成功' }
    $asset.vision_error_code = ''; $asset.vision_error_message = ''
    $asset.updated_at = (Get-Date).ToString('o')
    if (-not $keepDecision) {
        $asset.asset_type = if ($category -in @('人物','场景','道具') -and $confidence -ge .75) { $category } else { '待确认' }
        $asset.suggested_name = $name
        Set-VisionValue $asset 'vision_review_baseline' ([PSCustomObject]@{
            category = $category
            name = $name
            confidence = $confidence
            source = if ($FromCache) { '缓存' } else { '新推理' }
        })
        $asset.match_status = if ($asset.asset_type -eq '待确认') { '待确认' } else { '待人工确认' }
        $suggestion = Find-WpfVisionEntitySuggestion $State $asset $category $name
        $asset.linked_entity_type = $suggestion.Type
        $asset.linked_entity_id = $suggestion.Id
        Set-VisionValue $asset 'link_origin' $(if ($suggestion.Id) { 'suggested' } else { '' })
    }
    if (-not $FromCache) {
        $recipe = Get-LocalVisionRecipe
        $model = Get-VisionValue $Result 'model' $recipe.Model
        $key = Get-VisionValue $Result 'cache_key' $(if ($model -eq $recipe.Model) { $recipe.CacheKey } else { '' })
        if ($key) {
            $cache = [PSCustomObject]@{
                fingerprint=$asset.fingerprint; content_sha256=$asset.content_sha256; model=$model; cache_key=$key
                category=$category; suggestedName=$name; description=$asset.analysis_result; visualEvidence=$asset.visual_evidence
                confidence=$confidence; seconds=$asset.recognition_seconds; status='有效'; created_at=$asset.updated_at
            }
            $State.vision_cache = @($State.vision_cache | Where-Object {
                $_.fingerprint -ne $asset.fingerprint -or (Get-VisionValue $_ 'cache_key' '') -ne $key
            }) + @($cache)
        }
    }
    return $asset
}

function Set-WpfVisionFailure {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$AssetId,[Parameter(Mandatory)][string]$Message)
    $asset=@($State.assets|Where-Object asset_id -eq $AssetId|Select-Object -First 1)[0];$code='SERVICE';if($Message-match'VISION_TIMEOUT'){$code='TIMEOUT'}elseif($Message-match'VISION_EMPTY'){$code='EMPTY'}elseif($Message-match'VISION_JSON'){$code='JSON'}elseif($Message-match'图片不存在'){$code='MISSING'};$asset.vision_status='失败';$asset.match_status='识别失败';$asset.vision_error_code=$code;$asset.vision_error_message=$Message;$asset.updated_at=(Get-Date).ToString('o');return $asset
}

function Confirm-WpfVisionAsset {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$AssetId,[ValidateSet('人物','场景','道具','待确认')][string]$Category,[string]$SuggestedName,[ValidateSet('人物','场景','道具','未关联')][string]$EntityType='未关联',[string]$EntityId='',[switch]$Batch)
    $asset=@($State.assets|Where-Object asset_id -eq $AssetId|Select-Object -First 1);if(-not$asset.Count){throw '找不到素材。'};$asset=$asset[0];if($asset.vision_status-eq'失败'-or-not(Test-Path -LiteralPath $asset.file_path -PathType Leaf)){throw '失败或缺失素材不能确认。'}
    $priorOrigin = Get-VisionValue $asset 'link_origin' ''
    Set-UnifiedAssetLink $State $AssetId $EntityType $EntityId|Out-Null
    $origin = if (-not $Batch) { 'reviewed' } elseif ($priorOrigin -eq 'reviewed') { 'reviewed' } elseif ($EntityId) { 'suggested' } else { '' }
    Set-VisionValue $asset 'link_origin' $origin
    $asset.asset_type=$Category;$asset.suggested_name=$SuggestedName;$asset.confirmation_status=$(if($Category-eq'待确认'){'未确认'}else{'已确认'});$asset.match_status=$(if($Category-eq'待确认'){'待确认'}else{'已确认'});$asset.updated_at=(Get-Date).ToString('o');return $asset
}

function Get-WpfBatchSourceIssue {
    param($Asset)
    $path = [string](Get-VisionValue $Asset 'file_path' '')
    if ([string]::IsNullOrWhiteSpace($path)) { return '文件缺失' }
    try {
        if (-not [IO.Path]::IsPathRooted($path)) { $path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($path) }
        $file = [IO.FileInfo]::new($path)
        if (-not $file.Exists) { return '文件缺失' }
        $changed = '源图已变更，请重新识别'
        $fingerprint = [string](Get-VisionValue $Asset 'fingerprint' '')
        if ($fingerprint -match '^([0-9]+)\|([0-9]+)\|') {
            if ($Matches[1] -ne [string]$file.Length -or $Matches[2] -ne [string]$file.LastWriteTimeUtc.Ticks) { return $changed }
            return
        }
        # Older records may have only file metadata, or none at all.
        $size = Get-VisionValue $Asset 'file_size' 0
        if ($size -gt 0 -and $size -ne $file.Length) { return $changed }
        $modified = Get-VisionValue $Asset 'modified_at' $null
        if ($modified) {
            if ($modified -is [DateTime]) { $time = $modified }
            else {
                $time = [DateTime]::MinValue
                if (-not [DateTime]::TryParse($modified, [Globalization.CultureInfo]::InvariantCulture,
                    [Globalization.DateTimeStyles]::RoundtripKind, [ref]$time)) { return '文件时间无效，请重新扫描' }
            }
            if ($time.ToUniversalTime().Ticks -ne $file.LastWriteTimeUtc.Ticks) { return $changed }
        }
    } catch { return '源文件不可访问' }
}

function Get-WpfVisionBatchConfirmPlan {
    param([Parameter(Mandatory)]$State)
    $eligible=[Collections.Generic.List[object]]::new();$excluded=[Collections.Generic.List[object]]::new()
    foreach($asset in @($State.assets)) {
        $reason='';$type=[string](Get-VisionValue $asset 'linked_entity_type' '未关联');$id=[string](Get-VisionValue $asset 'linked_entity_id' '')
        $category=[string](Get-VisionValue $asset 'ai_category' '')
        $confidence=0.0;$validConfidence=[double]::TryParse([string](Get-VisionValue $asset 'confidence' 0),[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$confidence)
        if((Get-VisionValue $asset 'confirmation_status' '')-eq'已确认'){$reason='已经确认'}
        elseif((Get-VisionValue $asset 'vision_status' '')-notin@('识别成功','已复用缓存')-or(Get-VisionValue $asset 'vision_error_code' '')){$reason='未识别或识别异常'}
        elseif(($fileIssue = Get-WpfBatchSourceIssue $asset)){$reason=$fileIssue}
        elseif(-not($validConfidence-and$confidence-ge.75-and$confidence-le1)){$reason='低置信度或置信度无效'}
        elseif($category-notin@('人物','场景','道具')){$reason='AI无法确定分类'}
        elseif((Get-VisionValue $asset 'asset_type' '')-ne$category){$reason='人工修改或退回待确认'}
        elseif(Get-VisionValue $asset 'duplicate_of_asset_id' ''){$reason='重复图片需核对'}
        elseif((Get-VisionValue $asset 'match_status' '')-match'冲突|文件缺失|失败'){$reason='存在冲突或异常'}
        elseif($type-eq'未关联'-and-not$id){ }
        elseif($type-notin@('人物','场景','道具')-or-not$id){$reason='关联信息不完整'}
        else {
            $exists=$(if($type-eq'人物'){@($State.characters|Where-Object character_id -eq $id).Count}elseif($type-eq'场景'){@($State.scenes|Where-Object scene_id -eq $id).Count}else{@($State.props|Where-Object prop_id -eq $id).Count})
            if(-not$exists-or$type-ne$category){$reason='关联目标失效或分类冲突'}
        }
        if($reason){$excluded.Add([PSCustomObject]@{AssetId=$asset.asset_id;FileName=$asset.file_name;Reason=$reason})}else{$eligible.Add($asset)}
    }
    [PSCustomObject]@{Eligible=@($eligible);Excluded=@($excluded);Unlinked=@($eligible|Where-Object linked_entity_type -eq '未关联').Count}
}

function Confirm-WpfVisionBatch {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][AllowEmptyCollection()][string[]]$AssetIds)
    # Recheck after the preview; do not approve items that have become unsafe.
    $plan=Get-WpfVisionBatchConfirmPlan $State
    $confirmed=[Collections.Generic.List[string]]::new();$failed=[Collections.Generic.List[object]]::new()
    foreach($id in @($AssetIds|Sort-Object -Unique)) {
        $asset=@($plan.Eligible|Where-Object asset_id -eq $id|Select-Object -First 1)
        if(-not$asset.Count){$failed.Add([PSCustomObject]@{AssetId=$id;Reason='确认条件已变化，请重新检查'});continue}
        $asset=$asset[0]
        try {Confirm-WpfVisionAsset $State $id $asset.ai_category $asset.suggested_name $asset.linked_entity_type $asset.linked_entity_id -Batch|Out-Null;$confirmed.Add($id)}
        catch {$failed.Add([PSCustomObject]@{AssetId=$id;Reason=$_.Exception.Message})}
    }
    [PSCustomObject]@{Confirmed=@($confirmed);Failed=@($failed)}
}

function Get-WpfVisionBatchSummary {
    param([Parameter(Mandatory)]$State)
    $items=@($State.assets);$recognized=@($items|Where-Object{$_.vision_status-in@('识别成功','已复用缓存')});$measure=$recognized|Measure-Object recognition_seconds -Sum;$seconds=$(if($null-ne$measure){[double]$measure.Sum}else{0.0});$scanSkipped=@();if($null-ne$State.PSObject.Properties['asset_organizer']-and$null-ne$State.asset_organizer.PSObject.Properties['skipped_files']){$scanSkipped=@($State.asset_organizer.skipped_files)}
    [PSCustomObject]@{Total=$items.Count+$scanSkipped.Count;Success=$recognized.Count;Pending=@($items|Where-Object{$_.match_status-in@('待确认','待人工确认')}).Count;Failed=@($items|Where-Object{$_.vision_status-eq'失败'}).Count;Skipped=@($items|Where-Object{$_.vision_status-eq'跳过'}).Count+$scanSkipped.Count;Unrecognized=@($items|Where-Object{$_.vision_status-eq'未识别'}).Count;ElapsedSeconds=$seconds;AverageSeconds=$(if($recognized.Count){[math]::Round($seconds/$recognized.Count,2)}else{0})}
}

function New-WpfVisionCopyPlan {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$OutputRoot)
    $sources=@($State.assets|ForEach-Object{Split-Path -Parent ([string]$_.file_path)}|Where-Object{$_}|Sort-Object -Unique);$out=[IO.Path]::GetFullPath($OutputRoot).TrimEnd('\')
    foreach($source in $sources){$src=[IO.Path]::GetFullPath($source).TrimEnd('\');if($out.Equals($src,[StringComparison]::OrdinalIgnoreCase)-or$out.StartsWith($src+'\',[StringComparison]::OrdinalIgnoreCase)){throw '整理输出目录不能等于来源目录或位于来源目录内部。'}}
    $items=[Collections.Generic.List[object]]::new();$counters=@{人物=0;场景=0;道具=0;待确认=0}
    foreach ($asset in @($State.assets)) {
        $confirmed = $asset.confirmation_status -eq '已确认' -and $asset.asset_type -in @('人物','场景','道具')
        $category = if ($confirmed) { $asset.asset_type } else { '待确认' }
        $counters[$category]++
        $safe = ([string]$asset.suggested_name -replace '[<>:"/\\|?*]','_').Trim()
        if (-not $safe) { $safe = [IO.Path]::GetFileNameWithoutExtension($asset.file_name) }
        $target = '{0:D3}_{1}{2}' -f $counters[$category],$safe,[IO.Path]::GetExtension($asset.file_name).ToLowerInvariant()
        $entity = if ($asset.linked_entity_id) { "$($asset.linked_entity_type):$($asset.linked_entity_id)" } else { '' }
        $skip = if (-not (Test-Path -LiteralPath $asset.file_path -PathType Leaf)) { '文件缺失' }
            elseif ($asset.vision_status -eq '失败') { '识别失败，未复制' } else { '' }
        $baseline = Get-VisionValue $asset 'vision_review_baseline'
        $finalName = if ($confirmed) { ([string]$asset.suggested_name).Trim() }
        $change = if ($confirmed -and $baseline) {
            $categoryChanged = $baseline.category -ne $asset.asset_type
            $nameChanged = ([string]$baseline.name).Trim() -cne $finalName
            if ($categoryChanged -and $nameChanged) { '改类及改名' }
            elseif ($categoryChanged) { '改类' }
            elseif ($nameChanged) { '改名' }
            else { '未改' }
        }
        $items.Add([PSCustomObject]@{
            sourcePath=$asset.file_path; sourceName=$asset.file_name; targetName=$target; targetRelative=Join-Path $category $target
            category=$category; modelCategory=$asset.ai_category; humanCategory=$asset.asset_type; linkedEntity=$entity
            confidence=$asset.confidence; seconds=$asset.recognition_seconds; assetId=$asset.asset_id
            confirmation=$asset.confirmation_status; skipReason=$skip
            reviewModelCategory=(Get-VisionValue $baseline 'category'); reviewModelName=(Get-VisionValue $baseline 'name')
            reviewModelConfidence=(Get-VisionValue $baseline 'confidence'); reviewModelSource=(Get-VisionValue $baseline 'source')
            reviewFinalName=$finalName; reviewChange=$change
        })
    }
    $skipIndex=0
    foreach ($skipped in @($State.asset_organizer.skipped_files)) {
        $skipIndex++
        $sourcePath = [string](Get-VisionValue $skipped 'path' '')
        $reason = [string](Get-VisionValue $skipped 'reason' '扫描跳过')
        $items.Add([PSCustomObject]@{
            sourcePath=$sourcePath; sourceName=[IO.Path]::GetFileName($sourcePath); targetName=''
            targetRelative=Join-Path '待确认' ('扫描跳过_{0:D3}.txt' -f $skipIndex)
            category='待确认'; modelCategory=''; humanCategory=''; linkedEntity=''; confidence=0; seconds=0; assetId=''
            confirmation='未处理'; skipReason="扫描跳过：$reason"
            reviewModelCategory=$null; reviewModelName=$null; reviewModelConfidence=$null; reviewModelSource=$null
            reviewFinalName=$null; reviewChange=$null
        })
    }
    [PSCustomObject]@{schemaVersion='1.1';projectName=$State.project_name;episode=$State.episode_hint;createdAt=(Get-Date).ToString('o');sourceFolders=$sources;items=@($items);roles=@();coverage=(Get-AssetImageCoverage $State);summary=(Get-WpfVisionBatchSummary $State)}
}

Export-ModuleMember -Function Get-WpfVisionScanPaths,Get-WpfVisionMediaPage,Reset-WpfVisionMediaScroll,Get-WpfVisionFileRecord,Register-WpfVisionAssets,Update-WpfVisionFileRecord,Update-WpfVisionDuplicateLinks,Invoke-WpfVisionAssetWorker,Get-WpfVisionCachedResult,Find-WpfVisionEntitySuggestion,Set-WpfVisionResult,Set-WpfVisionFailure,Confirm-WpfVisionAsset,Get-WpfVisionBatchConfirmPlan,Confirm-WpfVisionBatch,Get-WpfVisionBatchSummary,New-WpfVisionCopyPlan
