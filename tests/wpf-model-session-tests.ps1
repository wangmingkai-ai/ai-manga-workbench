[CmdletBinding()]
param([string]$ProjectRoot='')
$ErrorActionPreference='Stop'
if(-not$ProjectRoot){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
function Assert-True {param([bool]$Condition,[string]$Message);if(-not$Condition){throw $Message}}

$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $ProjectRoot 'wpf-workbench\Start-Workbench.ps1'),[ref]$tokens,[ref]$errors)
Assert-True (@($errors).Count-eq0) 'WPF script has syntax errors.'
$definitions=@()
foreach($name in @('Start-ModelTask','Start-VisionModelTask','Start-AnalysisTask','Stop-TextPreparationTask','Update-ModelPreparation','Start-NextVisionItem')){
    $node=$ast.Find({param($n)$n-is[Management.Automation.Language.FunctionDefinitionAst]-and$n.Name-eq$name},$true)
    Assert-True ($null-ne$node) "Missing implementation: $name"
    $definitions+=$node.Extent.Text
}
$module=New-Module -Name ('ModelSession_'+[guid]::NewGuid().ToString('N')) -ScriptBlock ([scriptblock]::Create(($definitions-join"`r`n")))
$temp=Join-Path $ProjectRoot ('项目输出\测试\model-session-'+[guid]::NewGuid().ToString('N'))
$imagePath=Join-Path $temp 'fixture.png'
try{
    & $module {
        param($Root)
        $script:projectRoot=$Root;$script:workbenchRoot=Join-Path $Root 'wpf-workbench';$script:recoveryRoot=Join-Path $Root '便携运行环境\状态\自动恢复'
        function script:Get-LocalTextModelStatus {param($Model);[PSCustomObject]@{ModelReady=$script:ServiceReady}}
        function script:Reset-Fixture {
            $script:ServiceReady=$true
            $script:Session=[PSCustomObject]@{State=[PSCustomObject]@{project_id='test-project';source_text='陆寻提着铜灯笼走进院子。';scenes=@();characters=@();props=@();assets=@()};TextModelStatus='未启动';VisionModelStatus='未启动';LastErrorSummary='';IsDirty=$false}
            $script:ui=@{ScriptEditor=[PSCustomObject]@{Text='陆寻提着铜灯笼走进院子。'};ModelElapsedText=[PSCustomObject]@{Text=''};TaskElapsedText=[PSCustomObject]@{Text=''}}
            $script:CurrentTask=$null;$script:CurrentTaskKind='';$script:TextPreparationTask=$null;$script:PendingAnalysis=$null
            $script:VisionPaused=$false;$script:PendingVisionStart=$false;$script:VisionStopAfterCurrent=$false;$script:VisionQueue=@();$script:VisionQueueIndex=0
            $script:VisionLastUsedAt=$null;$script:VisionIdleMinutes=12;$script:VisionBackendStatus='未启动'
            $script:OccupiedPort=0;$script:ProjectOperationInProgress=$false
            $script:OwnedVisionPids=[Collections.Generic.HashSet[int]]::new();$script:OwnedModelIdentities=@{}
            $script:Calls=[Collections.Generic.List[string]]::new();$script:Toasts=[Collections.Generic.List[string]]::new()
            $script:Received=[PSCustomObject]@{Cancelled=$false;Errors=@();Result=@([PSCustomObject]@{Status=[PSCustomObject]@{ModelReady=$true};ModelProcessIdentity=$null})}
        }
        function script:New-WorkbenchBackgroundTask {param($Name,$Script,$Arguments);$script:Calls.Add('new:'+ $Name);return [PSCustomObject]@{Name=$Name;StartedAt=(Get-Date);Async=[PSCustomObject]@{IsCompleted=$false};Disposed=$false;Arguments=$Arguments}}
        function script:Start-Process {param($FilePath,$ArgumentList,$WindowStyle,$RedirectStandardOutput,$RedirectStandardError,[switch]$PassThru);$script:Calls.Add('launch-owned-helper');return [PSCustomObject]@{Id=12345}}
        function script:Test-ModelLoopbackPort {param($Port);return $Port-eq$script:OccupiedPort}
        function script:Get-WorkbenchProcessIdentity {param($ProcessId,$ExpectedExecutablePath);$script:Calls.Add('identity-helper');return [PSCustomObject]@{ProcessId=$ProcessId;ExecutablePath=$ExpectedExecutablePath;StartTimeTicks='1'}}
        function script:Start-WorkbenchBackgroundTask {param($Task);return $Task}
        function script:Stop-WorkbenchBackgroundTask {param($Task);$script:Calls.Add('stop-runspace')}
        function script:Close-WorkbenchBackgroundTask {param($Task);$script:Calls.Add('dispose-runspace');$Task.Disposed=$true}
        function script:Receive-WorkbenchBackgroundTask {param($Task);$Task.Disposed=$true;return $script:Received}
        function script:Register-WorkbenchTextProcesses {$script:Calls.Add('register-text')}
        function script:Register-WorkbenchTextIdentity {param($Identity)}
        function script:Clear-ModelHelperStatus {}
        function script:Stop-OwnedTextProcesses {$script:Calls.Add('stop-owned-text')}
        function script:Stop-OwnedVisionProcesses {$script:Calls.Add('stop-owned-vision');$script:VisionLastUsedAt=$null;$script:VisionBackendStatus='已停止';$script:Session.VisionModelStatus='已停止'}
        function script:Set-TaskUi {}
        function script:Update-ModelUi {}
        function script:Update-VisionUi {}
        function script:Update-AssetsUi {}
        function script:Set-Dirty {$script:Session.IsDirty=$true}
        function script:Sync-StateFromUi {param([switch]$MarkDirty);$script:Session.State.source_text=$script:ui.ScriptEditor.Text}
        function script:Show-Toast {param($Text);$script:Toasts.Add([string]$Text)}
        function script:Show-WpfNotice {param($Owner,$Title,$Message);$script:Toasts.Add([string]$Title)}
        function script:Get-SafeErrorSummary {param($Message);return $Message}
        Reset-Fixture
    } $ProjectRoot

    foreach($entry in @('Start-AnalysisTask','Start-ModelTask')){
        $stale=& $module {param($Entry);Reset-Fixture;$script:Session.TextModelStatus='可用';$script:ServiceReady=$false;& $Entry;[PSCustomObject]@{Status=$script:Session.TextModelStatus;Helper=($script:Calls-contains'launch-owned-helper');Analyzing=($script:CurrentTaskKind-eq'Analysis')}} $entry
        Assert-True ($stale.Status-eq'正在启动'-and$stale.Helper-and-not$stale.Analyzing) "Stale ready state bypassed owned helper: $entry"
    }
    & $module {Reset-Fixture}
    $start=& $module {Start-AnalysisTask;[PSCustomObject]@{Separate=($null-eq$script:CurrentTask-and$null-ne$script:TextPreparationTask);Pending=($null-ne$script:PendingAnalysis);Task=$script:TextPreparationTask.Name}}
    Assert-True ($start.Separate-and$start.Pending-and$start.Task-eq'文本模型启动') 'Analyze did not prepare the model outside the project operation slot.'
    $complete=& $module {$script:TextPreparationTask.Async.IsCompleted=$true;Update-ModelPreparation;[PSCustomObject]@{Ready=$script:Session.TextModelStatus;Name=$script:CurrentTask.Name;Pending=$script:PendingAnalysis;Preparation=$script:TextPreparationTask}}
    Assert-True ($complete.Ready-eq'可用'-and$complete.Name-eq'剧本分析'-and$null-eq$complete.Pending-and$null-eq$complete.Preparation) 'Prepared text model did not automatically start requested analysis.'

    foreach($change in @('Project','Script')){
        $guard=& $module {
            param($Change)
            Reset-Fixture;Start-AnalysisTask
            if($Change-eq'Project'){$script:Session.State.project_id='another-project'}else{$script:ui.ScriptEditor.Text='修改后的剧本'}
            $script:TextPreparationTask.Async.IsCompleted=$true;Update-ModelPreparation
            [PSCustomObject]@{NoAnalysis=($null-eq$script:CurrentTask);NoPending=($null-eq$script:PendingAnalysis);Notified=($script:Toasts.Count-gt1)}
        } $change
        Assert-True ($guard.NoAnalysis-and$guard.NoPending-and$guard.Notified) "$change changed during model preparation but stale analysis was started."
    }

    $concurrent=& $module {
        Reset-Fixture;Start-AnalysisTask;$script:CurrentTask=[PSCustomObject]@{Name='扫描登记'};$script:CurrentTaskKind='VisionScan'
        $script:TextPreparationTask.Async.IsCompleted=$true;Update-ModelPreparation
        $kept=$script:CurrentTask.Name-eq'扫描登记'-and$null-ne$script:PendingAnalysis
        $script:CurrentTask=$null;$script:CurrentTaskKind='';Update-ModelPreparation
        [PSCustomObject]@{KeptScan=$kept;StartedAfterScan=($script:CurrentTask.Name-eq'剧本分析')}
    }
    Assert-True ($concurrent.KeptScan-and$concurrent.StartedAfterScan) 'Model preparation overwrote a running non-model task or lost pending analysis.'

    $cancel=& $module {
        Reset-Fixture;Start-AnalysisTask;$task=$script:TextPreparationTask;$script:Calls.Clear();Stop-TextPreparationTask
        [PSCustomObject]@{Order=($script:Calls.ToArray()-join',');Disposed=$task.Disposed;Empty=($null-eq$script:TextPreparationTask-and$null-eq$script:PendingAnalysis);Status=$script:Session.TextModelStatus}
    }
    Assert-True ($cancel.Order-eq'register-text,stop-owned-text,stop-runspace,dispose-runspace'-and$cancel.Disposed-and$cancel.Empty-and$cancel.Status-eq'未启动') 'Cancellation did not stop the owned helper before disposing the waiting runspace.'

    $failure=& $module {
        Reset-Fixture;Start-AnalysisTask;$script:Received.Errors=@('fixture startup failed');$script:TextPreparationTask.Async.IsCompleted=$true;Update-ModelPreparation
        [PSCustomObject]@{Failed=($script:Session.TextModelStatus-eq'启动失败');NoAnalysis=($null-eq$script:CurrentTask-and$null-eq$script:PendingAnalysis);Stopped=($script:Calls.Contains('stop-owned-text'))}
    }
    Assert-True ($failure.Failed-and$failure.NoAnalysis-and$failure.Stopped) 'Failed preparation did not clean up and preserve the current project.'

    foreach($mode in @('Text','Vision')){
        $blocked=& $module {
            param($Mode)
            Reset-Fixture
            if($Mode-eq'Text'){$script:OccupiedPort=11434;Start-ModelTask}else{$script:OccupiedPort=11435;$script:PendingVisionStart=$true;Start-VisionModelTask}
            [PSCustomObject]@{NoLaunch=($null-eq$script:CurrentTask-and$null-eq$script:TextPreparationTask-and-not$script:Calls.Contains('launch-owned-helper'));Notified=($script:Toasts.Count-eq1)}
        } $mode
        Assert-True ($blocked.NoLaunch-and$blocked.Notified) "$mode launched over another application's model listener."
    }

    $batch=& $module {
        Reset-Fixture;$script:VisionBackendStatus='GPU加速';$script:VisionQueue=@('done');$script:VisionQueueIndex=1;$script:VisionLastUsedAt=(Get-Date).AddMinutes(-3);$last=$script:VisionLastUsedAt
        Start-NextVisionItem
        [PSCustomObject]@{Warm=($script:Session.VisionModelStatus-eq'GPU加速'-and$script:VisionLastUsedAt-eq$last);NoStartsOrStops=($script:Calls.Count-eq0)}
    }
    Assert-True ($batch.Warm-and$batch.NoStartsOrStops) 'Finished image batch stopped vision or automatically restarted text.'
    $idle=& $module {$script:VisionLastUsedAt=(Get-Date).AddMinutes(-13);Update-ModelPreparation;[PSCustomObject]@{Stopped=$script:Calls.Contains('stop-owned-vision');Status=$script:Session.VisionModelStatus}}
    Assert-True ($idle.Stopped-and$idle.Status-eq'已停止') 'Idle vision model did not release its owned service.'

    # Vision cleanup uses only recorded executable/start-time identities; a
    # similarly named process from another app is never adopted by scanning.
    $visionDefinitions=@()
    foreach($name in @('Register-WorkbenchVisionIdentity','Stop-OwnedVisionProcesses')){
        $node=$ast.Find({param($n)$n-is[Management.Automation.Language.FunctionDefinitionAst]-and$n.Name-eq$name},$true)
        Assert-True (-not($node.Extent.Text-match'\bGet-Process\b|\bStop-Process\b')) 'Vision ownership reverted to process-name/PID scanning.'
        $visionDefinitions+=$node.Extent.Text
    }
    $visionModule=New-Module -Name ('VisionOwnership_'+[guid]::NewGuid().ToString('N')) -ScriptBlock ([scriptblock]::Create(($visionDefinitions-join"`r`n")))
    try{
        $ownership=& $visionModule {
            param($Root)
            $script:projectRoot=$Root;$script:OwnedVisionIdentities=@{};$script:OwnedVisionPids=[Collections.Generic.HashSet[int]]::new();$script:VisionHelperStatusPath=''
            $script:Session=[PSCustomObject]@{LastErrorSummary='';VisionModelStatus='GPU加速'};$script:Stopped=[Collections.Generic.List[int]]::new()
            function script:Test-WorkbenchProcessIdentity {param($Identity);return [bool]$Identity.Valid}
            function script:Register-WorkbenchVisionProcesses {}
            function script:Stop-WorkbenchProcessIdentity {param($Identity,[switch]$IncludeChildren);if($Identity.Valid){if(-not$IncludeChildren){throw 'Vision runner child was not included.'};$script:Stopped.Add([int]$Identity.ProcessId);return $true};return $false}
            $owned=[PSCustomObject]@{ProcessId=123;ExecutablePath=(Join-Path $Root '便携运行环境\视觉模型\Ollama\ollama.exe');Valid=$true}
            Register-WorkbenchVisionIdentity $owned
            Register-WorkbenchVisionIdentity ([PSCustomObject]@{ProcessId=456;ExecutablePath=(Join-Path $Root 'other\ollama.exe');Valid=$true})
            $registered=$script:OwnedVisionPids.Count
            $owned.Valid=$false;Stop-OwnedVisionProcesses
            $reuseSafe=$script:Stopped.Count-eq0-and$script:OwnedVisionIdentities.Count-eq0
            $owned.Valid=$true;Register-WorkbenchVisionIdentity $owned;Stop-OwnedVisionProcesses
            [PSCustomObject]@{Registered=$registered;ReuseSafe=$reuseSafe;Stopped=($script:Stopped.ToArray()-join',');Empty=($script:OwnedVisionPids.Count-eq0)}
        } $ProjectRoot
        Assert-True ($ownership.Registered-eq1-and$ownership.ReuseSafe-and$ownership.Stopped-eq'123'-and$ownership.Empty) 'Vision cleanup adopted an unrelated or PID-reused process.'
    }finally{Remove-Module $visionModule -Force -ErrorAction SilentlyContinue}

    $render=$ast.Find({param($n)$n-is[Management.Automation.Language.InvokeMemberExpressionAst]-and$n.Member.Value-eq'Add_ContentRendered'},$true)
    Assert-True (-not$render.Extent.Text.Contains('Start-ModelTask')) 'Opening the homepage still eagerly loads the text model.'

    # Real file reading, hashing and project cache; no model or network calls.
    [void][IO.Directory]::CreateDirectory($temp)
    Add-Type -AssemblyName System.Drawing
    $bitmap=[Drawing.Bitmap]::new(32,32);try{$bitmap.Save($imagePath,[Drawing.Imaging.ImageFormat]::Png)}finally{$bitmap.Dispose()}
    Import-Module (Join-Path $ProjectRoot 'unified_state.psm1') -Force -DisableNameChecking
    Import-Module (Join-Path $ProjectRoot 'wpf-workbench\wpf_vision_adapter.psm1') -Force -DisableNameChecking
    $record=Get-WpfVisionFileRecord $imagePath 'cache-fixture' $ProjectRoot
    Import-Module (Join-Path $ProjectRoot 'vision_engine.psm1') -DisableNameChecking
    $cached=[PSCustomObject]@{cache_key=(Get-LocalVisionRecipe).CacheKey;fingerprint=$record.fingerprint;content_sha256=$record.content_sha256;status='有效';category='道具';description='测试方块';confidence=.9}
    $hit=Invoke-WpfVisionAssetWorker $ProjectRoot $imagePath 'cache-fixture' $record.asset_id @($cached) -CacheOnly
    Assert-True ($hit.FromCache-and-not$hit.Error-and$hit.Result.category-eq'道具') 'Valid cache could not be reused without booting a model.'
    $force=Invoke-WpfVisionAssetWorker $ProjectRoot $imagePath 'cache-fixture' $record.asset_id @($cached) -Force $true -CacheOnly
    Assert-True ($force.NeedsModel-and-not$force.Error) 'Explicit recognition incorrectly reused cache.'
    $originalTime=[IO.File]::GetLastWriteTimeUtc($imagePath)
    $bitmap=[Drawing.Bitmap]::new(32,32);try{$bitmap.SetPixel(1,1,[Drawing.Color]::Red);$bitmap.Save($imagePath,[Drawing.Imaging.ImageFormat]::Png)}finally{$bitmap.Dispose()};[IO.File]::SetLastWriteTimeUtc($imagePath,$originalTime)
    $changed=Invoke-WpfVisionAssetWorker $ProjectRoot $imagePath 'cache-fixture' $record.asset_id @($cached) -CacheOnly
    Assert-True ($changed.NeedsModel-and-not$changed.FromCache) 'Changed image bytes reused an old cached result.'
    $tick=$ast.Find({param($n)$n-is[Management.Automation.Language.InvokeMemberExpressionAst]-and$n.Member.Value-eq'Add_Tick'-and$n.Expression.Extent.Text-eq'$script:TaskTimer'},$true)
    $tickText=$tick.Arguments[0].ScriptBlock.Extent.Text
    $cacheMiss=& $module {
        param($Callback,$Old,$Probe)
        Reset-Fixture
        $Old.confirmation_status='已确认';$Old.analysis_result='旧图片结果';$Old.vision_status='识别成功'
        $script:Session.State.assets=@($Old);$script:CurrentTaskKind='VisionImage';$script:VisionQueue=@($Old.asset_id);$script:VisionQueueIndex=1;$script:VisionCompletedCount=0
        $script:CurrentTask=[PSCustomObject]@{StartedAt=(Get-Date);Async=[PSCustomObject]@{IsCompleted=$true};Disposed=$false}
        $script:Received=[PSCustomObject]@{Cancelled=$false;Errors=@();Result=@($Probe)}
        & ([scriptblock]::Create($Callback.Substring(1,$Callback.Length-2)))
        [PSCustomObject]@{Invalidated=($Old.confirmation_status-eq'未确认'-and$Old.analysis_result-eq''-and$Old.content_sha256-eq$Probe.FileRecord.content_sha256);Queued=($script:CurrentTaskKind-eq'VisionModel'-and$script:VisionQueueIndex-eq0-and$script:VisionCompletedCount-eq0);Dirty=$script:Session.IsDirty}
    } $tickText $record $changed
    Assert-True ($cacheMiss.Invalidated-and$cacheMiss.Queued-and$cacheMiss.Dirty) 'Cache miss retained stale confirmation while model preparation was pending.'
    'WPF_MODEL_SESSION_TESTS_OK'
}finally{
    Remove-Module $module -Force -ErrorAction SilentlyContinue
    if(Test-Path -LiteralPath $imagePath -PathType Leaf){[IO.File]::Delete($imagePath)}
    if(Test-Path -LiteralPath $temp -PathType Container){[IO.Directory]::Delete($temp,$false)}
}
