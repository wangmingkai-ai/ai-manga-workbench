Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

function Test-UnifiedProperty {
    param($Object,[Parameter(Mandatory)][string]$Name)
    return ($null -ne $Object -and $null -ne $Object.PSObject.Properties[$Name])
}

function Get-UnifiedProperty {
    param($Object,[Parameter(Mandatory)][string]$Name,$Default=$null)
    if(Test-UnifiedProperty $Object $Name){return $Object.$Name}
    return $Default
}

function Set-UnifiedProperty {
    param($Object,[Parameter(Mandatory)][string]$Name,$Value)
    $Object|Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
}

function Get-NormalizedEntityName {
    param([string]$Name)
    if([string]::IsNullOrWhiteSpace($Name)){return ''}
    return (($Name.Trim().ToLowerInvariant()) -replace '[\s·•_\-—－（）()《》<>“”"''：:，,。.!！?？]','')
}

function New-StableUnifiedId {
    param([Parameter(Mandatory)][string]$Prefix,[string]$Seed='')
    if([string]::IsNullOrWhiteSpace($Seed)){return ($Prefix.ToUpperInvariant()+'-'+[guid]::NewGuid().ToString('N').Substring(0,12))}
    $sha=[Security.Cryptography.SHA256]::Create()
    try{$bytes=[Text.Encoding]::UTF8.GetBytes($Seed);$hash=$sha.ComputeHash($bytes);$hex=($hash|ForEach-Object{$_.ToString('x2')})-join''}finally{$sha.Dispose()}
    return ($Prefix.ToUpperInvariant()+'-'+$hex.Substring(0,12))
}

function Split-UnifiedNames {
    param($Value)
    $items=[System.Collections.Generic.List[string]]::new()
    foreach($entry in @($Value)){
        foreach($part in ([string]$entry -split '[、，,；;/]')){if($part.Trim()){$items.Add($part.Trim())}}
    }
    return @($items|Sort-Object -Unique)
}

function New-UnifiedScene {
    param([string]$SceneId,[string]$Name,[string]$Location,[string]$TimeOfDay,[string]$EnvironmentDescription,[string]$SourceText='')
    $now=(Get-Date).ToString('o')
    [PSCustomObject]@{scene_id=$SceneId;name=$Name;location=$Location;time_of_day=$TimeOfDay;environment_description=$EnvironmentDescription;source_text=$SourceText;status='已提取';created_at=$now;updated_at=$now}
}

function New-UnifiedCharacter {
    param([string]$CharacterId,[string]$CanonicalName,[string[]]$Aliases=@(),[string]$Status='已提取')
    $now=(Get-Date).ToString('o')
    [PSCustomObject]@{character_id=$CharacterId;canonical_name=$CanonicalName;aliases=@($Aliases);identity='';age_range='';gender='';appearance='';hairstyle='';clothing='';personality='';voice='';status=$Status;created_at=$now;updated_at=$now}
}

function New-UnifiedProp {
    param([string]$PropId,[string]$Name,[string[]]$Aliases=@())
    $now=(Get-Date).ToString('o')
    [PSCustomObject]@{prop_id=$PropId;name=$Name;aliases=@($Aliases);description='';owner_character_id='';importance='普通';status='已提取';created_at=$now;updated_at=$now}
}

function Find-UnifiedCharacter {
    param($State,[string]$Name)
    $key=Get-NormalizedEntityName $Name
    if(-not $key){return $null}
    foreach($character in @($State.characters)){
        if((Get-NormalizedEntityName ([string]$character.canonical_name)) -eq $key){return $character}
    }
    # An alias must not shadow a distinct person's canonical name.
    foreach($character in @($State.characters)){
        foreach($alias in @($character.aliases)){if((Get-NormalizedEntityName ([string]$alias)) -eq $key){return $character}}
    }
    return $null
}

function Find-UnifiedProp {
    param($State,[string]$Name)
    $key=Get-NormalizedEntityName $Name
    if(-not $key){return $null}
    foreach($prop in @($State.props)){
        if((Get-NormalizedEntityName ([string]$prop.name)) -eq $key){return $prop}
        foreach($alias in @($prop.aliases)){if((Get-NormalizedEntityName ([string]$alias)) -eq $key){return $prop}}
    }
    return $null
}

