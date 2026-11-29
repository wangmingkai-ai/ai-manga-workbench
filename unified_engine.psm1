Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
# Background copy verification needs the same script functions as the UI host.
Import-Module (Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Utility\Microsoft.PowerShell.Utility.psd1') -ErrorAction Stop

Import-Module (Join-Path $PSScriptRoot 'asset_coverage.psm1') -DisableNameChecking

function New-UnifiedPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$StoryAnalysis,
        [Parameter(Mandatory)][object[]]$VisionResults,
        [Parameter(Mandatory)][string]$SourceFolder,
        [Parameter(Mandatory)][string]$ProjectName
    )
    $items=[System.Collections.Generic.List[object]]::new()
    foreach($r in $VisionResults){
        $category=if($r.confidence -ge 0.75 -and $r.category -in @('人物','场景','道具')){$r.category}else{'待确认'}
        $matchedRoles=@()
        if($category -eq '人物'){
            $stem=[IO.Path]::GetFileNameWithoutExtension($r.fileName) -replace '^\d{3,4}_',''
            $matchedRoles=@($StoryAnalysis.roles|Where-Object {$stem.Contains($_.role)}|ForEach-Object role)
        }
        $items.Add([PSCustomObject]@{
            sourcePath=$r.fullPath; sourceName=$r.fileName; category=$category
            modelCategory=$r.category; description=$r.description; visualEvidence=$r.visualEvidence
            confidence=$r.confidence; matchedRole=($matchedRoles -join '、')
            roleStatus=if($category -ne '人物'){'不适用'}elseif($matchedRoles.Count){'文件名确认'}else{'待人工匹配'}
            targetName=''; targetRelative=''; seconds=$r.seconds; needsReview=($category -eq '待确认' -or ($category -eq '人物' -and $matchedRoles.Count -eq 0))
        })
    }
    foreach($category in @('人物','场景','道具','待确认')){
        $group=@($items|Where-Object category -eq $category|Sort-Object sourceName)
        for($i=0;$i-lt $group.Count;$i++){
            $base=[IO.Path]::GetFileNameWithoutExtension($group[$i].sourceName) -replace '^\d{3,4}_',''
            $ext=[IO.Path]::GetExtension($group[$i].sourceName).ToLowerInvariant()
            $safe=($base -replace '[<>:"/\\|?*]','_').Trim()
            $target=('{0:D3}_{1}{2}' -f ($i+1),$safe,$ext)
            $group[$i].targetName=$target;$group[$i].targetRelative=Join-Path $category $target
        }
    }
    $roleRows=@(foreach($role in $StoryAnalysis.roles){
        $found=@($items | Where-Object {
            $_.category -eq '人物' -and
            (@($_.matchedRole -split '、') -contains $role.role)
        })
        if($found.Count){$availability='杂乱文件夹中已找到';$action='可直接整理';$evidence=($found.sourceName -join '；')}
        elseif($role.existingFiles){$availability='参考图库中可补入';$action='确认后从参考库复制';$evidence=$role.existingFiles}
        elseif($role.status -eq '非人物视觉元素'){$availability='非人物元素';$action='按界面/特效处理';$evidence=''}
        else{$availability='未找到专属图片';$action='判断是否需要生图';$evidence=''}
        [PSCustomObject]@{role=$role.role;scenes=$role.scenes;availability=$availability;evidence=$evidence;action=$action;decision=$role.decision;note=$role.aliasNote}
    })
    [PSCustomObject]@{
        schemaVersion='1.0';projectName=$ProjectName;episode=$StoryAnalysis.episode;episodeTitle=$StoryAnalysis.episodeTitle
        sourceFolder=$SourceFolder;referenceRoot=$StoryAnalysis.referenceRoot;createdAt=(Get-Date).ToString('o')
        sceneCount=$StoryAnalysis.sceneCount;requiredRoleCount=$roleRows.Count;imageCount=$items.Count
        personCount=@($items|Where-Object category -eq '人物').Count;sceneImageCount=@($items|Where-Object category -eq '场景').Count
        propCount=@($items|Where-Object category -eq '道具').Count;pendingCount=@($items|Where-Object category -eq '待确认').Count
        unknownPersonCount=@($items|Where-Object {$_.category -eq '人物' -and $_.roleStatus -eq '待人工匹配'}).Count
        missingRoleCount=@($roleRows|Where-Object availability -eq '未找到专属图片').Count
        items=@($items);roles=@($roleRows);story=$StoryAnalysis
    }
}

