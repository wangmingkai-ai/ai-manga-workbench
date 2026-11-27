[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'background_tasks.psm1') -Force
Import-Module (Join-Path $root 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'unified_state.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'wpf-workbench\wpf_state_adapter.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'wpf-workbench\wpf_vision_adapter.psm1') -Force -DisableNameChecking
Add-Type -AssemblyName System.Drawing
$temp=Join-Path ([IO.Path]::GetTempPath()) ('aimanga-background-scan-'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($temp)|Out-Null
$task=$null
try {
    $source=Join-Path $temp 'source';[IO.Directory]::CreateDirectory($source)|Out-Null
    foreach($name in @('人物.png','场景.png')) {
        $bitmap=[Drawing.Bitmap]::new(80,60)
        try {$bitmap.Save((Join-Path $source $name),[Drawing.Imaging.ImageFormat]::Png)} finally {$bitmap.Dispose()}
    }
    $paths=@(Get-ChildItem -LiteralPath $source -File|ForEach-Object FullName)
    $baseline=@{};foreach($path in $paths){$baseline[$path]=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash}
    $state=New-AIMangaProjectState -ProjectName '后台扫描依赖回归' -ReferenceLibrary (Join-Path $root '素材库')
    $parseErrors=$null;$tokens=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'wpf-workbench\Start-Workbench.ps1'),[ref]$tokens,[ref]$parseErrors)
    if($parseErrors.Count){throw 'WPF主脚本存在语法错误。'}
    $function=$ast.Find({param($node) $node-is[Management.Automation.Language.FunctionDefinitionAst]-and$node.Name-eq'Start-VisionScanTask'},$true)
    $assignment=$function.Body.Find({param($node) $node-is[Management.Automation.Language.AssignmentStatementAst]-and$node.Left.Extent.Text-eq'$worker'},$true)
    $text=$assignment.Right.Expression.ScriptBlock.Extent.Text
    $body=$text.Substring(1,$text.Length-2)
    # Deliberately reproduce the WPF failure condition: cmdlets are available,
    # but the utility module's Get-FileHash script function is not auto-loaded.
    $worker=[scriptblock]::Create($body.Replace('Import-Module (Join-Path $root',"`$PSModuleAutoLoadingPreference='None';Import-Module (Join-Path `$root"))
    $task=New-WorkbenchBackgroundTask -Name '真实扫描worker依赖回归' -Script $worker -Arguments @($root,(Join-Path $root 'wpf-workbench\wpf_vision_adapter.psm1'),($state|ConvertTo-Json -Depth 60),$paths,@())
    Start-WorkbenchBackgroundTask $task|Out-Null
    $deadline=(Get-Date).AddSeconds(20)
    while(-not$task.Async.IsCompleted-and(Get-Date)-lt$deadline){Start-Sleep -Milliseconds 50}
    if(-not$task.Async.IsCompleted){throw '后台扫描测试超时。'}
    $result=Receive-WorkbenchBackgroundTask $task
    if($result.Cancelled-or$result.Errors.Count){throw ('后台扫描异常：'+($result.Errors-join'; '))}
    $payload=$result.Result[-1]
    if($payload.Added-ne2-or@($payload.Skipped).Count-ne0){throw ('有效图片被跳过：'+($payload.Skipped|ConvertTo-Json -Compress))}
    foreach($asset in $payload.State.assets){if($asset.content_sha256-ne$baseline[$asset.file_path]){throw '后台扫描摘要与真实SHA-256不一致。'}}
    $session=New-WpfWorkbenchSession -ProjectRoot $root -RecoveryRoot (Join-Path $temp 'recovery')
    Set-WpfSessionState $session $payload.State '' $true|Out-Null
    foreach($asset in $session.State.assets){if($asset.content_sha256-ne$baseline[$asset.file_path]-or$asset.width-ne80-or$asset.height-ne60){throw '后台结果写回WPF状态后图片信息损坏。'}}
    if(-not$task.Disposed){throw '后台扫描Runspace未释放。'}
    $output=Join-Path $temp 'output'
    $plan=New-WpfVisionCopyPlan $session.State $output
    $copyWorker={param($module,$json,$output);$PSModuleAutoLoadingPreference='None';Import-Module $module -Force -DisableNameChecking;Invoke-UnifiedCopy ($json|ConvertFrom-Json) $output}
    $task=New-WorkbenchBackgroundTask -Name '后台复制校验依赖回归' -Script $copyWorker -Arguments @((Join-Path $root 'unified_engine.psm1'),($plan|ConvertTo-Json -Depth 30),$output)
    Start-WorkbenchBackgroundTask $task|Out-Null
    $deadline=(Get-Date).AddSeconds(20)
    while(-not$task.Async.IsCompleted-and(Get-Date)-lt$deadline){Start-Sleep -Milliseconds 50}
    if(-not$task.Async.IsCompleted){throw '后台复制校验超时。'}
    $result=Receive-WorkbenchBackgroundTask $task
    if($result.Errors.Count-or$result.Result[-1].copiedCount-ne2){throw '后台复制校验未成功。'}
    foreach($record in $result.Result[-1].records){if(-not$record.checksum_verified-or$record.sha256-ne$baseline[$record.original_file]){throw '后台复制未真实校验SHA-256。'}}
    if(-not$task.Disposed){throw '后台复制Runspace未释放。'}
    'WPF_VISION_BACKGROUND_SCAN_TESTS_OK'
} finally {
    Close-WorkbenchBackgroundTask $task
    $resolved=[IO.Path]::GetFullPath($temp)
    $tempBase=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')+'\'
    if($resolved.StartsWith($tempBase,[StringComparison]::OrdinalIgnoreCase)-and(Test-Path -LiteralPath $resolved)){[IO.Directory]::Delete($resolved,$true)}
}