function Initialize-UnifiedProjectState {
    param([Parameter(Mandatory)]$State)
    $now=(Get-Date).ToString('o')
    foreach($name in @('scenes','characters','props','assets','vision_cache','prompts','production_rows','validation_issues')){
        if(-not(Test-UnifiedProperty $State $name)){Set-UnifiedProperty $State $name @()}else{$State.$name=@($State.$name)}
    }
    if(-not(Test-UnifiedProperty $State 'storyboard') -or $null -eq $State.storyboard){Set-UnifiedProperty $State 'storyboard' ([PSCustomObject]@{episode_id='';episode_title='';summary='';scenes=@();shots=@();missing_assets=@();open_questions=@();raw_result=$null;created_at=$null})}
    foreach($name in @('scenes','shots','missing_assets','open_questions')){if(-not(Test-UnifiedProperty $State.storyboard $name)){Set-UnifiedProperty $State.storyboard $name @()}else{$State.storyboard.$name=@($State.storyboard.$name)}}

    $migratedScenes=[System.Collections.Generic.List[object]]::new()
    foreach($scene in @($State.scenes)){
        $id=[string](Get-UnifiedProperty $scene 'scene_id' '')
        if(-not $id){$legacy=[string](Get-UnifiedProperty $scene 'sourceId' (Get-UnifiedProperty $scene 'scene' ''));$id=New-StableUnifiedId 'SCENE' ($State.project_id+'|'+$legacy)}
        $location=[string](Get-UnifiedProperty $scene 'location' '')
        $name=[string](Get-UnifiedProperty $scene 'name' $(if($location){$location}else{$id}))
        $record=New-UnifiedScene $id $name $location ([string](Get-UnifiedProperty $scene 'time_of_day' (Get-UnifiedProperty $scene 'time' ''))) ([string](Get-UnifiedProperty $scene 'environment_description' '')) ([string](Get-UnifiedProperty $scene 'source_text' ''))
        foreach($field in @('status','created_at','updated_at')){if(Test-UnifiedProperty $scene $field){$record.$field=$scene.$field}}
        if(Test-UnifiedProperty $scene 'legacy_scene_id'){Set-UnifiedProperty $record 'legacy_scene_id' $scene.legacy_scene_id}elseif(Test-UnifiedProperty $scene 'sourceId'){Set-UnifiedProperty $record 'legacy_scene_id' $scene.sourceId}
        if(Test-UnifiedProperty $scene 'cast_evidence'){ Set-UnifiedProperty $record 'cast_evidence' @($scene.cast_evidence) }
        $migratedScenes.Add($record)
    }
    if($migratedScenes.Count -eq 0){
        foreach($scene in @($State.storyboard.scenes)){
            $legacy=[string](Get-UnifiedProperty $scene 'scene_id' (Get-UnifiedProperty $scene 'sourceId' ''))
            $location=[string](Get-UnifiedProperty $scene 'location' (Get-UnifiedProperty $scene 'slugline' ''))
            $id=$(if($legacy){$legacy}else{New-StableUnifiedId 'SCENE' ($State.project_id+'|'+$location)})
            $record=New-UnifiedScene $id $(if($location){$location}else{$id}) $location ([string](Get-UnifiedProperty $scene 'time' '')) ([string](Get-UnifiedProperty $scene 'event' '')) ''
            Set-UnifiedProperty $record 'legacy_scene_id' $legacy;$migratedScenes.Add($record)
        }
    }
    $State.scenes=@($migratedScenes)

    $migratedCharacters=[System.Collections.Generic.List[object]]::new()
    foreach($character in @($State.characters)){
        $canonical=[string](Get-UnifiedProperty $character 'canonical_name' (Get-UnifiedProperty $character 'name' ''))
        if(-not $canonical){continue}
        $id=[string](Get-UnifiedProperty $character 'character_id' '')
        if(-not $id){$id=New-StableUnifiedId 'CHAR' ($State.project_id+'|'+(Get-NormalizedEntityName $canonical))}
        $record=New-UnifiedCharacter $id $canonical @(Get-UnifiedProperty $character 'aliases' @()) ([string](Get-UnifiedProperty $character 'status' '已提取'))
        foreach($field in @('identity_evidence','alias_candidates','merged_script_ids')){
            if(Test-UnifiedProperty $character $field){ Set-UnifiedProperty $record $field @($character.$field) }
        }
        foreach($field in @('identity_origin','legacy_identity')){
            if(Test-UnifiedProperty $character $field){ Set-UnifiedProperty $record $field ([string]$character.$field) }
        }
        if(Test-UnifiedProperty $character 'script_aliases'){Set-UnifiedProperty $record 'script_aliases' @($character.script_aliases)}
        if(Test-UnifiedProperty $character 'declined_script_aliases'){Set-UnifiedProperty $record 'declined_script_aliases' @($character.declined_script_aliases)}
        foreach($field in @('identity','age_range','gender','appearance','hairstyle','clothing','personality','voice','created_at','updated_at')){if(Test-UnifiedProperty $character $field){$record.$field=$character.$field}}
        $migratedCharacters.Add($record)
    }
    if($migratedCharacters.Count -eq 0){
        $names=[System.Collections.Generic.List[string]]::new()
        foreach($shot in @($State.storyboard.shots)){foreach($name in @(Split-UnifiedNames (Get-UnifiedProperty $shot 'characters' @()))){if($name -notmatch '^(系统|系统音|字幕|旁白|画外音|环境音)$'){$names.Add($name)}}}
        foreach($name in @($names|Sort-Object -Unique)){$migratedCharacters.Add((New-UnifiedCharacter (New-StableUnifiedId 'CHAR' ($State.project_id+'|'+(Get-NormalizedEntityName $name))) $name))}
    }
    $State.characters=@($migratedCharacters)

    $migratedProps=[System.Collections.Generic.List[object]]::new()
    foreach($prop in @($State.props)){
        $name=[string](Get-UnifiedProperty $prop 'name' '')
        if(-not $name){continue}
        $id=[string](Get-UnifiedProperty $prop 'prop_id' '')
        if(-not $id){$id=New-StableUnifiedId 'PROP' ($State.project_id+'|'+(Get-NormalizedEntityName $name))}
        $record=New-UnifiedProp $id $name @(Get-UnifiedProperty $prop 'aliases' @())
        foreach($field in @('description','owner_character_id','importance','status','created_at','updated_at')){if(Test-UnifiedProperty $prop $field){$record.$field=$prop.$field}}
        $migratedProps.Add($record)
    }
    foreach($missing in @($State.storyboard.missing_assets)){
        if([string](Get-UnifiedProperty $missing 'category' '') -ne '道具'){continue}
        $name=[string](Get-UnifiedProperty $missing 'name' '')
        if($name -and -not (@($migratedProps|Where-Object{(Get-NormalizedEntityName $_.name) -eq (Get-NormalizedEntityName $name)}).Count)){$migratedProps.Add((New-UnifiedProp (New-StableUnifiedId 'PROP' ($State.project_id+'|'+(Get-NormalizedEntityName $name))) $name))}
    }
    $State.props=@($migratedProps)

    $migratedAssets=[System.Collections.Generic.List[object]]::new()
    foreach($asset in @($State.assets)){
        $path=[string](Get-UnifiedProperty $asset 'file_path' (Get-UnifiedProperty $asset 'sourcePath' ''))
        $fileName=[string](Get-UnifiedProperty $asset 'file_name' $(if($path){[IO.Path]::GetFileName($path)}else{''}))
        $id=[string](Get-UnifiedProperty $asset 'asset_id' '')
        if(-not $id){$id=New-StableUnifiedId 'ASSET' ($State.project_id+'|'+$path.ToLowerInvariant())}
        $record=[PSCustomObject]@{asset_id=$id;asset_type=[string](Get-UnifiedProperty $asset 'asset_type' (Get-UnifiedProperty $asset 'category' '未确认'));file_name=$fileName;file_path=$path;relative_path=[string](Get-UnifiedProperty $asset 'relative_path' '');analysis_result=(Get-UnifiedProperty $asset 'analysis_result' (Get-UnifiedProperty $asset 'description' ''));confidence=[double](Get-UnifiedProperty $asset 'confidence' 0);linked_entity_type=[string](Get-UnifiedProperty $asset 'linked_entity_type' '未关联');linked_entity_id=[string](Get-UnifiedProperty $asset 'linked_entity_id' '');match_status=[string](Get-UnifiedProperty $asset 'match_status' '未识别');source=[string](Get-UnifiedProperty $asset 'source' '用户导入');created_at=[string](Get-UnifiedProperty $asset 'created_at' $now);updated_at=[string](Get-UnifiedProperty $asset 'updated_at' $now);file_size=[long](Get-UnifiedProperty $asset 'file_size' 0);modified_at=[string](Get-UnifiedProperty $asset 'modified_at' '');width=[int](Get-UnifiedProperty $asset 'width' 0);height=[int](Get-UnifiedProperty $asset 'height' 0);fingerprint=[string](Get-UnifiedProperty $asset 'fingerprint' '');content_sha256=[string](Get-UnifiedProperty $asset 'content_sha256' '');vision_status=[string](Get-UnifiedProperty $asset 'vision_status' '未识别');ai_category=[string](Get-UnifiedProperty $asset 'ai_category' '');suggested_name=[string](Get-UnifiedProperty $asset 'suggested_name' '');visual_evidence=[string](Get-UnifiedProperty $asset 'visual_evidence' '');recognition_seconds=[double](Get-UnifiedProperty $asset 'recognition_seconds' 0);confirmation_status=[string](Get-UnifiedProperty $asset 'confirmation_status' '未确认');duplicate_of_asset_id=[string](Get-UnifiedProperty $asset 'duplicate_of_asset_id' '');vision_error_code=[string](Get-UnifiedProperty $asset 'vision_error_code' '');vision_error_message=[string](Get-UnifiedProperty $asset 'vision_error_message' '');copy_status=[string](Get-UnifiedProperty $asset 'copy_status' '未复制');copy_target=[string](Get-UnifiedProperty $asset 'copy_target' '');copy_checksum=[string](Get-UnifiedProperty $asset 'copy_checksum' '')}
        Set-UnifiedProperty $record 'link_origin' ([string](Get-UnifiedProperty $asset 'link_origin' ''))
        if (Test-UnifiedProperty $asset 'vision_review_baseline') {
            Set-UnifiedProperty $record 'vision_review_baseline' $asset.vision_review_baseline
        }
        if($record.linked_entity_type -notin @('人物','场景','道具','未关联')){$record.linked_entity_type='未关联';$record.linked_entity_id='';$record.link_origin='';$record.match_status='待确认'}
        if($record.file_path -and -not(Test-Path -LiteralPath $record.file_path -PathType Leaf)){$record.match_status='文件缺失'}
        $migratedAssets.Add($record)
    }
    $State.assets=@($migratedAssets)

    foreach($shot in @($State.storyboard.shots)){
        foreach($name in @('character_ids','prop_ids','asset_ids')){if(-not(Test-UnifiedProperty $shot $name)){Set-UnifiedProperty $shot $name @()}else{$shot.$name=@($shot.$name)}}
        if(-not(Test-UnifiedProperty $shot 'entity_validation_issues')){
            $legacyIssues=@($(if(Test-UnifiedProperty $shot 'validation_issues'){@($shot.validation_issues|Where-Object{$_ -is [string]})}else{@()}))
            Set-UnifiedProperty $shot 'entity_validation_issues' $legacyIssues
        }else{$shot.entity_validation_issues=@($shot.entity_validation_issues)}
        if(-not(Test-UnifiedProperty $shot 'validation_issues') -or @($shot.validation_issues|Where-Object{$_ -isnot [string]}).Count -eq 0){Set-UnifiedProperty $shot 'validation_issues' @()}
        if(-not(Test-UnifiedProperty $shot 'props')){Set-UnifiedProperty $shot 'props' ''}
        if(-not(Test-UnifiedProperty $shot 'validation_status')){Set-UnifiedProperty $shot 'validation_status' '待校验'}
        if(-not(Test-UnifiedProperty $shot 'entity_validation_status')){Set-UnifiedProperty $shot 'entity_validation_status' ([string]$shot.validation_status)}
        if(-not(Test-UnifiedProperty $shot 'updated_at')){Set-UnifiedProperty $shot 'updated_at' $now}
    }
    Resolve-AllShotEntityLinks -State $State | Out-Null
    Convert-LegacyPromptsToUnified -State $State
    return $State
}

