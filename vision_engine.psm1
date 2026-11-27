Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:VisionApi = 'http://127.0.0.1:11434'
$script:VisionModel = 'qwen3-vl:4b'

# Bump this when the classification prompt, image preparation or inference options change.
$script:VisionRecipe = 'asset-labels-1280-v2'

function Get-LocalVisionRecipe {
    param([string]$Model = $script:VisionModel, [string]$Digest)
    if (-not $Digest) {
        $name, $tag = $Model -split ':', 2
        if ($name -match '^[a-z0-9_-]+$' -and $tag -match '^[a-z0-9._-]+$') {
            $manifest = Join-Path $PSScriptRoot "便携运行环境\视觉模型\OllamaModels\manifests\registry.ollama.ai\library\$name\$tag"
            if ([IO.File]::Exists($manifest)) {
                $sha = [Security.Cryptography.SHA256]::Create()
                try { $Digest = [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($manifest))).Replace('-', '') }
                finally { $sha.Dispose() }
            }
        }
    }
    $digestValue = ([string]$Digest -replace '^sha256:', '').ToLowerInvariant()
    $cacheKey = if ($digestValue -match '^[a-f0-9]{64}$') { "$Model|$digestValue|$script:VisionRecipe" } else { '' }
    [PSCustomObject]@{Model=$Model; Digest=$digestValue; CacheKey=$cacheKey}
}

