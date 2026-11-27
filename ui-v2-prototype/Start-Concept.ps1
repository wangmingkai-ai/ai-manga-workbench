param(
    [ValidateSet('Home','Script','Quality')][string]$PreviewPage = 'Home',
    [int]$PreviewWidth = 1440,
    [int]$PreviewHeight = 900,
    [ValidateSet(1.0,1.25,1.5)][double]$UiScale = 1.0,
    [string]$CapturePath = ''
)

$ErrorActionPreference = 'Stop'
$prototypeRoot = Split-Path -Parent $MyInvocation.MyCommand.Path

# 仅用于UI原型展示，不代表真实功能运行结果。
# This shell intentionally does not import project, model, quality or production modules.
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

function Import-XamlResource {
    param([Parameter(Mandatory=$true)][string]$Path)
    $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try { return [Windows.Markup.XamlReader]::Load($stream) }
    finally { $stream.Dispose() }
}

function Get-NamedControl {
    param([Parameter(Mandatory=$true)][string]$Name)
    $control = $window.FindName($Name)
    if ($null -eq $control) { throw "UI element not found: $Name" }
    return $control
}

function Save-ConceptCapture {
    param([Parameter(Mandatory=$true)][string]$Path)
    $window.UpdateLayout()
    $scale = [double]$UiScale
    $pixelWidth = [Math]::Max(1, [int][Math]::Round($window.ActualWidth * $scale))
    $pixelHeight = [Math]::Max(1, [int][Math]::Round($window.ActualHeight * $scale))
    $bitmap = New-Object Windows.Media.Imaging.RenderTargetBitmap($pixelWidth, $pixelHeight, (96 * $scale), (96 * $scale), [Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($window)
    $encoder = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $folder = Split-Path -Parent $Path
    if ($folder) { [void][IO.Directory]::CreateDirectory($folder) }
    $file = [IO.File]::Open($Path, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try { $encoder.Save($file) } finally { $file.Dispose() }
}

$application = [Windows.Application]::Current
if ($null -eq $application) { $application = New-Object Windows.Application }
$application.ShutdownMode = [Windows.ShutdownMode]::OnExplicitShutdown
$theme = Import-XamlResource (Join-Path $prototypeRoot 'Theme.xaml')
$application.Resources.MergedDictionaries.Add($theme)
$window = Import-XamlResource (Join-Path $prototypeRoot 'MainWindow.xaml')

$window.Width = [Math]::Max($window.MinWidth, $PreviewWidth / $UiScale)
$window.Height = [Math]::Max($window.MinHeight, $PreviewHeight / $UiScale)

$homePage = Get-NamedControl 'HomePage'
$scriptPage = Get-NamedControl 'ScriptPage'
$qualityPage = Get-NamedControl 'QualityPage'
$toastPanel = Get-NamedControl 'ToastPanel'
$toastText = Get-NamedControl 'ToastText'
$navHome = Get-NamedControl 'NavHome'
$navScript = Get-NamedControl 'NavScript'
$navQuality = Get-NamedControl 'NavQuality'
$navAbout = Get-NamedControl 'NavAbout'
$pages = @{ Home = $homePage; Script = $scriptPage; Quality = $qualityPage }
$navButtons = @{ Home = $navHome; Script = $navScript; Quality = $navQuality }

$script:ToastTimer = New-Object Windows.Threading.DispatcherTimer
$script:ToastTimer.Interval = [TimeSpan]::FromSeconds(2.4)
$script:ToastTimer.Add_Tick({
    $script:ToastTimer.Stop()
    $fade = New-Object Windows.Media.Animation.DoubleAnimation(1, 0, [Windows.Duration]([TimeSpan]::FromMilliseconds(180)))
    $toastPanel.BeginAnimation([Windows.UIElement]::OpacityProperty, $fade)
})

function Show-ConceptToast {
    param([string]$Message)
    $toastText.Text = $Message
    $toastPanel.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
    $toastPanel.Opacity = 1
    $script:ToastTimer.Stop()
    $script:ToastTimer.Start()
}

function Show-ConceptPage {
    param([ValidateSet('Home','Script','Quality')][string]$Name)
    foreach ($entry in $pages.GetEnumerator()) {
        $entry.Value.Visibility = if ($entry.Key -eq $Name) { 'Visible' } else { 'Collapsed' }
        $entry.Value.Opacity = if ($entry.Key -eq $Name) { 0 } else { 1 }
    }
    foreach ($entry in $navButtons.GetEnumerator()) {
        $entry.Value.Style = $window.FindResource($(if ($entry.Key -eq $Name) { 'NavButtonActive' } else { 'NavButton' }))
    }
    $animation = New-Object Windows.Media.Animation.DoubleAnimation(0, 1, [Windows.Duration]([TimeSpan]::FromMilliseconds(220)))
    $animation.EasingFunction = New-Object Windows.Media.Animation.CubicEase -Property @{ EasingMode = 'EaseOut' }
    $pages[$Name].BeginAnimation([Windows.UIElement]::OpacityProperty, $animation)
    $script:CurrentPage = $Name
}

function Toggle-ConceptMaximize {
    if ($window.WindowState -eq [Windows.WindowState]::Maximized) {
        $window.WindowState = [Windows.WindowState]::Normal
        (Get-NamedControl 'MaximizeButton').Content = '□'
    } else {
        $window.WindowState = [Windows.WindowState]::Maximized
        (Get-NamedControl 'MaximizeButton').Content = '❐'
    }
}

$navHome.Add_Click({ Show-ConceptPage 'Home' })
$navScript.Add_Click({ Show-ConceptPage 'Script' })
$navQuality.Add_Click({ Show-ConceptPage 'Quality' })
$navAbout.Add_Click({ Show-ConceptToast 'UI V2 CONCEPT · 视觉与信息架构验证原型' })
(Get-NamedControl 'CreateProjectButton').Add_Click({ Show-ConceptPage 'Script'; Show-ConceptToast '已进入虚构项目“雨夜便利店”（原型交互）' })
(Get-NamedControl 'OpenProjectButton').Add_Click({ Show-ConceptToast '原型未连接正式项目文件；现有WinForms入口保持不变' })
(Get-NamedControl 'TopOpenProject').Add_Click({ Show-ConceptToast '原型未读取任何正式数据' })
(Get-NamedControl 'ImportScriptButton').Add_Click({ Show-ConceptToast '导入入口仅作视觉演示，本轮不会读取文件' })

$analyzeButton = Get-NamedControl 'AnalyzeButton'
$analysisStatus = Get-NamedControl 'AnalysisStatus'
$analyzeButton.Add_Click({
    if (-not $analyzeButton.IsEnabled) { return }
    $analyzeButton.IsEnabled = $false
    $analyzeButton.Content = '正在分析…'
    $analysisStatus.Text = '本地解析中'
    $analysisStatus.Foreground = $window.FindResource('AccentHighlightBrush')
    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(1100)
    $timer.Add_Tick({
        $this.Stop()
        $analysisStatus.Text = '结构已解析'
        $analysisStatus.Foreground = $window.FindResource('SuccessBrush')
        $analyzeButton.Content = '分析当前剧本'
        $analyzeButton.IsEnabled = $true
        Show-ConceptToast '原型状态演示：2个场景、3个人物、2个道具'
    }.GetNewClosure())
    $timer.Start()
})

$repairButton = Get-NamedControl 'RepairButton'
$repairButton.Add_Click({
    (Get-NamedControl 'CurrentShotText').Text = '中近景。林川抬头看向旧电视，店员站在柜台后。镜头缓慢推近，系统音仅作为画外音出现。'
    (Get-NamedControl 'CharacterValue').Text = '林川 · 店员'
    (Get-NamedControl 'CharacterValue').Foreground = $window.FindResource('SuccessBrush')
    (Get-NamedControl 'QualityScore').Text = '94'
    (Get-NamedControl 'QualityScore').Foreground = $window.FindResource('SuccessBrush')
    (Get-NamedControl 'IssueCount').Text = '00'
    (Get-NamedControl 'IssueCount').Foreground = $window.FindResource('SuccessBrush')
    (Get-NamedControl 'RepairStatus').Text = '1 / 2 次修复 · 原型演示已完成'
    $repairButton.Content = '已修复（原型）'
    $repairButton.IsEnabled = $false
    Show-ConceptToast '仅演示修复前后状态，没有调用真实模型'
})

(Get-NamedControl 'MinimizeButton').Add_Click({ $window.WindowState = [Windows.WindowState]::Minimized })
(Get-NamedControl 'MaximizeButton').Add_Click({ Toggle-ConceptMaximize })
(Get-NamedControl 'CloseButton').Add_Click({ $window.Close() })

$titleBar = Get-NamedControl 'TitleBarDrag'
$titleBar.Add_MouseLeftButtonDown({
    param($sender, $eventArgs)
    if ($eventArgs.ClickCount -eq 2) { Toggle-ConceptMaximize; return }
    $source = $eventArgs.OriginalSource
    while ($null -ne $source -and $source -ne $titleBar) {
        if ($source -is [Windows.Controls.Button]) { return }
        $source = [Windows.Media.VisualTreeHelper]::GetParent($source)
    }
    if ($window.WindowState -eq [Windows.WindowState]::Normal) { $window.DragMove() }
})

$window.Add_ContentRendered({
    Show-ConceptPage $PreviewPage
    $window.ShowInTaskbar = $true
    $window.WindowState = [Windows.WindowState]::Normal
    $window.Activate() | Out-Null
    if ($CapturePath) {
        $captureTimer = New-Object Windows.Threading.DispatcherTimer
        $captureTimer.Interval = [TimeSpan]::FromMilliseconds(650)
        $captureTimer.Add_Tick({
            $this.Stop()
            Save-ConceptCapture -Path $CapturePath
            $window.Close()
        }.GetNewClosure())
        $captureTimer.Start()
    }
})

$window.Add_Closed({
    $script:ToastTimer.Stop()
    if ($CapturePath) { $application.Shutdown() }
})

[void]$window.ShowDialog()
