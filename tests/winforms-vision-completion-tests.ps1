param()
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'asset_workspace.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'unified_state.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'project_lifecycle.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'story_engine.psm1') -Force -DisableNameChecking
$state=New-AIMangaProjectState -ProjectName '旧版回写单元测试' -ReferenceLibrary (Join-Path $root '素材库')
$changed=0
$workspace=New-AssetWorkspace -ProjectName $state.project_name -ProjectRoot $root -GetProjectState {$state}.GetNewClosure() -OnProjectChanged {$script:changed++}
$form=New-Object Windows.Forms.Form;$form.ShowInTaskbar=$false;$form.Controls.Add($workspace.Control);$workspace.Control.Dock='Fill';$form.Show()
try{
    if($null-eq$workspace.ViewState.TaskTimer){throw 'The completion timer must be owned by the workspace.'}
    $workspace.ViewState.Story=[PSCustomObject]@{episode='EP01';episodeTitle='unit';referenceRoot='';sceneCount=0;scenes=@();roles=@();props=@()}
    $workspace.SourceText.Text=[IO.Path]::GetTempPath()
    $workspace.ViewState.FileCount=3
    $results=@([PSCustomObject]@{fileName='a.jpg';fullPath='a.jpg';category='人物';description='测试人物';visualEvidence='unit fixture';confidence=1;seconds=0},[PSCustomObject]@{fileName='b.jpg';fullPath='b.jpg';category='场景';description='测试场景';visualEvidence='unit fixture';confidence=1;seconds=0},[PSCustomObject]@{fileName='c.jpg';fullPath='c.jpg';category='道具';description='测试道具';visualEvidence='unit fixture';confidence=1;seconds=0})
    $json=$results|ConvertTo-Json -Depth 5 -Compress
    $task=New-WorkbenchBackgroundTask -Name 'unit fixture only' -Script {param($payload);$items=$payload|ConvertFrom-Json;foreach($item in @($items)){Write-Output $item}} -Arguments @($json)
    Start-WorkbenchBackgroundTask $task|Out-Null;$workspace.ViewState.Task=$task;$workspace.ViewState.TaskStartedAt=Get-Date;$workspace.ViewState.TaskTimer.Start()
    $deadline=(Get-Date).AddSeconds(8);while($workspace.ViewState.Task-and(Get-Date)-lt$deadline){[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 40}
    if($workspace.ViewState.Task-or$state.assets.Count-ne3-or-not$workspace.ExecuteButton.Enabled-or$workspace.StatusLabel.Text-ne'识别完成。请人工确认素材与实体关联。'){throw "Completed results were not returned: task=$([bool]$workspace.ViewState.Task), assets=$($state.assets.Count), execute=$($workspace.ExecuteButton.Enabled), status=$($workspace.StatusLabel.Text)"}
    'WINFORMS_VISION_COMPLETION_TESTS_OK'
}finally{$form.Close();$form.Dispose()}
