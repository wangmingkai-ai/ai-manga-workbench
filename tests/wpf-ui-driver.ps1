param([string]$Action='Dump',[string]$Id='',[string]$Name='',[string]$Value='',[string]$Path='',[int]$ProcessId=0)
$ErrorActionPreference='Stop'
$testRoot=Split-Path -Parent $MyInvocation.MyCommand.Path
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,System.Windows.Forms,System.Drawing
Add-Type @'
using System; using System.Runtime.InteropServices;
public class C1Native { [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h); [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h,int c); [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y); [DllImport("user32.dll")] public static extern void mouse_event(uint f,uint x,uint y,uint d,UIntPtr e); [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr h,uint m,IntPtr w,string text); [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h,uint m,IntPtr w,IntPtr l); }
'@
if($Action-eq'Launch'){throw 'Launch separately and supply the exact owned process ID.'}
if($ProcessId-le0){throw '必须明确指定目标工作台进程，禁止自动选择用户窗口。'}
$desktop=[Windows.Automation.AutomationElement]::RootElement
$condition=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ProcessIdProperty,$ProcessId)
if($Action-eq'SelectMedia'){
    $workbench=[Windows.Automation.AutomationElement]::FromHandle((Get-Process -Id $ProcessId).MainWindowHandle)
    if(-not$workbench-or$workbench.Current.AutomationId-ne'WorkbenchWindow'){throw '找不到指定进程的WPF主窗口。'}
    $list=$workbench.FindFirst([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::AutomationIdProperty,'MediaList'))
    $scroll=$list.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern)
    if($scroll.Current.VerticallyScrollable){$scroll.SetScrollPercent(-1,0)}
    for($i=0;$i-lt40;$i++){
        $text=$list.FindFirst([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,$Value))
        if($text-and-not$text.Current.IsOffscreen){
            $item=$text
            while($item-and$item.Current.ControlType-ne[Windows.Automation.ControlType]::ListItem){$item=[Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($item)}
            if($item){$item.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select();Write-Output ('SELECTED '+$Value);exit}
        }
        if(-not$scroll.Current.VerticallyScrollable-or$scroll.Current.VerticalScrollPercent-ge100){break}
        $scroll.Scroll([Windows.Automation.ScrollAmount]::NoAmount,[Windows.Automation.ScrollAmount]::SmallIncrement);Start-Sleep -Milliseconds 80
    }
    throw "素材不在当前页/筛选中：$Value"
}
$all=$desktop.FindAll([Windows.Automation.TreeScope]::Descendants,$condition)
if($Action-eq'Dump'){
    @(foreach($e in $all){try{if(-not$e.Current.IsOffscreen){[PSCustomObject]@{Id=$e.Current.AutomationId;Name=$e.Current.Name;Type=$e.Current.ControlType.ProgrammaticName;Enabled=$e.Current.IsEnabled}}}catch{}})|ConvertTo-Json -Depth 3 -Compress
    exit
}
$target=$null
if($Action-eq'Click'){foreach($e in $all){if($e.Current.ControlType-eq[Windows.Automation.ControlType]::Button-and(($Id-and$e.Current.AutomationId-eq$Id)-or($Name-and$e.Current.Name-eq$Name))-and-not$e.Current.IsOffscreen){$target=$e;break}}}
if($Action-in@('Set','Paste','TypeNative')) {foreach($e in $all){if($e.Current.ControlType-eq[Windows.Automation.ControlType]::Edit-and(($Id-and$e.Current.AutomationId-eq$Id)-or($Name-and$e.Current.Name-eq$Name))-and-not$e.Current.IsOffscreen){$target=$e;break}}}
if($null-eq$target){foreach($e in $all){if(($Id-and$e.Current.AutomationId-eq$Id)-or($Name-and$e.Current.Name-eq$Name)){if(-not$e.Current.IsOffscreen){$target=$e;break}}}}
if($null-eq$target){foreach($e in $all){if(($Id-and$e.Current.AutomationId-eq$Id)-or($Name-and$e.Current.Name-eq$Name)){$scroll=$null;if($e.TryGetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern,[ref]$scroll)){$scroll.ScrollIntoView();$target=$e;break}}}}
if($Action-eq'Capture'){
    $nativeHandle=(Get-Process -Id $ProcessId).MainWindowHandle
    if($nativeHandle-eq[IntPtr]::Zero){throw 'Main window handle unavailable.'}
    $win=[Windows.Automation.AutomationElement]::FromHandle($nativeHandle)
    [C1Native]::ShowWindow([IntPtr]$nativeHandle,9)|Out-Null;[C1Native]::SetForegroundWindow([IntPtr]$nativeHandle)|Out-Null;Start-Sleep -Milliseconds 400
    $rect=$win.Current.BoundingRectangle;$b=[Drawing.Bitmap]::new([int]$rect.Width,[int]$rect.Height);$g=[Drawing.Graphics]::FromImage($b)
    try{$g.CopyFromScreen([int]$rect.Left,[int]$rect.Top,0,0,$b.Size);$b.Save($Path,[Drawing.Imaging.ImageFormat]::Png)}finally{$g.Dispose();$b.Dispose()};Write-Output $Path;exit
}
if($Action-eq'Key'){
    $win=@($all|Where-Object{$_.Current.ControlType-eq[Windows.Automation.ControlType]::Window}|Select-Object -Last 1)[0]
    [C1Native]::SetForegroundWindow([IntPtr]$win.Current.NativeWindowHandle)|Out-Null;Start-Sleep -Milliseconds 200;[Windows.Forms.SendKeys]::SendWait($Value);exit
}
if($null-eq$target){throw "Control not found Id=$Id Name=$Name"}
switch($Action){
    'Toggle'{$pattern=$target.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern);$pattern.Toggle();Write-Output ('TOGGLE_STATE='+$pattern.Current.ToggleState)}
    'TypeNative'{$handle=[IntPtr]$target.Current.NativeWindowHandle;if(-not$handle){throw 'Native edit handle unavailable'};[C1Native]::SendMessage($handle,177,[IntPtr]::Zero,[IntPtr]::new(-1))|Out-Null;[C1Native]::SendMessage($handle,258,[IntPtr]::new(8),[IntPtr]::Zero)|Out-Null;foreach($character in $Value.ToCharArray()){[C1Native]::SendMessage($handle,258,[IntPtr]::new([int]$character),[IntPtr]::Zero)|Out-Null}}
    'Paste'{$win=@($all|Where-Object{$_.Current.ControlType-eq[Windows.Automation.ControlType]::Window}|Select-Object -Last 1)[0];[C1Native]::SetForegroundWindow([IntPtr]$win.Current.NativeWindowHandle)|Out-Null;$rect=$target.Current.BoundingRectangle;[C1Native]::SetCursorPos([int]($rect.Left+$rect.Width/2),[int]($rect.Top+$rect.Height/2))|Out-Null;[C1Native]::mouse_event(2,0,0,0,[UIntPtr]::Zero);[C1Native]::mouse_event(4,0,0,0,[UIntPtr]::Zero);Start-Sleep -Milliseconds 100;[Windows.Forms.Clipboard]::SetText($Value);[Windows.Forms.SendKeys]::SendWait('^a');[Windows.Forms.SendKeys]::SendWait('^v')}
    'Click'{if($target.Current.IsEnabled-eq$false){throw 'Control disabled'};$pattern=$null;if($target.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$pattern)){$pattern.Invoke()}elseif($target.TryGetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern,[ref]$pattern)){$pattern.Select()}else{$rect=$target.Current.BoundingRectangle;[C1Native]::SetCursorPos([int]($rect.Left+$rect.Width/2),[int]($rect.Top+$rect.Height/2))|Out-Null;[C1Native]::mouse_event(2,0,0,0,[UIntPtr]::Zero);[C1Native]::mouse_event(4,0,0,0,[UIntPtr]::Zero)}}
    'Set'{$pattern=$null;$set=$false;if($target.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$pattern)){try{$pattern.SetValue($Value);$set=$true}catch{}};if(-not$set-and$target.Current.NativeWindowHandle){[C1Native]::SendMessage([IntPtr]$target.Current.NativeWindowHandle,12,[IntPtr]::Zero,$Value)|Out-Null;$set=$true};if(-not$set){$target.SetFocus();[Windows.Forms.SendKeys]::SendWait('^a');[Windows.Forms.SendKeys]::SendWait($Value)}}
    'Get'{$pattern=$null;if($target.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$pattern)){$pattern.Current.Value}else{$target.Current.Name}}
    'Expand'{$target.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()}
    'Choose'{$target.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Expand();Start-Sleep -Milliseconds 100;$item=$target.FindFirst([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,$Value));if(-not$item){throw "选项不存在：$Value"};$item.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()}
}
Start-Sleep -Milliseconds 300
Write-Output ('UIA_OK '+$Action+' '+$Id+' '+$Name)
