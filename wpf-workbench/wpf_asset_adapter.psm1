Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'script_identity_evidence.psm1') -Scope Local

function Get-WpfValue { param($Object,[string]$Name,$Default=$null); if($null-ne$Object-and$null-ne$Object.PSObject.Properties[$Name]){return $Object.$Name};return $Default }
function Set-WpfValue { param($Object,[string]$Name,$Value);$Object|Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force }
function Split-WpfNames { param([string]$Text);return @($Text-split'[、，,；;]'|ForEach-Object{$_.Trim()}|Where-Object{$_}|Select-Object -Unique) }

function New-WpfEvidenceRow {
    param([string]$Heading,$Fact,$Sources,[string]$SceneId)
    $lines = @(Get-WpfValue $Fact 'source_evidence' @() | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $quote = $lines -join [Environment]::NewLine
    $stale = $false
    if ($lines.Count) {
        if (-not $SceneId) { $SceneId = [string](Get-WpfValue $Fact 'scene_id' '') }
        if ($Sources.Count -eq 1 -and $Sources.ContainsKey('未识别场次')) { $SceneId = '未识别场次' }
        $sceneLines = $Sources[$SceneId]
        $stale = -not $sceneLines -or @($lines | Where-Object { -not $sceneLines.Contains([string]$_) }).Count -gt 0
    }
    if ($stale) {
        $Heading = "旧分析 · $Heading"
        $quote = '原文已更改，请重新分析核对。'
    } elseif ($null -ne $Fact -and -not $lines.Count) { $quote = '缺少剧本原句，待核对。' }
    [pscustomobject]@{ Heading=$Heading; Quote=$quote; Stale=$stale }
}

function Get-WpfCharacterEvidenceView {
    param($Character,[string]$Identity,[AllowEmptyCollection()][string[]]$Aliases,[string]$OriginalText)
    $facts = @(Get-WpfValue $Character 'identity_evidence' @())
    $origin = Get-WpfValue $Character 'identity_origin' ''
    $manual = $origin -eq 'manual' -or $Identity -cne [string](Get-WpfValue $Character 'identity' '')
    $legacy = [string](Get-WpfValue $Character 'legacy_identity' '')
    $sources = Get-ScriptEvidenceLineMap -Text $OriginalText
    $identityRows = @(
        if ($manual) {
            $label = if ($Identity) { "人工填写 · $Identity" } else { '身份已由人工清空' }
            New-WpfEvidenceRow $label
        } elseif ($Identity -and -not @($facts | Where-Object { $_.value -ceq $Identity }).Count -and $origin -ne 'script') {
            New-WpfEvidenceRow "此前记录（未核实） · $Identity"
        }
        foreach ($fact in $facts) {
            if ($fact -and $fact.value) { New-WpfEvidenceRow "原文身份 · $($fact.value) · $($fact.scene_id)" $fact $sources }
        }
        if ($legacy -and $legacy -cne $Identity) { New-WpfEvidenceRow "此前记录（未核实） · $legacy" }
        if (-not $facts.Count) { New-WpfEvidenceRow '当前剧本没有已核实的身份原句。' }
    )
    $records = @(Get-WpfValue $Character 'script_aliases' @())
    $candidates = @(Get-WpfValue $Character 'alias_candidates' @())
    $declined = @(Get-WpfValue $Character 'declined_script_aliases' @())
    $aliasRows = @(
        foreach ($name in $Aliases) {
            $explicit = @($records | Where-Object { $_.name -eq $name })
            $inferred = @($candidates | Where-Object { $_.name -eq $name })
            if ($explicit.Count) {
                foreach ($entry in $explicit) { New-WpfEvidenceRow "别名 · $name · $($entry.scene_id)" $entry $sources }
            } elseif ($inferred.Count) {
                foreach ($entry in $inferred) { New-WpfEvidenceRow "已采用称呼 · $name · $($entry.scene_id)" $entry $sources }
            } else { New-WpfEvidenceRow "已录入 · $name（未附原句）" }
        }
        foreach ($entry in $candidates) {
            if ($entry -and $entry.name -notin $Aliases -and $entry.name -notin $declined) {
                New-WpfEvidenceRow "候选称呼 · $($entry.name) · $($entry.scene_id)" $entry $sources
            }
        }
    )
    if (-not $aliasRows.Count) { $aliasRows = @(New-WpfEvidenceRow '暂无别名或称呼依据。') }
    [pscustomobject]@{Identities=$identityRows; Aliases=$aliasRows}
}

function Get-WpfSceneCastView {
    param($Scene,[string]$OriginalText)
    $cast = @(Get-WpfValue $Scene 'cast_evidence' @())
    $sceneId = [string](Get-WpfValue $Scene 'legacy_scene_id' '')
    if (-not $sceneId) { $sceneId = [string](Get-WpfValue $Scene 'scene_id' '') }
    if ($sceneId -match '^EP(\d+)-SC(\d+)$') { $sceneId = '{0}-{1}' -f [int]$Matches[1],[int]$Matches[2] }
    $sources = Get-ScriptEvidenceLineMap -Text $OriginalText
    $kinds = @('出镜','仅画外音','仅被提及','待核对')
    $counts = foreach ($kind in $kinds) {
        $group = @($cast | Where-Object { $_.kind -eq $kind })
        if ($kind -ne '待核对' -or $group.Count) { "$kind $($group.Count)" }
    }
    $rows = @(foreach ($kind in $kinds) {
        foreach ($entry in @($cast | Where-Object { $_.kind -eq $kind })) {
            New-WpfEvidenceRow "$kind · $($entry.name)" $entry $sources $sceneId
        }
    })
    $summary = if ($rows.Count) { $counts -join ' · ' } else { '当前没有人物出场依据。可在剧本分析中更新本场。' }
    if (@($rows | Where-Object { $_.Stale }).Count) { $summary = "上次分析 · $summary" }
    [pscustomobject]@{Summary=$summary; Rows=$rows}
}

function Get-WpfEntityReferences {
    param([Parameter(Mandatory)]$State,[ValidateSet('人物','场景','道具')][string]$Type,[Parameter(Mandatory)][string]$Id)
    $idField=switch($Type){'人物'{'character_ids'}'场景'{'scene_id'}'道具'{'prop_ids'}}
    $shots=@($State.storyboard.shots|Where-Object{if($idField-eq'scene_id'){[string]$_.scene_id-eq$Id}else{@($_.$idField)-contains$Id}})
    $assets=@($State.assets|Where-Object{[string]$_.linked_entity_type-eq$Type-and[string]$_.linked_entity_id-eq$Id})
    [PSCustomObject]@{Shots=$shots;Assets=$assets;ShotCount=$shots.Count;AssetCount=$assets.Count}
}

function Add-WpfUnifiedEntity {
    param([Parameter(Mandatory)]$State,[ValidateSet('人物','场景','道具')][string]$Type,[string]$Name='新记录')
    $now=(Get-Date).ToString('o')
    switch($Type){
        '人物'{$item=New-UnifiedCharacter (New-StableUnifiedId 'CHAR') $Name @() '待确认';$State.characters=@($State.characters)+@($item)}
        '场景'{$item=New-UnifiedScene (New-StableUnifiedId 'SCENE') $Name '' '' '' '';$item.status='待确认';$State.scenes=@($State.scenes)+@($item)}
        '道具'{$item=New-UnifiedProp (New-StableUnifiedId 'PROP') $Name @();$item.status='待确认';$State.props=@($State.props)+@($item)}
    }
    $item.updated_at=$now;return $item
}

function Update-WpfUnifiedEntity {
    param([Parameter(Mandatory)]$State,[ValidateSet('人物','场景','道具')][string]$Type,[Parameter(Mandatory)][string]$Id,[Parameter(Mandatory)][hashtable]$Fields)
    $idField=switch($Type){'人物'{'character_id'}'场景'{'scene_id'}'道具'{'prop_id'}}
    $collection=switch($Type){'人物'{$State.characters}'场景'{$State.scenes}'道具'{$State.props}}
    $item=@($collection|Where-Object{[string]$_.$idField-eq$Id}|Select-Object -First 1)
    if(-not$item.Count){throw "$Type 记录不存在：$Id"}
    $before=$item[0]|ConvertTo-Json -Depth 20
    if ($Type -eq '人物' -and $Fields.ContainsKey('identity') -and [string]$Fields.identity -cne [string](Get-WpfValue $item[0] 'identity' '')) {
        Set-WpfValue $item[0] 'identity_origin' 'manual'
    }
    foreach($key in $Fields.Keys){Set-WpfValue $item[0] $key $Fields[$key]}
    $item[0].updated_at=(Get-Date).ToString('o')
    if($before-ne($item[0]|ConvertTo-Json -Depth 20)){$dependencyType=switch($Type){'人物'{'Character'}'场景'{'Scene'}'道具'{'Prop'}};Set-DependentPromptsStale -State $State -EntityType $dependencyType -EntityId $Id -Reason "$Type 设定已修改"|Out-Null}
    return $item[0]
}

function Import-WpfAssetFiles {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string[]]$Paths,[Parameter(Mandatory)][string]$ProjectRoot)
    $now=(Get-Date).ToString('o');$added=[Collections.Generic.List[object]]::new()
    foreach($path in @($Paths|Select-Object -Unique)){
        if(-not(Test-Path -LiteralPath $path -PathType Leaf)){continue}
        $existing=@($State.assets|Where-Object{[string]$_.file_path-eq$path}|Select-Object -First 1);if($existing.Count){$added.Add($existing[0]);continue}
        $relative='';try{$root=[IO.Path]::GetFullPath($ProjectRoot).TrimEnd('\');$full=[IO.Path]::GetFullPath($path);if($full.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase)){$relative=$full.Substring($root.Length+1)}}catch{}
        $item=[PSCustomObject]@{asset_id=New-StableUnifiedId 'ASSET' ($State.project_id+'|'+$path.ToLowerInvariant());asset_type='未确认';file_name=[IO.Path]::GetFileName($path);file_path=$path;relative_path=$relative;analysis_result='';confidence=0;linked_entity_type='未关联';linked_entity_id='';match_status='待确认';source='用户导入';created_at=$now;updated_at=$now}
        $State.assets=@($State.assets)+@($item);$added.Add($item)
    }
    return @($added)
}

function Get-WpfUnlockedThumbnail {
    param([Parameter(Mandatory)][string]$Path,[int]$DecodeWidth=560)
    if(-not(Test-Path -LiteralPath $Path -PathType Leaf)){return $null}
    $stream=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
    try{$bitmap=New-Object Windows.Media.Imaging.BitmapImage;$bitmap.BeginInit();$bitmap.CacheOption=[Windows.Media.Imaging.BitmapCacheOption]::OnLoad;$bitmap.DecodePixelWidth=$DecodeWidth;$bitmap.StreamSource=$stream;$bitmap.EndInit();$bitmap.Freeze();return $bitmap}catch{return $null}finally{$stream.Dispose()}
}

function New-WpfMediaViewItem {
    param([Parameter(Mandatory)]$Asset,[int]$DecodeWidth=96)
    if(-not('AIManga.Wpf.MediaViewItem'-as[type])){
        # WPF cannot convert a PSCustomObject's PSObject-wrapped bitmap to
        # ImageSource. A typed presentation row keeps the actual CLR bitmap.
        Add-Type -ReferencedAssemblies @([Windows.Media.ImageSource].Assembly.Location,[Windows.DependencyObject].Assembly.Location) -TypeDefinition @'
namespace AIManga.Wpf {
    public sealed class MediaViewItem {
        public string AssetId { get; set; }
        public string FileName { get; set; }
        public string Detail { get; set; }
        public string Badge { get; set; }
        public System.Windows.Media.ImageSource Thumbnail { get; set; }
    }
}
'@
    }
    $row=New-Object AIManga.Wpf.MediaViewItem
    $row.AssetId=[string]$Asset.asset_id;$row.FileName=[string]$Asset.file_name
    $row.Detail="$($Asset.vision_status) · $($Asset.asset_type) · $([math]::Round([double]$Asset.confidence*100))%"
    $row.Badge=$(if($Asset.duplicate_of_asset_id){'重复'}elseif($Asset.confirmation_status-eq'已确认'){'已确认'}else{[string]$Asset.match_status})
    $row.Thumbnail=Get-WpfUnlockedThumbnail ([string]$Asset.file_path) $DecodeWidth
    return $row
}

function Get-WpfUnifiedIssues {param([Parameter(Mandatory)]$State);$State.validation_issues=@(Test-UnifiedProjectState -State $State);return @($State.validation_issues)}
function Confirm-WpfAssetSetup {param([Parameter(Mandatory)]$State);foreach($item in @($State.characters)+@($State.scenes)+@($State.props)){if([string]$item.status-ne'已确认'){$item.status='已确认';$item.updated_at=(Get-Date).ToString('o')}};$State.current_step=[math]::Max(2,[int]$State.current_step);return @(Get-WpfUnifiedIssues $State)}

Export-ModuleMember -Function Get-WpfCharacterEvidenceView,Get-WpfSceneCastView,Split-WpfNames,Get-WpfEntityReferences,Add-WpfUnifiedEntity,Update-WpfUnifiedEntity,Import-WpfAssetFiles,Get-WpfUnlockedThumbnail,New-WpfMediaViewItem,Get-WpfUnifiedIssues,Confirm-WpfAssetSetup
