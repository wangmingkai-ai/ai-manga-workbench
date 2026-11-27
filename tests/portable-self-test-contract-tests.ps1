[CmdletBinding()]
param([string]$ProjectRoot='')

$ErrorActionPreference='Stop'
if([string]::IsNullOrWhiteSpace($ProjectRoot)){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
function Assert-True {param([bool]$Condition,[string]$Message);if(-not$Condition){throw $Message}}
$launcherPath=Join-Path $ProjectRoot 'portable-launcher.ps1'
$tokens=$null;$parseErrors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($launcherPath,[ref]$tokens,[ref]$parseErrors)
Assert-True (@($parseErrors).Count-eq0) '便携启动脚本存在语法错误。'
$checkFunction=$ast.Find({param($node);$node-is[Management.Automation.Language.FunctionDefinitionAst]-and$node.Name-eq'Get-PortableSelfTestChecks'},$true)
Assert-True ($null-ne$checkFunction) '未找到可独立验证的自检文件检查函数。'
. ([scriptblock]::Create($checkFunction.Extent.Text))

$testRoot=Join-Path ([IO.Path]::GetTempPath()) ('aimanga-portable-selftest-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($testRoot)
$utf8Bom=New-Object Text.UTF8Encoding($true)
$systemPowerShell=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$script:testProcesses=New-Object 'Collections.Generic.List[Diagnostics.Process]'

function New-SelfTestFixture {
    param([string]$Name,[string]$MissingName='',[int]$WpfExitCode=0)
    $folder=Join-Path $testRoot $Name
    [void][IO.Directory]::CreateDirectory($folder)
    foreach($source in @('portable-launcher.ps1','process_cleanup.psm1','model_startup.psm1','运行便携自检.cmd')){
        Copy-Item -LiteralPath (Join-Path $ProjectRoot $source) -Destination (Join-Path $folder $source)
    }
    $checks=@(Get-PortableSelfTestChecks -ProjectRoot $folder)
    foreach($check in $checks){
        if($check.Name-eq$MissingName){continue}
        if($MissingName-eq'Vision model library'-and$check.Name-eq'Vision model manifest'){continue}
        $path=Join-Path $folder $check.RelativePath
        if($check.PathType-eq'Container'){[void][IO.Directory]::CreateDirectory($path);continue}
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
        if($check.Name-eq'WPF application'){
            $mock='param([switch]$SelfTest,[switch]$NoModelStart,[switch]$SkipRecoveryPrompt)' + "`r`n" +
                '[IO.File]::WriteAllText((Join-Path $PSScriptRoot ''mock-wpf-invoked.txt''),''called'')' + "`r`nexit $WpfExitCode`r`n"
            [IO.File]::WriteAllText($path,$mock,$utf8Bom)
        }else{
            # These inert fixture files are never executed or loaded as models.
            [IO.File]::WriteAllText($path,'SELF_TEST_PATH_FIXTURE',$utf8Bom)
        }
    }
    return $folder
}

function Invoke-SelfTestFixture {
    param([string]$Folder,[switch]$ThroughCmd)
    $tag=$(if($ThroughCmd){'cmd'}else{'powershell'})
    $out=Join-Path $Folder ($tag+'.stdout.log');$err=Join-Path $Folder ($tag+'.stderr.log')
    if($ThroughCmd){
        $exe=Join-Path $env:SystemRoot 'System32\cmd.exe'
        $arguments='/d /c ""'+(Join-Path $Folder '运行便携自检.cmd')+'" <nul"'
    }else{
        $exe=$systemPowerShell
        $arguments='-NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "'+(Join-Path $Folder 'portable-launcher.ps1')+'" -SelfTest'
    }
    $process=Start-Process -FilePath $exe -ArgumentList $arguments -WorkingDirectory $Folder -WindowStyle Hidden -RedirectStandardOutput $out -RedirectStandardError $err -PassThru
    $null=$process.Handle
    $script:testProcesses.Add($process)
    if(-not$process.WaitForExit(20000)){
        Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
        throw '自检未及时退出，可能出现阻塞弹窗。'
    }
    $process.WaitForExit()
    [PSCustomObject]@{ExitCode=$process.ExitCode;Report=[IO.File]::ReadAllText((Join-Path $Folder '便携工作流状态.txt'));Output=[IO.File]::ReadAllText($out);Error=[IO.File]::ReadAllText($err)}
}

try{
    $complete=New-SelfTestFixture -Name 'complete'
    $checks=@(Get-PortableSelfTestChecks -ProjectRoot $complete)
    Assert-True ($checks.Count-eq7-and@($checks|Where-Object{-not$_.Exists}).Count-eq0) '完整临时目录的必要路径检查未通过。'
    $success=Invoke-SelfTestFixture $complete
    Assert-True ($success.ExitCode-eq0-and$success.Report.Contains('Portable self-test: passed')) ("完整自检没有返回成功。退出码=$($success.ExitCode)`r`n$($success.Report)`r`n$($success.Error)")
    Assert-True (Test-Path -LiteralPath (Join-Path $complete 'wpf-workbench\mock-wpf-invoked.txt')) '完整目录没有执行 WPF 自检入口。'

    $missingIndex=0;$failureFolder=''
    foreach($missing in @('WPF application','Text helper runtime','Text runtime','Text model','Vision runtime','Vision model library','Vision model manifest')){
        $missingIndex++
        $folder=New-SelfTestFixture -Name ('missing-'+$missingIndex) -MissingName $missing
        $failure=Invoke-SelfTestFixture $folder
        Assert-True ($failure.ExitCode-ne0) "缺少 $missing 时自检仍返回成功。"
        Assert-True ($failure.Report.Contains($missing+': False')) "缺少 $missing 未写入自检报告。"
        Assert-True (-not(Test-Path -LiteralPath (Join-Path $folder 'wpf-workbench\mock-wpf-invoked.txt'))) '缺件时仍启动了 WPF 检查。'
        Assert-True ($failure.Error.Contains('Portable self-test failed')) '自检失败没有输出终端错误摘要。'
        $failureFolder=$folder
    }

    $brokenUi=New-SelfTestFixture -Name 'wpf-failure' -WpfExitCode 7
    $broken=Invoke-SelfTestFixture $brokenUi
    Assert-True ($broken.ExitCode-ne0-and$broken.Report.Contains('exit code 7')) 'WPF 自检失败没有向外传递。'

    $cmdSuccess=Invoke-SelfTestFixture -Folder $complete -ThroughCmd
    $cmdFailure=Invoke-SelfTestFixture -Folder $failureFolder -ThroughCmd
    Assert-True ($cmdSuccess.ExitCode-eq0) 'CMD 包装器没有保留成功退出码。'
    Assert-True ($cmdFailure.ExitCode-ne0) 'CMD 包装器丢失了失败退出码。'
    'PORTABLE_SELF_TEST_CONTRACT_TESTS_OK: 7 missing-path cases, WPF failure, CMD success/failure; no model loaded.'
}finally{
    foreach($process in $script:testProcesses){
        try{if(-not$process.HasExited){Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue}}finally{$process.Dispose()}
    }
    $resolved=[IO.Path]::GetFullPath($testRoot).TrimEnd('\')
    $tempPrefix=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')+'\'
    if(-not$resolved.StartsWith($tempPrefix,[StringComparison]::OrdinalIgnoreCase)-or-not([IO.Path]::GetFileName($resolved).StartsWith('aimanga-portable-selftest-'))){throw '拒绝清理超出临时测试范围的路径。'}
    if(Test-Path -LiteralPath $resolved -PathType Container){
        $testItem=Get-Item -LiteralPath $resolved -Force
        if(($testItem.Attributes-band[IO.FileAttributes]::ReparsePoint)-ne0){throw '拒绝清理重解析点测试目录。'}
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
