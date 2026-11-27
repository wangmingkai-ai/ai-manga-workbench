function Get-WpfCompactPath {
    param([string]$Path,[int]$MaximumLength=54)
    if([string]::IsNullOrWhiteSpace($Path)){return '尚未保存项目文件'}
    if($Path.Length-le$MaximumLength){return $Path}
    $root=[IO.Path]::GetPathRoot($Path);$name=[IO.Path]::GetFileName($Path)
    $remaining=$MaximumLength-$root.Length-$name.Length-4
    if($remaining-lt8){return $root+'…\'+$name}
    $middle=$Path.Substring($root.Length,[Math]::Min($remaining,$Path.Length-$root.Length-$name.Length))
    return $root+$middle+'…\'+$name
}

function Set-WpfWorkbenchPage {
    param([Parameter(Mandatory)]$PageMap,[Parameter(Mandatory)]$NavMap,[Parameter(Mandatory)][string]$Name,[Parameter(Mandatory)]$ResourceOwner)
    foreach($entry in $PageMap.GetEnumerator()){$entry.Value.Visibility=$(if($entry.Key-eq$Name){'Visible'}else{'Collapsed'});$entry.Value.Opacity=$(if($entry.Key-eq$Name){0}else{1})}
    foreach($entry in $NavMap.GetEnumerator()){$entry.Value.Style=$ResourceOwner.FindResource($(if($entry.Key-eq$Name){'NavButtonActive'}else{'NavButton'}))}
    $animation=[Windows.Media.Animation.DoubleAnimation]::new(0,1,[Windows.Duration]([TimeSpan]::FromMilliseconds(200)))
    $PageMap[$Name].BeginAnimation([Windows.UIElement]::OpacityProperty,$animation)
}

Export-ModuleMember -Function Get-WpfCompactPath,Set-WpfWorkbenchPage
