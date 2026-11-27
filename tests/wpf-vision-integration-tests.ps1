[CmdletBinding()]
param()

$ErrorActionPreference='Stop';Set-StrictMode -Version 2
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Import-Module (Join-Path $root 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'unified_state.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'unified_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'wpf-workbench\wpf_vision_adapter.psm1') -Force -DisableNameChecking
function Assert-True {param([bool]$Condition,[string]$Message);if(-not$Condition){throw $Message}}
function New-TestImage {param([string]$Path,[int]$Width,[int]$Height,[Drawing.Color]$Color,[string]$Label);$b=[Drawing.Bitmap]::new($Width,$Height);$g=[Drawing.Graphics]::FromImage($b);try{$g.Clear($Color);$font=[Drawing.Font]::new('Arial',24);try{$g.DrawString($Label,$font,[Drawing.Brushes]::White,15,15)}finally{$font.Dispose()};$b.Save($Path,[Drawing.Imaging.ImageFormat]::Png)}finally{$g.Dispose();$b.Dispose()}}
Add-Type -AssemblyName System.Drawing
$temp=Join-Path ([IO.Path]::GetTempPath()) ('aimanga-wpf-vision-'+[guid]::NewGuid().ToString('N'));[IO.Directory]::CreateDirectory($temp)|Out-Null
try{
    $source=Join-Path $temp 'source';$output=Join-Path $temp 'output';[IO.Directory]::CreateDirectory($source)|Out-Null
    New-TestImage (Join-Path $source '人物.png') 640 640 ([Drawing.Color]::DarkSlateBlue) 'PERSON'
    New-TestImage (Join-Path $source '场景.png') 960 540 ([Drawing.Color]::DarkGreen) 'SCENE'
    New-TestImage (Join-Path $source '道具.png') 640 480 ([Drawing.Color]::DarkRed) 'PROP'
    New-TestImage (Join-Path $source '大图.png') 2400 1800 ([Drawing.Color]::DarkCyan) 'LARGE'
    Copy-Item -LiteralPath (Join-Path $source '人物.png') -Destination (Join-Path $source '人物副本.png')
    [IO.File]::WriteAllText((Join-Path $source '损坏.png'),'not an image')
    [IO.File]::WriteAllText((Join-Path $source '忽略.gif'),'unsupported')
    $before=@{};Get-ChildItem -LiteralPath $source -File|ForEach-Object{$before[$_.Name]=(Get-FileHash $_.FullName -Algorithm SHA256).Hash}
    $scan=Get-WpfVisionScanPaths -Folders @($source) -Recurse $false;Assert-True ($scan.Paths.Count-eq6) '支持格式扫描数量错误。';Assert-True ($scan.Skipped.Count-eq1) '不支持格式未进入跳过列表。'
    $state=New-AIMangaProjectState -ProjectName '视觉接入测试' -ReferenceLibrary (Join-Path $root '素材库');$state.asset_organizer.skipped_files=@($scan.Skipped);$state.characters=@((New-UnifiedCharacter 'CHAR-TEST' '人物'));$state.scenes=@((New-UnifiedScene 'SCENE-TEST' '场景' '场景' '' '' ''));$state.props=@((New-UnifiedProp 'PROP-TEST' '道具'))
    $emptySource=Join-Path $temp 'empty';[IO.Directory]::CreateDirectory($emptySource)|Out-Null
    $emptyScan=Get-WpfVisionScanPaths -Folders @($emptySource)
    $emptyResult=Register-WpfVisionAssets -State $state -Paths $emptyScan.Paths -ProjectRoot $root
    Assert-True ($emptyResult.Added.Count-eq0-and$emptyResult.Skipped.Count-eq0-and$state.assets.Count-eq0) '空目录登记应安全返回且不改动素材。'
    $registered=Register-WpfVisionAssets $state $scan.Paths $root;Assert-True ($registered.Added.Count-eq6) '素材登记数量错误。';Assert-True (@($state.assets|Where-Object duplicate_of_asset_id).Count-eq1) '重复图片未提示。';Assert-True (@($state.assets|Where-Object{$_.vision_error_code-eq'DAMAGED_IMAGE'}).Count-eq1) '损坏图片未隔离。';Assert-True (@($state.assets|Where-Object{$_.width-eq2400}).Count-eq1) '大图尺寸没有登记。'
    foreach($asset in @($state.assets|Where-Object{$_.vision_status-eq'未识别'})){$category=$(if($asset.file_name-like'人物*'){'人物'}elseif($asset.file_name-like'场景*'){'场景'}elseif($asset.file_name-like'道具*'){'道具'}else{'待确认'});$result=[PSCustomObject]@{category=$category;suggestedName=[IO.Path]::GetFileNameWithoutExtension($asset.file_name);description='测试识别';visualEvidence='测试依据';confidence=$(if($category-eq'待确认'){.4}else{.92});seconds=5.4};Set-WpfVisionResult $state $asset.asset_id $result|Out-Null}
    $person=@($state.assets|Where-Object{$_.file_name-eq'人物.png'})[0];Assert-True ($person.linked_entity_id-eq'CHAR-TEST') '人物建议关联没有使用稳定ID。';Confirm-WpfVisionAsset $state $person.asset_id '人物' '人物' '人物' 'CHAR-TEST'|Out-Null
    $cached=@(Get-WpfVisionCachedResult $state $person);Assert-True ($cached.Count-eq1) '有效识别没有写入项目缓存。';Set-WpfVisionResult $state $person.asset_id $cached[0] -FromCache|Out-Null;Assert-True ($person.vision_status-eq'已复用缓存') '重复识别没有复用缓存。'
    foreach($asset in @($state.assets|Where-Object{$_.confidence-ge.75-and$_.linked_entity_id})){Confirm-WpfVisionAsset $state $asset.asset_id $asset.ai_category $asset.suggested_name $asset.linked_entity_type $asset.linked_entity_id|Out-Null}
    $project=Join-Path $temp 'vision.aimanju.json';Save-AIMangaProjectFile $state $project $root|Out-Null;$loaded=Read-AIMangaProjectFile $project $root;Assert-True (@($loaded.State.vision_cache).Count-gt0) '保存重开后识别缓存丢失。';Assert-True (@($loaded.State.assets|Where-Object{$_.confirmation_status-eq'已确认'}).Count-gt0) '保存重开后人工确认丢失。';Assert-True (@($loaded.State.asset_organizer.skipped_files).Count-eq1) '保存重开后扫描跳过清单丢失。'
    try{New-WpfVisionCopyPlan $state (Join-Path $source 'inside')|Out-Null;throw '来源内部输出被错误接受'}catch{if($_.Exception.Message-eq'来源内部输出被错误接受'){throw}}
    $plan=New-WpfVisionCopyPlan $state $output;$copy=Invoke-UnifiedCopy $plan $output;Assert-True ($copy.copiedCount-eq5) '安全复制成功数量错误。';Assert-True ($copy.summary.skipped-eq2) '损坏图片和不支持格式没有完整进入报告跳过项。';Assert-True (Test-Path (Join-Path $copy.resultRoot '人物')) '人物目录未生成。';Assert-True (Test-Path (Join-Path $copy.resultRoot '场景')) '场景目录未生成。';Assert-True (Test-Path (Join-Path $copy.resultRoot '道具')) '道具目录未生成。';Assert-True (Test-Path (Join-Path $copy.resultRoot '待确认')) '待确认目录未生成。';Assert-True (Test-Path (Join-Path $copy.reportDir '整理报告摘要.json')) '报告摘要未生成。'
    foreach($item in Get-ChildItem -LiteralPath $source -File){Assert-True ((Get-FileHash $item.FullName -Algorithm SHA256).Hash-eq$before[$item.Name]) "原图被修改：$($item.Name)"}
    'WPF_VISION_INTEGRATION_TESTS_OK'
}finally{if((Test-Path -LiteralPath $temp)-and([IO.Path]::GetFullPath($temp)).StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()),[StringComparison]::OrdinalIgnoreCase)){[IO.Directory]::Delete($temp,$true)}}