function Update-UnifiedCharacterFacts {
    param($State,$Facts,$ByScriptName)
    $namesById=@{}
    foreach($name in $ByScriptName.Keys){
        $id=$ByScriptName[$name].character_id
        if(-not $namesById.ContainsKey($id)){$namesById[$id]=[Collections.Generic.List[string]]::new()}
        $namesById[$id].Add($name)
    }
    foreach($character in $State.characters){
        $names=$namesById[$character.character_id]
        $identities=@($Facts.identities | Where-Object { $_ -and $names -contains $_.role })
        $proposed=@($Facts.aliases | Where-Object { $_ -and $names -contains $_.role -and $_.status -eq '候选' })
        Set-UnifiedProperty $character 'identity_evidence' $identities
        Set-UnifiedProperty $character 'alias_candidates' $proposed
        $origin=[string](Get-UnifiedProperty $character 'identity_origin' '')
        if($origin -eq 'manual'){continue}
        $supported=(@($identities | ForEach-Object value | Select-Object -Unique) -join '、')
        if(-not $names -and -not $origin){continue}
        if($origin -ne 'script' -and $character.identity -and $character.identity -cne $supported){
            # Older files did not distinguish an editor's input from model output.
            Set-UnifiedProperty $character 'legacy_identity' $character.identity
        }
        $character.identity=$supported
        Set-UnifiedProperty $character 'identity_origin' 'script'
    }
}

