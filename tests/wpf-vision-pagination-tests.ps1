[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'wpf-workbench\wpf_vision_adapter.psm1') -Force -DisableNameChecking
function Assert-True {param([bool]$Condition,[string]$Message);if(-not$Condition){throw $Message}}

# Pagination-only fixtures; no model calls or invented recognition evidence.
foreach($count in @(0,1,24,25,48,49,73,104)){
    $assets=@(for($i=0;$i-lt$count;$i++){[PSCustomObject]@{asset_id=('A-{0:D3}'-f$i);file_name=('图-{0:D3}.png'-f$i)}})
    $before=ConvertTo-Json -InputObject $assets -Depth 5 -Compress
    $expectedPages=[int][math]::Max(1,[math]::Ceiling($count/24.0));$ids=@()
    for($index=0;$index-lt$expectedPages;$index++){
        $page=Get-WpfVisionMediaPage -Assets $assets -PageIndex $index
        Assert-True ($page.PageCount-eq$expectedPages-and$page.PageIndex-eq$index) "页数/页码错误：$count"
        Assert-True ($page.Items.Count-eq[math]::Min(24,$count-$index*24)) "当前页数量错误：$count"
        Assert-True ($page.CanPrevious-eq($index-gt0)-and$page.CanNext-eq($index-lt$expectedPages-1)) '翻页边界错误。'
        $ids+=@($page.Items|ForEach-Object {$_.asset_id})
        if($count){Assert-True ($page.First-eq$index*24+1-and$page.Last-eq[math]::Min(($index+1)*24,$count)) '图片范围错误。'}
        else{Assert-True ($page.First-eq0-and$page.Last-eq0) '空列表范围必须为0。'}
    }
    Assert-True ($ids.Count-eq$count-and@($ids|Sort-Object -Unique).Count-eq$count) '分页漏项或重复。'
    Assert-True ((Get-WpfVisionMediaPage $assets -PageIndex -9).PageIndex-eq0) '负页码未限制。'
    Assert-True ((Get-WpfVisionMediaPage $assets -PageIndex 999).PageIndex-eq$expectedPages-1) '越界页码未限制。'
    Assert-True ($before-eq(ConvertTo-Json -InputObject $assets -Depth 5 -Compress)) '分页修改了素材状态。'
}
$first=Get-WpfVisionMediaPage -Assets @((1..48)|ForEach-Object {[PSCustomObject]@{asset_id=$_}}) -PageIndex 1
Assert-True ($first.First-eq25-and$first.Last-eq48-and$first.Text-like'*25–48 / 48 张*') '48张第二页提示错误。'

# Real WPF ListBox fixture plus the actual main script's button bodies. This
# regression is not a substitute for a real workbench acceptance screenshot.
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
function Pump-Layout {
    $frame=New-Object Windows.Threading.DispatcherFrame
    $timer=New-Object Windows.Threading.DispatcherTimer
    $timer.Interval=[TimeSpan]::FromMilliseconds(100)
    $timer.Add_Tick({$timer.Stop();$frame.Continue=$false}.GetNewClosure())
    $timer.Start();try{[Windows.Threading.Dispatcher]::PushFrame($frame)}finally{$timer.Stop()}
}
function Find-ScrollViewer {param($Node)
    if($Node-is[Windows.Controls.ScrollViewer]){return $Node}
    for($i=0;$i-lt[Windows.Media.VisualTreeHelper]::GetChildrenCount($Node);$i++){
        $found=Find-ScrollViewer ([Windows.Media.VisualTreeHelper]::GetChild($Node,$i));if($found){return $found}
    }
}
$errors=$null;$tokens=$null;$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'wpf-workbench\Start-Workbench.ps1'),[ref]$tokens,[ref]$errors)
Assert-True (-not$errors.Count) '主脚本语法错误。'
function Get-ButtonBody {param([string]$Name)
    $nodes=@($ast.FindAll({param($n) $n-is[Management.Automation.Language.InvokeMemberExpressionAst]-and$n.Member.Value-eq'Add_Click'-and$n.Expression-is[Management.Automation.Language.MemberExpressionAst]-and$n.Expression.Member.Value-eq$Name},$true))
    Assert-True ($nodes.Count-eq1) "未找到实际按钮事件：$Name"
    $text=$nodes[0].Arguments[0].ScriptBlock.Extent.Text
    return [scriptblock]::Create($text.Substring(1,$text.Length-2))
}
$previous=Get-ButtonBody 'PreviousMediaPageButton';$next=Get-ButtonBody 'NextMediaPageButton'
$script:TestAssets=@((1..48)|ForEach-Object {[PSCustomObject]@{asset_id=$_;file_name="图片$_"}})
$script:MediaPage=0;$script:MediaPageSize=24
$list=New-Object Windows.Controls.ListBox;$list.Height=180
$ui=@{MediaList=$list}
function Update-AssetsUi {
    $page=Get-WpfVisionMediaPage $script:TestAssets $script:MediaPage $script:MediaPageSize
    $script:MediaPage=$page.PageIndex;$ui.MediaList.ItemsSource=$page.Items
}
$window=New-Object Windows.Window;$window.Title='临时分页回归测试';$window.Width=360;$window.Height=240;$window.Content=$list;$window.ShowInTaskbar=$false
try{
    Update-AssetsUi;$window.Show();Pump-Layout
    $viewer=Find-ScrollViewer $list;Assert-True ($null-ne$viewer) '找不到WPF滚动容器。'
    $viewer.ScrollToEnd();Pump-Layout;Assert-True ($viewer.VerticalOffset-gt0) '未复现滚动状态。'
    & $next;Pump-Layout
    Assert-True ($script:MediaPage-eq1-and$list.Items.Count-eq24-and$list.Items[0].asset_id-eq25) '下一页显示错误。'
    Assert-True ($viewer.VerticalOffset-eq0) '下一页没有回到顶部。'
    $viewer.ScrollToEnd();Pump-Layout
    & $previous;Pump-Layout
    Assert-True ($script:MediaPage-eq0-and$list.Items[0].asset_id-eq1) '上一页显示错误。'
    Assert-True ($viewer.VerticalOffset-eq0) '上一页没有回到顶部。'
    'WPF_VISION_PAGINATION_TESTS_OK'
}finally{$window.Close()}
