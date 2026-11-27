$script:ProjectSchemaVersion = '1.3'
Import-Module (Join-Path $PSScriptRoot 'unified_state.psm1') -Force -DisableNameChecking -Global
Import-Module (Join-Path $PSScriptRoot 'quality_engine.psm1') -Force -DisableNameChecking -Global

function Test-AIMangaProperty {
    param($Object,[Parameter(Mandatory)][string]$Name)
    return ($null -ne $Object -and $null -ne $Object.PSObject.Properties[$Name])
}

function Get-AIMangaProperty {
    param($Object,[Parameter(Mandatory)][string]$Name,$Default=$null)
    if(Test-AIMangaProperty $Object $Name){return $Object.$Name}
    return $Default
}

function Set-AIMangaProperty {
    param($Object,[Parameter(Mandatory)][string]$Name,$Value)
    $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
}

function Copy-AIMangaObject {
    param([Parameter(Mandatory)]$InputObject)
    return ($InputObject | ConvertTo-Json -Depth 50 | ConvertFrom-Json)
}

function New-AIMangaProjectState {
    param(
        [string]$ProjectName='未命名项目',
        [string]$ReferenceLibrary='',
        [string]$SelectedModel='qwen3.5-local:4b'
    )
    $now=(Get-Date).ToString('o')
    $storyboard=[PSCustomObject]@{
        episode_id=''
        episode_title=''
        summary=''
        scenes=@()
        shots=@()
        missing_assets=@()
        open_questions=@()
        raw_result=$null
        created_at=$null
    }
    [PSCustomObject]@{
        schema_version=$script:ProjectSchemaVersion
        project_id=[guid]::NewGuid().ToString('D')
        project_name=$ProjectName
        created_at=$now
        updated_at=$now
        reference_library=$ReferenceLibrary
        episode_hint=''
        export_output_root=''
        source_file=''
        source_text=''
        scenes=@()
        characters=@()
        props=@()
        assets=@()
        vision_cache=@()
        asset_organizer=[PSCustomObject]@{source_roots=@();output_root='';scan_subfolders=$false;skipped_files=@();last_report_dir='';last_batch_summary=$null}
        storyboard=$storyboard
        production_rows=@()
        prompts=@()
        product_version='1.0.0'
        export_history=@()
        last_export=$null
        missing_assets=@()
        validation_issues=@()
        story_facts=[PSCustomObject]@{version='1.0';created_at='';source_hash='';scenes=@()}
        quality_history=@()
        model_info=[PSCustomObject]@{
            selected_text_model=$SelectedModel
            storyboard_generation='local_model'
            prompt_generation='local_model_or_template'
        }
        current_step=0
    }
}

function Get-AIMangaCharacterRecords {
    param($State)
    $names=[System.Collections.Generic.List[string]]::new()
    foreach($scene in @((Get-AIMangaProperty $State.storyboard 'scenes' @()))){
        foreach($name in @((Get-AIMangaProperty $scene 'characters' @()))){
            foreach($part in ([string]$name -split '[,，、]')){if($part.Trim()){$names.Add($part.Trim())}}
        }
    }
    foreach($shot in @((Get-AIMangaProperty $State.storyboard 'shots' @()))){
        foreach($part in ([string](Get-AIMangaProperty $shot 'characters' '') -split '[,，、]')){if($part.Trim()){$names.Add($part.Trim())}}
    }
    $result=[System.Collections.Generic.List[object]]::new()
    foreach($name in @($names | Sort-Object -Unique)){
        $result.Add([PSCustomObject]@{character_id=(New-StableUnifiedId 'CHAR' ([string]$State.project_id+'|'+(Get-NormalizedEntityName $name)));name=$name;aliases=@()})
    }
    return @($result)
}