function ConvertTo-VisionImagePayload {
    param([Parameter(Mandatory)][string]$ImagePath,[int]$MaxEdge=1280,[long]$JpegQuality=88)
    $bytes = [IO.File]::ReadAllBytes($ImagePath)
    $originalWidth = 0
    $originalHeight = 0
    try {
        Add-Type -AssemblyName System.Drawing
        $sourceStream = [IO.MemoryStream]::new($bytes, $false)
        try {
            $original = [Drawing.Image]::FromStream($sourceStream)
            try {
                $originalWidth = $original.Width
                $originalHeight = $original.Height
                $longEdge = [math]::Max($originalWidth, $originalHeight)
                if ($longEdge -gt $MaxEdge) {
                    $ratio = $MaxEdge / [double]$longEdge
                    $width = [math]::Max(1, [int][math]::Round($originalWidth * $ratio))
                    $height = [math]::Max(1, [int][math]::Round($originalHeight * $ratio))
                    $bitmap = [Drawing.Bitmap]::new($width, $height)
                    try {
                        $graphics = [Drawing.Graphics]::FromImage($bitmap)
                        try {
                            $graphics.Clear([Drawing.Color]::White)
                            $graphics.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                            $graphics.DrawImage($original, 0, 0, $width, $height)
                        } finally { $graphics.Dispose() }
                        $output = [IO.MemoryStream]::new()
                        $parameters = [Drawing.Imaging.EncoderParameters]::new(1)
                        try {
                            $codec = [Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object MimeType -eq 'image/jpeg' | Select-Object -First 1
                            $parameters.Param[0] = [Drawing.Imaging.EncoderParameter]::new([Drawing.Imaging.Encoder]::Quality, $JpegQuality)
                            $bitmap.Save($output, $codec, $parameters)
                            return [PSCustomObject]@{
                                Base64=[Convert]::ToBase64String($output.ToArray()); Resized=$true
                                OriginalWidth=$originalWidth; OriginalHeight=$originalHeight
                                RequestWidth=$width; RequestHeight=$height; RequestBytes=$output.Length
                            }
                        } finally { $parameters.Dispose(); $output.Dispose() }
                    } finally { $bitmap.Dispose() }
                }
            } finally { $original.Dispose() }
        } finally { $sourceStream.Dispose() }
    } catch { Write-Verbose "无法转换图片供视觉识别：$($_.Exception.Message)" }
    # Encode the original only when using it. Large images encode just the resized request.
    [PSCustomObject]@{
        Base64=[Convert]::ToBase64String($bytes); Resized=$false
        OriginalWidth=$originalWidth; OriginalHeight=$originalHeight
        RequestWidth=$originalWidth; RequestHeight=$originalHeight; RequestBytes=$bytes.Length
    }
}


function Get-LocalVisionStatus {
    try {
        $version = Invoke-RestMethod -Uri "$script:VisionApi/api/version" -TimeoutSec 5
        $tags = Invoke-RestMethod -Uri "$script:VisionApi/api/tags" -TimeoutSec 10
        $models = @($tags.models | ForEach-Object name)
        $entry = $tags.models | Where-Object name -eq $script:VisionModel | Select-Object -First 1
        $digest = if ($entry -and $entry.PSObject.Properties['digest']) { [string]$entry.digest } else { '' }
        [PSCustomObject]@{ Online=$true; Version=$version.version; Digest=$digest; ModelReady=($models -contains $script:VisionModel); Models=$models }
    }
    catch { [PSCustomObject]@{ Online=$false; Version=''; ModelReady=$false; Models=@(); Error=$_.Exception.Message } }
}

function Get-VisionImageFiles {
    param([Parameter(Mandatory)][string]$SourcePath,[bool]$Recurse=$true)
    if (-not (Test-Path -LiteralPath $SourcePath -PathType Container)) { throw "图片文件夹不存在：$SourcePath" }
    $allowed=@('.png','.jpg','.jpeg','.webp','.bmp')
    $arguments=@{LiteralPath=$SourcePath;File=$true;Force=$true}
    if($Recurse){$arguments.Recurse=$true}
    return @(Get-ChildItem @arguments | Where-Object {$_.Extension.ToLowerInvariant() -in $allowed} | Sort-Object FullName)
}

function Invoke-LocalImageAnalysis {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$ImagePath)
    if (-not (Test-Path -LiteralPath $ImagePath -PathType Leaf)) { throw "图片不存在：$ImagePath" }
    $status=Get-LocalVisionStatus
    if (-not $status.Online) { throw '本地识图服务没有启动。请先启动Ollama。' }
    if (-not $status.ModelReady) { throw "本地模型尚未安装：$script:VisionModel" }
    $prompt='只观察图片内容，不读取或猜测文件名。必须返回一个JSON对象，不得返回数组或null：category只能是人物、场景、道具、待确认之一；suggested_name用简短中文概括主体（不猜具体角色姓名）；description用中文简述主体、外观、服装或环境；visual_evidence用中文说明分类依据；confidence为0到1。无法判断时必须选择待确认。'
    $imagePayload=ConvertTo-VisionImagePayload -ImagePath $ImagePath
    $body=@{
        model=$script:VisionModel; stream=$false; think=$false; format='json'; keep_alive='15m'
        messages=@(@{role='user';content=$prompt;images=@($imagePayload.Base64)})
        options=@{temperature=0;num_predict=300;num_ctx=4096}
    } | ConvertTo-Json -Depth 9 -Compress
    $sw=[Diagnostics.Stopwatch]::StartNew()
    try{$response=Invoke-RestMethod -Method Post -Uri "$script:VisionApi/api/chat" -ContentType 'application/json; charset=utf-8' -Body $body -TimeoutSec 300}catch{if($_.Exception.Message-match'(?i)timed out|超时'){throw "[VISION_TIMEOUT] $($_.Exception.Message)"};throw "[VISION_SERVICE] $($_.Exception.Message)"}
    $sw.Stop()
    $content=[string]$response.message.content
    # Ollama 0.33.x may return qwen3-vl structured output in message.thinking
    # even when think=false. Prefer the normal content field, but accept that
    # documented response shape before treating the response as empty.
    if([string]::IsNullOrWhiteSpace($content)-and$null-ne$response.message){
        $messageProperties=@(Get-Member -InputObject $response.message -MemberType NoteProperty|ForEach-Object Name)
        if($messageProperties-contains'thinking'){$content=[string]$response.message.thinking}
    }
    $content=$content -replace '^\s*```(?:json)?\s*','' -replace '\s*```\s*$',''
    if([string]::IsNullOrWhiteSpace($content)){throw '[VISION_EMPTY] 识图模型返回空内容。'}
    try {$parsed=$content|ConvertFrom-Json} catch {throw "[VISION_JSON] 识图模型返回的JSON无法解析：$($_.Exception.Message)"}
    if($parsed -is [Array]){
        if($parsed.Count -gt 0){$parsed=$parsed[0]}else{$parsed=$null}
    }
    $propertyNames=@()
    if($null -ne $parsed){
        $propertyNames=@(Get-Member -InputObject $parsed -MemberType NoteProperty | ForEach-Object Name)
    }
    $category='待确认'
    if ($propertyNames -contains 'category') { $category=[string]$parsed.category }
    if($category -notin @('人物','场景','道具','待确认')){$category='待确认'}
    $confidence=0.0
    if($propertyNames -contains 'confidence' -and $null -ne $parsed.confidence){$confidence=[math]::Max(0,[math]::Min(1,[double]$parsed.confidence))}
    $description='本地模型这次没有给出可靠说明，请查看右侧图片并人工确认'
    if ($propertyNames -contains 'description' -and -not [string]::IsNullOrWhiteSpace([string]$parsed.description)) { $description=[string]$parsed.description }
    $visualEvidence='模型返回信息不完整，已安全归入待确认'
    if ($propertyNames -contains 'visual_evidence' -and -not [string]::IsNullOrWhiteSpace([string]$parsed.visual_evidence)) { $visualEvidence=[string]$parsed.visual_evidence }
    $suggestedName=[IO.Path]::GetFileNameWithoutExtension($ImagePath)
    if($propertyNames -contains 'suggested_name' -and -not[string]::IsNullOrWhiteSpace([string]$parsed.suggested_name)){$suggestedName=[string]$parsed.suggested_name}
    [PSCustomObject]@{
        fileName=[IO.Path]::GetFileName($ImagePath); fullPath=$ImagePath; category=$category
        description=$description; visualEvidence=$visualEvidence; suggestedName=$suggestedName
        confidence=$confidence; seconds=[math]::Round($sw.Elapsed.TotalSeconds,1)
        imageResized=$imagePayload.Resized; originalDimensions="$($imagePayload.OriginalWidth)x$($imagePayload.OriginalHeight)"; requestDimensions="$($imagePayload.RequestWidth)x$($imagePayload.RequestHeight)"; requestBytes=$imagePayload.RequestBytes
        model=$script:VisionModel; cache_key=$(if($status.Digest){(Get-LocalVisionRecipe -Digest $status.Digest).CacheKey}else{''}); reviewed=($confidence -lt 0.75 -or $category -eq '待确认'); analyzedAt=(Get-Date).ToString('o')
    }
}

Export-ModuleMember -Function Get-LocalVisionRecipe,Get-LocalVisionStatus,Get-VisionImageFiles,Invoke-LocalImageAnalysis
