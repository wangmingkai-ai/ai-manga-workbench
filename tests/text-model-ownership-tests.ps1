[CmdletBinding()]
param([string]$ProjectRoot='')
$ErrorActionPreference='Stop'
if(-not$ProjectRoot){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
function Assert-True {param([bool]$Condition,[string]$Message);if(-not$Condition){throw $Message}}

$modulePath=Join-Path $ProjectRoot 'process_cleanup.psm1'
# Isolate mocked process lookup inside a dynamic module. No real model or
# foreign process is started, inspected or stopped by these regression cases.
$module=New-Module -Name ('OwnershipFixture_'+[guid]::NewGuid().ToString('N')) -ScriptBlock ([scriptblock]::Create([IO.File]::ReadAllText($modulePath)))
try {
    & $module {
        $script:Fixture=$null
        function script:Get-Process {
            [CmdletBinding()]param([int]$Id)
            if($script:Fixture-and$script:Fixture.Id-eq$Id){return $script:Fixture}
        }
        function script:Stop-WorkbenchOwnedProcessTree {
            param($RootProcess)
            $RootProcess.TreeStopped=$true
            $RootProcess.Kill()
        }
    }
    $expected=Join-Path $ProjectRoot '便携运行环境\llama.cpp\llama-server.exe'
    $fixture=[PSCustomObject]@{Id=4242;Handle=[IntPtr]1;MainModule=[PSCustomObject]@{FileName=$expected};StartTime=[datetime]'2026-01-01T01:02:03Z';HasExited=$false;Killed=$false;Disposed=$false;TreeStopped=$false}
    $fixture|Add-Member -MemberType ScriptMethod -Name Dispose -Value {$this.Disposed=$true}
    $fixture|Add-Member -MemberType ScriptMethod -Name Kill -Value {$this.Killed=$true;$this.HasExited=$true}
    $fixture|Add-Member -MemberType ScriptMethod -Name WaitForExit -Value {param($Timeout);return $this.HasExited}
    & $module {param($Fixture);$script:Fixture=$Fixture} $fixture
    $identity=& $module {param($Expected);Get-WorkbenchProcessIdentity -ProcessId 4242 -ExpectedExecutablePath $Expected} $expected
    Assert-True ($identity.ProcessId-eq4242-and$identity.ExecutablePath-eq$expected) '启动记录没有保留精确PID和路径。'
    Assert-True ((& $module {param($Identity);Test-WorkbenchProcessIdentity $Identity} $identity)) '合法自有进程未通过校验。'
    $serialized=$identity|ConvertTo-Json -Compress|ConvertFrom-Json
    Assert-True ((& $module {param($Identity);Test-WorkbenchProcessIdentity $Identity} $serialized)) 'JSON往返改变了启动时间精度。'

    $fixture.StartTime=$fixture.StartTime.AddSeconds(1)
    Assert-True (-not(& $module {param($Identity);Test-WorkbenchProcessIdentity $Identity} $identity)) 'PID复用未被识别。'
    Assert-True (-not(& $module {param($Identity);Stop-WorkbenchProcessIdentity $Identity -IncludeChildren} $identity)) '错误停止了PID复用进程。'
    Assert-True (-not$fixture.Killed-and-not$fixture.TreeStopped) 'PID复用对象收到了Kill或进程树清理。'
    $fixture.StartTime=$fixture.StartTime.AddSeconds(-1)

    $fixture.MainModule.FileName=Join-Path ([IO.Path]::GetTempPath()) 'other-app\llama-server.exe'
    Assert-True (-not(& $module {param($Identity);Test-WorkbenchProcessIdentity $Identity} $identity)) '无关同名可执行文件未被拒绝。'
    Assert-True (-not(& $module {param($Identity);Stop-WorkbenchProcessIdentity $Identity} $identity)) '错误停止了无关路径进程。'
    $rejected=$false;try{& $module {param($Expected);Get-WorkbenchProcessIdentity -ProcessId 4242 -ExpectedExecutablePath $Expected} $expected|Out-Null}catch{$rejected=$true}
    Assert-True $rejected '首次登记允许了错误可执行路径。'
    Assert-True (-not$fixture.Killed) '无关路径对象收到了Kill。'
    $fixture.MainModule.FileName=$expected
    Assert-True ((& $module {param($Identity);Stop-WorkbenchProcessIdentity $Identity} $identity)) '自有进程没有被停止。'
    Assert-True ($fixture.Killed-and$fixture.Disposed) '自有进程停止后没有释放句柄。'
    Assert-True (-not$fixture.TreeStopped) '普通模型清理错误地使用了进程树停止。'
    $fixture.Killed=$false;$fixture.HasExited=$false;$fixture.Disposed=$false
    Assert-True ((& $module {param($Identity);Stop-WorkbenchProcessIdentity $Identity -IncludeChildren} $identity)) '自有助手进程树没有被停止。'
    Assert-True ($fixture.TreeStopped-and$fixture.Disposed) '助手清理未复用进程树停止或未释放句柄。'
    & $module {$script:Fixture=$null}
    Assert-True (-not(& $module {param($Identity);Stop-WorkbenchProcessIdentity $Identity} $identity)) '已退出进程未安全跳过。'
    Assert-True (-not(& $module {Test-WorkbenchProcessIdentity ([PSCustomObject]@{ProcessId=4242})})) '缺字段身份未安全拒绝。'

    $helper=[IO.File]::ReadAllText((Join-Path $ProjectRoot 'wpf-workbench\Start-TextModelHelper.ps1'))
    Assert-True (-not($helper-match'Get-Process\s+-Name')) '启动助手仍在按名称扫描系统进程。'
    Assert-True ($helper.Contains('if($launch.Started-and$launch.ProcessId)')) '启动助手没有区分新启动与复用的模型。'
    Assert-True ($helper.Contains('ModelProcessIdentity=$modelIdentity')) '助手结果未携带可验证进程标识。'

    # Exercise the actual WPF registration/cleanup functions in a closed scope;
    # substitute only process verification/termination and status-file reading.
    $tokens=$null;$parseErrors=$null
    $mainAst=[Management.Automation.Language.Parser]::ParseFile((Join-Path $ProjectRoot 'wpf-workbench\Start-Workbench.ps1'),[ref]$tokens,[ref]$parseErrors)
    Assert-True (@($parseErrors).Count-eq0) 'WPF入口存在语法错误。'
    $definitions=@()
    foreach($name in @('Register-WorkbenchTextIdentity','Stop-OwnedTextProcesses')){
        $node=$mainAst.Find({param($n);$n-is[Management.Automation.Language.FunctionDefinitionAst]-and$n.Name-eq$name},$true)
        Assert-True ($null-ne$node) "缺少WPF所有权函数：$name"
        Assert-True (-not($node.Extent.Text-match'(?i)\bStop-Process\b|\bGet-Process\b')) 'WPF清理重新使用了未校验PID或系统进程扫描。'
        $definitions+=@($node.Extent.Text)
    }
    $registrar=$mainAst.Find({param($n);$n-is[Management.Automation.Language.FunctionDefinitionAst]-and$n.Name-eq'Register-WorkbenchTextProcesses'},$true)
    Assert-True (-not($registrar.Extent.Text-match'(?i)\bGet-Process\b')) 'WPF所有权登记仍扫描全系统同名进程。'
    Assert-True ($registrar.Extent.Text.Contains('HelperProcessIdentity')-and$registrar.Extent.Text.Contains('ModelProcessIdentity')) 'WPF登记没有读取完整进程身份。'
    $integration=New-Module -Name ('WpfOwnershipFixture_'+[guid]::NewGuid().ToString('N')) -ScriptBlock ([scriptblock]::Create(($definitions-join"`r`n")))
    try {
        & $integration {
            param($Root)
            $script:projectRoot=$Root;$script:OwnedModelIdentities=@{};$script:ModelHelperIdentity=$null
            $script:Session=[PSCustomObject]@{LastErrorSummary=''};$script:Calls=[Collections.Generic.List[object]]::new()
            function script:Test-WorkbenchProcessIdentity {param($Identity);return [bool]$Identity.Valid}
            function script:Register-WorkbenchTextProcesses {}
            function script:Clear-ModelHelperStatus {$script:ModelHelperIdentity=$null}
            function script:Stop-WorkbenchProcessIdentity {param($Identity,[switch]$IncludeChildren);$script:Calls.Add([PSCustomObject]@{ProcessId=$Identity.ProcessId;IncludeChildren=[bool]$IncludeChildren});return $true}
        } $ProjectRoot
        & $integration {
            param($Expected)
            Register-WorkbenchTextIdentity ([PSCustomObject]@{ProcessId=4242;ExecutablePath=$Expected;StartTimeTicks='123';Valid=$true})
            Register-WorkbenchTextIdentity ([PSCustomObject]@{ProcessId=5555;ExecutablePath=(Join-Path ([IO.Path]::GetTempPath()) 'other-app\llama-server.exe');StartTimeTicks='123';Valid=$true})
            Register-WorkbenchTextIdentity ([PSCustomObject]@{ProcessId=6666;ExecutablePath=$Expected;StartTimeTicks='124';Valid=$false})
        } $expected
        $ownedCount=& $integration {$script:OwnedModelIdentities.Count}
        Assert-True ($ownedCount-eq1) 'WPF登记接受了无关路径或无效身份。'
        & $integration {$script:ModelHelperIdentity=[PSCustomObject]@{ProcessId=3333;Valid=$true};Stop-OwnedTextProcesses}
        $calls=@(& $integration {$script:Calls.ToArray()})
        Assert-True ($calls.Count-eq2-and$calls[0].ProcessId-eq3333-and$calls[0].IncludeChildren-and$calls[1].ProcessId-eq4242-and-not$calls[1].IncludeChildren) 'WPF清理顺序或助手进程树选项不正确。'
        Assert-True ((& $integration {$script:OwnedModelIdentities.Count})-eq0) '成功清理后仍保留自有进程登记。'

        foreach($eventName in @('CancelTaskButton','Closing')){
            $eventNode=$mainAst.Find({param($n)
                if($n-isnot[Management.Automation.Language.InvokeMemberExpressionAst]){return $false}
                if($eventName-eq'Closing'){return $n.Expression.Extent.Text-eq'$window'-and$n.Member.Value-eq'Add_Closing'}
                return $n.Expression.Extent.Text-eq'$ui.CancelTaskButton'-and$n.Member.Value-eq'Add_Click'
            },$true)
            Assert-True ($null-ne$eventNode) "找不到模型任务退出事件：$eventName"
            $eventText=$eventNode.Arguments[0].ScriptBlock.Extent.Text
            $eventBody=$eventText.Substring(1,$eventText.Length-2)
            $order=@(& $integration {
                param($Body)
                $script:CurrentTask=[PSCustomObject]@{};$script:CurrentTaskKind='Model';$script:AllowClose=$true
                $script:Calls=[Collections.Generic.List[string]]::new()
                $script:ui=@{TaskStageText=[PSCustomObject]@{Text=''};CancelTaskButton=[PSCustomObject]@{IsEnabled=$true}}
                function script:Register-WorkbenchTextProcesses {}
                function script:Stop-OwnedTextProcesses {$script:Calls.Add('owned-tree')}
                function script:Stop-WorkbenchBackgroundTask {param($Task);$script:Calls.Add('runspace-stop')}
                function script:Close-WorkbenchBackgroundTask {param($Task);$script:Calls.Add('runspace-close')}
                function script:Stop-OwnedVisionProcesses {}
                function script:Stop-TextPreparationTask {}
                & ([scriptblock]::Create($Body))
                $script:Calls.ToArray()
            } $eventBody)
            Assert-True ($order.Count-ge2-and$order[0]-eq'owned-tree'-and$order[1]-eq'runspace-stop') "$eventName 在回收助手子进程之前停止了native helper。"
        }
    } finally {Remove-Module $integration -Force -ErrorAction SilentlyContinue}
    'TEXT_MODEL_OWNERSHIP_TESTS_OK'
} finally {Remove-Module $module -Force -ErrorAction SilentlyContinue}