function Invoke-UnifiedCopy {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Plan,[Parameter(Mandatory)][string]$OutputRoot,[string]$CancelSignalPath='')
    if(-not(Test-Path -LiteralPath $OutputRoot)){New-Item -ItemType Directory -Path $OutputRoot -Force|Out-Null}
    $safeProject=($Plan.projectName -replace '[<>:"/\\|?*]','_').Trim()
    $folderName='{0}_{1}_{2}' -f $safeProject,$Plan.episode,(Get-Date -Format 'yyyyMMdd_HHmmss')
    $resultRoot=Join-Path $OutputRoot $folderName
    if(Test-Path -LiteralPath $resultRoot){throw "结果目录已存在：$resultRoot"}
    foreach($dir in @($resultRoot,(Join-Path $resultRoot '人物'),(Join-Path $resultRoot '场景'),(Join-Path $resultRoot '道具'),(Join-Path $resultRoot '待确认'),(Join-Path $resultRoot '报告'))){New-Item -ItemType Directory -Path $dir -Force|Out-Null}
    $records=[System.Collections.Generic.List[object]]::new();$cancelled=$false
    foreach($item in $Plan.items){
        if($CancelSignalPath-and(Test-Path -LiteralPath $CancelSignalPath -PathType Leaf)){$cancelled=$true;break}
        $dest=Join-Path $resultRoot $item.targetRelative
        $status='成功';$verified=$false;$hash='';$failure=''
        try{
            if($item.PSObject.Properties['skipReason']-and$item.skipReason){$status='跳过';$failure=[string]$item.skipReason;throw '__SKIP__'}
            if(Test-Path -LiteralPath $dest){throw "目标文件已存在，不会覆盖：$dest"}
            Copy-Item -LiteralPath $item.sourcePath -Destination $dest
            $srcHash=(Get-FileHash -LiteralPath $item.sourcePath -Algorithm SHA256).Hash;$hash=(Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash
            if($srcHash-ne$hash){throw "复制校验失败：$($item.sourceName)"};$verified=$true
        }catch{if($_.Exception.Message-ne'__SKIP__'){$status='失败';$failure=$_.Exception.Message}}
        $records.Add([PSCustomObject]@{asset_id=$(if($item.PSObject.Properties['assetId']){$item.assetId}else{''});original_file=$item.sourcePath;target_file=$dest;ai_category=$(if($item.PSObject.Properties['modelCategory']){$item.modelCategory}else{$item.category});human_category=$(if($item.PSObject.Properties['humanCategory']){$item.humanCategory}else{$item.category});linked_entity=$(if($item.PSObject.Properties['linkedEntity']){$item.linkedEntity}else{$item.matchedRole});confidence=$(if($item.PSObject.Properties['confidence']){$item.confidence}else{0});recognition_seconds=$(if($item.PSObject.Properties['seconds']){$item.seconds}else{0});copy_status=$status;checksum_verified=$verified;sha256=$hash;failure_reason=$failure})
    }
    $reportDir=Join-Path $resultRoot '报告'
    $Plan.items|Export-Csv -LiteralPath (Join-Path $reportDir '素材整理清单.csv') -NoTypeInformation -Encoding UTF8
    if ($Plan.PSObject.Properties['coverage'] -and $Plan.coverage) {
        Write-AssetImageCoverageReport $Plan.coverage $reportDir -IncludeLegacyRoleReport
    } else {
        $Plan.roles|Export-Csv -LiteralPath (Join-Path $reportDir '剧本角色缺图清单.csv') -NoTypeInformation -Encoding UTF8
    }
    $records|Export-Csv -LiteralPath (Join-Path $reportDir '复制校验日志.csv') -NoTypeInformation -Encoding UTF8
    [IO.File]::WriteAllText((Join-Path $reportDir '统一整理计划.json'),($Plan|ConvertTo-Json -Depth 12),(New-Object Text.UTF8Encoding($false)))
    $summary=[PSCustomObject]@{total=@($Plan.items).Count;success=@($records|Where-Object copy_status -eq '成功').Count;failed=@($records|Where-Object copy_status -eq '失败').Count;skipped=@($records|Where-Object copy_status -eq '跳过').Count;unprocessed=@($Plan.items).Count-$records.Count;cancelled=$cancelled;created_at=(Get-Date).ToString('o')}
    if ($Plan.PSObject.Properties['coverage'] -and $Plan.coverage) {
        $summary | Add-Member -NotePropertyName script_image_coverage -NotePropertyValue $Plan.coverage.summary
    }
    if (@($Plan.items | Where-Object { $null -ne $_.PSObject.Properties['reviewChange'] }).Count) {
        $compared = @($Plan.items | Where-Object reviewChange)
        $changed = @($compared | Where-Object reviewChange -ne '未改')
        $summary | Add-Member -NotePropertyName vision_review -NotePropertyValue ([PSCustomObject]@{
            compared = $compared.Count
            changed = $changed.Count
            changed_at_model_confidence_100 = @($changed | Where-Object reviewModelConfidence -eq 1).Count
            confirmed_without_baseline = @($Plan.items | Where-Object {
                $_.confirmation -eq '已确认' -and -not $_.reviewChange
            }).Count
            pending = @($Plan.items | Where-Object confirmation -eq '未确认').Count
        })
    }
    [IO.File]::WriteAllText((Join-Path $reportDir '整理报告摘要.json'),($summary|ConvertTo-Json -Depth 5),(New-Object Text.UTF8Encoding($false)))
    [PSCustomObject]@{resultRoot=$resultRoot;copiedCount=$summary.success;failedCount=$summary.failed;unprocessedCount=$summary.unprocessed;cancelled=$cancelled;reportDir=$reportDir;records=@($records);summary=$summary}
}

Export-ModuleMember -Function New-UnifiedPlan,Invoke-UnifiedCopy
