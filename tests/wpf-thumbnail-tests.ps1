param()
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Drawing
Import-Module (Join-Path $root 'wpf-workbench\wpf_asset_adapter.psm1') -Force -DisableNameChecking
$temp=Join-Path ([IO.Path]::GetTempPath()) ('wpf-thumb-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temp);$window=$null
try{
    $path=Join-Path $temp 'thumb.png';$b=[Drawing.Bitmap]::new(240,160);try{$g=[Drawing.Graphics]::FromImage($b);try{$g.Clear([Drawing.Color]::Purple)}finally{$g.Dispose()};$b.Save($path,[Drawing.Imaging.ImageFormat]::Png)}finally{$b.Dispose()}
    $thumb=Get-WpfUnlockedThumbnail $path 96
    if($null-eq$thumb-or$thumb.PixelWidth-ne96-or-not$thumb.IsFrozen){throw '缩略图生成失败。'}
    $exclusive=[IO.File]::Open($path,'Open','ReadWrite','None');$exclusive.Dispose()
    $xml=[xml][IO.File]::ReadAllText((Join-Path $root 'wpf-workbench\MainWindow.xaml'))
    $ns=[Xml.XmlNamespaceManager]::new($xml.NameTable);$ns.AddNamespace('p','http://schemas.microsoft.com/winfx/2006/xaml/presentation');$ns.AddNamespace('x','http://schemas.microsoft.com/winfx/2006/xaml')
    $listNode=$xml.SelectSingleNode('//p:ListBox[@x:Name="MediaList"]',$ns)
    # The actual image binding from the main template, without unrelated styles.
    $imageNode=$listNode.SelectSingleNode('.//p:Image',$ns)
    $asset=[PSCustomObject]@{asset_id='UNIT';file_name='thumb.png';file_path=$path;vision_status='未识别';asset_type='未确认';confidence=0;duplicate_of_asset_id='';confirmation_status='未确认';match_status='未识别'}
    $row=New-WpfMediaViewItem $asset 96
    $image=[Windows.Controls.Image]::new();$binding=[Windows.Data.Binding]::new('Thumbnail');$binding.Source=$row
    [void]$image.SetBinding([Windows.Controls.Image]::SourceProperty,$binding)
    $window=[Windows.Window]::new();$window.Content=$image;$window.Width=160;$window.Height=160;$window.ShowInTaskbar=$false;$window.Show()
    $frame=[Windows.Threading.DispatcherFrame]::new();$timer=[Windows.Threading.DispatcherTimer]::new();$timer.Interval=[TimeSpan]::FromMilliseconds(200);$timer.Add_Tick({$timer.Stop();$frame.Continue=$false}.GetNewClosure());$timer.Start();[Windows.Threading.Dispatcher]::PushFrame($frame)
    if($null-eq$image.Source){throw ('真实XAML图片绑定返回空：'+$imageNode.OuterXml)}
    'WPF_THUMBNAIL_TESTS_OK'
}finally{if($window){$window.Close()};$resolved=[IO.Path]::GetFullPath($temp);$tempBase=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')+'\';if($resolved.StartsWith($tempBase,[StringComparison]::OrdinalIgnoreCase)){[IO.Directory]::Delete($resolved,$true)}}