function Merge-StoryAnalysisIntoProject {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)]$StoryAnalysis,[ValidateSet('Update','Replace')][string]$Mode='Update')
    Initialize-UnifiedProjectState $State|Out-Null
    $now=(Get-Date).ToString('o')
    if($Mode -eq 'Replace'){
        $State.scenes=@();$State.characters=@();$State.props=@()
        foreach($asset in @($State.assets)){$asset.linked_entity_type='未关联';$asset.linked_entity_id='';$asset.match_status='待确认'}
    }
    # Remove only aliases previously supplied by the script before matching
    # this revision. Remember aliases removed manually so an update respects it.
    $reconcileAliases=Test-UnifiedProperty $StoryAnalysis 'character_alias_evidence'
    if($reconcileAliases){
        foreach($character in $State.characters){
            $managed=@(Get-UnifiedProperty $character 'script_aliases' @() | ForEach-Object name)
            $declined=@(Get-UnifiedProperty $character 'declined_script_aliases' @())
            $restored=@($declined | Where-Object {$character.aliases -contains $_})
            $declined=@(($declined + $managed) | Where-Object { $character.aliases -notcontains $_ } | Sort-Object -Unique)
            Set-UnifiedProperty $character 'declined_script_aliases' $declined
            $character.aliases=@($character.aliases | Where-Object { $managed -notcontains $_ -or $restored -contains $_ })
            Set-UnifiedProperty $character 'script_aliases' @()
        }
    }
    foreach($scene in @($StoryAnalysis.scenes)){
        $legacy=[string](Get-UnifiedProperty $scene 'sourceId' '')
        $sceneId=[string](Get-UnifiedProperty $scene 'scene_id' '')
        if(-not $sceneId){$sceneId=([string]$StoryAnalysis.episode)+'-'+[string](Get-UnifiedProperty $scene 'scene' '')}
        $existing=@($State.scenes|Where-Object{$_.scene_id -eq $sceneId -or ($legacy -and [string](Get-UnifiedProperty $_ 'legacy_scene_id' '') -eq $legacy)}|Select-Object -First 1)
        $location=[string](Get-UnifiedProperty $scene 'location' '')
        if($existing.Count){$target=$existing[0];$target.location=$location;$target.time_of_day=[string](Get-UnifiedProperty $scene 'time' '');if(-not $target.name){$target.name=$location};$target.source_text=[string](Get-UnifiedProperty $scene 'source_text' '');$target.updated_at=$now}
        else{$target=New-UnifiedScene $sceneId $(if($location){$location}else{$sceneId}) $location ([string](Get-UnifiedProperty $scene 'time' '')) ([string](Get-UnifiedProperty $scene 'environment_description' '')) ([string](Get-UnifiedProperty $scene 'source_text' ''));Set-UnifiedProperty $target 'legacy_scene_id' $legacy;$State.scenes+=@($target)}
    }
    $byScriptName=@{}
    $sourceOwners=@{}
    foreach($role in $StoryAnalysis.roles) {
        $sourceName=[string]$role.role
        $sourceOwners[(New-StableUnifiedId 'CHAR' ($State.project_id+'|'+(Get-NormalizedEntityName $sourceName)))]=$sourceName
    }
    foreach($role in @($StoryAnalysis.roles)){
        $name=[string](Get-UnifiedProperty $role 'role' '')
        if(-not $name -or $name -match '^(系统|系统音|字幕|旁白|画外音|环境音)$'){continue}
        $sourceId=New-StableUnifiedId 'CHAR' ($State.project_id+'|'+(Get-NormalizedEntityName $name))
        # A manually renamed script character keeps its ID on subsequent updates.
        $existing=$State.characters | Where-Object character_id -eq $sourceId | Select-Object -First 1
        if(-not $existing){
            $existing=$State.characters | Where-Object { $sourceId -in @(Get-UnifiedProperty $_ 'merged_script_ids' @()) } | Select-Object -First 1
        }
        if(-not $existing){
            $existing=Find-UnifiedCharacter $State $name
            if($existing -and $existing.canonical_name -ne $name -and
                ($existing.canonical_name -in $sourceOwners.Values -or $sourceOwners.ContainsKey($existing.character_id) -or $existing -in $byScriptName.Values)){
                $existing=$null
            }
        }
        if(-not $existing){
            $status=$(if(Get-UnifiedProperty $role 'aliasNote' ''){'待确认'}else{'已提取'})
            $existing=New-UnifiedCharacter $sourceId $name @() $status
            $State.characters+=@($existing)
        }else{$existing.updated_at=$now}
        $byScriptName[$name]=$existing
    }
    if($reconcileAliases){
        foreach($candidate in $StoryAnalysis.character_alias_evidence){
            $owner=$byScriptName[$candidate.role]
            $occupied=Find-UnifiedCharacter $State $candidate.name
            if(-not $owner -or ($occupied -and $occupied.character_id -ne $owner.character_id)){continue}
            if($owner.canonical_name -eq $candidate.name){continue}
            $record=[PSCustomObject]@{name=$candidate.name;scene_id=$candidate.scene_id;source_evidence=@($candidate.source_evidence)}
            $records=@(Get-UnifiedProperty $owner 'script_aliases' @()) + @($record)
            Set-UnifiedProperty $owner 'script_aliases' $records
            if(@(Get-UnifiedProperty $owner 'declined_script_aliases' @()) -notcontains $candidate.name -and $owner.aliases -notcontains $candidate.name){$owner.aliases+=@($candidate.name)}
        }
    }
    if(Test-UnifiedProperty $StoryAnalysis 'character_facts'){
        Update-UnifiedCharacterFacts $State $StoryAnalysis.character_facts $byScriptName
    }
    if(@($StoryAnalysis.scenes | Where-Object { Test-UnifiedProperty $_ 'cast_evidence' }).Count){
        $byScene=@{}
        foreach($source in $StoryAnalysis.scenes){
            $legacy=[string](Get-UnifiedProperty $source 'sourceId' '')
            $id=[string](Get-UnifiedProperty $source 'scene_id' '')
            if(-not $id){$id=([string]$StoryAnalysis.episode)+'-'+[string](Get-UnifiedProperty $source 'scene' '')}
            $byScene[$id]=$source
            if($legacy){$byScene[$legacy]=$source}
        }
        foreach($target in $State.scenes){
            $source=$byScene[$target.scene_id]
            if(-not $source){$source=$byScene[[string](Get-UnifiedProperty $target 'legacy_scene_id' '')]}
            $cast=@(foreach($entry in @(Get-UnifiedProperty $source 'cast_evidence' @())){
                if(-not $entry){continue}
                $person=$byScriptName[$entry.name]
                [pscustomobject]@{name=$entry.name;kind=$entry.kind;character_id=$(if($person){$person.character_id}else{''});source_evidence=@($entry.source_evidence)}
            })
            Set-UnifiedProperty $target 'cast_evidence' $cast
        }
    }
    foreach($propInfo in @((Get-UnifiedProperty $StoryAnalysis 'props' @()))){
        $name=[string](Get-UnifiedProperty $propInfo 'name' '')
        if(-not $name){continue}
        $existing=Find-UnifiedProp $State $name
        if($null -eq $existing){$newProp=New-UnifiedProp (New-StableUnifiedId 'PROP' ($State.project_id+'|'+(Get-NormalizedEntityName $name))) $name;$newProp.description=[string](Get-UnifiedProperty $propInfo 'description' '');$newProp.status=[string](Get-UnifiedProperty $propInfo 'status' '已提取');$State.props+=@($newProp)}
        elseif(-not $existing.description){$existing.description=[string](Get-UnifiedProperty $propInfo 'description' '')}
    }
    Resolve-AllShotEntityLinks -State $State|Out-Null
    return $State
}

