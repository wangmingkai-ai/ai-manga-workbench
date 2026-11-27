$ErrorActionPreference='Stop'
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
function Assert($Condition,[string]$Message){if(-not$Condition){throw "ASSERT: $Message"}}
$launcher=Get-Content -LiteralPath (Join-Path $root 'portable-launcher.ps1') -Raw
$vision=Get-Content -LiteralPath (Join-Path $root 'vision_engine.psm1') -Raw
Assert ($launcher-match 'AIMangaPortableWorkflow\\OllamaCudaCache') '启动器必须使用纯英文的本机CUDA运行库缓存路径'
Assert ($launcher-match "OLLAMA_LLM_LIBRARY = 'cuda_v12'") 'GPU缓存必须使用CUDA 12后端'
Assert ($launcher-match "OLLAMA_LLM_LIBRARY = 'cpu_avx2'") '不支持GPU时必须保留CPU回退'
Assert ($launcher-match "OLLAMA_KEEP_ALIVE = '15m'") '服务应保持视觉模型15分钟'
$helper=Get-Content -LiteralPath (Join-Path $root 'wpf-workbench\Start-VisionModelHelper.ps1') -Raw
$ui=Get-Content -LiteralPath (Join-Path $root 'wpf-workbench\Start-Workbench.ps1') -Raw
Assert ($ui -match "New-WorkbenchBackgroundTask -Name '视觉模型按需启动'" -and $ui -match 'Start-VisionModelHelper\.ps1') '视觉准备应由WPF后台任务调用。'
Assert ($helper -match '/api/generate' -and $helper -match "prompt='只回复：就绪'") '按需启动后必须做真实预热。'
Assert ($helper -match '/api/ps' -and $helper -match 'size_vram') '应通过本地接口核对GPU后端。'
Assert ($launcher-notmatch "[A-Z]:\\Users\\") '启动器不得写死用户盘符路径'
Assert ($vision-match 'think=\$false') '图片分类不应启用思考模式'
Assert ($vision-match "keep_alive='15m'") '识图请求应刷新15分钟保活'
Assert ($vision-match 'num_predict=300') '识图输出上限应收紧为300'
Assert ($vision-match 'num_ctx=4096') '识图上下文应使用4096'
Assert ($vision-match 'MaxEdge=1280') '大图应限制长边1280'

Import-Module (Join-Path $root 'vision_engine.psm1') -Force -DisableNameChecking
$tempRoot=Join-Path ([IO.Path]::GetTempPath()) ('aimanju-vision-test-'+[guid]::NewGuid().ToString('N'));[IO.Directory]::CreateDirectory($tempRoot)|Out-Null
try{
    Add-Type -AssemblyName System.Drawing
    $large=Join-Path $tempRoot 'large.png';$small=Join-Path $tempRoot 'small.png'
    $bitmap=[Drawing.Bitmap]::new(2400,1200);try{$bitmap.Save($large,[Drawing.Imaging.ImageFormat]::Png)}finally{$bitmap.Dispose()}
    $bitmap=[Drawing.Bitmap]::new(640,360);try{$bitmap.Save($small,[Drawing.Imaging.ImageFormat]::Png)}finally{$bitmap.Dispose()}
    $module=Get-Module vision_engine
    $largePayload=&$module{param($p)ConvertTo-VisionImagePayload $p} $large
    $smallPayload=&$module{param($p)ConvertTo-VisionImagePayload $p} $small
    Assert $largePayload.Resized '2400像素图片应生成缩放请求副本'
    Assert ($largePayload.RequestWidth-eq1280-and$largePayload.RequestHeight-eq640) '缩放必须保持长宽比'
    Assert (-not$smallPayload.Resized) '小图不应重复压缩'
    Assert ((Test-Path -LiteralPath $large)-and(Test-Path -LiteralPath $small)) '原始测试图不能被覆盖或删除'
    Write-Output 'VISION_PERFORMANCE_TESTS_OK'
}finally{
    $resolved=[IO.Path]::GetFullPath($tempRoot);$tempBase=[IO.Path]::GetFullPath([IO.Path]::GetTempPath());if($resolved.StartsWith($tempBase,[StringComparison]::OrdinalIgnoreCase)-and(Test-Path -LiteralPath $resolved)){[IO.Directory]::Delete($resolved,$true)}
}
