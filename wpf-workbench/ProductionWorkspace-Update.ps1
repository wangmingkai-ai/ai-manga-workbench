function Update-ProductionWorkspaceUi {
    Update-PromptsUi
    Update-ProductionUi
    Update-ExportUi
}

function Save-PendingProductionEdit {
    if($script:ProductionEditorDirty-and$script:SelectedProductionShotId){Save-ProductionSelection}
}

$script:ProductionEditorDirty=$false
$productionEditors=@($ui.ImageStatusInput,$ui.VideoStatusInput,$ui.EditStatusInput,$ui.ProductionVersionInput,$ui.ProductionAttemptsInput,$ui.ProductionFailuresInput,$ui.ProductionToolInput,$ui.ProductionMinutesInput,$ui.ProductionStartInput,$ui.ProductionEndInput,$ui.ProductionFailureInput,$ui.ProductionNoteInput)
foreach($editor in $productionEditors){
    if($editor-is[Windows.Controls.ComboBox]){$editor.Add_SelectionChanged({if(-not$script:Session.SuppressUiEvents-and$script:SelectedProductionShotId){$script:ProductionEditorDirty=$true;Set-Dirty $true}})}
    else{$editor.Add_TextChanged({if(-not$script:Session.SuppressUiEvents-and$script:SelectedProductionShotId){$script:ProductionEditorDirty=$true;Set-Dirty $true}})}
}
