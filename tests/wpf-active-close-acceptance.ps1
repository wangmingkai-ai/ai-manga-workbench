param([Parameter(Mandatory=$true)][int]$ProcessId,[Parameter(Mandatory=$true)][string]$EvidencePath)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
Add-Type 'using System;using System.Runtime.InteropServices;public class C1CloseNative { [DllImport("user32.dll")]public static extern bool PostMessage(IntPtr h,uint m,IntPtr w,IntPtr l); }'
$root=[Windows.Automation.AutomationElement]::FromHandle((Get-Process -Id $ProcessId).MainWindowHandle)
if($root.Current.AutomationId-ne'WorkbenchWindow'){throw 'Not the explicitly selected WPF workbench.'}
function Find-Control([string]$id){$root.FindFirst([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::AutomationIdProperty,$id))}
$button=Find-Control 'RecognizeSelectedButton'
$detail=(Find-Control 'MediaPathText').Current.Name
if(-not$button.Current.IsEnabled){throw 'Selected recognition button is disabled.'}
$result=[ordered]@{rootPID=$ProcessId;selectedDetail=$detail;buttonEnabled=$true;activeObserved=$false;normalClosePosted=$false;modelPID=0;rootStillRunning=$true;modelStillRunning=$true;portsAfter=@()}
$button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
$deadline=(Get-Date).AddSeconds(55)
while((Get-Date)-lt$deadline){
    $task=(Find-Control 'TaskNameText').Current.Name
    if($task-match'GPU图片识别'){
        $result.activeObserved=$true;$result.taskAtClose=$task
        $listener=Get-NetTCPConnection -State Listen -LocalPort 11434 -ErrorAction SilentlyContinue|Select-Object -First 1
        if($listener){$result.modelPID=[int]$listener.OwningProcess}
        if(-not$result.modelPID){throw 'Visual service ownership could not be recorded.'}
        $runtime=(Get-Process -Id $result.modelPID).MainModule.FileName
        $result.ollamaPs=((& $runtime ps 2>&1)-join "`n")
        $result.normalClosePosted=[C1CloseNative]::PostMessage([IntPtr]$root.Current.NativeWindowHandle,16,[IntPtr]::Zero,[IntPtr]::Zero)
        break
    }
    Start-Sleep -Milliseconds 150
}
if(-not$result.activeObserved){$result|ConvertTo-Json -Depth 6|Out-File -LiteralPath $EvidencePath -Encoding utf8;throw 'No active image request observed; close acceptance not passed.'}
$deadline=(Get-Date).AddSeconds(25)
while((Get-Date)-lt$deadline-and(Get-Process -Id $ProcessId -ErrorAction SilentlyContinue)){
    $all=[Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ProcessIdProperty,$ProcessId))
    foreach($e in $all){if($e.Current.ControlType-eq[Windows.Automation.ControlType]::Button-and$e.Current.Name-eq'不保存'-and-not$e.Current.IsOffscreen){$e.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke();break}}
    Start-Sleep -Milliseconds 250
}
$result.rootStillRunning=[bool](Get-Process -Id $ProcessId -ErrorAction SilentlyContinue)
$result.modelStillRunning=($result.modelPID-gt0-and[bool](Get-Process -Id $result.modelPID -ErrorAction SilentlyContinue))
$result.portsAfter=@(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue|Where-Object LocalPort -in 11434,11435|Select-Object LocalPort,OwningProcess)
$result|ConvertTo-Json -Depth 6|Tee-Object -FilePath $EvidencePath
if($result.rootStillRunning-or$result.modelStillRunning-or$result.portsAfter.Count){throw 'Normal active close did not fully release resources.'}
'WPF_ACTIVE_CLOSE_ACCEPTANCE_OK'