function Resolve-ShotEntityLinks {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)]$Shot,[switch]$ReplaceNamedRelations)
    $issues=[System.Collections.Generic.List[string]]::new()
    $characterIds=[System.Collections.Generic.List[string]]::new()
    foreach($name in @(Split-UnifiedNames (Get-UnifiedProperty $Shot 'characters' @()))){
        if($name -match '^(系统|系统音|字幕|旁白|画外音|环境音)$'){continue}
        $character=Find-UnifiedCharacter $State $name
        if($null -ne $character){if(-not $characterIds.Contains([string]$character.character_id)){$characterIds.Add([string]$character.character_id)}}else{$issues.Add("人物名称无法映射：$name")}
    }
    if(-not $ReplaceNamedRelations){foreach($id in @((Get-UnifiedProperty $Shot 'character_ids' @()))){if(@($State.characters|Where-Object character_id -eq $id).Count){if(-not $characterIds.Contains([string]$id)){$characterIds.Add([string]$id)}}elseif($id){$characterIds.Add([string]$id);$issues.Add("人物ID引用不存在：$id")}}}
    $propIds=[System.Collections.Generic.List[string]]::new()
    $explicitPropNames=Split-UnifiedNames (Get-UnifiedProperty $Shot 'props' (Get-UnifiedProperty $Shot 'prop_names' @()))
    $searchText=([string](Get-UnifiedProperty $Shot 'picture' ''))+' '+([string](Get-UnifiedProperty $Shot 'action' ''))
    foreach($prop in @($State.props)){
        $mentioned=$explicitPropNames -contains [string]$prop.name
        if(-not $mentioned -and $prop.name){$mentioned=$searchText.Contains([string]$prop.name)}
        if($mentioned -and -not $propIds.Contains([string]$prop.prop_id)){$propIds.Add([string]$prop.prop_id)}
    }
    foreach($name in @($explicitPropNames)){if($null -eq (Find-UnifiedProp $State $name)){$issues.Add("道具名称无法映射：$name")}}
    if(-not $ReplaceNamedRelations){foreach($id in @((Get-UnifiedProperty $Shot 'prop_ids' @()))){if(@($State.props|Where-Object prop_id -eq $id).Count){if(-not $propIds.Contains([string]$id)){$propIds.Add([string]$id)}}elseif($id){$propIds.Add([string]$id);$issues.Add("道具ID引用不存在：$id")}}}
    $sceneId=[string](Get-UnifiedProperty $Shot 'scene_id' '')
    $scene=@($State.scenes|Where-Object{$_.scene_id -eq $sceneId -or ([string](Get-UnifiedProperty $_ 'legacy_scene_id' '') -eq $sceneId)}|Select-Object -First 1)
    if($scene.Count){$Shot.scene_id=$scene[0].scene_id}else{$issues.Add("场景ID不存在：$sceneId")}
    $assetIds=[System.Collections.Generic.List[string]]::new()
    foreach($asset in @($State.assets)){
        $linked=[string]$asset.linked_entity_id
        if(($asset.linked_entity_type -eq '人物' -and $characterIds.Contains($linked)) -or ($asset.linked_entity_type -eq '场景' -and $scene.Count -and $linked -eq $scene[0].scene_id) -or ($asset.linked_entity_type -eq '道具' -and $propIds.Contains($linked))){if(-not $assetIds.Contains([string]$asset.asset_id)){$assetIds.Add([string]$asset.asset_id)}}
    }
    foreach($id in @((Get-UnifiedProperty $Shot 'asset_ids' @()))){if(@($State.assets|Where-Object asset_id -eq $id).Count){if(-not $assetIds.Contains([string]$id)){$assetIds.Add([string]$id)}}elseif($id){$assetIds.Add([string]$id);$issues.Add("素材ID引用不存在：$id")}}
    Set-UnifiedProperty $Shot 'character_ids' @($characterIds)
    Set-UnifiedProperty $Shot 'prop_ids' @($propIds)
    Set-UnifiedProperty $Shot 'asset_ids' @($assetIds)
    Set-UnifiedProperty $Shot 'entity_validation_issues' @($issues)
    Set-UnifiedProperty $Shot 'entity_validation_status' $(if($issues.Count){'待处理'}else{'通过'})
    Set-UnifiedProperty $Shot 'validation_status' $Shot.entity_validation_status
    if(-not(Test-UnifiedProperty $Shot 'validation_issues') -or @($Shot.validation_issues|Where-Object{$_ -isnot [string]}).Count -eq 0){Set-UnifiedProperty $Shot 'validation_issues' @($issues)}
    return $Shot
}

function Resolve-AllShotEntityLinks {
    param([Parameter(Mandatory)]$State)
    foreach($shot in @($State.storyboard.shots)){Resolve-ShotEntityLinks -State $State -Shot $shot|Out-Null}
    return $State
}

function Convert-LegacyPromptsToUnified {
    param([Parameter(Mandatory)]$State)
    $converted=[System.Collections.Generic.List[object]]::new()
    foreach($prompt in @($State.prompts)){
        $shotId=[string](Get-UnifiedProperty $prompt 'shot_id' '')
        $shot=@($State.storyboard.shots|Where-Object shot_id -eq $shotId|Select-Object -First 1)
        $result=Get-UnifiedProperty $prompt 'result' $null
        $id=[string](Get-UnifiedProperty $prompt 'prompt_id' '')
        if(-not $id){$id=New-StableUnifiedId 'PROMPT' ($State.project_id+'|'+$shotId)}
        $mode=[string](Get-UnifiedProperty $prompt 'generation_mode' '')
        if(-not $mode){$mode=$(if($null -ne $result -and [bool](Get-UnifiedProperty $result 'fallback_used' $false)){'模板降级'}elseif($result){'真实AI生成'}else{'人工编辑'})}
        $content=[string](Get-UnifiedProperty $prompt 'content' $(if($null -ne $result){Get-UnifiedProperty $result 'prompt_en' ''}else{''}))
        $created=[string](Get-UnifiedProperty $prompt 'generated_at' (Get-UnifiedProperty $prompt 'created_at' (Get-Date).ToString('o')))
        $record=[PSCustomObject]@{prompt_id=$id;shot_id=$shotId;scene_id=$(if($shot.Count){$shot[0].scene_id}else{[string](Get-UnifiedProperty $prompt 'scene_id' '')});character_ids=$(if($shot.Count){@($shot[0].character_ids)}else{@(Get-UnifiedProperty $prompt 'character_ids' @())});prop_ids=$(if($shot.Count){@($shot[0].prop_ids)}else{@(Get-UnifiedProperty $prompt 'prop_ids' @())});asset_ids=$(if($shot.Count){@($shot[0].asset_ids)}else{@(Get-UnifiedProperty $prompt 'asset_ids' @())});content=$content;generation_mode=$mode;status=[string](Get-UnifiedProperty $prompt 'status' '可用');generated_at=$created;source_updated_at=[string](Get-UnifiedProperty $prompt 'source_updated_at' $(if($shot.Count){$shot[0].updated_at}else{$created}));invalidation_reasons=@(Get-UnifiedProperty $prompt 'invalidation_reasons' @());surface=[string](Get-UnifiedProperty $prompt 'surface' '');result=$result}
        foreach($field in @('prompt_text','generation_method','model_name','fallback_used','updated_at','invalidation_reason','manual_edited','error_detail','history')){if(Test-UnifiedProperty $prompt $field){Set-UnifiedProperty $record $field $prompt.$field}}
        $converted.Add($record)
    }
    $State.prompts=@($converted)
}

