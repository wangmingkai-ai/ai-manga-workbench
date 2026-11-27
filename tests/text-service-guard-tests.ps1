[CmdletBinding()]
param([string]$ProjectRoot='')
$ErrorActionPreference='Stop'
if(-not$ProjectRoot){$ProjectRoot=Split-Path -Parent $PSScriptRoot}
function Assert-True([bool]$Condition,[string]$Message){if(-not$Condition){throw $Message}}
function Get-Definition([string]$Path,[string]$Name){$t=$null;$e=$null;$ast=[Management.Automation.Language.Parser]::ParseFile($Path,[ref]$t,[ref]$e);if($e.Count){throw 'Source parse failed'};return $ast.Find({param($n)$n-is[Management.Automation.Language.FunctionDefinitionAst]-and$n.Name-eq$Name},$true).Extent.Text}
# Actual production function; all service and HTTP boundaries are isolated.
# No real process, port, window, model, or user project is touched.
$jsonDefinition=Get-Definition (Join-Path $ProjectRoot 'production_engine.psm1') 'Invoke-LocalJsonChat'
$module=New-Module -ScriptBlock ([scriptblock]::Create($jsonDefinition))
try{
    & $module {
        $script:LlamaModel='qwen3.5-local:4b';$script:DefaultModel=$script:LlamaModel;$script:LlamaApi='http://fixture.invalid'
        $script:Ready=$false;$script:Launches=0;$script:Posts=0
        function script:Test-LlamaService {return $script:Ready}
        function script:Start-LocalTextModelService {param($Model);$script:Launches++;$script:Ready=$true}
        function script:Invoke-RestMethod {param($Method,$Uri,$ContentType,$Body,$TimeoutSec);$script:Posts++;[PSCustomObject]@{choices=@([PSCustomObject]@{message=[PSCustomObject]@{content='{"ok":true}'}})}}
    }
    $missing=& $module {try{Invoke-LocalJsonChat -Prompt 'fixture' -RequireExistingService;throw 'UnexpectedSuccess'}catch{[PSCustomObject]@{Error=$_.Exception.Message;Launches=$script:Launches;Posts=$script:Posts}}}
    Assert-True ($missing.Error-match'\[TEXT_SERVICE_NOT_READY\]'-and$missing.Launches-eq0-and$missing.Posts-eq0) 'Missing service launched a model or sent a request.'
    $ready=& $module {$script:Ready=$true;$result=Invoke-LocalJsonChat -Prompt 'fixture' -RequireExistingService;[PSCustomObject]@{Ok=$result.ok;Launches=$script:Launches;Posts=$script:Posts}}
    Assert-True ($ready.Ok-and$ready.Launches-eq0-and$ready.Posts-eq1) 'Ready service was not reused without launching.'
    $legacy=& $module {$script:Ready=$false;Invoke-LocalJsonChat -Prompt 'legacy'|Out-Null;$script:Launches}
    Assert-True ($legacy-eq1) 'Opt-in guard changed legacy callers.'
}finally{Remove-Module $module -ErrorAction SilentlyContinue}

$adapterPath=Join-Path $ProjectRoot 'wpf-workbench\wpf_story_analysis.psm1'
$adapter=New-Module -ScriptBlock ([scriptblock]::Create((Get-Definition $adapterPath 'Get-WpfAnalysisValue')+"`n"+(Get-Definition $adapterPath 'Invoke-WpfStoryAnalysis')))
try{
    & $adapter {
        $script:Calls=0;$script:Merges=0
        function script:ConvertTo-AIMangaProjectState {param($State);return $State}
        function script:Get-StoryAnalysis {param($Text,$ReferenceRoot,$ProjectName,$SourceName);[PSCustomObject]@{scenes=@();roles=@();props=@()}}
        function script:Merge-StoryAnalysisIntoProject {param($State,$StoryAnalysis,$Mode);$script:Merges++}
        function script:Invoke-LocalJsonChat {
            param($Prompt,$Model,$Predict,$Think,[switch]$RequireExistingService)
            if(-not$RequireExistingService){throw 'GuardNotForwarded'}
            $script:Calls++
            if($script:Calls-eq2){throw '[TEXT_SERVICE_NOT_READY] fixture service disappeared between requests'}
            return [PSCustomObject]@{summary='fixture';scene_notes=@();character_notes=@();prop_notes=@()}
        }
    }
    $loss=& $adapter {try{Invoke-WpfStoryAnalysis -StateJson '{"project_name":"fixture","source_file":"","source_text":"陆寻提着铜灯笼。"}' -ReferenceRoot 'fixture';throw 'UnexpectedSuccess'}catch{[PSCustomObject]@{Error=$_.Exception.Message;Calls=$script:Calls;Merges=$script:Merges}}}
    Assert-True ($loss.Error-match'\[TEXT_SERVICE_NOT_READY\]'-and$loss.Calls-eq2-and$loss.Merges-eq0) 'Service disappearance bypassed guard or merged partial analysis.'
}finally{Remove-Module $adapter -ErrorAction SilentlyContinue}
'TEXT_SERVICE_GUARD_TESTS_OK'
