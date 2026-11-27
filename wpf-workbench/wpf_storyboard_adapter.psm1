Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

function Invoke-WpfStoryboardGeneration {
    param([Parameter(Mandatory)][string]$StateJson,[string]$Model='qwen3.5-local:4b')
    $state=$StateJson|ConvertFrom-Json
    Initialize-UnifiedProjectState $state|Out-Null
    $facts=New-StoryboardFactTable -State $state -ScriptText ([string]$state.source_text)
    $draft=Invoke-StoryboardDraft -ScriptText ([string]$state.source_text) -ProjectName ([string]$state.project_name) -EpisodeHint ([string]$state.episode_hint) -Model $Model -FactTable $facts
    $state.storyboard=$draft;$state.story_facts=$facts
    Resolve-AllShotEntityLinks -State $state|Out-Null
    Initialize-StoryboardQualityState -State $state|Out-Null
    Test-AllStoryboardQuality -State $state|Out-Null
    $state.current_step=3;$state.updated_at=(Get-Date).ToString('o')
    [PSCustomObject]@{State=$state;ShotCount=@($state.storyboard.shots).Count;IssueCount=@($state.storyboard.shots|ForEach-Object{@($_.validation_issues)}).Count}
}

function Update-WpfStoryboardShot {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$ShotId,[Parameter(Mandatory)][hashtable]$Fields)
    $shot=@($State.storyboard.shots|Where-Object shot_id -eq $ShotId|Select-Object -First 1);if(-not$shot.Count){throw "镜头不存在：$ShotId"}
    foreach($key in $Fields.Keys){$shot[0]|Add-Member -NotePropertyName $key -NotePropertyValue $Fields[$key] -Force}
    $shot[0].picture=[string]$shot[0].visual_description;$shot[0].action=[string]$shot[0].main_action;$shot[0].camera=[string]$shot[0].camera_movement;$shot[0].audio=[string]$shot[0].sound_effect;$shot[0].characters=@($State.characters|Where-Object{@($shot[0].character_ids)-contains$_.character_id}|ForEach-Object{$_.canonical_name})-join'、'
    Resolve-ShotEntityLinks -State $State -Shot $shot[0]|Out-Null
    Reset-StoryboardShotQuality -State $State -Shot $shot[0] -Reason '镜头内容已人工修改'|Out-Null
    $shot[0].updated_at=(Get-Date).ToString('o');return $shot[0]
}

function Remove-WpfStoryboardShot {param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$ShotId);$before=@($State.storyboard.shots).Count;$State.storyboard.shots=@($State.storyboard.shots|Where-Object shot_id -ne $ShotId);if(@($State.storyboard.shots).Count-eq$before){throw "镜头不存在：$ShotId"};$State.prompts=@($State.prompts|Where-Object shot_id -ne $ShotId);return $true}
function Move-WpfStoryboardShot {param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$ShotId,[ValidateSet(-1,1)][int]$Offset);$shots=@($State.storyboard.shots);$index=-1;for($i=0;$i-lt$shots.Count;$i++){if([string]$shots[$i].shot_id-eq$ShotId){$index=$i;break}};if($index-lt0){throw '镜头不存在。'};$target=$index+$Offset;if($target-lt0-or$target-ge$shots.Count){return $false};$tmp=$shots[$target];$shots[$target]=$shots[$index];$shots[$index]=$tmp;for($i=0;$i-lt$shots.Count;$i++){$shots[$i].shot_number=$i+1};$State.storyboard.shots=$shots;return $true}

Export-ModuleMember -Function Invoke-WpfStoryboardGeneration,Update-WpfStoryboardShot,Remove-WpfStoryboardShot,Move-WpfStoryboardShot