function Merge-VisionAssetsIntoProject {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][object[]]$VisionResults,[Parameter(Mandatory)][string]$ProjectRoot)
    Initialize-UnifiedProjectState $State|Out-Null
    $now=(Get-Date).ToString('o')
    foreach($result in $VisionResults){
        $path=[string](Get-UnifiedProperty $result 'fullPath' '')
        if(-not $path){continue}
        $existing=@($State.assets|Where-Object{[string]$_.file_path -eq $path}|Select-Object -First 1)
        if($existing.Count){$asset=$existing[0]}else{$asset=[PSCustomObject]@{asset_id=New-StableUnifiedId 'ASSET' ($State.project_id+'|'+$path.ToLowerInvariant());asset_type='未确认';file_name=[IO.Path]::GetFileName($path);file_path=$path;relative_path='';analysis_result='';confidence=0;linked_entity_type='未关联';linked_entity_id='';match_status='未分析';source='视觉识别';created_at=$now;updated_at=$now};$State.assets+=@($asset)}
        $confidence=[double](Get-UnifiedProperty $result 'confidence' 0)
        $category=[string](Get-UnifiedProperty $result 'category' '未确认')
        $description=[string](Get-UnifiedProperty $result 'description' '')
        if($description -and $category -ne '待确认'){$asset.analysis_result=$description;$asset.confidence=$confidence;$asset.asset_type=$(if($category -in @('人物','场景','道具')){$category}else{'未确认'})}
        $asset.file_name=[IO.Path]::GetFileName($path);$asset.file_path=$path;$asset.updated_at=$now
        try{$rootFull=[IO.Path]::GetFullPath($ProjectRoot).TrimEnd('\');$pathFull=[IO.Path]::GetFullPath($path);if($pathFull.StartsWith($rootFull+'\',[StringComparison]::OrdinalIgnoreCase)){$asset.relative_path=$pathFull.Substring($rootFull.Length+1)}}catch{}
        if(-not(Test-Path -LiteralPath $path -PathType Leaf)){$asset.match_status='文件缺失';continue}
        if($asset.linked_entity_id){continue}
        $stem=[IO.Path]::GetFileNameWithoutExtension($asset.file_name) -replace '^\d{3,4}_',''
        $candidate=$null
        if($asset.asset_type -eq '人物'){$candidate=Find-UnifiedCharacter $State $stem}
        elseif($asset.asset_type -eq '道具'){$candidate=Find-UnifiedProp $State $stem}
        elseif($asset.asset_type -eq '场景'){$candidate=@($State.scenes|Where-Object{$stem.Contains($_.name) -or $_.name.Contains($stem)}|Select-Object -First 1)}
        if($candidate){$entity=$(if($candidate -is [array]){$candidate[0]}else{$candidate});$asset.linked_entity_type=$asset.asset_type;$asset.linked_entity_id=$(if($asset.asset_type -eq '人物'){$entity.character_id}elseif($asset.asset_type -eq '道具'){$entity.prop_id}else{$entity.scene_id});$asset.match_status=$(if($confidence -ge .75){'待确认'}else{'低置信度'})}else{$asset.match_status=$(if($confidence -lt .75){'低置信度'}else{'待确认'})}
    }
    Resolve-AllShotEntityLinks -State $State|Out-Null
    return $State
}

function Set-UnifiedAssetLink {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$AssetId,[ValidateSet('人物','场景','道具','未关联')][string]$EntityType,[string]$EntityId='')
    $asset=@($State.assets|Where-Object asset_id -eq $AssetId|Select-Object -First 1)
    if(-not $asset.Count){throw "素材不存在：$AssetId"}
    if($EntityType -ne '未关联'){
        $exists=$(if($EntityType -eq '人物'){@($State.characters|Where-Object character_id -eq $EntityId).Count}elseif($EntityType -eq '场景'){@($State.scenes|Where-Object scene_id -eq $EntityId).Count}else{@($State.props|Where-Object prop_id -eq $EntityId).Count})
        if(-not $exists){throw "关联目标不存在：$EntityType / $EntityId"}
    }else{$EntityId=''}
    $oldId=[string]$asset[0].linked_entity_id;$asset[0].linked_entity_type=$EntityType;$asset[0].linked_entity_id=$EntityId;$asset[0].match_status=$(if($EntityType -eq '未关联'){'待确认'}elseif($asset[0].confidence -lt .75){'低置信度'}else{'已关联'});$asset[0].updated_at=(Get-Date).ToString('o')
    Resolve-AllShotEntityLinks -State $State|Out-Null
    Set-DependentPromptsStale -State $State -EntityType 'Asset' -EntityId $AssetId -Reason "素材关联已修改：$AssetId"|Out-Null
    if($oldId){Set-DependentPromptsStale -State $State -EntityType 'Entity' -EntityId $oldId -Reason "实体关联素材已修改：$oldId"|Out-Null}
    if($EntityId){Set-DependentPromptsStale -State $State -EntityType 'Entity' -EntityId $EntityId -Reason "实体关联素材已修改：$EntityId"|Out-Null}
    return $asset[0]
}

function Set-DependentPromptsStale {
    param([Parameter(Mandatory)]$State,[ValidateSet('Character','Scene','Prop','Asset','Shot','Entity')][string]$EntityType,[Parameter(Mandatory)][string]$EntityId,[Parameter(Mandatory)][string]$Reason)
    $shotIds=[System.Collections.Generic.List[string]]::new()
    foreach($shot in @($State.storyboard.shots)){
        $affected=$false
        switch($EntityType){'Character'{$affected=@($shot.character_ids)-contains$EntityId};'Scene'{$affected=$shot.scene_id-eq$EntityId};'Prop'{$affected=@($shot.prop_ids)-contains$EntityId};'Asset'{$affected=@($shot.asset_ids)-contains$EntityId};'Shot'{$affected=$shot.shot_id-eq$EntityId};'Entity'{$affected=($shot.scene_id-eq$EntityId)-or(@($shot.character_ids)-contains$EntityId)-or(@($shot.prop_ids)-contains$EntityId)}}
        if($affected){$shotIds.Add([string]$shot.shot_id);$shot.prompt_status='需重新生成'}
    }
    foreach($prompt in @($State.prompts|Where-Object{$shotIds.Contains([string]$_.shot_id)})){
        $prompt.status='需重新生成';$reasons=[System.Collections.Generic.List[object]]::new();foreach($old in @($prompt.invalidation_reasons)){$reasons.Add($old)};$reasons.Add([PSCustomObject]@{reason=$Reason;at=(Get-Date).ToString('o')});$prompt.invalidation_reasons=@($reasons)
    }
    foreach($row in @($State.production_rows|Where-Object{$shotIds.Contains([string]$_.shot_id)})){$row.prompt_status='需重新生成'}
    return @($shotIds)
}

