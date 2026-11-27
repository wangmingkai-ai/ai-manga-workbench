Set-StrictMode -Version 2.0

function Get-CompactDisplayPath {
    param([string]$Path,[int]$MaximumLength=56)
    if([string]::IsNullOrWhiteSpace($Path)){return '尚未保存'}
    if($Path.Length -le $MaximumLength){return $Path}
    $root=[IO.Path]::GetPathRoot($Path);$leaf=Split-Path -Leaf $Path
    $remaining=$MaximumLength-$root.Length-$leaf.Length-5
    if($remaining -le 0){return ($root+'…\'+$leaf)}
    $parent=Split-Path -Leaf (Split-Path -Parent $Path)
    $middle=$(if($parent.Length-gt$remaining){$parent.Substring(0,$remaining)}else{$parent})
    return ($root+$middle+'\…\'+$leaf)
}

function Get-WorkflowStepStates {
    param($State)
    $states=@('未开始','未开始','未开始','未开始','未开始','未开始')
    if($null-eq$State){return $states}
    if(-not[string]::IsNullOrWhiteSpace([string]$State.source_text)){$states[0]='待确认'}
    if(@($State.scenes).Count -or @($State.characters).Count -or @($State.props).Count){$states[1]='待确认'}
    $shots=@($State.storyboard.shots)
    if($shots.Count){$states[2]=$(if(@($shots|Where-Object review_status -ne '已确认').Count){'待确认'}else{'已完成'})}
    if($shots.Count){
        if(@($shots|Where-Object quality_status -in @('阻塞错误','自动修复失败')).Count){$states[3]='已阻塞'}
        elseif(@($shots|Where-Object quality_status -eq '存在警告').Count){$states[3]='有警告'}
        elseif(@($shots|Where-Object quality_status -in @('检查通过','人工确认通过')).Count-eq$shots.Count){$states[3]='已完成'}
        else{$states[3]='待确认'}
    }
    if(@($State.prompts).Count){$states[4]=$(if(@($State.prompts|Where-Object status -eq '已失效').Count){'有警告'}else{'已完成'})}
    if(@($State.production_rows).Count){$states[5]=$(if(@($State.production_rows|Where-Object{$_.edit_status-ne'已完成'}).Count){'待确认'}else{'已完成'})}
    return $states
}

function Get-FriendlyQualityTitle {
    param($Issue)
    if($null-eq$Issue){return '请选择问题'}
    $map=@{
        'VOICE_ONLY_AS_CHARACTER'='系统音或旁白被错误识别为出镜人物'
        'MISSING_SOURCE_EVIDENCE'='镜头缺少明确的原文依据'
        'CHARACTER_NOT_IN_SOURCE'='出镜人物与原文依据不一致'
        'MISSING_VISUAL_DESCRIPTION'='镜头缺少可执行的画面描述'
        'EMPTY_REQUIRED_FIELD'='镜头的必要信息不完整'
    }
    $code=[string]$Issue.rule_code
    if($map.ContainsKey($code)){return $map[$code]}
    if($Issue.message){return [string]$Issue.message}
    return '镜头质量需要人工检查'
}

function New-WorkbenchSectionTitle {
    param([string]$Text)
    $label=New-Object Windows.Forms.Label
    $label.Text=$Text;$label.Dock='Top';$label.Height=38;$label.Padding=New-Object Windows.Forms.Padding(12,9,0,0)
    $label.Font=New-Object Drawing.Font('Segoe UI',11,[Drawing.FontStyle]::Bold)
    return $label
}

Export-ModuleMember -Function Get-CompactDisplayPath,Get-WorkflowStepStates,Get-FriendlyQualityTitle,New-WorkbenchSectionTitle
