$projectRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $projectRoot 'project_lifecycle.psm1') -Force -DisableNameChecking -Global

function New-WpfWorkbenchSession {
    param([Parameter(Mandatory)][string]$ProjectRoot,[Parameter(Mandatory)][string]$RecoveryRoot)
    $state = New-AIMangaProjectState -ProjectName '未命名项目' -ReferenceLibrary (Join-Path $ProjectRoot '素材库')
    [PSCustomObject]@{
        State = $state
        ProjectFilePath = ''
        IsDirty = $false
        RecoveryRoot = $RecoveryRoot
        ProjectRoot = $ProjectRoot
        TextModelStatus = '未启动'
        VisionModelStatus = '未启动'
        CurrentTask = $null
        TaskCanCancel = $false
        LastErrorSummary = ''
        SuppressUiEvents = $false
    }
}

function Set-WpfSessionState {
    param([Parameter(Mandatory)]$Session,[Parameter(Mandatory)]$State,[string]$ProjectFilePath='', [bool]$Dirty=$false)
    $Session.State = ConvertTo-AIMangaProjectState $State
    $Session.ProjectFilePath = $ProjectFilePath
    $Session.IsDirty = $Dirty
    return $Session.State
}

function New-WpfSessionProject {
    param([Parameter(Mandatory)]$Session)
    $state = New-AIMangaProjectState -ProjectName '未命名项目' -ReferenceLibrary (Join-Path $Session.ProjectRoot '素材库')
    Set-WpfSessionState -Session $Session -State $state -Dirty $true | Out-Null
    return $Session.State
}

function Get-WpfSessionProjectFolder {
    param([Parameter(Mandatory)]$Session)
    if([string]::IsNullOrWhiteSpace([string]$Session.ProjectFilePath)){return ''}
    return (Split-Path -Parent ([IO.Path]::GetFullPath([string]$Session.ProjectFilePath)))
}

function Get-WpfProjectFileFromFolder {
    param([Parameter(Mandatory)][string]$Folder)
    if(-not(Test-Path -LiteralPath $Folder -PathType Container)){throw "项目文件夹不存在：$Folder"}
    $resolved=[IO.Path]::GetFullPath($Folder)
    $preferred=Join-Path $resolved '项目.aimanju.json'
    if(Test-Path -LiteralPath $preferred -PathType Leaf){return $preferred}
    $files=@(Get-ChildItem -LiteralPath $resolved -File -Filter '*.aimanju.json' | Sort-Object Name)
    if($files.Count-eq0){throw '所选文件夹中没有找到项目.aimanju.json或其他.aimanju.json项目文件。'}
    if($files.Count-gt1){throw '所选文件夹包含多个项目文件。请保留一个项目文件，或将要打开的项目放入独立文件夹。'}
    return $files[0].FullName
}

function New-WpfSessionProjectFolder {
    param([Parameter(Mandatory)]$Session,[Parameter(Mandatory)][string]$Folder,[Parameter(Mandatory)][string]$ProjectName)
    $resolved=[IO.Path]::GetFullPath($Folder)
    [void][IO.Directory]::CreateDirectory($resolved)
    $projectFile=Join-Path $resolved '项目.aimanju.json'
    if(Test-Path -LiteralPath $projectFile){throw '目标文件夹已经包含项目.aimanju.json，不能覆盖现有项目。'}
    $state=New-AIMangaProjectState -ProjectName $ProjectName -ReferenceLibrary (Join-Path $Session.ProjectRoot '素材库')
    $state.asset_organizer.output_root=$resolved
    Set-WpfSessionState -Session $Session -State $state -ProjectFilePath $projectFile -Dirty $true | Out-Null
    Save-WpfSessionProject -Session $Session -Path $projectFile | Out-Null
    return $Session.State
}

function Open-WpfSessionProjectFolder {
    param([Parameter(Mandatory)]$Session,[Parameter(Mandatory)][string]$Folder)
    $resolved=[IO.Path]::GetFullPath($Folder)
    $projectFile=Get-WpfProjectFileFromFolder -Folder $resolved
    $loaded=Open-WpfSessionProject -Session $Session -Path $projectFile
    # Older project files are migrated in memory; they are not overwritten merely by opening.
    $Session.State.asset_organizer.output_root=$resolved
    $Session.IsDirty=$false
    return $loaded
}

function Open-WpfSessionProject {
    param([Parameter(Mandatory)]$Session,[Parameter(Mandatory)][string]$Path)
    # Read and validate before replacing the active state.
    $loaded = Read-AIMangaProjectFile -Path $Path -ProjectRoot $Session.ProjectRoot
    Set-WpfSessionState -Session $Session -State $loaded.State -ProjectFilePath $Path -Dirty $false | Out-Null
    return $loaded
}

