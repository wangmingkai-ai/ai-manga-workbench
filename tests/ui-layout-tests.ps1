[CmdletBinding()]
param([string]$ProjectRoot='')
$ErrorActionPreference='Stop'
if([string]::IsNullOrWhiteSpace($ProjectRoot)){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
Add-Type -AssemblyName System.Drawing
$app=Join-Path $ProjectRoot 'AI漫剧生产工作台.ps1'
$cases=@(@(1280,720,100),@(1366,768,100),@(1440,900,100),@(1920,1080,100),@(1920,1080,125),@(1920,1080,150))
foreach($case in $cases){
    $args=@('-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',('"'+$app+'"'),'-SelfTest','-NoVision','-PortfolioPreview','-PreviewWidth',$case[0],'-PreviewHeight',$case[1],'-PreviewScale',$case[2])
    $process=Start-Process powershell.exe -ArgumentList $args -PassThru -Wait -WindowStyle Hidden
    if($process.ExitCode-ne0){throw "布局自检失败：$($case[0])×$($case[1])，缩放 $($case[2])%"}
}
$evidence=Join-Path $ProjectRoot 'docs\portfolio-evidence'
foreach($name in @('after-main-workbench.png','page-03-storyboard.png','page-04-quality-blocking.png','layout-1280x720.png','layout-1920x1080.png','layout-125-percent.png','layout-150-percent.png')){
    $path=Join-Path $evidence $name;if(-not(Test-Path -LiteralPath $path)){throw "缺少界面证据：$name"};$image=[Drawing.Image]::FromFile($path);try{if($image.Width-lt1100-or$image.Height-lt700){throw "截图尺寸异常：$name"}}finally{$image.Dispose()}
}
'UI_LAYOUT_TESTS_OK'