function ConvertTo-AIMangaProjectState {
    param([Parameter(Mandatory)]$InputObject)
    $source=$InputObject
    if((Get-AIMangaProperty $InputObject 'recovery_format' '') -and (Test-AIMangaProperty $InputObject 'state')){$source=$InputObject.state}
    $version=[string](Get-AIMangaProperty $source 'schema_version' '1.0')
    if($version -notin @('1.0','1.1','1.2','1.3')){throw "不支持的项目文件版本：$version。当前程序支持 1.0、1.1、1.2 和 1.3。"}
    $state=Copy-AIMangaObject $source
    $now=(Get-Date).ToString('o')

    if(-not (Test-AIMangaProperty $state 'project_id') -or [string]::IsNullOrWhiteSpace([string]$state.project_id)){Set-AIMangaProperty $state 'project_id' ([guid]::NewGuid().ToString('D'))}
    if(-not (Test-AIMangaProperty $state 'project_name')){Set-AIMangaProperty $state 'project_name' '未命名项目'}
    if(-not (Test-AIMangaProperty $state 'created_at') -or -not $state.created_at){Set-AIMangaProperty $state 'created_at' $now}
    if(-not (Test-AIMangaProperty $state 'updated_at') -or -not $state.updated_at){Set-AIMangaProperty $state 'updated_at' $state.created_at}
    foreach($pair in @(@('reference_library',''),@('episode_hint',''),@('export_output_root',''),@('source_file',''),@('source_text',''))){if(-not (Test-AIMangaProperty $state $pair[0])){Set-AIMangaProperty $state $pair[0] $pair[1]}}

    $storyboard=Get-AIMangaProperty $state 'storyboard' $null
    if($null -eq $storyboard){
        $storyboard=[PSCustomObject]@{episode_id='';episode_title='';summary='';scenes=@();shots=@();missing_assets=@();open_questions=@();raw_result=$null;created_at=$null}
        Set-AIMangaProperty $state 'storyboard' $storyboard
    }
    foreach($pair in @(@('episode_id',''),@('episode_title',''),@('summary',''),@('scenes',@()),@('shots',@()),@('missing_assets',@()),@('open_questions',@()),@('raw_result',$null),@('created_at',$null))){
        if(-not (Test-AIMangaProperty $storyboard $pair[0])){Set-AIMangaProperty $storyboard $pair[0] $pair[1]}
    }
    $storyboard.scenes=@($storyboard.scenes)
    $storyboard.shots=@($storyboard.shots)
    $storyboard.missing_assets=@($storyboard.missing_assets)
    $storyboard.open_questions=@($storyboard.open_questions)
    foreach($shot in $storyboard.shots){
        if(-not (Test-AIMangaProperty $shot 'review_status')){Set-AIMangaProperty $shot 'review_status' '待审核'}
        if(-not (Test-AIMangaProperty $shot 'prompt_status')){Set-AIMangaProperty $shot 'prompt_status' '未生成'}
        if(-not (Test-AIMangaProperty $shot 'production_status')){Set-AIMangaProperty $shot 'production_status' '未开始'}
    }

    if(-not (Test-AIMangaProperty $state 'scenes')){Set-AIMangaProperty $state 'scenes' @($storyboard.scenes)}else{$state.scenes=@($state.scenes)}
    if(-not (Test-AIMangaProperty $state 'characters') -or (@($state.characters).Count -eq 0 -and @($storyboard.shots).Count -gt 0)){Set-AIMangaProperty $state 'characters' @(Get-AIMangaCharacterRecords $state)}else{$state.characters=@($state.characters)}
    foreach($name in @('props','assets','vision_cache','prompts','production_rows')){
        if(-not (Test-AIMangaProperty $state $name)){Set-AIMangaProperty $state $name @()}else{$state.$name=@($state.$name)}
    }
    if(-not(Test-AIMangaProperty $state 'product_version')){Set-AIMangaProperty $state 'product_version' '1.0.0'}
    if(-not(Test-AIMangaProperty $state 'export_history')){Set-AIMangaProperty $state 'export_history' @()}else{$state.export_history=@($state.export_history)}
    if(-not(Test-AIMangaProperty $state 'last_export')){Set-AIMangaProperty $state 'last_export' $null}
    if(-not(Test-AIMangaProperty $state 'asset_organizer')){Set-AIMangaProperty $state 'asset_organizer' ([PSCustomObject]@{source_roots=@();output_root='';scan_subfolders=$false;skipped_files=@();last_report_dir='';last_batch_summary=$null})}
    foreach($pair in @(@('source_roots',@()),@('output_root',''),@('scan_subfolders',$false),@('skipped_files',@()),@('last_report_dir',''),@('last_batch_summary',$null))){if(-not(Test-AIMangaProperty $state.asset_organizer $pair[0])){Set-AIMangaProperty $state.asset_organizer $pair[0] $pair[1]}}
    $state.asset_organizer.source_roots=@($state.asset_organizer.source_roots)
    $state.asset_organizer.skipped_files=@($state.asset_organizer.skipped_files)
    if(-not (Test-AIMangaProperty $state 'missing_assets')){Set-AIMangaProperty $state 'missing_assets' @($storyboard.missing_assets)}else{$state.missing_assets=@($state.missing_assets)}
    if(-not (Test-AIMangaProperty $state 'model_info')){Set-AIMangaProperty $state 'model_info' ([PSCustomObject]@{selected_text_model='';storyboard_generation='unknown';prompt_generation='unknown'})}
    if(-not (Test-AIMangaProperty $state 'current_step')){Set-AIMangaProperty $state 'current_step' 0}
    $state.current_step=[math]::Max(0,[math]::Min(8,[int]$state.current_step))
    Initialize-UnifiedProjectState -State $state|Out-Null
    Initialize-StoryboardQualityState -State $state|Out-Null
    $state.schema_version=$script:ProjectSchemaVersion
    return $state
}

