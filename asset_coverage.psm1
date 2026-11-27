# Coverage is a read-only view over the script entities and registered source images.
function Get-AssetImageCoverage {
    param([Parameter(Mandatory)]$State,[string]$ProjectRoot=$PSScriptRoot)
    $entities = [Collections.Generic.List[object]]::new()
    # Place types only nominate a scene for review. Match the most specific suffix in each location.
    $sceneKinds = @(
        @('库房','仓库','仓房'), @('超市','便利店','杂货铺','商铺','商店','店铺'),
        @('办公室','办公间'), @('寝室','宿舍'), @('走廊','长廊','过道'),
        @('病房','病室'), @('厨房','灶房'), @('客厅','起居室')
    )
    foreach ($group in @(
        @{Items=$State.characters; Kind='人物'; Key='character_id'; Name='canonical_name'},
        @{Items=$State.scenes; Kind='场景'; Key='scene_id'; Name='name'},
        @{Items=$State.props; Kind='道具'; Key='prop_id'; Name='name'}
    )) {
        foreach ($entry in $group.Items) {
            $name = [string]$entry.($group.Name)
            $terms = @($name) + @($entry.aliases)
            $placeHints = @()
            if ($group.Kind -eq '场景') {
                $locations = @(([string]$entry.location) -split '[·/／｜|]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
                if (-not $locations.Count) { $locations=@($name) }
                $terms += $locations
                foreach ($location in $locations) {
                    foreach ($names in $sceneKinds) {
                        if (@($names | Where-Object { $location.EndsWith($_) }).Count) { $placeHints += $names }
                    }
                }
            }
            $entities.Add([pscustomobject]@{
                type=$group.Kind; id=[string]$entry.($group.Key); name=$name
                terms=@($terms | ForEach-Object { if ($_){ $_.Trim() } } | Where-Object { $_.Length -ge 2 } | Select-Object -Unique)
                place_hints=$placeHints
                matches=[Collections.Generic.List[object]]::new()
            })
        }
    }

    $broken = [Collections.Generic.List[object]]::new()
    $unlinked = 0
    foreach ($asset in $State.assets) {
        $id = [string]$asset.asset_id
        $file = [string]$asset.file_name
        $path = [string]$asset.file_path
        if (-not $path) { $path = [string]$asset.relative_path }
        $exists = $false
        try {
            if ($path) {
                if (-not [IO.Path]::IsPathRooted($path)) { $path = Join-Path $ProjectRoot $path }
                $exists = [IO.File]::Exists($path)
            }
        } catch { $exists = $false }
        $fileIssue = if (-not $exists) { '源文件未找到或不可访问' } elseif ($asset.vision_error_code -eq 'DAMAGED_IMAGE') { '图片无法解码' }
        if ($fileIssue) {
            $broken.Add([pscustomobject]@{asset_id=$id; file=$file; path=$path; reason=$fileIssue})
            continue
        }
        $link = [string]$asset.linked_entity_id
        if (-not $link) { $unlinked++ }
        if ($asset.vision_status -eq '失败') { continue }
        $linkedType = [string]$asset.linked_entity_type
        $kind = [string]$asset.asset_type
        $confirmed = $asset.confirmation_status -eq '已确认'
        # Human names take precedence over the machine's label; category and entity identity are separate decisions.
        $words = [string]$asset.suggested_name + ' ' + [IO.Path]::GetFileNameWithoutExtension($file)
        foreach ($entity in $entities) {
            if ($link) {
                if ($entity.id -ne $link -or $entity.type -ne $linkedType) { continue }
                if ($kind -in @('人物','场景','道具') -and $kind -ne $entity.type) { continue }
                $isConfirmed = $confirmed -and $kind -eq $entity.type -and $asset.link_origin -ne 'suggested'
                $reason = if ($isConfirmed) { '已保存的确认关联' } else { '已有待核对关联' }
            } else {
                if ($asset.link_origin -eq 'reviewed') { continue }
                if ($kind -in @('人物','场景','道具') -and $kind -ne $entity.type) { continue }
                $term = foreach ($token in $entity.terms) {
                    if ($words.IndexOf($token,[StringComparison]::OrdinalIgnoreCase) -ge 0) { $token; break }
                }
                $reason = "名称含「$term」"
                if (-not $term -and $kind -eq $entity.type) {
                    $description = [string]$asset.analysis_result
                    $term = foreach ($token in $entity.terms) {
                        if ($description.IndexOf($token,[StringComparison]::OrdinalIgnoreCase) -ge 0) { $token; break }
                    }
                    $reason = "识别描述含「$term」"
                }
                if (-not $term -and $kind -eq '场景') {
                    $term = foreach ($place in $entity.place_hints) {
                        if ($words.IndexOf($place,[StringComparison]::OrdinalIgnoreCase) -ge 0) { $place; break }
                    }
                    $reason = "地点类型相近：$term，需核对是否同一场景"
                }
                if (-not $term) { continue }
                $isConfirmed = $false
            }
            $entity.matches.Add([pscustomobject]@{asset_id=$id; file=$file; confirmed=$isConfirmed; reason=$reason})
        }
    }
    $rows = foreach ($entity in $entities) {
        $all = $entity.matches.ToArray()
        $verified = @($all | Where-Object confirmed)
        $stateName = if ($verified.Count) { '已有确认图片' } elseif ($all.Count) { '有候选待核对' } else { '尚未找到图片' }
        [pscustomobject]@{type=$entity.type; id=$entity.id; name=$entity.name; status=$stateName; matches=$all}
    }
    $summary = [pscustomobject]@{
        confirmed=@($rows | Where-Object status -eq '已有确认图片').Count
        candidate=@($rows | Where-Object status -eq '有候选待核对').Count
        unmatched=@($rows | Where-Object status -eq '尚未找到图片').Count
        unavailable=$broken.Count; unlinked=$unlinked
    }
    [pscustomobject]@{rows=@($rows); unavailable=$broken.ToArray(); summary=$summary}
}

function Write-AssetCoverageTable {
    param([string]$Path,[string[]]$Columns,[AllowEmptyCollection()][object[]]$Rows)
    if ($Rows.Count) {
        $Rows | Select-Object -Property $Columns | Export-Csv -LiteralPath $Path -Encoding UTF8 -NoTypeInformation -ErrorAction Stop
    } else {
        # Even when there are no records, leave readable headers for the editor and for automation.
        [IO.File]::WriteAllText($Path,('"' + ($Columns -join '","') + '"' + [Environment]::NewLine),[Text.UTF8Encoding]::new($true))
    }
}

function Write-AssetImageCoverageReport {
    param([Parameter(Mandatory)]$Coverage,[Parameter(Mandatory)][string]$Directory,[switch]$IncludeLegacyRoleReport)
    $rows = @(foreach ($entity in $Coverage.rows) {
        $confirmed = @($entity.matches | Where-Object confirmed | ForEach-Object file)
        $candidates = @($entity.matches | Where-Object { -not $_.confirmed } | ForEach-Object file)
        [pscustomobject]@{类型=$entity.type;名称=$entity.name;实体ID=$entity.id;核对状态=$entity.status
            确认图片=$confirmed -join '、'; 候选图片=$candidates -join '、'
            依据=@($entity.matches | ForEach-Object { "$($_.file)（$($_.reason)）" }) -join '；'}
    })
    $columns = @('类型','名称','实体ID','核对状态','确认图片','候选图片','依据')
    Write-AssetCoverageTable (Join-Path $Directory '剧本配图核对.csv') $columns $rows
    $issues = @(foreach ($item in $Coverage.unavailable) {
        [pscustomobject]@{素材ID=$item.asset_id;文件=$item.file;路径=$item.path;原因=$item.reason}
    })
    Write-AssetCoverageTable (Join-Path $Directory '不可用图片.csv') @('素材ID','文件','路径','原因') $issues
    if ($IncludeLegacyRoleReport) {
        Write-AssetCoverageTable (Join-Path $Directory '剧本角色缺图清单.csv') $columns @($rows | Where-Object { $_.类型 -eq '人物' -and $_.核对状态 -ne '已有确认图片' })
    }
}

Export-ModuleMember -Function Get-AssetImageCoverage,Write-AssetImageCoverageReport