function Save-WpfSessionProject {
    param([Parameter(Mandatory)]$Session,[Parameter(Mandatory)][string]$Path)
    $saved = Save-AIMangaProjectFile -State $Session.State -Path $Path -ProjectRoot $Session.ProjectRoot
    $Session.State = $saved
    $Session.ProjectFilePath = $Path
    $Session.IsDirty = $false
    Clear-AIMangaRecoveryFile -RecoveryRoot $Session.RecoveryRoot -ProjectId $Session.State.project_id
    return $saved
}

function Update-WpfSessionScriptFields {
    param(
        [Parameter(Mandatory)]$Session,
        [string]$ProjectName,
        [string]$EpisodeHint,
        [string]$SourceFile,
        [string]$SourceText,
        [switch]$MarkDirty
    )
    $state = $Session.State
    $fields=@{project_name=$(if([string]::IsNullOrWhiteSpace($ProjectName)){'未命名项目'}else{$ProjectName.Trim()});episode_hint=$EpisodeHint;source_file=$SourceFile;source_text=$SourceText}
    $changed=$false
    foreach($key in $fields.Keys){if([string]$state.$key-cne[string]$fields[$key]){$state.$key=$fields[$key];$changed=$true}}
    if($changed){$state.updated_at=(Get-Date).ToString('o');if($MarkDirty){$Session.IsDirty=$true}}
    return $state
}

function Import-WpfScriptFile {
    param([Parameter(Mandatory)]$Session,[Parameter(Mandatory)][string]$Path)
    $extension=[IO.Path]::GetExtension($Path).ToLowerInvariant()
    if($extension -notin @('.txt','.md')){throw '仅支持TXT和MD剧本文件。请先转换为UTF-8文本。'}
    if(-not(Test-Path -LiteralPath $Path -PathType Leaf)){throw '所选剧本文件不存在。'}
    $bytes=[IO.File]::ReadAllBytes($Path)
    try{
        if($bytes.Length-ge3-and$bytes[0]-eq0xEF-and$bytes[1]-eq0xBB-and$bytes[2]-eq0xBF){$text=(New-Object Text.UTF8Encoding($true,$true)).GetString($bytes,3,$bytes.Length-3)}
        elseif($bytes.Length-ge2-and$bytes[0]-eq0xFF-and$bytes[1]-eq0xFE){$text=[Text.Encoding]::Unicode.GetString($bytes,2,$bytes.Length-2)}
        elseif($bytes.Length-ge2-and$bytes[0]-eq0xFE-and$bytes[1]-eq0xFF){$text=[Text.Encoding]::BigEndianUnicode.GetString($bytes,2,$bytes.Length-2)}
        else{$text=(New-Object Text.UTF8Encoding($false,$true)).GetString($bytes)}
    }catch{throw '无法按UTF-8读取该剧本。请先将文件另存为UTF-8编码后重试。'}
    $Session.State.source_file=$Path
    $Session.State.source_text=$text
    $Session.State.updated_at=(Get-Date).ToString('o')
    $Session.IsDirty=$true
    return $text
}

function Save-WpfSessionRecovery {
    param([Parameter(Mandatory)]$Session)
    if(-not$Session.IsDirty){return $null}
    return Save-AIMangaRecoveryFile -State $Session.State -ProjectFilePath $Session.ProjectFilePath -RecoveryRoot $Session.RecoveryRoot -ProjectRoot $Session.ProjectRoot
}

function Get-WpfSessionRecoveryFiles { param([Parameter(Mandatory)]$Session); return @(Get-AIMangaRecoveryFiles -RecoveryRoot $Session.RecoveryRoot) }
function Read-WpfSessionRecovery { param([Parameter(Mandatory)]$Session,[Parameter(Mandatory)][string]$Path); return Read-AIMangaProjectFile -Path $Path -ProjectRoot $Session.ProjectRoot }
function Remove-WpfSessionRecovery { param([Parameter(Mandatory)][string]$Path); Remove-AIMangaRecoveryFile -Path $Path }

Export-ModuleMember -Function New-WpfWorkbenchSession,Set-WpfSessionState,New-WpfSessionProject,Get-WpfSessionProjectFolder,Get-WpfProjectFileFromFolder,New-WpfSessionProjectFolder,Open-WpfSessionProjectFolder,Open-WpfSessionProject,Save-WpfSessionProject,Update-WpfSessionScriptFields,Import-WpfScriptFile,Save-WpfSessionRecovery,Get-WpfSessionRecoveryFiles,Read-WpfSessionRecovery,Remove-WpfSessionRecovery