function ConvertTo-AIMangaStoredPath {
    param([string]$Path,[Parameter(Mandatory)][string]$ProjectRoot)
    if([string]::IsNullOrWhiteSpace($Path)){return ''}
    try{
        $rootFull=[IO.Path]::GetFullPath($ProjectRoot).TrimEnd('\')
        $pathFull=[IO.Path]::GetFullPath($Path)
        if($pathFull.Equals($rootFull,[StringComparison]::OrdinalIgnoreCase)){return '.'}
        if($pathFull.StartsWith($rootFull+'\',[StringComparison]::OrdinalIgnoreCase)){return $pathFull.Substring($rootFull.Length+1)}
    }catch{}
    return $Path
}

function Resolve-AIMangaStoredPath {
    param([string]$Path,[Parameter(Mandatory)][string]$ProjectRoot)
    if([string]::IsNullOrWhiteSpace($Path)){return ''}
    if([IO.Path]::IsPathRooted($Path)){return $Path}
    return [IO.Path]::GetFullPath((Join-Path $ProjectRoot $Path))
}

function Get-AIMangaStateForStorage {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$ProjectRoot)
    $copy=Copy-AIMangaObject (ConvertTo-AIMangaProjectState $State)
    $copy.reference_library=ConvertTo-AIMangaStoredPath ([string]$copy.reference_library) $ProjectRoot
    $copy.export_output_root=ConvertTo-AIMangaStoredPath ([string]$copy.export_output_root) $ProjectRoot
    $copy.source_file=ConvertTo-AIMangaStoredPath ([string]$copy.source_file) $ProjectRoot
    foreach($asset in @($copy.assets)){
        $asset.file_path=ConvertTo-AIMangaStoredPath ([string]$asset.file_path) $ProjectRoot
        if(-not $asset.relative_path -and $asset.file_path -and -not [IO.Path]::IsPathRooted([string]$asset.file_path)){$asset.relative_path=[string]$asset.file_path}
    }
    return $copy
}

function Write-AIMangaJsonAtomic {
    param([Parameter(Mandatory)]$Object,[Parameter(Mandatory)][string]$Path)
    $directory=Split-Path -Parent $Path
    if([string]::IsNullOrWhiteSpace($directory)){throw '保存路径必须包含文件夹。'}
    if(-not (Test-Path -LiteralPath $directory -PathType Container)){[IO.Directory]::CreateDirectory($directory)|Out-Null}
    $temp=Join-Path $directory ('.'+[IO.Path]::GetFileName($Path)+'.tmp-'+[guid]::NewGuid().ToString('N'))
    $backup=$Path+'.bak'
    $utf8=New-Object Text.UTF8Encoding($false)
    try{
        $json=$Object|ConvertTo-Json -Depth 50
        [IO.File]::WriteAllText($temp,$json,$utf8)
        $null=[IO.File]::ReadAllText($temp,$utf8)|ConvertFrom-Json
        if(Test-Path -LiteralPath $Path -PathType Leaf){
            try{[IO.File]::Replace($temp,$Path,$backup,$true)}
            catch{
                [IO.File]::Copy($Path,$backup,$true)
                try{
                    [IO.File]::Copy($temp,$Path,$true)
                    $null=[IO.File]::ReadAllText($Path,$utf8)|ConvertFrom-Json
                    [IO.File]::Delete($temp)
                }catch{
                    if(Test-Path -LiteralPath $backup -PathType Leaf){[IO.File]::Copy($backup,$Path,$true)}
                    throw
                }
            }
        }else{[IO.File]::Move($temp,$Path)}
    }finally{if(Test-Path -LiteralPath $temp -PathType Leaf){[IO.File]::Delete($temp)}}
    return $Path
}

function Save-AIMangaProjectFile {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$Path,[Parameter(Mandatory)][string]$ProjectRoot)
    $normalized=ConvertTo-AIMangaProjectState $State
    $normalized.updated_at=(Get-Date).ToString('o')
    $stored=Get-AIMangaStateForStorage $normalized $ProjectRoot
    Write-AIMangaJsonAtomic $stored $Path | Out-Null
    return $normalized
}

function Read-AIMangaProjectFile {
    param([Parameter(Mandatory)][string]$Path,[Parameter(Mandatory)][string]$ProjectRoot)
    if(-not (Test-Path -LiteralPath $Path -PathType Leaf)){throw "项目文件不存在：$Path"}
    try{$raw=[IO.File]::ReadAllText($Path,(New-Object Text.UTF8Encoding($false)));$parsed=$raw|ConvertFrom-Json}catch{throw "无法读取项目文件，JSON可能已损坏：$($_.Exception.Message)"}
    $originalSchema=[string](Get-AIMangaProperty $(if(Test-AIMangaProperty $parsed 'state'){$parsed.state}else{$parsed}) 'schema_version' '1.0')
    $state=ConvertTo-AIMangaProjectState $parsed
    $warnings=[System.Collections.Generic.List[string]]::new()
    $state.reference_library=Resolve-AIMangaStoredPath ([string]$state.reference_library) $ProjectRoot
    $state.export_output_root=Resolve-AIMangaStoredPath ([string]$state.export_output_root) $ProjectRoot
    $state.source_file=Resolve-AIMangaStoredPath ([string]$state.source_file) $ProjectRoot
    foreach($asset in @($state.assets)){
        $storedPath=[string]$asset.file_path
        if(-not $storedPath -and $asset.relative_path){$storedPath=[string]$asset.relative_path}
        $asset.file_path=Resolve-AIMangaStoredPath $storedPath $ProjectRoot
        if($asset.file_path -and -not(Test-Path -LiteralPath $asset.file_path -PathType Leaf)){$asset.match_status='文件缺失'}
    }
    foreach($pair in @(@('剧本文件',[string]$state.source_file),@('参考素材库',[string]$state.reference_library))){
        if($pair[1] -and -not (Test-Path -LiteralPath $pair[1])){$warnings.Add("$($pair[0])不存在或盘符已变化：$($pair[1])")}
    }
    $validation=@(Test-UnifiedProjectState -State $state)
    $blocking=@($validation|Where-Object level -eq '错误')
        if($blocking.Count){$warnings.Add("项目存在 $($blocking.Count) 个实体引用问题，请在资产页检查；旧项目的历史分镜问题会保留但不再提供正式编辑入口。")}
    [PSCustomObject]@{State=$state;Warnings=@($warnings);OriginalSchema=$originalSchema;IsRecovery=[bool](Get-AIMangaProperty $parsed 'recovery_format' '') ;ProjectFilePath=[string](Get-AIMangaProperty $parsed 'project_file_path' '')}
}

function Get-AIMangaRecoveryPath {
    param([Parameter(Mandatory)][string]$RecoveryRoot,[Parameter(Mandatory)][string]$ProjectId)
    return (Join-Path $RecoveryRoot ($ProjectId+'.recovery.json'))
}

function Save-AIMangaRecoveryFile {
    param([Parameter(Mandatory)]$State,[string]$ProjectFilePath,[Parameter(Mandatory)][string]$RecoveryRoot,[Parameter(Mandatory)][string]$ProjectRoot)
    $normalized=ConvertTo-AIMangaProjectState $State
    $stored=Get-AIMangaStateForStorage $normalized $ProjectRoot
    $storedProjectPath=ConvertTo-AIMangaStoredPath $ProjectFilePath $ProjectRoot
    $wrapper=[PSCustomObject]@{recovery_format='1.0';saved_at=(Get-Date).ToString('o');project_file_path=$storedProjectPath;state=$stored}
    $path=Get-AIMangaRecoveryPath $RecoveryRoot $normalized.project_id
    Write-AIMangaJsonAtomic $wrapper $path | Out-Null
    return $path
}

function Clear-AIMangaRecoveryFile {
    param([Parameter(Mandatory)][string]$RecoveryRoot,[Parameter(Mandatory)][string]$ProjectId)
    $path=Get-AIMangaRecoveryPath $RecoveryRoot $ProjectId
    foreach($candidate in @($path,$path+'.bak')){if(Test-Path -LiteralPath $candidate -PathType Leaf){[IO.File]::Delete($candidate)}}
}

function Get-AIMangaRecoveryFiles {
    param([Parameter(Mandatory)][string]$RecoveryRoot)
    if(-not (Test-Path -LiteralPath $RecoveryRoot -PathType Container)){return @()}
    return @(Get-ChildItem -LiteralPath $RecoveryRoot -Filter '*.recovery.json' -File | Sort-Object LastWriteTime -Descending)
}

function Remove-AIMangaRecoveryFile {
    param([Parameter(Mandatory)][string]$Path)
    if(Test-Path -LiteralPath $Path -PathType Leaf){[IO.File]::Delete($Path)}
    if(Test-Path -LiteralPath ($Path+'.bak') -PathType Leaf){[IO.File]::Delete($Path+'.bak')}
}

Export-ModuleMember -Function New-AIMangaProjectState,ConvertTo-AIMangaProjectState,Save-AIMangaProjectFile,Read-AIMangaProjectFile,Save-AIMangaRecoveryFile,Clear-AIMangaRecoveryFile,Get-AIMangaRecoveryFiles,Remove-AIMangaRecoveryFile
