[CmdletBinding()]
param([string]$ProjectRoot='',[switch]$Quick,[switch]$LayoutOnly)
$ErrorActionPreference='Stop'
if([string]::IsNullOrWhiteSpace($ProjectRoot)){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class UiCaptureNative {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hWnd, IntPtr hdcBlt, uint flags);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc callback, IntPtr extraData);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int count);
    public static IntPtr FindVisibleWindow(int processId, string titlePrefix) {
        IntPtr found=IntPtr.Zero;
        EnumWindows(delegate(IntPtr hWnd, IntPtr data) {
            uint pid; GetWindowThreadProcessId(hWnd, out pid);
            StringBuilder title=new StringBuilder(260); GetWindowText(hWnd,title,title.Capacity);
            if(pid==(uint)processId && IsWindowVisible(hWnd) && title.ToString().StartsWith(titlePrefix)){found=hWnd;return false;}
            return true;
        },IntPtr.Zero);
        return found;
    }
}
'@

$app=Join-Path $ProjectRoot 'AI漫剧生产工作台.ps1'
$legacySourceApp=@(Get-ChildItem -LiteralPath (Join-Path $ProjectRoot '旧版备份') -Directory -ErrorAction SilentlyContinue|Where-Object Name -like '*专业工作台UI重构前*'|Sort-Object LastWriteTime -Descending|ForEach-Object{Join-Path $_.FullName 'AI漫剧生产工作台.ps1'}|Where-Object{Test-Path -LiteralPath $_}|Select-Object -First 1)
$legacyStaging=Join-Path $ProjectRoot '便携运行环境\状态\ui-before-capture'
$allowedStaging=[IO.Path]::GetFullPath((Join-Path $ProjectRoot '便携运行环境\状态'))
$resolvedStaging=[IO.Path]::GetFullPath($legacyStaging)
if(-not$resolvedStaging.StartsWith($allowedStaging,[StringComparison]::OrdinalIgnoreCase)){throw'改造前截图临时目录超出允许范围。'}
if(Test-Path -LiteralPath $resolvedStaging){[IO.Directory]::Delete($resolvedStaging,$true)};[IO.Directory]::CreateDirectory($resolvedStaging)|Out-Null
if(-not$legacySourceApp.Count){throw'未找到改造前源代码备份。'}
Copy-Item -LiteralPath $legacySourceApp[0] -Destination (Join-Path $resolvedStaging 'AI漫剧生产工作台.ps1')
Get-ChildItem -LiteralPath $ProjectRoot -Filter '*.psm1' -File|ForEach-Object{Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $resolvedStaging $_.Name)}
$beforeApp=@(Join-Path $resolvedStaging 'AI漫剧生产工作台.ps1')
$output=Join-Path $ProjectRoot 'docs\portfolio-evidence'
if(-not(Test-Path -LiteralPath $output)){[IO.Directory]::CreateDirectory($output)|Out-Null}

function Save-WorkbenchCapture {
    param([string]$Name,[int]$Page=0,[string]$Scenario='Default',[int]$Width=1440,[int]$Height=900,[int]$Scale=100,[bool]$Legacy=$false)
    $targetApp=$(if($Legacy){$beforeApp[0]}else{$app});if(-not$targetApp){throw'未找到改造前源代码备份，无法生成对比截图。'}
    $arguments=@('-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',('"'+$targetApp+'"'),'-NoVision')
    if(-not$Legacy){$arguments+=@('-PortfolioPreview','-PreviewPage',$Page,'-PreviewScenario',$Scenario,'-PreviewWidth',$Width,'-PreviewHeight',$Height,'-PreviewScale',$Scale)}
    $process=Start-Process powershell.exe -ArgumentList $arguments -PassThru
    try{
        $handle=[IntPtr]::Zero
        $titlePrefix=$(if($Legacy){'AI漫剧便携工作流'}else{'AI漫剧生产工作台'})
        for($i=0;$i-lt160;$i++){$process.Refresh();if($process.HasExited){throw "工作台在显示窗口前退出：$Name（退出码 $($process.ExitCode)）"};$handle=[UiCaptureNative]::FindVisibleWindow($process.Id,$titlePrefix);if($null-ne$handle-and$handle.ToInt64()-ne0){break};Start-Sleep -Milliseconds 150}
        if($null-eq$handle-or$handle.ToInt64()-eq0){throw "工作台窗口未出现：$Name"}
        [UiCaptureNative]::SetForegroundWindow($handle)|Out-Null;Start-Sleep -Milliseconds 650
        $rect=New-Object UiCaptureNative+RECT;if(-not[UiCaptureNative]::GetWindowRect($handle,[ref]$rect)){throw '无法读取窗口尺寸。'}
        $bitmap=New-Object Drawing.Bitmap(($rect.Right-$rect.Left),($rect.Bottom-$rect.Top));$graphics=[Drawing.Graphics]::FromImage($bitmap)
        try{$hdc=$graphics.GetHdc();try{$printed=[UiCaptureNative]::PrintWindow($handle,$hdc,2)}finally{$graphics.ReleaseHdc($hdc)};if(-not$printed){$graphics.CopyFromScreen($rect.Left,$rect.Top,0,0,$bitmap.Size)};$path=Join-Path $output ($Name+'.png');$bitmap.Save($path,[Drawing.Imaging.ImageFormat]::Png)}finally{$graphics.Dispose();$bitmap.Dispose()}
        [PSCustomObject]@{Name=$Name;Path=$path;Width=$rect.Right-$rect.Left;Height=$rect.Bottom-$rect.Top;Scale=$Scale}
    }finally{
        if(-not$process.HasExited){$null=$process.CloseMainWindow();if(-not$process.WaitForExit(4000)){$process.Kill();$process.WaitForExit()}}
    }
}

$captures=@(
    @('before-main-workbench',0,'Default',1440,900,100,$true),
    @('after-main-workbench',0,'Default',1440,900,100,$false),
    @('page-01-project-script',0,'Default',1440,900,100,$false),
    @('page-02-assets',1,'Default',1440,900,100,$false),
    @('page-03-storyboard',2,'Default',1440,900,100,$false),
    @('page-04-quality-blocking',3,'Blocking',1440,900,100,$false),
    @('page-05-prompts',4,'Default',1440,900,100,$false),
    @('page-06-production-export',5,'Default',1440,900,100,$false),
    @('state-model-starting',0,'ModelStarting',1440,900,100,$false),
    @('state-auto-repair-before',3,'RepairBefore',1440,900,100,$false),
    @('state-auto-repair-after',3,'RepairAfter',1440,900,100,$false),
    @('layout-1280x720',2,'Default',1280,720,100,$false),
    @('layout-1920x1080',3,'Blocking',1920,1080,100,$false),
    @('layout-125-percent',0,'Default',1920,1080,125,$false),
    @('layout-150-percent',5,'Default',1920,1080,150,$false)
)
if($Quick){$captures=@(,$captures[0])}
if($LayoutOnly){$captures=@($captures|Where-Object{$_[0]-in@('layout-1920x1080','layout-125-percent','layout-150-percent')})}

try{$results=foreach($spec in $captures){Save-WorkbenchCapture -Name $spec[0] -Page $spec[1] -Scenario $spec[2] -Width $spec[3] -Height $spec[4] -Scale $spec[5] -Legacy $spec[6]};$results|Format-Table -AutoSize}
finally{if(Test-Path -LiteralPath $resolvedStaging){[IO.Directory]::Delete($resolvedStaging,$true)}}