function Get-ShotAssetContext {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)]$Shot)
    $scene=@($State.scenes|Where-Object scene_id -eq $Shot.scene_id|Select-Object -First 1)
    $characters=@($State.characters|Where-Object{@($Shot.character_ids)-contains$_.character_id})
    $props=@($State.props|Where-Object{@($Shot.prop_ids)-contains$_.prop_id})
    $assets=@($State.assets|Where-Object{@($Shot.asset_ids)-contains$_.asset_id})
    [PSCustomObject]@{scene=$(if($scene.Count){$scene[0]}else{$null});characters=$characters;props=$props;assets=$assets;missing_settings=@(@($characters|Where-Object{[string]::IsNullOrWhiteSpace($_.appearance)-or[string]::IsNullOrWhiteSpace($_.clothing)}|ForEach-Object{"人物设定不完整：$($_.canonical_name)"})+@($(if(-not$scene.Count){'场景设定缺失'}))|Where-Object{$_})}
}

function Test-StandalonePropQuantity {
    param([string]$Name)
    # Exclude bare counters, but keep complete names such as 三脚架 or 一把手电筒.
    # Container nouns (碗、杯、箱等) can name a visible prop themselves.
    return $Name.Trim() -match '^(?:[零〇一二两三四五六七八九十百千万几数半]+|[0-9０-９]+)\s*[个把枚件张根条支枝本粒颗份块片只对组套次下]$'
}

function Test-UnifiedProjectState {
    param([Parameter(Mandatory)]$State)
    $issues=[System.Collections.Generic.List[object]]::new()
    function Add-Issue($Level,$Type,$EntityId,$ShotId,$Message,$Suggestion){$issues.Add([PSCustomObject]@{level=$Level;type=$Type;entity_id=$EntityId;shot_id=$ShotId;message=$Message;suggestion=$Suggestion})}
    foreach($group in @(@('场景','scene_id',$State.scenes),@('人物','character_id',$State.characters),@('道具','prop_id',$State.props),@('素材','asset_id',$State.assets),@('镜头','shot_id',$State.storyboard.shots),@('提示词','prompt_id',$State.prompts))){foreach($duplicate in @($group[2]|Group-Object -Property $group[1]|Where-Object{$_.Name-and$_.Count-gt1})){Add-Issue '错误' '重复ID' $duplicate.Name '' "$($group[0])ID重复：$($duplicate.Name)" '保留一个实体并迁移引用'}}
    $declaredProps=@(foreach ($line in ([string](Get-UnifiedProperty $State 'source_text' '') -split '\r\n|\r|\n')) {
        if ($line -match '^\s*(?:(?:主要|关键|重要|本场)\s*)?道具(?:清单|列表)?\s*[：:]\s*(.+)$') {
            $Matches[1] -split '[、，,；;/]' | ForEach-Object { $_.Trim() }
        }
    })
    foreach ($prop in @($State.props)) {
        if ($prop.status -eq '已提取' -and (Test-StandalonePropQuantity $prop.name) -and $declaredProps -notcontains $prop.name) {
            Add-Issue '提示' '道具名称待核' $prop.prop_id '' "“$($prop.name)”可能只表示数量。" '请回看剧本原句，确认后在道具页改名或安全移除。'
        }
    }
    foreach($asset in @($State.assets)){
        if($asset.file_path -and -not(Test-Path -LiteralPath $asset.file_path -PathType Leaf)){Add-Issue '警告' '素材文件缺失' $asset.asset_id '' "素材文件不存在：$($asset.file_path)" '重新定位文件或保留缺失状态'}
        if($asset.match_status -in @('待确认','低置信度')){Add-Issue '提示' '名称匹配未确认' $asset.asset_id '' "素材关联尚未人工确认：$($asset.file_name)" '在素材页确认或暂不关联'}
        if($asset.linked_entity_type -ne '未关联'){
            $targetExists=$(if($asset.linked_entity_type -eq '人物'){@($State.characters|Where-Object character_id -eq $asset.linked_entity_id).Count}elseif($asset.linked_entity_type -eq '场景'){@($State.scenes|Where-Object scene_id -eq $asset.linked_entity_id).Count}elseif($asset.linked_entity_type -eq '道具'){@($State.props|Where-Object prop_id -eq $asset.linked_entity_id).Count}else{0})
            if(-not $targetExists){Add-Issue '错误' '素材实体引用不存在' $asset.asset_id '' "素材关联目标不存在：$($asset.linked_entity_type) / $($asset.linked_entity_id)" '重新关联或暂不关联'}
        }
    }
    foreach($shot in @($State.storyboard.shots)){
        if(-not @($State.scenes|Where-Object scene_id -eq $shot.scene_id).Count){Add-Issue '错误' '场景引用不存在' $shot.scene_id $shot.shot_id '镜头没有有效场景归属' '选择现有场景'}
        foreach($id in @($shot.character_ids)){if(-not @($State.characters|Where-Object character_id -eq $id).Count){Add-Issue '错误' '人物引用不存在' $id $shot.shot_id '镜头引用了不存在的人物' '重新关联人物'}}
        foreach($id in @($shot.prop_ids)){if(-not @($State.props|Where-Object prop_id -eq $id).Count){Add-Issue '错误' '道具引用不存在' $id $shot.shot_id '镜头引用了不存在的道具' '重新关联道具'}}
        foreach($id in @($shot.asset_ids)){if(-not @($State.assets|Where-Object asset_id -eq $id).Count){Add-Issue '错误' '素材引用不存在' $id $shot.shot_id '镜头引用了不存在的素材' '重新关联素材'}}
        foreach($message in @($shot.validation_issues)){Add-Issue '警告' '名称映射失败' $shot.shot_id $shot.shot_id $message '在分镜页人工选择统一实体'}
    }
    foreach($prompt in @($State.prompts)){if(-not @($State.storyboard.shots|Where-Object shot_id -eq $prompt.shot_id).Count){Add-Issue '错误' '提示词镜头不存在' $prompt.prompt_id $prompt.shot_id '提示词没有对应镜头' '重新关联或移除孤立提示词'};if(@($prompt.invalidation_reasons).Count-and$prompt.status-eq'可用'){Add-Issue '错误' '过期提示词仍可用' $prompt.prompt_id $prompt.shot_id '提示词已有失效原因但仍标记可用' '改为需重新生成'}}
    $State.validation_issues=@($issues)
    return @($issues)
}

