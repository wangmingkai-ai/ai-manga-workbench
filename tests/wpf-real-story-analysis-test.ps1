[CmdletBinding()]
param([string]$ProjectRoot='')

$ErrorActionPreference='Stop'
if([string]::IsNullOrWhiteSpace($ProjectRoot)){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
Import-Module (Join-Path $ProjectRoot 'production_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $ProjectRoot 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $ProjectRoot 'wpf-workbench\wpf_story_analysis.psm1') -Force -DisableNameChecking

$before=@(Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue|ForEach-Object{[int]$_.Id})
$startupWatch=[Diagnostics.Stopwatch]::StartNew()
try{
    $status=Start-LocalTextModelService -Model 'qwen3.5-local:4b'
    $startupWatch.Stop()
    if(-not$status.ModelReady){throw '真实文本模型未进入可用状态。'}
    $state=New-AIMangaProjectState -ProjectName '真实模型测试' -ReferenceLibrary (Join-Path $ProjectRoot '素材库')
    $state.source_text="第1集《雨夜便利店》`r`n1-1 夜 内 便利店`r`n人物：林川、店员`r`n关键道具：湿车票`r`n林川攥着湿车票。`r`n店员：末班车已经走了。`r`n1-2 夜 外 便利店门口`r`n人物：林川`r`n旁白：雨仍在下。"
    $analysisWatch=[Diagnostics.Stopwatch]::StartNew()
    $result=Invoke-WpfStoryAnalysis -StateJson ($state|ConvertTo-Json -Depth 50) -ReferenceRoot (Join-Path $ProjectRoot '素材库') -Model 'qwen3.5-local:4b' -MergeMode Replace
    $analysisWatch.Stop()
    if($result.SceneCount-lt1-or$result.CharacterCount-lt1-or$result.PropCount-lt1){throw '真实分析没有生成完整结构。'}
    [PSCustomObject]@{
        Result='WPF_REAL_STORY_ANALYSIS_OK'
        Backend=$status.Backend
        Model=$status.Model
        ColdStart=($before.Count-eq0)
        StartupSeconds=[Math]::Round($startupWatch.Elapsed.TotalSeconds,1)
        AnalysisSeconds=[Math]::Round($analysisWatch.Elapsed.TotalSeconds,1)
        SceneCount=$result.SceneCount
        CharacterCount=$result.CharacterCount
        PropCount=$result.PropCount
        Summary=$result.Summary
    }|ConvertTo-Json -Depth 8
}finally{
    foreach($process in @(Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue)){
        if($before -notcontains [int]$process.Id){try{Stop-Process -Id $process.Id -Force -ErrorAction Stop}catch{}}
    }
}
