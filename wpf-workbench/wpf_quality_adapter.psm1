Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

function Get-WpfQualityIssues {
    param([Parameter(Mandatory)]$State,[ValidateSet('全部','错误','警告','提示')][string]$Filter='全部')
    $issues=@($State.storyboard.shots|ForEach-Object{@($_.validation_issues)})
    $severity=switch($Filter){'错误'{'error'}'警告'{'warning'}'提示'{'info'}default{''}}
    if($severity){$issues=@($issues|Where-Object severity -eq $severity)}
    return $issues
}
function Invoke-WpfQualityCheck {param([Parameter(Mandatory)]$State,[string]$ShotId='');if($ShotId){$shot=@($State.storyboard.shots|Where-Object shot_id -eq $ShotId|Select-Object -First 1);if(-not$shot.Count){throw '请先选择镜头。'};$result=Test-StoryboardShotQuality -State $State -Shot $shot[0]}else{$result=Test-AllStoryboardQuality -State $State};$State.current_step=4;return $result}
function Get-WpfPromptGate {param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$ShotId);$shot=@($State.storyboard.shots|Where-Object shot_id -eq $ShotId|Select-Object -First 1);if(-not$shot.Count){throw '请先选择镜头。'};return Test-StoryboardPromptGate -State $State -Shot $shot[0]}
function Confirm-WpfShotWarnings {param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$ShotId);$shot=@($State.storyboard.shots|Where-Object shot_id -eq $ShotId|Select-Object -First 1);if(-not$shot.Count){throw '请先选择镜头。'};return Confirm-StoryboardWarnings -State $State -Shot $shot[0]}
function Invoke-WpfShotRepairWorker {
    param([Parameter(Mandatory)][string]$StateJson,[Parameter(Mandatory)][string]$ShotId,[string]$Model='qwen3.5-local:4b',[switch]$ForceRegenerate)
    $state=$StateJson|ConvertFrom-Json;Initialize-UnifiedProjectState $state|Out-Null;Initialize-StoryboardQualityState $state|Out-Null
    $shot=@($state.storyboard.shots|Where-Object shot_id -eq $ShotId|Select-Object -First 1);if(-not$shot.Count){throw '镜头不存在。'}
    $invoker={param($prompt,$model)Invoke-LocalJsonChat -Prompt $prompt -Model $model -Predict 1800 -Think $false}
    $result=Invoke-StoryboardShotRepair -State $state -Shot $shot[0] -ModelInvoker $invoker -Model $Model -MaxAttempts 2 -ForceRegenerate:$ForceRegenerate
    [PSCustomObject]@{State=$state;Result=$result;ShotId=$ShotId}
}

Export-ModuleMember -Function Get-WpfQualityIssues,Invoke-WpfQualityCheck,Get-WpfPromptGate,Confirm-WpfShotWarnings,Invoke-WpfShotRepairWorker