function Remove-UnifiedEntitySafely {
    param([Parameter(Mandatory)]$State,[ValidateSet('人物','场景','道具','素材')][string]$EntityType,[Parameter(Mandatory)][string]$EntityId)
    $refs=[System.Collections.Generic.List[string]]::new()
    foreach($shot in @($State.storyboard.shots)){if(($EntityType-eq'人物'-and(@($shot.character_ids)-contains$EntityId))-or($EntityType-eq'场景'-and$shot.scene_id-eq$EntityId)-or($EntityType-eq'道具'-and(@($shot.prop_ids)-contains$EntityId))-or($EntityType-eq'素材'-and(@($shot.asset_ids)-contains$EntityId))){$refs.Add([string]$shot.shot_id)}}
    if($EntityType -ne '素材'){foreach($asset in @($State.assets|Where-Object linked_entity_id -eq $EntityId)){$refs.Add('素材:'+[string]$asset.asset_id)}}
    if($refs.Count){return [PSCustomObject]@{removed=$false;references=@($refs);message="实体正在被镜头引用：$(@($refs)-join'、')"}}
    if($EntityType -eq '人物'){
        foreach($scene in $State.scenes){
            foreach($appearance in @(Get-UnifiedProperty $scene 'cast_evidence' @())){
                if($appearance.character_id -eq $EntityId){$appearance.character_id=''}
            }
        }
    }
    switch($EntityType){'人物'{$State.characters=@($State.characters|Where-Object { $_.character_id -ne $EntityId })};'场景'{$State.scenes=@($State.scenes|Where-Object { $_.scene_id -ne $EntityId })};'道具'{$State.props=@($State.props|Where-Object { $_.prop_id -ne $EntityId })};'素材'{$State.assets=@($State.assets|Where-Object { $_.asset_id -ne $EntityId })}}
    return [PSCustomObject]@{removed=$true;references=@();message='已删除未被引用的实体'}
}

function Get-UnifiedCharacterMergeImpact {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$PrimaryId,[Parameter(Mandatory)][string]$DuplicateId)
    [PSCustomObject]@{
        primary_id=$PrimaryId
        duplicate_id=$DuplicateId
        shot_ids=@($State.storyboard.shots|Where-Object{@($_.character_ids)-contains$DuplicateId}|ForEach-Object shot_id)
        asset_ids=@($State.assets|Where-Object{$_.linked_entity_type-eq'人物'-and$_.linked_entity_id-eq$DuplicateId}|ForEach-Object asset_id)
        prompt_ids=@($State.prompts|Where-Object{@($_.character_ids)-contains$DuplicateId}|ForEach-Object prompt_id)
    }
}

function Merge-UnifiedCharacters {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$PrimaryId,[Parameter(Mandatory)][string]$DuplicateId)
    if($PrimaryId -eq $DuplicateId){throw '主人物和待合并人物不能相同。'}
    $impact=Get-UnifiedCharacterMergeImpact -State $State -PrimaryId $PrimaryId -DuplicateId $DuplicateId
    $primary=@($State.characters|Where-Object { $_.character_id -eq $PrimaryId }|Select-Object -First 1);$duplicate=@($State.characters|Where-Object { $_.character_id -eq $DuplicateId }|Select-Object -First 1)
    if(-not$primary.Count-or-not$duplicate.Count){throw '找不到需要合并的人物。'}
    $aliases=[System.Collections.Generic.List[string]]::new();foreach($name in @($primary[0].aliases)+@($duplicate[0].canonical_name)+@($duplicate[0].aliases)){if($name-and$name-ne$primary[0].canonical_name-and-not$aliases.Contains([string]$name)){$aliases.Add([string]$name)}};$primary[0].aliases=@($aliases);$primary[0].updated_at=(Get-Date).ToString('o')
    # Preserve the user's explicit merge when the next script analysis sees both names.
    $mergedIds=@(Get-UnifiedProperty $primary[0] 'merged_script_ids' @())+@($DuplicateId)+@(Get-UnifiedProperty $duplicate[0] 'merged_script_ids' @())
    Set-UnifiedProperty $primary[0] 'merged_script_ids' @($mergedIds | Select-Object -Unique)
    foreach($asset in @($State.assets|Where-Object{$_.linked_entity_type-eq'人物'-and$_.linked_entity_id-eq$DuplicateId})){$asset.linked_entity_id=$PrimaryId;$asset.updated_at=(Get-Date).ToString('o')}
    foreach($shot in @($State.storyboard.shots|Where-Object{@($_.character_ids)-contains$DuplicateId})){$shot.character_ids=@(@($shot.character_ids|Where-Object{$_-ne$DuplicateId})+@($PrimaryId)|Sort-Object -Unique);Set-DependentPromptsStale -State $State -EntityType 'Shot' -EntityId $shot.shot_id -Reason "人物已合并：$DuplicateId → $PrimaryId"|Out-Null}
    foreach($prompt in @($State.prompts|Where-Object{@($_.character_ids)-contains$DuplicateId})){$prompt.character_ids=@(@($prompt.character_ids|Where-Object{$_-ne$DuplicateId})+@($PrimaryId)|Sort-Object -Unique)}
    foreach($scene in $State.scenes){
        foreach($appearance in @(Get-UnifiedProperty $scene 'cast_evidence' @())){
            if($appearance.character_id -eq $DuplicateId){$appearance.character_id=$PrimaryId}
        }
    }
    $State.characters=@($State.characters|Where-Object { $_.character_id -ne $DuplicateId })
    return [PSCustomObject]@{primary_id=$PrimaryId;removed_id=$DuplicateId;aliases=@($primary[0].aliases);impact=$impact}
}

Export-ModuleMember -Function Test-StandalonePropQuantity,Get-NormalizedEntityName,New-StableUnifiedId,New-UnifiedScene,New-UnifiedCharacter,New-UnifiedProp,Find-UnifiedCharacter,Find-UnifiedProp,Initialize-UnifiedProjectState,Merge-StoryAnalysisIntoProject,Resolve-ShotEntityLinks,Resolve-AllShotEntityLinks,Convert-LegacyPromptsToUnified,Merge-VisionAssetsIntoProject,Set-UnifiedAssetLink,Set-DependentPromptsStale,Get-ShotAssetContext,Test-UnifiedProjectState,Remove-UnifiedEntitySafely,Get-UnifiedCharacterMergeImpact,Merge-UnifiedCharacters
