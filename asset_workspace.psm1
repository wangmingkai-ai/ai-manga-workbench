$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName Microsoft.VisualBasic
Import-Module (Join-Path $PSScriptRoot 'story_engine.psm1') -Force -DisableNameChecking -Global
Import-Module (Join-Path $PSScriptRoot 'vision_engine.psm1') -Force -DisableNameChecking -Global
Import-Module (Join-Path $PSScriptRoot 'unified_engine.psm1') -Force -DisableNameChecking -Global
Import-Module (Join-Path $PSScriptRoot 'unified_state.psm1') -Force -DisableNameChecking -Global
Import-Module (Join-Path $PSScriptRoot 'background_tasks.psm1') -Force -DisableNameChecking -Global

function New-AssetWorkspace {
    param(
        [string]$ProjectName='未命名项目',
        [string]$ReferenceRoot=$(Join-Path $PSScriptRoot '素材库'),
        [string]$OutputRoot=$(Join-Path $PSScriptRoot '项目输出\素材整理结果'),
        [string]$ProjectRoot=$PSScriptRoot,
        [scriptblock]$GetProjectState={return $null},
        [scriptblock]$OnProjectChanged={param($Reason)}
    )
    $view=[PSCustomObject]@{Plan=$null;Cancel=$false;LastResult='';Picture=$null;Refreshing=$false;Task=$null;TaskTimer=(New-Object Windows.Forms.Timer);TaskStartedAt=$null;Story=$null;FileCount=0}
    $root=New-Object Windows.Forms.UserControl
    $root.Dock='Fill';$root.Font=New-Object Drawing.Font('Microsoft YaHei UI',10);$root.BackColor=[Drawing.Color]::FromArgb(250,252,254)
    $config=New-Object Windows.Forms.Panel;$config.Dock='Top';$config.Height=350;$root.Controls.Add($config)
    $status=New-Object Windows.Forms.Label;$status.Dock='Bottom';$status.Height=30;$status.Padding=New-Object Windows.Forms.Padding(14,6,0,0);$status.Text='就绪｜识别和人工关联写入当前项目；确认后只复制，原素材不移动、不删除';$root.Controls.Add($status)
    $resultTabs=New-Object Windows.Forms.TabControl;$resultTabs.Dock='Fill';$root.Controls.Add($resultTabs);$resultTabs.BringToFront()

    function Add-Label([string]$Text,[int]$X,[int]$Y,[int]$W=120){$c=New-Object Windows.Forms.Label;$c.Text=$Text;$c.Location=New-Object Drawing.Point($X,$Y);$c.Size=New-Object Drawing.Size($W,26);$config.Controls.Add($c);return $c}
    function Add-Button([string]$Text,[int]$X,[int]$Y,[int]$W=140){$c=New-Object Windows.Forms.Button;$c.Text=$Text;$c.Location=New-Object Drawing.Point($X,$Y);$c.Size=New-Object Drawing.Size($W,38);$config.Controls.Add($c);return $c}
    function Add-Text([string]$Text,[int]$X,[int]$Y,[int]$W){$c=New-Object Windows.Forms.TextBox;$c.Text=$Text;$c.Location=New-Object Drawing.Point($X,$Y);$c.Size=New-Object Drawing.Size($W,30);$config.Controls.Add($c);return $c}
    $null=Add-Label '项目名称' 18 15 90;$project=Add-Text $ProjectName 112 12 300
    $null=Add-Label '参考图库' 435 15 90;$reference=Add-Text $ReferenceRoot 525 12 540;$refBrowse=Add-Button '选择…' 1080 9 105
    $null=Add-Label '杂乱素材文件夹' 18 56 130;$source=Add-Text '' 150 53 915;$sourceBrowse=Add-Button '选择…' 1080 50 105
    $null=Add-Label '整理结果位置' 18 97 130;$output=Add-Text $OutputRoot 150 94 915;$outputBrowse=Add-Button '选择…' 1080 91 105
    $null=Add-Label '剧本文件' 18 138 90;$scriptFile=Add-Text '' 112 135 953;$scriptFile.ReadOnly=$true;$scriptBrowse=Add-Button '选择剧本…' 1080 132 105
    $scriptBox=New-Object Windows.Forms.TextBox;$scriptBox.Location=New-Object Drawing.Point(18,174);$scriptBox.Size=New-Object Drawing.Size(1167,82);$scriptBox.Multiline=$true;$scriptBox.ScrollBars='Vertical';$config.Controls.Add($scriptBox)
    $preview=Add-Button '1. 看图并写入项目' 18 269 205;$preview.BackColor=[Drawing.Color]::FromArgb(40,114,113);$preview.ForeColor=[Drawing.Color]::White
    $execute=Add-Button '2. 确认复制并整理' 235 269 190;$execute.Enabled=$false
    $cancel=Add-Button '停止识别' 437 269 115;$cancel.Enabled=$false
    $open=Add-Button '打开上次结果' 564 269 150;$open.Enabled=$false
    $null=Add-Label '最多识别' 738 278 90;$limit=New-Object Windows.Forms.NumericUpDown;$limit.Minimum=0;$limit.Maximum=10000;$limit.Value=3;$limit.Location=New-Object Drawing.Point(826,274);$limit.Size=New-Object Drawing.Size(75,30);$config.Controls.Add($limit);$null=Add-Label '张（0=全部）' 910 278 130
    $summary=New-Object Windows.Forms.Label;$summary.Text='识别结果会进入当前项目；请在下方确认实体关联。';$summary.Location=New-Object Drawing.Point(18,316);$summary.Size=New-Object Drawing.Size(1167,28);$config.Controls.Add($summary)

    $assetPage=New-Object Windows.Forms.TabPage;$assetPage.Text='素材与实体关联';$resultTabs.TabPages.Add($assetPage)|Out-Null
    $characterPage=New-Object Windows.Forms.TabPage;$characterPage.Text='人物设定';$resultTabs.TabPages.Add($characterPage)|Out-Null
    $scenePage=New-Object Windows.Forms.TabPage;$scenePage.Text='场景设定';$resultTabs.TabPages.Add($scenePage)|Out-Null
    $propPage=New-Object Windows.Forms.TabPage;$propPage.Text='道具设定';$resultTabs.TabPages.Add($propPage)|Out-Null
    $validationPage=New-Object Windows.Forms.TabPage;$validationPage.Text='数据校验';$resultTabs.TabPages.Add($validationPage)|Out-Null

    $assetSplit=New-Object Windows.Forms.SplitContainer;$assetSplit.Dock='Fill';$assetSplit.SplitterDistance=850;$assetPage.Controls.Add($assetSplit)
    $assetGrid=New-Object Windows.Forms.DataGridView;$assetGrid.Dock='Fill';$assetGrid.AllowUserToAddRows=$false;$assetGrid.RowHeadersVisible=$false;$assetGrid.AutoSizeRowsMode='AllCells';$assetGrid.DefaultCellStyle.WrapMode='True';$assetSplit.Panel1.Controls.Add($assetGrid)
    foreach($c in @(@('AssetId','素材ID',145),@('File','文件',130),@('Category','类型',70),@('Description','识别结果',230),@('LinkType','关联类型',75),@('LinkName','关联对象',120),@('Match','状态',85),@('Target','整理位置',190))){$null=$assetGrid.Columns.Add($c[0],$c[1]);$assetGrid.Columns[$c[0]].Width=$c[2]}
    foreach($name in @('AssetId','File','LinkType','LinkName','Match','Target')){$assetGrid.Columns[$name].ReadOnly=$true}
    $pictureTitle=New-Object Windows.Forms.Label;$pictureTitle.Text='选中素材预览';$pictureTitle.Dock='Top';$pictureTitle.Height=30;$pictureTitle.TextAlign='MiddleCenter';$assetSplit.Panel2.Controls.Add($pictureTitle)
    $assetPicture=New-Object Windows.Forms.PictureBox;$assetPicture.Dock='Top';$assetPicture.Height=190;$assetPicture.SizeMode='Zoom';$assetPicture.BackColor=[Drawing.Color]::FromArgb(35,42,48);$assetSplit.Panel2.Controls.Add($assetPicture)
    $linkPanel=New-Object Windows.Forms.Panel;$linkPanel.Dock='Bottom';$linkPanel.Height=125;$assetSplit.Panel2.Controls.Add($linkPanel)
    $linkLabel=New-Object Windows.Forms.Label;$linkLabel.Text='人工确认关联';$linkLabel.Location=New-Object Drawing.Point(8,7);$linkLabel.Size=New-Object Drawing.Size(120,24);$linkPanel.Controls.Add($linkLabel)
    $linkType=New-Object Windows.Forms.ComboBox;$linkType.DropDownStyle='DropDownList';$linkType.Items.AddRange(@('未关联','人物','场景','道具'));$linkType.SelectedIndex=0;$linkType.Location=New-Object Drawing.Point(8,34);$linkType.Size=New-Object Drawing.Size(105,30);$linkPanel.Controls.Add($linkType)
    $linkTarget=New-Object Windows.Forms.ComboBox;$linkTarget.DropDownStyle='DropDownList';$linkTarget.Location=New-Object Drawing.Point(120,34);$linkTarget.Size=New-Object Drawing.Size(260,30);$linkPanel.Controls.Add($linkTarget)
    $applyLink=New-Object Windows.Forms.Button;$applyLink.Text='应用关联';$applyLink.Location=New-Object Drawing.Point(8,75);$applyLink.Size=New-Object Drawing.Size(105,36);$linkPanel.Controls.Add($applyLink)
    $pictureInfo=New-Object Windows.Forms.Label;$pictureInfo.Dock='Fill';$pictureInfo.Padding=New-Object Windows.Forms.Padding(8);$pictureInfo.Text='选择素材后可预览并关联人物、场景或道具。';$assetSplit.Panel2.Controls.Add($pictureInfo)

    function New-Grid($Page,$Columns){
        $grid=New-Object Windows.Forms.DataGridView;$grid.Dock='Fill';$grid.AllowUserToAddRows=$false;$grid.RowHeadersVisible=$false;$grid.AutoSizeColumnsMode='Fill';$grid.AutoSizeRowsMode='AllCells';$grid.DefaultCellStyle.WrapMode='True';$Page.Controls.Add($grid)
        foreach($c in $Columns){$null=$grid.Columns.Add($c[0],$c[1])};return $grid
    }
    $characterGrid=New-Grid $characterPage @(@('Id','人物ID'),@('Name','规范名称'),@('Aliases','别名'),@('Identity','身份'),@('Appearance','外貌'),@('Clothing','服装'),@('Status','状态'));$characterGrid.Columns['Id'].ReadOnly=$true
    $sceneGrid=New-Grid $scenePage @(@('Id','场景ID'),@('Name','名称'),@('Location','地点'),@('Time','时间'),@('Description','环境设定'),@('Status','状态'));$sceneGrid.Columns['Id'].ReadOnly=$true
    $propTop=New-Object Windows.Forms.Panel;$propTop.Dock='Top';$propTop.Height=45;$propPage.Controls.Add($propTop)
    $addProp=New-Object Windows.Forms.Button;$addProp.Text='新增道具';$addProp.Location=New-Object Drawing.Point(8,5);$addProp.Size=New-Object Drawing.Size(110,34);$propTop.Controls.Add($addProp)
    $propGrid=New-Grid $propPage @(@('Id','道具ID'),@('Name','名称'),@('Aliases','别名'),@('Description','描述'),@('Owner','归属人物ID'),@('Importance','重要度'),@('Status','状态'));$propGrid.Columns['Id'].ReadOnly=$true;$propGrid.BringToFront()
    $validationGrid=New-Grid $validationPage @(@('Level','级别'),@('Type','问题类型'),@('Entity','实体ID'),@('Shot','镜头'),@('Message','说明'),@('Suggestion','建议'));$validationGrid.ReadOnly=$true

    $notify={param($Reason)&$OnProjectChanged $Reason}.GetNewClosure()
    $getState={return (&$GetProjectState)}.GetNewClosure()
    $getEntityName={
        param($State,$Type,$Id)
        if(-not$Id){return ''}
        if($Type-eq'人物'){$x=@($State.characters|Where-Object { $_.character_id -eq $Id }|Select-Object -First 1);if($x.Count){return $x[0].canonical_name}}
        elseif($Type-eq'场景'){$x=@($State.scenes|Where-Object { $_.scene_id -eq $Id }|Select-Object -First 1);if($x.Count){return $x[0].name}}
        elseif($Type-eq'道具'){$x=@($State.props|Where-Object { $_.prop_id -eq $Id }|Select-Object -First 1);if($x.Count){return $x[0].name}}
        return '[目标缺失]'
    }.GetNewClosure()
    $refreshTargets={
        $linkTarget.Items.Clear();$state=&$getState;if($null-eq$state-or$linkType.Text-eq'未关联'){return}
        $items=$(if($linkType.Text-eq'人物'){$state.characters}elseif($linkType.Text-eq'场景'){$state.scenes}else{$state.props})
        foreach($item in @($items)){$id=$(if($linkType.Text-eq'人物'){$item.character_id}elseif($linkType.Text-eq'场景'){$item.scene_id}else{$item.prop_id});$name=$(if($linkType.Text-eq'人物'){$item.canonical_name}else{$item.name});[void]$linkTarget.Items.Add("$id｜$name")}
        if($linkTarget.Items.Count){$linkTarget.SelectedIndex=0}
    }.GetNewClosure()
    $refresh={
        $state=&$getState;if($null-eq$state){return};$view.Refreshing=$true
        try{
            Initialize-UnifiedProjectState -State $state|Out-Null
            $assetGrid.Rows.Clear()
            foreach($asset in @($state.assets)){$name=&$getEntityName $state $asset.linked_entity_type $asset.linked_entity_id;$target=$(if($asset.file_name){Join-Path $asset.asset_type $asset.file_name}else{''});$i=$assetGrid.Rows.Add($asset.asset_id,$asset.file_name,$asset.asset_type,$asset.analysis_result,$asset.linked_entity_type,$name,$asset.match_status,$target);$assetGrid.Rows[$i].Tag=$asset.asset_id;if($asset.match_status-in@('待确认','低置信度','文件缺失')){$assetGrid.Rows[$i].DefaultCellStyle.BackColor=[Drawing.Color]::FromArgb(255,247,220)}}
            $characterGrid.Rows.Clear();foreach($x in @($state.characters)){$i=$characterGrid.Rows.Add($x.character_id,$x.canonical_name,(@($x.aliases)-join'、'),$x.identity,$x.appearance,$x.clothing,$x.status);$characterGrid.Rows[$i].Tag=$x.character_id}
            $sceneGrid.Rows.Clear();foreach($x in @($state.scenes)){$i=$sceneGrid.Rows.Add($x.scene_id,$x.name,$x.location,$x.time_of_day,$x.environment_description,$x.status);$sceneGrid.Rows[$i].Tag=$x.scene_id}
            $propGrid.Rows.Clear();foreach($x in @($state.props)){$i=$propGrid.Rows.Add($x.prop_id,$x.name,(@($x.aliases)-join'、'),$x.description,$x.owner_character_id,$x.importance,$x.status);$propGrid.Rows[$i].Tag=$x.prop_id}
            $issues=@(Test-UnifiedProjectState -State $state);$validationGrid.Rows.Clear();foreach($x in $issues){$validationGrid.Rows.Add($x.level,$x.type,$x.entity_id,$x.shot_id,$x.message,$x.suggestion)|Out-Null}
            $summary.Text="统一状态｜场景$(@($state.scenes).Count)、人物$(@($state.characters).Count)、道具$(@($state.props).Count)、素材$(@($state.assets).Count)｜校验问题$($issues.Count)"
        }finally{$view.Refreshing=$false}
    }.GetNewClosure()

    $layoutConfig={
        $w=[Math]::Max(820,$root.ClientSize.Width);$rightX=$w-122
        $project.Width=225;$reference.Location=New-Object Drawing.Point(455,12);$reference.Width=[Math]::Max(180,$rightX-467);$refBrowse.Location=New-Object Drawing.Point($rightX,9)
        foreach($pair in @(@($source,$sourceBrowse,53,50),@($output,$outputBrowse,94,91))){$pair[0].Width=[Math]::Max(300,$rightX-162);$pair[1].Location=New-Object Drawing.Point($rightX,[int]$pair[3])}
        $scriptFile.Width=[Math]::Max(280,$rightX-124);$scriptBrowse.Location=New-Object Drawing.Point($rightX,132);$scriptBox.Width=$w-36;$summary.Width=$w-36
        if($assetSplit.ClientSize.Width-gt650){$assetSplit.SplitterDistance=[Math]::Max(430,[Math]::Min([int]($assetSplit.ClientSize.Width*0.67),$assetSplit.ClientSize.Width-290))}
    }.GetNewClosure()
    $root.Add_Resize({&$layoutConfig}.GetNewClosure());&$layoutConfig

    $linkType.Add_SelectedIndexChanged({&$refreshTargets}.GetNewClosure())
    $applyLink.Add_Click({
        try{$state=&$getState;$row=$assetGrid.CurrentRow;if($null-eq$row-or$null-eq$row.Tag){throw'请先选择素材。'};$type=$linkType.Text;$id='';if($type-ne'未关联'){if(-not$linkTarget.Text){throw'请选择关联对象。'};$id=($linkTarget.Text-split'｜',2)[0]};Set-UnifiedAssetLink -State $state -AssetId ([string]$row.Tag) -EntityType $type -EntityId $id|Out-Null;&$refresh;&$notify '素材实体关联已修改';$status.Text='素材关联已写入当前项目。'}catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'关联失败','OK','Error')|Out-Null}
    }.GetNewClosure())
    $assetGrid.Add_SelectionChanged({
        try{$state=&$getState;$row=$assetGrid.CurrentRow;if($null-eq$row-or$null-eq$row.Tag){return};$asset=@($state.assets|Where-Object { $_.asset_id -eq ([string]$row.Tag) }|Select-Object -First 1);if(-not$asset.Count){return};$linkType.Text=$(if($asset[0].linked_entity_type){$asset[0].linked_entity_type}else{'未关联'});&$refreshTargets;for($i=0;$i-lt$linkTarget.Items.Count;$i++){if(([string]$linkTarget.Items[$i]).StartsWith(([string]$asset[0].linked_entity_id)+'｜')){$linkTarget.SelectedIndex=$i;break}};$path=[string]$asset[0].file_path;if(Test-Path -LiteralPath $path -PathType Leaf){$stream=[IO.File]::OpenRead($path);try{$loaded=[Drawing.Image]::FromStream($stream);$copy=New-Object Drawing.Bitmap($loaded);$loaded.Dispose()}finally{$stream.Dispose()};if($null-ne$view.Picture){$view.Picture.Dispose()};$view.Picture=$copy;$assetPicture.Image=$copy};$pictureInfo.Text="文件：$($asset[0].file_name)$([Environment]::NewLine)素材ID：$($asset[0].asset_id)$([Environment]::NewLine)状态：$($asset[0].match_status)"}catch{$pictureInfo.Text="预览失败：$($_.Exception.Message)"}
    }.GetNewClosure())
    $assetGrid.Add_CellEndEdit({
        if($view.Refreshing){return};$state=&$getState;$row=$assetGrid.CurrentRow;if($null-eq$row-or$null-eq$row.Tag){return};$asset=@($state.assets|Where-Object { $_.asset_id -eq ([string]$row.Tag) }|Select-Object -First 1);if($asset.Count){$asset[0].asset_type=[string]$row.Cells['Category'].Value;$asset[0].analysis_result=[string]$row.Cells['Description'].Value;$asset[0].updated_at=(Get-Date).ToString('o');Set-DependentPromptsStale -State $state -EntityType 'Asset' -EntityId $asset[0].asset_id -Reason '素材分类或识别说明已修改'|Out-Null;&$notify '素材信息已修改';if($view.Plan){$item=@($view.Plan.items|Where-Object { $_.sourcePath -eq $asset[0].file_path }|Select-Object -First 1);if($item.Count){$item[0].category=$asset[0].asset_type;$item[0].description=$asset[0].analysis_result}}}
    }.GetNewClosure())
    $characterGrid.Add_CellEndEdit({
        if($view.Refreshing){return};$state=&$getState;$row=$characterGrid.CurrentRow;$x=@($state.characters|Where-Object { $_.character_id -eq ([string]$row.Tag) }|Select-Object -First 1);if($x.Count){$x=$x[0];$oldName=[string]$x.canonical_name;$newName=[string]$row.Cells['Name'].Value;$aliases=@(([string]$row.Cells['Aliases'].Value)-split'[、，,]'|Where-Object{$_}|ForEach-Object{$_.Trim()});if($oldName-and$oldName-ne$newName-and-not($aliases-contains$oldName)){$aliases+=@($oldName)};$x.canonical_name=$newName;$x.aliases=@($aliases|Sort-Object -Unique);$x.identity=[string]$row.Cells['Identity'].Value;$x.appearance=[string]$row.Cells['Appearance'].Value;$x.clothing=[string]$row.Cells['Clothing'].Value;$x.status=[string]$row.Cells['Status'].Value;$x.updated_at=(Get-Date).ToString('o');Set-DependentPromptsStale -State $state -EntityType 'Character' -EntityId $x.character_id -Reason "人物设定已修改：$($x.canonical_name)"|Out-Null;Resolve-AllShotEntityLinks -State $state|Out-Null;&$notify '人物设定已修改';&$refresh}
    }.GetNewClosure())
    $sceneGrid.Add_CellEndEdit({
        if($view.Refreshing){return};$state=&$getState;$row=$sceneGrid.CurrentRow;$x=@($state.scenes|Where-Object { $_.scene_id -eq ([string]$row.Tag) }|Select-Object -First 1);if($x.Count){$x=$x[0];$x.name=[string]$row.Cells['Name'].Value;$x.location=[string]$row.Cells['Location'].Value;$x.time_of_day=[string]$row.Cells['Time'].Value;$x.environment_description=[string]$row.Cells['Description'].Value;$x.status=[string]$row.Cells['Status'].Value;$x.updated_at=(Get-Date).ToString('o');Set-DependentPromptsStale -State $state -EntityType 'Scene' -EntityId $x.scene_id -Reason "场景设定已修改：$($x.name)"|Out-Null;&$notify '场景设定已修改';&$refresh}
    }.GetNewClosure())
    $propGrid.Add_CellEndEdit({
        if($view.Refreshing){return};$state=&$getState;$row=$propGrid.CurrentRow;$x=@($state.props|Where-Object { $_.prop_id -eq ([string]$row.Tag) }|Select-Object -First 1);if($x.Count){$x=$x[0];$x.name=[string]$row.Cells['Name'].Value;$x.aliases=@(([string]$row.Cells['Aliases'].Value)-split'[、，,]'|Where-Object{$_}|ForEach-Object{$_.Trim()});$x.description=[string]$row.Cells['Description'].Value;$x.owner_character_id=[string]$row.Cells['Owner'].Value;$x.importance=[string]$row.Cells['Importance'].Value;$x.status=[string]$row.Cells['Status'].Value;$x.updated_at=(Get-Date).ToString('o');Set-DependentPromptsStale -State $state -EntityType 'Prop' -EntityId $x.prop_id -Reason "道具设定已修改：$($x.name)"|Out-Null;Resolve-AllShotEntityLinks -State $state|Out-Null;&$notify '道具设定已修改';&$refresh}
    }.GetNewClosure())
    $addProp.Add_Click({
        $state=&$getState;$name=[Microsoft.VisualBasic.Interaction]::InputBox('请输入道具名称：','新增道具','');if(-not$name.Trim()){return};if(Find-UnifiedProp $state $name){[Windows.Forms.MessageBox]::Show('该名称或别名已存在。','无法新增','OK','Warning')|Out-Null;return};$state.props+=@(New-UnifiedProp (New-StableUnifiedId 'PROP' ($state.project_id+'|'+(Get-NormalizedEntityName $name))) $name.Trim());&$notify '新增道具';&$refresh
    }.GetNewClosure())
    $refBrowse.Add_Click({$d=New-Object Windows.Forms.FolderBrowserDialog;$d.SelectedPath=$reference.Text;if($d.ShowDialog()-eq'OK'){$reference.Text=$d.SelectedPath}}.GetNewClosure())
    $sourceBrowse.Add_Click({$d=New-Object Windows.Forms.FolderBrowserDialog;$d.SelectedPath=$source.Text;if($d.ShowDialog()-eq'OK'){$source.Text=$d.SelectedPath}}.GetNewClosure())
    $outputBrowse.Add_Click({$d=New-Object Windows.Forms.FolderBrowserDialog;$d.SelectedPath=$output.Text;if($d.ShowDialog()-eq'OK'){$output.Text=$d.SelectedPath}}.GetNewClosure())
    $scriptBrowse.Add_Click({$d=New-Object Windows.Forms.OpenFileDialog;$d.Filter='剧本文本 (*.txt;*.md)|*.txt;*.md|所有文件 (*.*)|*.*';if($d.ShowDialog()-eq'OK'){$scriptFile.Text=$d.FileName;$scriptBox.Text=[IO.File]::ReadAllText($d.FileName)}}.GetNewClosure())
    $cancelBackground={
        $view.Cancel=$true
        if($null-ne$view.Task){$status.Text='正在停止当前图片识别；原有项目状态不会被覆盖。';Stop-WorkbenchBackgroundTask $view.Task}
    }.GetNewClosure()
    $cancel.Add_Click({&$cancelBackground}.GetNewClosure())
    $view.TaskTimer.Interval=450
    $view.TaskTimer.Add_Tick({
        if($null-eq$view.Task){return}
        $elapsed=[int]((Get-Date)-$view.TaskStartedAt).TotalSeconds
        $status.Text="图片识别正在后台运行 · 已用时 $elapsed 秒 · 共 $($view.FileCount) 张"
        if(-not$view.Task.Async.IsCompleted){return}
        $task=$view.Task;$view.Task=$null;$view.TaskTimer.Stop();$preview.Enabled=$true;$cancel.Enabled=$false
        try{
            $received=Receive-WorkbenchBackgroundTask $task
            if($received.Cancelled){$status.Text='图片识别已取消；原有项目状态没有被覆盖。';return}
            if(@($received.Errors).Count){throw ([string]$received.Errors[-1])}
            $results=@($received.Result);if(-not$results.Count){throw '图片识别没有返回结果。'}
            $latest=&$getState
            Merge-StoryAnalysisIntoProject -State $latest -StoryAnalysis $view.Story -Mode Update|Out-Null
            Merge-VisionAssetsIntoProject -State $latest -VisionResults $results -ProjectRoot $ProjectRoot|Out-Null
            $view.Plan=New-UnifiedPlan -StoryAnalysis $view.Story -VisionResults $results -SourceFolder $source.Text -ProjectName $project.Text.Trim()
            $execute.Enabled=$true;&$notify '视觉识别结果已写入统一项目状态';&$refresh
            $status.Text='识别完成。请人工确认素材与实体关联。'
        }catch{$status.Text="图片识别结果接收失败：$($_.Exception.Message)"}
        finally{Close-WorkbenchBackgroundTask $task;$view.Story=$null}
    }.GetNewClosure())
    $preview.Add_Click({
        try{
            if($null-ne$view.Task){throw'图片识别任务正在运行，请等待完成或先停止。'}
            $state=&$getState;if($null-eq$state){throw'当前项目状态不可用。'};$s=Get-LocalVisionStatus;if(-not($s.Online-and$s.ModelReady)){throw'本地识图模型仍在启动或不可用，请稍后重试。'}
            if([string]::IsNullOrWhiteSpace($scriptBox.Text)){throw'请先粘贴或选择剧本。'}
            $story=Get-StoryAnalysis -Text $scriptBox.Text -ReferenceRoot $reference.Text -ProjectName $project.Text.Trim() -SourceName $(if($scriptFile.Text){$scriptFile.Text}else{'粘贴文本'})
            $files=@(Get-VisionImageFiles -SourcePath $source.Text);$n=[int]$limit.Value;if($n-gt0){$files=@($files|Select-Object -First $n)};if(-not$files.Count){throw'没有找到图片。'}
            if([Windows.Forms.MessageBox]::Show("将本地识别 $($files.Count) 张图片并写入当前项目，不修改原文件。确认开始吗？",'确认','YesNo','Question')-ne'Yes'){return}
            $paths=@($files|ForEach-Object FullName);$worker={
                param($VisionModule,$ImagePaths);$ErrorActionPreference='Stop';Import-Module $VisionModule -Force -DisableNameChecking
                foreach($path in @($ImagePaths)){try{Invoke-LocalImageAnalysis -ImagePath $path}catch{[PSCustomObject]@{fileName=[IO.Path]::GetFileName($path);fullPath=$path;category='待确认';description='';visualEvidence=$_.Exception.Message;confidence=0;seconds=0}}}
            }
            $view.Cancel=$false;$preview.Enabled=$false;$cancel.Enabled=$true;$status.Text="图片识别已在后台开始：共 $($files.Count) 张，可切换页面或停止。"
            $view.Task=New-WorkbenchBackgroundTask -Name '图片识别' -Script $worker -Arguments @((Join-Path $PSScriptRoot 'vision_engine.psm1'),$paths);Start-WorkbenchBackgroundTask $view.Task|Out-Null;$view.TaskStartedAt=Get-Date
            $view.Story=$story;$view.FileCount=$files.Count;$view.TaskTimer.Start()
        }catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'无法开始图片识别','OK','Error')|Out-Null;$status.Text='图片识别未开始；原有素材记录未清除。';$preview.Enabled=$true;$cancel.Enabled=$false}
    }.GetNewClosure())
    $execute.Add_Click({
        try{if(-not$view.Plan){throw'请先生成识别预览。'};if([Windows.Forms.MessageBox]::Show('确认把图片复制到新的分类目录吗？原文件不会移动、重命名或删除。','确认整理','YesNo','Question')-ne'Yes'){return};$result=Invoke-UnifiedCopy -Plan $view.Plan -OutputRoot $output.Text;$view.LastResult=$result.resultRoot;$open.Enabled=$true;$status.Text="完成：$($result.resultRoot)"}catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'整理失败','OK','Error')|Out-Null}
    }.GetNewClosure())
    $open.Add_Click({if($view.LastResult-and(Test-Path -LiteralPath $view.LastResult)){Start-Process explorer.exe -ArgumentList ('"'+$view.LastResult+'"')}}.GetNewClosure())
    $root.Add_Disposed({&$cancelBackground;if($null-ne$view.TaskTimer){$view.TaskTimer.Stop();$view.TaskTimer.Dispose();$view.TaskTimer=$null};if($null-ne$view.Picture){$view.Picture.Dispose();$view.Picture=$null}}.GetNewClosure())

    [PSCustomObject]@{Control=$root;ProjectText=$project;ReferenceText=$reference;SourceText=$source;OutputText=$output;ScriptText=$scriptBox;ScriptFileText=$scriptFile;AssetGrid=$assetGrid;RoleGrid=$characterGrid;CharacterGrid=$characterGrid;SceneGrid=$sceneGrid;PropGrid=$propGrid;ValidationGrid=$validationGrid;PreviewButton=$preview;ExecuteButton=$execute;StatusLabel=$status;RefreshFromState=$refresh;ViewState=$view;CancelBackground=$cancelBackground}
}

Export-ModuleMember -Function New-AssetWorkspace
