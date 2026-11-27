Set-StrictMode -Version 2.0

function Get-WorkbenchPalette {
    [PSCustomObject]@{
        Window       = [Drawing.Color]::FromArgb(18,20,24)
        Sidebar      = [Drawing.Color]::FromArgb(13,15,18)
        Header       = [Drawing.Color]::FromArgb(24,27,32)
        Surface      = [Drawing.Color]::FromArgb(29,33,39)
        SurfaceAlt   = [Drawing.Color]::FromArgb(35,40,47)
        Input        = [Drawing.Color]::FromArgb(22,25,30)
        Border       = [Drawing.Color]::FromArgb(53,59,68)
        Text         = [Drawing.Color]::FromArgb(238,241,245)
        TextMuted    = [Drawing.Color]::FromArgb(157,165,176)
        Accent       = [Drawing.Color]::FromArgb(86,133,231)
        AccentHover  = [Drawing.Color]::FromArgb(105,150,240)
        Success      = [Drawing.Color]::FromArgb(91,176,128)
        Warning      = [Drawing.Color]::FromArgb(218,166,83)
        Error        = [Drawing.Color]::FromArgb(217,104,112)
        Selection    = [Drawing.Color]::FromArgb(45,64,94)
        GridLine     = [Drawing.Color]::FromArgb(49,55,64)
    }
}

function Get-WorkbenchFont {
    param([float]$Size=9.5,[Drawing.FontStyle]$Style=[Drawing.FontStyle]::Regular)
    $family='Segoe UI'
    try {
        $candidate=New-Object Drawing.Font('Segoe UI Variable', $Size, $Style)
        if($candidate.Name -eq 'Segoe UI Variable'){ return $candidate }
        $candidate.Dispose()
    } catch {}
    return New-Object Drawing.Font($family,$Size,$Style)
}

function Set-WorkbenchButtonStyle {
    param([Windows.Forms.Button]$Button,[ValidateSet('Primary','Secondary','Danger','Ghost')]$Kind='Secondary')
    if($null -eq $Button){return}
    $p=Get-WorkbenchPalette
    $Button.FlatStyle='Flat';$Button.FlatAppearance.BorderSize=1;$Button.Cursor='Hand'
    $Button.Font=Get-WorkbenchFont 9.25 ([Drawing.FontStyle]::Regular)
    switch($Kind){
        'Primary' {$Button.BackColor=$p.Accent;$Button.ForeColor=[Drawing.Color]::White;$Button.FlatAppearance.BorderColor=$p.Accent}
        'Danger'  {$Button.BackColor=[Drawing.Color]::FromArgb(67,34,39);$Button.ForeColor=$p.Error;$Button.FlatAppearance.BorderColor=[Drawing.Color]::FromArgb(105,49,57)}
        'Ghost'   {$Button.BackColor=$p.Surface;$Button.ForeColor=$p.TextMuted;$Button.FlatAppearance.BorderColor=$p.Surface}
        default   {$Button.BackColor=$p.SurfaceAlt;$Button.ForeColor=$p.Text;$Button.FlatAppearance.BorderColor=$p.Border}
    }
    $Button.FlatAppearance.MouseOverBackColor=$(if($Kind-eq'Primary'){$p.AccentHover}else{[Drawing.Color]::FromArgb(44,49,57)})
}

function Set-WorkbenchGridStyle {
    param([Windows.Forms.DataGridView]$Grid)
    if($null -eq $Grid){return}
    $p=Get-WorkbenchPalette
    $Grid.EnableHeadersVisualStyles=$false
    $Grid.BackgroundColor=$p.Surface
    $Grid.BorderStyle='None'
    $Grid.GridColor=$p.GridLine
    $Grid.ColumnHeadersDefaultCellStyle.BackColor=$p.SurfaceAlt
    $Grid.ColumnHeadersDefaultCellStyle.ForeColor=$p.Text
    $Grid.ColumnHeadersDefaultCellStyle.SelectionBackColor=$p.SurfaceAlt
    $Grid.ColumnHeadersDefaultCellStyle.Font=Get-WorkbenchFont 9 ([Drawing.FontStyle]::Bold)
    $Grid.DefaultCellStyle.BackColor=$p.Surface
    $Grid.DefaultCellStyle.ForeColor=$p.Text
    $Grid.DefaultCellStyle.SelectionBackColor=$p.Selection
    $Grid.DefaultCellStyle.SelectionForeColor=$p.Text
    $Grid.AlternatingRowsDefaultCellStyle.BackColor=[Drawing.Color]::FromArgb(26,30,35)
    $Grid.RowTemplate.Height=36
}

function Set-WorkbenchControlTheme {
    param([Windows.Forms.Control]$Control)
    if($null -eq $Control){return}
    $p=Get-WorkbenchPalette
    if($Control -is [Windows.Forms.Form]){$Control.BackColor=$p.Window;$Control.ForeColor=$p.Text}
    elseif($Control -is [Windows.Forms.TabPage]){$Control.BackColor=$p.Surface;$Control.ForeColor=$p.Text}
    elseif($Control -is [Windows.Forms.Panel] -or $Control -is [Windows.Forms.SplitContainer] -or $Control -is [Windows.Forms.TableLayoutPanel] -or $Control -is [Windows.Forms.FlowLayoutPanel]){$Control.BackColor=$p.Surface;$Control.ForeColor=$p.Text}
    elseif($Control -is [Windows.Forms.TextBox]){$Control.BackColor=$p.Input;$Control.ForeColor=$p.Text;$Control.BorderStyle='FixedSingle'}
    elseif($Control -is [Windows.Forms.ComboBox] -or $Control -is [Windows.Forms.NumericUpDown]){$Control.BackColor=$p.Input;$Control.ForeColor=$p.Text}
    elseif($Control -is [Windows.Forms.Label]){$Control.ForeColor=$p.TextMuted}
    elseif($Control -is [Windows.Forms.Button]){Set-WorkbenchButtonStyle $Control 'Secondary'}
    elseif($Control -is [Windows.Forms.DataGridView]){Set-WorkbenchGridStyle $Control}
    elseif($Control -is [Windows.Forms.TabControl]){$Control.BackColor=$p.SurfaceAlt;$Control.ForeColor=$p.Text}
    foreach($child in @($Control.Controls)){Set-WorkbenchControlTheme $child}
}

function Set-WorkbenchStatusAppearance {
    param([Windows.Forms.Label]$Label,[string]$Text,[ValidateSet('Neutral','Working','Success','Warning','Error')]$State='Neutral')
    if($null -eq $Label){return}
    $p=Get-WorkbenchPalette;$Label.Text=$Text
    $Label.ForeColor=$(switch($State){'Working'{$p.Accent}'Success'{$p.Success}'Warning'{$p.Warning}'Error'{$p.Error}default{$p.TextMuted}})
}

Export-ModuleMember -Function Get-WorkbenchPalette,Get-WorkbenchFont,Set-WorkbenchButtonStyle,Set-WorkbenchGridStyle,Set-WorkbenchControlTheme,Set-WorkbenchStatusAppearance
