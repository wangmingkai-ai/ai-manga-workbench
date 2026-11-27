[CmdletBinding()]
param(
    [switch]$SelfTest,
    [switch]$NoVision,
    [switch]$PortfolioPreview,
    [ValidateRange(0,5)][int]$PreviewPage=0,
    [ValidateSet('Default','ModelStarting','Blocking','RepairBefore','RepairAfter')][string]$PreviewScenario='Default',
    [ValidateRange(1100,2560)][int]$PreviewWidth=1440,
    [ValidateRange(700,1600)][int]$PreviewHeight=900,
    [ValidateSet(100,125,150)][int]$PreviewScale=100
)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$script:ToolDir=Split-Path -Parent $MyInvocation.MyCommand.Path
$script:PortableDriveRoot=[IO.Path]::GetPathRoot($script:ToolDir)
$script:DefaultReferenceRoot=Join-Path $script:ToolDir '素材库'
$script:DefaultOutputRoot=Join-Path $script:ToolDir '项目输出'
Import-Module (Join-Path $script:ToolDir 'production_engine.psm1') -Force
Import-Module (Join-Path $script:ToolDir 'story_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $script:ToolDir 'unified_state.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $script:ToolDir 'quality_engine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $script:ToolDir 'asset_workspace.psm1') -Force
Import-Module (Join-Path $script:ToolDir 'project_lifecycle.psm1') -Force
Import-Module (Join-Path $script:ToolDir 'ui_theme.psm1') -Force
Import-Module (Join-Path $script:ToolDir 'ui_components.psm1') -Force
Import-Module (Join-Path $script:ToolDir 'background_tasks.psm1') -Force
$script:ProjectFilesRoot=Join-Path $script:DefaultOutputRoot '可编辑项目'
$script:RecoveryRoot=Join-Path $script:ToolDir '便携运行环境\状态\自动恢复'
$script:State=New-AIMangaProjectState -ProjectName '未命名项目' -ReferenceLibrary $script:DefaultReferenceRoot
$script:ProjectFilePath=''
$script:IsDirty=$false
$script:SuppressDirty=$false
$script:AllowClose=$false
$script:RecoveryTimer=$null
$script:UnsavedDecisionOverride=''
$script:CurrentPrompt=$null
$script:AnalyzePowerShell=$null
$script:AnalyzeAsync=$null
$script:AnalyzeTimer=$null
$script:AnalyzeStartedAt=$null
$script:AnalyzeRequest=$null
$script:AnalyzeCancelled=$false
$script:PromptPowerShell=$null
$script:PromptAsync=$null
$script:PromptTimer=$null
$script:PromptStartedAt=$null
$script:PromptRequest=$null
$script:UiTask=$null
$script:UiTaskTimer=$null
$script:UiTaskComplete=$null
$script:UiTaskStage=''
$script:ShotEditorLoading=$false
$script:ShotEditorCurrent=$null

[Windows.Forms.Application]::EnableVisualStyles()
$form=New-Object Windows.Forms.Form
$form.Text='AI漫剧生产工作台'
$form.Size=New-Object Drawing.Size($PreviewWidth,$PreviewHeight)
$form.MinimumSize=New-Object Drawing.Size(1120,700)
$form.StartPosition='CenterScreen'
$form.Font=Get-WorkbenchFont 9.5
$form.AutoScaleMode='Dpi'
$form.BackColor=(Get-WorkbenchPalette).Window

$header=New-Object Windows.Forms.Panel;$header.Dock='Top';$header.Height=116;$header.BackColor=(Get-WorkbenchPalette).Header;$form.Controls.Add($header)
$title=New-Object Windows.Forms.Label;$title.Text='AI漫剧生产工作台';$title.Location=New-Object Drawing.Point(20,10);$title.Size=New-Object Drawing.Size(430,36);$title.Font=Get-WorkbenchFont 18 ([Drawing.FontStyle]::Bold);$title.ForeColor=(Get-WorkbenchPalette).Text;$header.Controls.Add($title)
$subtitle=New-Object Windows.Forms.Label;$subtitle.Text='素材智能整理 + 剧本分镜 + Seedance提示词 + 生产进度';$subtitle.Location=New-Object Drawing.Point(22,49);$subtitle.Size=New-Object Drawing.Size(620,26);$subtitle.ForeColor=[Drawing.Color]::FromArgb(78,102,122);$header.Controls.Add($subtitle)
$modelLabel=New-Object Windows.Forms.Label;$modelLabel.Text='本地模型';$modelLabel.Location=New-Object Drawing.Point(690,18);$modelLabel.Size=New-Object Drawing.Size(80,26);$header.Controls.Add($modelLabel)
$preferredModel = 'qwen3.5-local:4b'
$fallbackModel = 'qwen3-vl:4b'
try {
    if(-not (Test-Path -LiteralPath (Join-Path $script:ToolDir '本地模型\Qwen3.5-4B-q6_k_m.gguf'))){
        $installedModelText = (& ollama list 2>$null) -join "`n"
        if ($installedModelText -match '(?m)^qwen3\.5:9b\s') {$preferredModel='qwen3.5:9b'} else {$preferredModel=$fallbackModel}
    }
}
catch { $preferredModel = $fallbackModel }
$modelBox=New-Object Windows.Forms.ComboBox;$modelBox.Location=New-Object Drawing.Point(775,15);$modelBox.Size=New-Object Drawing.Size(250,30);$modelBox.DropDownStyle='DropDown';[void]$modelBox.Items.Add('qwen3.5-local:4b');[void]$modelBox.Items.Add('qwen3.5:9b');[void]$modelBox.Items.Add('qwen3-vl:4b');$modelBox.Text=$preferredModel;$header.Controls.Add($modelBox)
$checkModel=New-Object Windows.Forms.Button;$checkModel.Text='检查模型';$checkModel.Location=New-Object Drawing.Point(1038,13);$checkModel.Size=New-Object Drawing.Size(105,34);$header.Controls.Add($checkModel)
$modelStatus=New-Object Windows.Forms.Label;$modelStatus.Text='后台加载中…';$modelStatus.Location=New-Object Drawing.Point(1155,18);$modelStatus.Size=New-Object Drawing.Size(170,28);$modelStatus.ForeColor=[Drawing.Color]::DarkOrange;$header.Controls.Add($modelStatus)
$newProject=New-Object Windows.Forms.Button;$newProject.Text='新建项目';$newProject.Location=New-Object Drawing.Point(20,91);$newProject.Size=New-Object Drawing.Size(100,36);$header.Controls.Add($newProject)
$openProject=New-Object Windows.Forms.Button;$openProject.Text='打开项目';$openProject.Location=New-Object Drawing.Point(130,91);$openProject.Size=New-Object Drawing.Size(100,36);$header.Controls.Add($openProject)
$saveProjectFile=New-Object Windows.Forms.Button;$saveProjectFile.Text='保存';$saveProjectFile.Location=New-Object Drawing.Point(240,91);$saveProjectFile.Size=New-Object Drawing.Size(90,36);$header.Controls.Add($saveProjectFile)
$saveProjectAs=New-Object Windows.Forms.Button;$saveProjectAs.Text='另存为';$saveProjectAs.Location=New-Object Drawing.Point(340,91);$saveProjectAs.Size=New-Object Drawing.Size(90,36);$header.Controls.Add($saveProjectAs)
$currentProjectLabel=New-Object Windows.Forms.Label;$currentProjectLabel.Text='当前项目：未命名项目';$currentProjectLabel.Location=New-Object Drawing.Point(450,84);$currentProjectLabel.Size=New-Object Drawing.Size(670,24);$currentProjectLabel.AutoEllipsis=$true;$header.Controls.Add($currentProjectLabel)
$currentProjectPathLabel=New-Object Windows.Forms.Label;$currentProjectPathLabel.Text='项目文件：尚未保存';$currentProjectPathLabel.Location=New-Object Drawing.Point(450,108);$currentProjectPathLabel.Size=New-Object Drawing.Size(670,24);$currentProjectPathLabel.AutoEllipsis=$true;$currentProjectPathLabel.ForeColor=[Drawing.Color]::DimGray;$header.Controls.Add($currentProjectPathLabel)
$saveStateLabel=New-Object Windows.Forms.Label;$saveStateLabel.Text='已保存';$saveStateLabel.Location=New-Object Drawing.Point(1140,99);$saveStateLabel.Size=New-Object Drawing.Size(175,26);$saveStateLabel.TextAlign='MiddleRight';$saveStateLabel.ForeColor=[Drawing.Color]::ForestGreen;$header.Controls.Add($saveStateLabel)
$visionStatus=New-Object Windows.Forms.Label;$visionStatus.Text=$(if($NoVision){'视觉：仅文本模式'}else{'视觉：启动中'});$visionStatus.AutoSize=$true
$offlineStatus=New-Object Windows.Forms.Label;$offlineStatus.Text='● 本地离线';$offlineStatus.AutoSize=$true
$exportTopButton=New-Object Windows.Forms.Button;$exportTopButton.Text='导出生产包';$exportTopButton.Size=New-Object Drawing.Size(116,34)

$tabs=New-Object Windows.Forms.TabControl;$tabs.Dock='Fill';$tabs.Padding=New-Object Drawing.Point(18,8);$form.Controls.Add($tabs);$tabs.BringToFront()
$status=New-Object Windows.Forms.StatusStrip;$statusLabel=New-Object Windows.Forms.ToolStripStatusLabel;$statusLabel.Text='界面已打开｜本地模型正在后台加载，首次启动可能需要1—2分钟';$status.Items.Add($statusLabel)|Out-Null;$form.Controls.Add($status)

function New-Page($name){$p=New-Object Windows.Forms.TabPage;$p.Text=$name;$p.BackColor=[Drawing.Color]::FromArgb(250,252,254);$tabs.TabPages.Add($p)|Out-Null;return $p}
function New-Label($parent,$text,$x,$y,$w=120){$c=New-Object Windows.Forms.Label;$c.Text=$text;$c.Location=New-Object Drawing.Point($x,$y);$c.Size=New-Object Drawing.Size($w,26);$parent.Controls.Add($c);return $c}
function New-Button($parent,$text,$x,$y,$w=150){$c=New-Object Windows.Forms.Button;$c.Text=$text;$c.Location=New-Object Drawing.Point($x,$y);$c.Size=New-Object Drawing.Size($w,38);$parent.Controls.Add($c);return $c}
function Configure-Grid($grid){$grid.AllowUserToAddRows=$false;$grid.RowHeadersVisible=$false;$grid.AutoSizeRowsMode='AllCells';$grid.DefaultCellStyle.WrapMode='True';$grid.DefaultCellStyle.Padding=New-Object Windows.Forms.Padding(4);$grid.ColumnHeadersHeight=42;$grid.ColumnHeadersHeightSizeMode='DisableResizing';$grid.BackgroundColor=[Drawing.Color]::FromArgb(238,242,246)}

$assetPage=New-Page '1. 素材智能整理'
$assetWorkspace=New-AssetWorkspace -ProjectName $script:State.project_name -ReferenceRoot $script:DefaultReferenceRoot -OutputRoot (Join-Path $script:DefaultOutputRoot '素材整理结果') -ProjectRoot $script:ToolDir -GetProjectState {$script:State} -OnProjectChanged {
    param($Reason)
    Resolve-AllShotEntityLinks -State $script:State|Out-Null
    Update-ShotGrid;Update-ProductionGrid
    $previousSuppress=$script:SuppressDirty;$script:SuppressDirty=$true;try{Show-LoadedPrompt}finally{$script:SuppressDirty=$previousSuppress}
    Set-ProjectDirty $true;$statusLabel.Text=$Reason
}
$assetPage.Controls.Add($assetWorkspace.Control)

$inputPage=New-Page '2. 项目与剧本'
$null=New-Label $inputPage '项目名称' 20 20 90
$projectBox=New-Object Windows.Forms.TextBox;$projectBox.Text=$script:State.project_name;$projectBox.Location=New-Object Drawing.Point(115,17);$projectBox.Size=New-Object Drawing.Size(300,30);$inputPage.Controls.Add($projectBox)
$null=New-Label $inputPage '集数提示' 440 20 90
$episodeBox=New-Object Windows.Forms.TextBox;$episodeBox.Text='EP02';$episodeBox.Location=New-Object Drawing.Point(530,17);$episodeBox.Size=New-Object Drawing.Size(120,30);$inputPage.Controls.Add($episodeBox)
$null=New-Label $inputPage '参考素材库' 675 20 100
$refBox=New-Object Windows.Forms.TextBox;$refBox.Text=$script:DefaultReferenceRoot;$refBox.Location=New-Object Drawing.Point(780,17);$refBox.Size=New-Object Drawing.Size(390,30);$inputPage.Controls.Add($refBox)
$refBrowse=New-Button $inputPage '选择…' 1180 14 105
$null=New-Label $inputPage '项目输出位置' 20 65 110
$outputBox=New-Object Windows.Forms.TextBox;$outputBox.Text=$script:DefaultOutputRoot;$outputBox.Location=New-Object Drawing.Point(135,62);$outputBox.Size=New-Object Drawing.Size(1035,30);$inputPage.Controls.Add($outputBox)
$outputBrowse=New-Button $inputPage '选择…' 1180 59 105
$scriptFile=New-Object Windows.Forms.TextBox;$scriptFile.Location=New-Object Drawing.Point(20,108);$scriptFile.Size=New-Object Drawing.Size(1045,30);$scriptFile.ReadOnly=$true;$inputPage.Controls.Add($scriptFile)
$loadScript=New-Button $inputPage '选择剧本 TXT/MD' 1078 104 207
$scriptText=New-Object Windows.Forms.TextBox;$scriptText.Location=New-Object Drawing.Point(20,151);$scriptText.Size=New-Object Drawing.Size(1265,480);$scriptText.Multiline=$true;$scriptText.ScrollBars='Both';$scriptText.AcceptsTab=$true;$scriptText.Font=New-Object Drawing.Font('Microsoft YaHei UI',10);$inputPage.Controls.Add($scriptText)
$analyze=New-Button $inputPage '分析剧本并生成分镜草案' 20 648 250;$analyze.BackColor=[Drawing.Color]::FromArgb(40,114,113);$analyze.ForeColor=[Drawing.Color]::White;$analyze.FlatStyle='Flat'
$cancelAnalyze=New-Button $inputPage '取消生成' 282 648 120;$cancelAnalyze.Enabled=$false
$analyzeProgress=New-Object Windows.Forms.ProgressBar;$analyzeProgress.Location=New-Object Drawing.Point(414,653);$analyzeProgress.Size=New-Object Drawing.Size(210,24);$analyzeProgress.Style='Marquee';$analyzeProgress.MarqueeAnimationSpeed=25;$analyzeProgress.Visible=$false;$inputPage.Controls.Add($analyzeProgress)
$inputHint=New-Label $inputPage '模型在后台生成，窗口可继续移动和查看；完成前可取消。所有镜头仍须人工确认。' 640 655 645

$storyPage=New-Page '3. 分镜审核'
$storyTop=New-Object Windows.Forms.Panel;$storyTop.Dock='Top';$storyTop.Height=52;$storyPage.Controls.Add($storyTop)
$confirmSelected=New-Button $storyTop '确认选中镜头' 12 7 145
$confirmAll=New-Button $storyTop '确认全部镜头' 168 7 145
$markModify=New-Button $storyTop '标记需修改' 324 7 135
$toPrompt=New-Button $storyTop '精修选中镜头提示词' 470 7 200
$storySummary=New-Label $storyTop '尚未分析剧本' 690 13 580
$storySplit=New-Object Windows.Forms.SplitContainer;$storySplit.Dock='Fill';$storySplit.Orientation='Horizontal';$storySplit.SplitterDistance=480;$storyPage.Controls.Add($storySplit);$storySplit.BringToFront()
$shotGrid=New-Object Windows.Forms.DataGridView;$shotGrid.Dock='Fill';Configure-Grid $shotGrid;$shotGrid.AutoSizeColumnsMode='None';$shotGrid.ReadOnly=$false
$null=$shotGrid.Columns.Add('Shot','镜头ID');$null=$shotGrid.Columns.Add('Scene','场景ID');$null=$shotGrid.Columns.Add('Duration','秒');$null=$shotGrid.Columns.Add('Size','景别');$null=$shotGrid.Columns.Add('Picture','画面');$null=$shotGrid.Columns.Add('Characters','人物');$null=$shotGrid.Columns.Add('Props','关键道具');$null=$shotGrid.Columns.Add('Assets','关联素材');$null=$shotGrid.Columns.Add('Dialogue','台词 / 旁白');$null=$shotGrid.Columns.Add('Audio','音效（无配乐）');$null=$shotGrid.Columns.Add('Risk','风险');$null=$shotGrid.Columns.Add('Validation','关联校验');$null=$shotGrid.Columns.Add('Quality','质量状态');$null=$shotGrid.Columns.Add('Review','审核')
$shotGrid.Columns['Shot'].Width=170;$shotGrid.Columns['Scene'].Width=145;$shotGrid.Columns['Duration'].Width=55;$shotGrid.Columns['Size'].Width=90;$shotGrid.Columns['Picture'].Width=360;$shotGrid.Columns['Characters'].Width=150;$shotGrid.Columns['Props'].Width=140;$shotGrid.Columns['Assets'].Width=180;$shotGrid.Columns['Dialogue'].Width=280;$shotGrid.Columns['Audio'].Width=220;$shotGrid.Columns['Risk'].Width=180;$shotGrid.Columns['Validation'].Width=160;$shotGrid.Columns['Quality'].Width=115;$shotGrid.Columns['Review'].Width=85;$storySplit.Panel1.Controls.Add($shotGrid)
$detailTabs=New-Object Windows.Forms.TabControl;$detailTabs.Dock='Fill';$storySplit.Panel2.Controls.Add($detailTabs)
$detailPage=New-Object Windows.Forms.TabPage;$detailPage.Text='镜头完整信息';$detailTabs.TabPages.Add($detailPage)|Out-Null
$detailBox=New-Object Windows.Forms.TextBox;$detailBox.Dock='Fill';$detailBox.Multiline=$true;$detailBox.ScrollBars='Vertical';$detailBox.ReadOnly=$true;$detailPage.Controls.Add($detailBox)
$missingPage=New-Object Windows.Forms.TabPage;$missingPage.Text='缺失素材与待确认';$detailTabs.TabPages.Add($missingPage)|Out-Null
$missingBox=New-Object Windows.Forms.TextBox;$missingBox.Dock='Fill';$missingBox.Multiline=$true;$missingBox.ScrollBars='Vertical';$missingBox.ReadOnly=$true;$missingPage.Controls.Add($missingBox)
$qualityPage=New-Object Windows.Forms.TabPage;$qualityPage.Text='质量检查';$detailTabs.TabPages.Add($qualityPage)|Out-Null
$qualityTop=New-Object Windows.Forms.FlowLayoutPanel;$qualityTop.Dock='Top';$qualityTop.Height=42;$qualityTop.WrapContents=$false;$qualityPage.Controls.Add($qualityTop)
$qualityFilter=New-Object Windows.Forms.ComboBox;$qualityFilter.Width=100;$qualityFilter.DropDownStyle='DropDownList';$qualityFilter.Items.AddRange(@('全部','错误','警告','提示'));$qualityFilter.SelectedIndex=0;$qualityTop.Controls.Add($qualityFilter)
$checkCurrentQuality=New-Object Windows.Forms.Button;$checkCurrentQuality.Text='检查当前';$checkCurrentQuality.Width=95;$qualityTop.Controls.Add($checkCurrentQuality)
$checkAllQuality=New-Object Windows.Forms.Button;$checkAllQuality.Text='检查全部';$checkAllQuality.Width=95;$qualityTop.Controls.Add($checkAllQuality)
$repairCurrentQuality=New-Object Windows.Forms.Button;$repairCurrentQuality.Text='修复/重生当前';$repairCurrentQuality.Width=115;$qualityTop.Controls.Add($repairCurrentQuality)
$confirmQualityWarning=New-Object Windows.Forms.Button;$confirmQualityWarning.Text='确认警告并继续';$confirmQualityWarning.Width=130;$qualityTop.Controls.Add($confirmQualityWarning)
$qualitySummary=New-Object Windows.Forms.Label;$qualitySummary.AutoSize=$true;$qualitySummary.Padding=New-Object Windows.Forms.Padding(10,9,0,0);$qualitySummary.Text='尚未检查';$qualityTop.Controls.Add($qualitySummary)
$qualityGrid=New-Object Windows.Forms.DataGridView;$qualityGrid.Dock='Fill';Configure-Grid $qualityGrid;$qualityGrid.ReadOnly=$true;$qualityGrid.AutoSizeColumnsMode='None';$qualityPage.Controls.Add($qualityGrid);$qualityGrid.BringToFront()
foreach($pair in @(@('QSeverity','级别'),@('QCode','规则'),@('QShot','镜头'),@('QField','字段'),@('QMessage','问题'),@('QEvidence','原文依据'),@('QFix','建议'),@('QStatus','状态'))){$null=$qualityGrid.Columns.Add($pair[0],$pair[1])}
$qualityGrid.Columns['QSeverity'].Width=65;$qualityGrid.Columns['QCode'].Width=205;$qualityGrid.Columns['QShot'].Width=170;$qualityGrid.Columns['QField'].Width=135;$qualityGrid.Columns['QMessage'].Width=320;$qualityGrid.Columns['QEvidence'].Width=320;$qualityGrid.Columns['QFix'].Width=260;$qualityGrid.Columns['QStatus'].Width=85

$promptPage=New-Page '4. Seedance提示词'
$promptTop=New-Object Windows.Forms.Panel;$promptTop.Dock='Top';$promptTop.Height=58;$promptPage.Controls.Add($promptTop)
$null=New-Label $promptTop '使用入口' 14 17 80
$surfaceBox=New-Object Windows.Forms.ComboBox;$surfaceBox.Location=New-Object Drawing.Point(95,13);$surfaceBox.Size=New-Object Drawing.Size(180,30);$surfaceBox.Items.AddRange(@('即梦','剪映','Dreamina','ModelArk API','其他/待确认'));$surfaceBox.SelectedIndex=0;$promptTop.Controls.Add($surfaceBox)
$copyPrompt=New-Button $promptTop '复制可用提示词' 290 9 165
$savePrompt=New-Button $promptTop '保存提示词TXT' 468 9 150
$cancelPrompt=New-Button $promptTop '取消生成' 630 9 115;$cancelPrompt.Enabled=$false
$promptShotLabel=New-Label $promptTop '尚未生成' 760 17 490
$promptSplit=New-Object Windows.Forms.SplitContainer;$promptSplit.Dock='Fill';$promptSplit.Orientation='Horizontal';$promptSplit.SplitterDistance=210;$promptPage.Controls.Add($promptSplit);$promptSplit.BringToFront()
$directorBox=New-Object Windows.Forms.TextBox;$directorBox.Dock='Fill';$directorBox.Multiline=$true;$directorBox.ScrollBars='Vertical';$directorBox.ReadOnly=$true;$directorBox.BackColor=[Drawing.Color]::FromArgb(255,250,235);$promptSplit.Panel1.Controls.Add($directorBox)
$promptBox=New-Object Windows.Forms.TextBox;$promptBox.Dock='Fill';$promptBox.Multiline=$true;$promptBox.ScrollBars='Both';$promptBox.AcceptsTab=$true;$promptBox.Font=New-Object Drawing.Font('Consolas',10);$promptSplit.Panel2.Controls.Add($promptBox)

$productionPage=New-Page '5. 生产管理'
$productionTop=New-Object Windows.Forms.Panel;$productionTop.Dock='Top';$productionTop.Height=55;$productionPage.Controls.Add($productionTop)
$exportProduction=New-Button $productionTop '导出生产包' 12 8 145;$exportProduction.BackColor=[Drawing.Color]::FromArgb(40,114,113);$exportProduction.ForeColor=[Drawing.Color]::White
$openOutput=New-Button $productionTop '打开上次输出' 170 8 145;$openOutput.Enabled=$false
$productionHint=New-Label $productionTop '直接修改每镜状态、尝试次数、成本和备注；保存后导出 JSON 与 CSV。' 335 16 760
$productionGrid=New-Object Windows.Forms.DataGridView;$productionGrid.Dock='Fill';Configure-Grid $productionGrid;$productionGrid.AutoSizeColumnsMode='Fill';$productionPage.Controls.Add($productionGrid);$productionGrid.BringToFront()
foreach($pair in @(@('PShot','镜头ID'),@('PBoard','分镜'),@('PRef','参考图'),@('PPrompt','提示词'),@('PImage','生图'),@('PVideo','视频'),@('PEdit','剪辑'),@('PAttempts','尝试'),@('PUsable','可用'),@('PCost','成本'),@('PNote','备注'))){$null=$productionGrid.Columns.Add($pair[0],$pair[1])}
$productionGrid.Columns['PShot'].FillWeight=135;$productionGrid.Columns['PNote'].FillWeight=220

# Professional workbench shell. Existing functional controls are re-parented instead of recreated.
$palette=Get-WorkbenchPalette
$header.Controls.Clear()
$headerLayout=New-Object Windows.Forms.TableLayoutPanel;$headerLayout.Dock='Fill';$headerLayout.Padding=New-Object Windows.Forms.Padding(18,10,16,8);$headerLayout.ColumnCount=2;$headerLayout.RowCount=2
$headerLayout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',42)))|Out-Null;$headerLayout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',58)))|Out-Null
$headerLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',52)))|Out-Null;$headerLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',48)))|Out-Null;$header.Controls.Add($headerLayout)
$brandPanel=New-Object Windows.Forms.Panel;$brandPanel.Dock='Fill';$brandPanel.BackColor=$palette.Header;$headerLayout.Controls.Add($brandPanel,0,0)
$title.Location=New-Object Drawing.Point(0,-2);$title.Size=New-Object Drawing.Size(360,30);$title.Font=Get-WorkbenchFont 17 ([Drawing.FontStyle]::Bold);$brandPanel.Controls.Add($title)
$subtitle.Text='从剧本到可审核生产文件 · 全程本地离线';$subtitle.Location=New-Object Drawing.Point(2,28);$subtitle.Size=New-Object Drawing.Size(430,23);$brandPanel.Controls.Add($subtitle)
$modelFlow=New-Object Windows.Forms.FlowLayoutPanel;$modelFlow.Dock='Fill';$modelFlow.FlowDirection='LeftToRight';$modelFlow.WrapContents=$false;$modelFlow.Padding=New-Object Windows.Forms.Padding(4,2,0,0);$modelFlow.BackColor=$palette.Header;$headerLayout.Controls.Add($modelFlow,1,0)
$modelLabel.Text='文本';$modelLabel.AutoSize=$true;$modelLabel.Margin=New-Object Windows.Forms.Padding(3,8,3,0);$modelFlow.Controls.Add($modelLabel)
$modelBox.Width=210;$modelBox.Margin=New-Object Windows.Forms.Padding(2,3,8,0);$modelFlow.Controls.Add($modelBox)
$checkModel.Text='重试/检查';$checkModel.Width=94;$checkModel.Height=32;$checkModel.Margin=New-Object Windows.Forms.Padding(0,2,10,0);$modelFlow.Controls.Add($checkModel)
$modelStatus.AutoSize=$true;$modelStatus.Margin=New-Object Windows.Forms.Padding(0,8,12,0);$modelFlow.Controls.Add($modelStatus)
$visionStatus.Margin=New-Object Windows.Forms.Padding(0,8,12,0);$modelFlow.Controls.Add($visionStatus)
$offlineStatus.Margin=New-Object Windows.Forms.Padding(0,8,0,0);$offlineStatus.ForeColor=$palette.Success;$modelFlow.Controls.Add($offlineStatus)
$projectMeta=New-Object Windows.Forms.Panel;$projectMeta.Dock='Fill';$projectMeta.BackColor=$palette.Header;$headerLayout.Controls.Add($projectMeta,0,1)
$currentProjectLabel.Location=New-Object Drawing.Point(0,0);$currentProjectLabel.Size=New-Object Drawing.Size(360,23);$currentProjectLabel.Font=Get-WorkbenchFont 10 ([Drawing.FontStyle]::Bold);$projectMeta.Controls.Add($currentProjectLabel)
$currentProjectPathLabel.Location=New-Object Drawing.Point(0,23);$currentProjectPathLabel.Size=New-Object Drawing.Size(390,22);$projectMeta.Controls.Add($currentProjectPathLabel)
$saveStateLabel.Location=New-Object Drawing.Point(375,0);$saveStateLabel.Size=New-Object Drawing.Size(145,23);$saveStateLabel.TextAlign='MiddleLeft';$projectMeta.Controls.Add($saveStateLabel)
$actionFlow=New-Object Windows.Forms.FlowLayoutPanel;$actionFlow.Dock='Fill';$actionFlow.FlowDirection='RightToLeft';$actionFlow.WrapContents=$false;$actionFlow.Padding=New-Object Windows.Forms.Padding(0,3,0,0);$actionFlow.BackColor=$palette.Header;$headerLayout.Controls.Add($actionFlow,1,1)
foreach($button in @($exportTopButton,$saveProjectFile,$openProject,$newProject,$saveProjectAs)){$button.Height=34;$button.Margin=New-Object Windows.Forms.Padding(7,0,0,0);$actionFlow.Controls.Add($button)}
$newProject.Text='新建';$openProject.Text='打开';$saveProjectFile.Text='保存';$saveProjectAs.Text='另存为';$newProject.Width=76;$openProject.Width=76;$saveProjectFile.Width=76;$saveProjectAs.Width=82
Set-WorkbenchButtonStyle $exportTopButton 'Primary'

$qualityPage.Text='质量检查';$detailTabs.TabPages.Remove($qualityPage)
$tabs.TabPages.Clear();foreach($page in @($inputPage,$assetPage,$storyPage,$qualityPage,$promptPage,$productionPage)){$tabs.TabPages.Add($page)|Out-Null}
$inputPage.Text='项目与剧本';$assetPage.Text='资产设定';$storyPage.Text='分镜制作';$promptPage.Text='提示词';$productionPage.Text='生产与导出'
$tabs.Appearance='FlatButtons';$tabs.ItemSize=New-Object Drawing.Size(0,1);$tabs.SizeMode='Fixed';$tabs.Padding=New-Object Drawing.Point(0,0)

$form.Controls.Remove($tabs)
$shell=New-Object Windows.Forms.TableLayoutPanel;$shell.Dock='Fill';$shell.ColumnCount=2;$shell.RowCount=1;$shell.BackColor=$palette.Window
$shell.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute',218)))|Out-Null;$shell.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',100)))|Out-Null
$sidebar=New-Object Windows.Forms.Panel;$sidebar.Dock='Fill';$sidebar.BackColor=$palette.Sidebar;$sidebar.Padding=New-Object Windows.Forms.Padding(12,16,12,10);$shell.Controls.Add($sidebar,0,0)
$sidebarLayout=New-Object Windows.Forms.TableLayoutPanel;$sidebarLayout.Dock='Fill';$sidebarLayout.ColumnCount=1;$sidebarLayout.RowCount=3;$sidebarLayout.BackColor=$palette.Sidebar;$sidebarLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute',38)))|Out-Null;$sidebarLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',100)))|Out-Null;$sidebarLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute',68)))|Out-Null;$sidebar.Controls.Add($sidebarLayout)
$navCaption=New-Object Windows.Forms.Label;$navCaption.Text='制作流程';$navCaption.Dock='Fill';$navCaption.Font=Get-WorkbenchFont 10 ([Drawing.FontStyle]::Bold);$navCaption.ForeColor=$palette.TextMuted;$sidebarLayout.Controls.Add($navCaption,0,0)
$navPanel=New-Object Windows.Forms.FlowLayoutPanel;$navPanel.Dock='Fill';$navPanel.FlowDirection='TopDown';$navPanel.WrapContents=$false;$navPanel.BackColor=$palette.Sidebar;$navPanel.AutoScroll=$true;$sidebarLayout.Controls.Add($navPanel,0,1)
$navButtons=@();$navNames=@('项目与剧本','资产设定','分镜制作','质量检查','提示词','生产与导出')
for($navIndex=0;$navIndex-lt$navNames.Count;$navIndex++){
    $navButton=New-Object Windows.Forms.Button;$navButton.Tag=$navIndex;$navButton.Text=("{0:D2}  {1}`r`n      未开始" -f ($navIndex+1),$navNames[$navIndex]);$navButton.TextAlign='MiddleLeft';$navButton.Size=New-Object Drawing.Size(188,62);$navButton.Margin=New-Object Windows.Forms.Padding(0,0,0,7);$navButton.FlatStyle='Flat';$navButton.FlatAppearance.BorderSize=0;$navButton.BackColor=$palette.Sidebar;$navButton.ForeColor=$palette.TextMuted;$navButton.Cursor='Hand'
    $navButton.Add_Click({$tabs.SelectedIndex=[int]$this.Tag}.GetNewClosure());$navPanel.Controls.Add($navButton);$navButtons+=@($navButton)
}
$portableNote=New-Object Windows.Forms.Label;$portableNote.Dock='Fill';$portableNote.Text="便携模式`r`n项目、模型与运行环境均随盘携带";$portableNote.ForeColor=$palette.TextMuted;$portableNote.Padding=New-Object Windows.Forms.Padding(0,8,0,0);$sidebarLayout.Controls.Add($portableNote,0,2)
$tabs.Dock='Fill';$shell.Controls.Add($tabs,1,0);$form.Controls.Add($shell);$shell.BringToFront();$header.BringToFront();$status.BringToFront()

# Project and script page: editor plus live summary, with flexible layout.
$inputPage.Controls.Clear()
$inputLayout=New-Object Windows.Forms.TableLayoutPanel;$inputLayout.Dock='Fill';$inputLayout.Padding=New-Object Windows.Forms.Padding(20,16,20,14);$inputLayout.ColumnCount=1;$inputLayout.RowCount=4
$inputLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute',54)))|Out-Null;$inputLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute',86)))|Out-Null;$inputLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',100)))|Out-Null;$inputLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute',58)))|Out-Null;$inputPage.Controls.Add($inputLayout)
$inputHeading=New-Object Windows.Forms.Label;$inputHeading.Text="项目与剧本`r`n建立本集生产上下文，保留原文并生成可审核分镜。";$inputHeading.Dock='Fill';$inputHeading.Font=Get-WorkbenchFont 15 ([Drawing.FontStyle]::Bold);$inputLayout.Controls.Add($inputHeading,0,0)
$metaFlow=New-Object Windows.Forms.TableLayoutPanel;$metaFlow.Dock='Fill';$metaFlow.ColumnCount=7;$metaFlow.RowCount=2;$inputLayout.Controls.Add($metaFlow,0,1)
foreach($spec in @(@('Absolute',72),@('Absolute',235),@('Absolute',48),@('Absolute',90),@('Absolute',82),@('Percent',100),@('Absolute',88))){$metaFlow.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle($spec[0],[float]$spec[1])))|Out-Null}
foreach($height in @(40,40)){$metaFlow.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute',$height)))|Out-Null}
$projectMetaLabel=New-Object Windows.Forms.Label;$projectMetaLabel.Text='项目名称';$projectMetaLabel.Dock='Fill';$projectMetaLabel.Padding=New-Object Windows.Forms.Padding(0,8,4,0);$metaFlow.Controls.Add($projectMetaLabel,0,0);$projectBox.Dock='Fill';$projectBox.Margin=New-Object Windows.Forms.Padding(0,4,12,5);$metaFlow.Controls.Add($projectBox,1,0)
$episodeMetaLabel=New-Object Windows.Forms.Label;$episodeMetaLabel.Text='集数';$episodeMetaLabel.Dock='Fill';$episodeMetaLabel.Padding=New-Object Windows.Forms.Padding(0,8,4,0);$metaFlow.Controls.Add($episodeMetaLabel,2,0);$episodeBox.Dock='Fill';$episodeBox.Margin=New-Object Windows.Forms.Padding(0,4,12,5);$metaFlow.Controls.Add($episodeBox,3,0)
$referenceMetaLabel=New-Object Windows.Forms.Label;$referenceMetaLabel.Text='参考素材';$referenceMetaLabel.Dock='Fill';$referenceMetaLabel.Padding=New-Object Windows.Forms.Padding(0,8,4,0);$metaFlow.Controls.Add($referenceMetaLabel,4,0);$refBox.Dock='Fill';$refBox.Margin=New-Object Windows.Forms.Padding(0,4,8,5);$metaFlow.Controls.Add($refBox,5,0);$refBrowse.Dock='Fill';$refBrowse.Margin=New-Object Windows.Forms.Padding(0,4,0,5);$metaFlow.Controls.Add($refBrowse,6,0)
$outputMetaLabel=New-Object Windows.Forms.Label;$outputMetaLabel.Text='生产输出';$outputMetaLabel.Dock='Fill';$outputMetaLabel.Padding=New-Object Windows.Forms.Padding(0,8,4,0);$metaFlow.Controls.Add($outputMetaLabel,0,1);$outputBox.Dock='Fill';$outputBox.Margin=New-Object Windows.Forms.Padding(0,4,8,5);$metaFlow.Controls.Add($outputBox,1,1);$metaFlow.SetColumnSpan($outputBox,5);$outputBrowse.Dock='Fill';$outputBrowse.Margin=New-Object Windows.Forms.Padding(0,4,0,5);$metaFlow.Controls.Add($outputBrowse,6,1)
$scriptSplit=New-Object Windows.Forms.SplitContainer;$scriptSplit.Dock='Fill';$scriptSplit.Orientation='Vertical';$scriptSplit.SplitterDistance=690;$inputLayout.Controls.Add($scriptSplit,0,2)
$scriptFilePanel=New-Object Windows.Forms.Panel;$scriptFilePanel.Dock='Top';$scriptFilePanel.Height=42;$scriptSplit.Panel1.Controls.Add($scriptFilePanel)
$loadScript.Dock='Right';$loadScript.Width=166;$loadScript.Text='导入 TXT / MD';$scriptFile.Dock='Fill';$scriptFilePanel.Controls.Add($scriptFile);$scriptFilePanel.Controls.Add($loadScript);$loadScript.BringToFront()
$scriptText.Dock='Fill';$scriptText.Margin=New-Object Windows.Forms.Padding(0);$scriptSplit.Panel1.Controls.Add($scriptText);$scriptText.BringToFront()
$inputSummaryPanel=New-Object Windows.Forms.Panel;$inputSummaryPanel.Dock='Fill';$inputSummaryPanel.Padding=New-Object Windows.Forms.Padding(18);$scriptSplit.Panel2.Controls.Add($inputSummaryPanel)
$inputSummaryTitle=New-Object Windows.Forms.Label;$inputSummaryTitle.Text='解析摘要';$inputSummaryTitle.Dock='Top';$inputSummaryTitle.Height=38;$inputSummaryTitle.Font=Get-WorkbenchFont 11 ([Drawing.FontStyle]::Bold);$inputSummaryPanel.Controls.Add($inputSummaryTitle)
$inputSummary=New-Object Windows.Forms.Label;$inputSummary.Dock='Fill';$inputSummary.Padding=New-Object Windows.Forms.Padding(0,8,0,0);$inputSummary.Text="尚未分析剧本`r`n`r`n字数  0`r`n场景  0`r`n人物  0`r`n道具  0`r`n最近保存  —";$inputSummaryPanel.Controls.Add($inputSummary);$inputSummary.BringToFront()
$inputActions=New-Object Windows.Forms.FlowLayoutPanel;$inputActions.Dock='Fill';$inputActions.WrapContents=$false;$inputActions.Padding=New-Object Windows.Forms.Padding(0,8,0,0);$inputLayout.Controls.Add($inputActions,0,3)
$analyze.Text='分析剧本并生成分镜';$analyze.Width=205;$analyze.Height=36;$cancelAnalyze.Height=36;$analyzeProgress.Width=150;$analyzeProgress.Height=22;$analyzeProgress.Margin=New-Object Windows.Forms.Padding(10,7,8,0);$inputHint.AutoSize=$true;$inputHint.Margin=New-Object Windows.Forms.Padding(12,10,0,0)
foreach($ctl in @($analyze,$cancelAnalyze,$analyzeProgress,$inputHint)){$inputActions.Controls.Add($ctl)}

# Shot-making page: compact list on the left, complete editor on the right.
$storySplit.Orientation='Vertical';$storySplit.SplitterDistance=390
foreach($name in @('Picture','Props','Assets','Dialogue','Audio','Risk','Validation')){$shotGrid.Columns[$name].Visible=$false}
$shotGrid.Columns['Shot'].HeaderText='镜头';$shotGrid.Columns['Shot'].Width=122;$shotGrid.Columns['Scene'].Width=94;$shotGrid.Columns['Duration'].Width=48;$shotGrid.Columns['Size'].Width=58;$shotGrid.Columns['Characters'].Width=110;$shotGrid.Columns['Quality'].Width=92;$shotGrid.Columns['Review'].Width=72
$detailPage.Text='镜头详情编辑';$detailPage.Controls.Clear();$shotEditorScroll=New-Object Windows.Forms.Panel;$shotEditorScroll.Dock='Fill';$shotEditorScroll.AutoScroll=$true;$detailPage.Controls.Add($shotEditorScroll)
$shotEditorTable=New-Object Windows.Forms.TableLayoutPanel;$shotEditorTable.Dock='Top';$shotEditorTable.AutoSize=$true;$shotEditorTable.Padding=New-Object Windows.Forms.Padding(14);$shotEditorTable.ColumnCount=2;$shotEditorTable.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute',122)))|Out-Null;$shotEditorTable.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',100)))|Out-Null;$shotEditorScroll.Controls.Add($shotEditorTable)
$script:ShotEditorFields=@{}
$editorSpecs=@(
    @('source_excerpt','原文依据',72),@('picture','画面描述',78),@('action','主要动作',62),@('shot_size','景别',34),@('camera','机位 / 运镜',40),
    @('characters','人物',40),@('props','道具',40),@('dialogue','对白',62),@('voice_over','画外音',55),@('audio','音效',55),@('on_screen_text','屏幕文字',48),
    @('continuity','连续性说明',62),@('asset_ids','关联素材ID',48),@('review_status','审核状态',34)
)
$rowIndex=0
foreach($spec in $editorSpecs){
    $shotEditorTable.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute',[float]($spec[2]+8))))|Out-Null
    $lab=New-Object Windows.Forms.Label;$lab.Text=$spec[1];$lab.Dock='Fill';$lab.Padding=New-Object Windows.Forms.Padding(0,7,8,0);$shotEditorTable.Controls.Add($lab,0,$rowIndex)
    $box=New-Object Windows.Forms.TextBox;$box.Name=('ShotEditor_'+$spec[0]);$box.Dock='Fill';$box.Multiline=([int]$spec[2]-gt40);$box.ScrollBars=$(if($box.Multiline){'Vertical'}else{'None'});$box.Tag=$spec[0];$shotEditorTable.Controls.Add($box,1,$rowIndex);$script:ShotEditorFields[$spec[0]]=$box;$rowIndex++
}
$shotEditorHint=New-Object Windows.Forms.Label;$shotEditorHint.Text='切换镜头时自动记录当前编辑；修改会使质量检查与旧提示词失效。';$shotEditorHint.AutoSize=$true;$shotEditorHint.Padding=New-Object Windows.Forms.Padding(14,8,0,14);$shotEditorTable.Controls.Add($shotEditorHint,1,$rowIndex)

# Quality workspace: problem list, source comparison and repair decisions.
$qualityPage.Controls.Clear();$qualityPage.Padding=New-Object Windows.Forms.Padding(14)
$qualityTop.Height=48;$qualityPage.Controls.Add($qualityTop)
$qualityLayout=New-Object Windows.Forms.TableLayoutPanel;$qualityLayout.Dock='Fill';$qualityLayout.ColumnCount=3;$qualityLayout.Padding=New-Object Windows.Forms.Padding(0,8,0,0)
$qualityLayout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',34)))|Out-Null;$qualityLayout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',39)))|Out-Null;$qualityLayout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',27)))|Out-Null;$qualityPage.Controls.Add($qualityLayout);$qualityLayout.BringToFront()
$qualityGrid.Dock='Fill';$qualityGrid.AutoSizeColumnsMode='Fill';foreach($name in @('QCode','QField','QEvidence','QFix')){$qualityGrid.Columns[$name].Visible=$false};$qualityGrid.Columns['QSeverity'].FillWeight=55;$qualityGrid.Columns['QShot'].FillWeight=90;$qualityGrid.Columns['QMessage'].FillWeight=210;$qualityGrid.Columns['QStatus'].FillWeight=70;$qualityLayout.Controls.Add($qualityGrid,0,0)
$comparePanel=New-Object Windows.Forms.TableLayoutPanel;$comparePanel.Dock='Fill';$comparePanel.Padding=New-Object Windows.Forms.Padding(12,0,12,0);$comparePanel.RowCount=4;$comparePanel.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute',34)))|Out-Null;$comparePanel.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',42)))|Out-Null;$comparePanel.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute',34)))|Out-Null;$comparePanel.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',58)))|Out-Null;$qualityLayout.Controls.Add($comparePanel,1,0)
$sourceCompareTitle=New-WorkbenchSectionTitle '原文依据';$sourceCompareTitle.Height=34;$comparePanel.Controls.Add($sourceCompareTitle,0,0)
$qualitySourceBox=New-Object Windows.Forms.TextBox;$qualitySourceBox.Dock='Fill';$qualitySourceBox.Multiline=$true;$qualitySourceBox.ReadOnly=$true;$qualitySourceBox.ScrollBars='Vertical';$comparePanel.Controls.Add($qualitySourceBox,0,1)
$generatedCompareTitle=New-WorkbenchSectionTitle '当前镜头内容';$generatedCompareTitle.Height=34;$comparePanel.Controls.Add($generatedCompareTitle,0,2)
$qualityGeneratedBox=New-Object Windows.Forms.TextBox;$qualityGeneratedBox.Dock='Fill';$qualityGeneratedBox.Multiline=$true;$qualityGeneratedBox.ReadOnly=$true;$qualityGeneratedBox.ScrollBars='Vertical';$comparePanel.Controls.Add($qualityGeneratedBox,0,3)
$issuePanel=New-Object Windows.Forms.Panel;$issuePanel.Dock='Fill';$issuePanel.Padding=New-Object Windows.Forms.Padding(14);$qualityLayout.Controls.Add($issuePanel,2,0)
$qualityIssueTitle=New-Object Windows.Forms.Label;$qualityIssueTitle.Text='请选择问题';$qualityIssueTitle.Dock='Top';$qualityIssueTitle.Height=58;$qualityIssueTitle.Font=Get-WorkbenchFont 12 ([Drawing.FontStyle]::Bold);$issuePanel.Controls.Add($qualityIssueTitle)
$qualityIssueMeta=New-Object Windows.Forms.Label;$qualityIssueMeta.Text='规则代码会显示在这里';$qualityIssueMeta.Dock='Top';$qualityIssueMeta.Height=40;$issuePanel.Controls.Add($qualityIssueMeta)
$qualityAdvice=New-Object Windows.Forms.TextBox;$qualityAdvice.Dock='Top';$qualityAdvice.Height=150;$qualityAdvice.Multiline=$true;$qualityAdvice.ReadOnly=$true;$qualityAdvice.ScrollBars='Vertical';$issuePanel.Controls.Add($qualityAdvice)
$repairHistory=New-Object Windows.Forms.TextBox;$repairHistory.Dock='Top';$repairHistory.Height=120;$repairHistory.Multiline=$true;$repairHistory.ReadOnly=$true;$repairHistory.ScrollBars='Vertical';$issuePanel.Controls.Add($repairHistory)
$qualityActions=New-Object Windows.Forms.FlowLayoutPanel;$qualityActions.Dock='Top';$qualityActions.Height=92;$qualityActions.FlowDirection='TopDown';$qualityActions.WrapContents=$false;$issuePanel.Controls.Add($qualityActions)
$qualityTop.Controls.Remove($repairCurrentQuality);$qualityTop.Controls.Remove($confirmQualityWarning);$repairCurrentQuality.Width=190;$confirmQualityWarning.Width=190;$qualityActions.Controls.Add($repairCurrentQuality);$qualityActions.Controls.Add($confirmQualityWarning);$qualityActions.BringToFront()

# Prompt navigation and production summary.
$promptTop.Controls.Clear();$promptTop.Height=52;$promptFlow=New-Object Windows.Forms.FlowLayoutPanel;$promptFlow.Dock='Fill';$promptFlow.WrapContents=$false;$promptFlow.Padding=New-Object Windows.Forms.Padding(12,7,0,0);$promptTop.Controls.Add($promptFlow)
$prevPrompt=New-Object Windows.Forms.Button;$prevPrompt.Text='上一个';$prevPrompt.Width=76;$nextPrompt=New-Object Windows.Forms.Button;$nextPrompt.Text='下一个';$nextPrompt.Width=76;$generatePrompt=New-Object Windows.Forms.Button;$generatePrompt.Text='生成 / 重新生成';$generatePrompt.Width=145
$surfaceBox.Width=135;foreach($ctl in @($prevPrompt,$nextPrompt,$generatePrompt,$copyPrompt,$savePrompt,$cancelPrompt,$surfaceBox,$promptShotLabel)){$ctl.Margin=New-Object Windows.Forms.Padding(0,0,8,0);$promptFlow.Controls.Add($ctl)};$promptShotLabel.AutoSize=$true;$promptShotLabel.Margin=New-Object Windows.Forms.Padding(8,8,0,0)
$productionTop.Height=92;$productionSummary=New-Object Windows.Forms.Label;$productionSummary.Location=New-Object Drawing.Point(12,52);$productionSummary.Size=New-Object Drawing.Size(1100,30);$productionSummary.Text='总镜头 0｜已完成 0｜待处理 0｜警告 0｜阻塞 0｜提示词 0｜模板降级 0｜缺失素材 0';$productionTop.Controls.Add($productionSummary)

$taskStrip=New-Object Windows.Forms.Panel;$taskStrip.Dock='Bottom';$taskStrip.Height=34;$taskStrip.BackColor=$palette.Header
$taskNameLabel=New-Object Windows.Forms.Label;$taskNameLabel.Dock='Left';$taskNameLabel.Width=360;$taskNameLabel.Text='后台任务：空闲';$taskNameLabel.Padding=New-Object Windows.Forms.Padding(14,7,0,0);$taskStrip.Controls.Add($taskNameLabel)
$taskStageLabel=New-Object Windows.Forms.Label;$taskStageLabel.Dock='Fill';$taskStageLabel.Text='可随时切换页面并继续编辑';$taskStageLabel.Padding=New-Object Windows.Forms.Padding(8,7,0,0);$taskStrip.Controls.Add($taskStageLabel)
$cancelTaskButton=New-Object Windows.Forms.Button;$cancelTaskButton.Dock='Right';$cancelTaskButton.Width=128;$cancelTaskButton.Text='取消当前任务';$cancelTaskButton.Enabled=$false;$taskStrip.Controls.Add($cancelTaskButton)
$form.Controls.Add($taskStrip)

# A single root layout prevents the fixed header and bottom status bars from covering page content.
$mainFrame=New-Object Windows.Forms.TableLayoutPanel;$mainFrame.Dock='Fill';$mainFrame.ColumnCount=1;$mainFrame.RowCount=4;$mainFrame.Margin=New-Object Windows.Forms.Padding(0);$mainFrame.Padding=New-Object Windows.Forms.Padding(0)
$mainFrame.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',100)))|Out-Null
$mainFrame.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute',116)))|Out-Null;$mainFrame.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',100)))|Out-Null;$mainFrame.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute',34)))|Out-Null;$mainFrame.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute',24)))|Out-Null
$form.Controls.Clear();$header.Dock='Fill';$shell.Dock='Fill';$taskStrip.Dock='Fill';$status.Dock='Fill';$mainFrame.Controls.Add($header,0,0);$mainFrame.Controls.Add($shell,0,1);$mainFrame.Controls.Add($taskStrip,0,2);$mainFrame.Controls.Add($status,0,3);$form.Controls.Add($mainFrame)

Set-WorkbenchControlTheme $form
$header.BackColor=$palette.Header;$headerLayout.BackColor=$palette.Header;$brandPanel.BackColor=$palette.Header;$modelFlow.BackColor=$palette.Header;$projectMeta.BackColor=$palette.Header;$actionFlow.BackColor=$palette.Header;$sidebar.BackColor=$palette.Sidebar;$navPanel.BackColor=$palette.Sidebar;$taskStrip.BackColor=$palette.Header
$title.ForeColor=$palette.Text;$offlineStatus.ForeColor=$palette.Success;$inputHeading.ForeColor=$palette.Text;$inputSummaryTitle.ForeColor=$palette.Text;$qualityIssueTitle.ForeColor=$palette.Text
Set-WorkbenchButtonStyle $analyze 'Primary';Set-WorkbenchButtonStyle $exportProduction 'Primary';Set-WorkbenchButtonStyle $exportTopButton 'Primary';Set-WorkbenchButtonStyle $confirmQualityWarning 'Ghost';Set-WorkbenchButtonStyle $repairCurrentQuality 'Primary';Set-WorkbenchButtonStyle $generatePrompt 'Primary';Set-WorkbenchButtonStyle $cancelAnalyze 'Danger';Set-WorkbenchButtonStyle $cancelPrompt 'Danger';Set-WorkbenchButtonStyle $cancelTaskButton 'Danger'
foreach($grid in @($shotGrid,$qualityGrid,$productionGrid,$assetWorkspace.AssetGrid,$assetWorkspace.CharacterGrid,$assetWorkspace.SceneGrid,$assetWorkspace.PropGrid,$assetWorkspace.ValidationGrid)){Set-WorkbenchGridStyle $grid}
$toolTip=New-Object Windows.Forms.ToolTip;$toolTip.SetToolTip($currentProjectPathLabel,'悬停查看完整项目路径');$toolTip.SetToolTip($confirmQualityWarning,'仅确认普通警告；阻塞错误无法绕过');$toolTip.SetToolTip($cancelTaskButton,'停止当前后台任务，不覆盖已有有效结果')
$form.KeyPreview=$true;$form.Add_KeyDown({if($_.Control-and$_.KeyCode-eq'S'){[void](Save-CurrentEditableProject);$_.SuppressKeyPress=$true}elseif($_.Control-and$_.KeyCode-eq'O'){Open-EditableProject;$_.SuppressKeyPress=$true}elseif($_.Control-and$_.KeyCode-eq'N'){Start-NewEditableProject;$_.SuppressKeyPress=$true}})

function Update-WorkflowNavigation {
    $states=Get-WorkflowStepStates $script:State
    for($i=0;$i-lt$navButtons.Count;$i++){
        $button=$navButtons[$i];$button.Text=("{0:D2}  {1}`r`n      {2}" -f ($i+1),$navNames[$i],$states[$i])
        if($i-eq$tabs.SelectedIndex){$button.BackColor=$palette.Selection;$button.ForeColor=$palette.Text;$button.FlatAppearance.BorderColor=$palette.Accent;$button.FlatAppearance.BorderSize=1}
        else{$button.BackColor=$palette.Sidebar;$button.ForeColor=$(if($states[$i]-eq'已阻塞'){$palette.Error}elseif($states[$i]-eq'有警告'){$palette.Warning}elseif($states[$i]-eq'已完成'){$palette.Success}else{$palette.TextMuted});$button.FlatAppearance.BorderSize=0}
    }
}

function Update-DashboardSummaries {
    if($null-eq$script:State){return}
    $shots=@($script:State.storyboard.shots);$prompts=@($script:State.prompts);$production=@($script:State.production_rows)
    $saved=$(if($script:State.updated_at){try{([DateTime]$script:State.updated_at).ToString('yyyy-MM-dd HH:mm')}catch{'—'}}else{'—'})
    $inputSummary.Text="$(if($shots.Count){'已建立分镜草案'}else{'尚未分析剧本'})`r`n`r`n字数  $($scriptText.Text.Length)`r`n场景  $(@($script:State.scenes).Count)`r`n人物  $(@($script:State.characters).Count)`r`n道具  $(@($script:State.props).Count)`r`n镜头  $($shots.Count)`r`n最近保存  $saved"
    $blocked=@($shots|Where-Object quality_status -in @('阻塞错误','自动修复失败')).Count;$warnings=@($shots|Where-Object quality_status -eq '存在警告').Count
    $done=@($production|Where-Object edit_status -eq '已完成').Count;$fallback=@($prompts|Where-Object generation_mode -eq '模板降级').Count
    $productionSummary.Text="总镜头 $($shots.Count)｜已完成 $done｜待处理 $([Math]::Max(0,$shots.Count-$done))｜警告 $warnings｜阻塞 $blocked｜提示词 $($prompts.Count)｜模板降级 $fallback｜缺失素材 $(@($script:State.missing_assets).Count)"
}

function Get-ShotEditorValue {
    param($Shot,[string]$Name)
    if($null-eq$Shot -or -not$Shot.PSObject.Properties[$Name]){return ''}
    $value=$Shot.$Name
    if($Name-eq'asset_ids'){return (@($value)-join'、')}
    return [string]$value
}

function Save-CurrentShotEditor {
    if($script:ShotEditorLoading -or $null-eq$script:ShotEditorCurrent){return $false}
    $shot=$script:ShotEditorCurrent;$before=$shot|ConvertTo-Json -Depth 20 -Compress
    foreach($name in @($script:ShotEditorFields.Keys)){
        $value=[string]$script:ShotEditorFields[$name].Text
        if(-not$shot.PSObject.Properties[$name]){$shot|Add-Member -NotePropertyName $name -NotePropertyValue $value}
        elseif($name-eq'asset_ids'){$shot.$name=@($value-split'[、，,；;]'|ForEach-Object{$_.Trim()}|Where-Object{$_})}
        else{$shot.$name=$value}
    }
    if(-not$shot.PSObject.Properties['visual_description']){$shot|Add-Member -NotePropertyName visual_description -NotePropertyValue ([string]$shot.picture)}else{$shot.visual_description=[string]$shot.picture}
    if(-not$shot.PSObject.Properties['sound_effect']){$shot|Add-Member -NotePropertyName sound_effect -NotePropertyValue ([string]$shot.audio)}else{$shot.sound_effect=[string]$shot.audio}
    $after=$shot|ConvertTo-Json -Depth 20 -Compress
    if($before-ne$after){
        if(-not$shot.PSObject.Properties['updated_at']){$shot|Add-Member -NotePropertyName updated_at -NotePropertyValue ((Get-Date).ToString('o'))}else{$shot.updated_at=(Get-Date).ToString('o')};Resolve-ShotEntityLinks -State $script:State -Shot $shot -ReplaceNamedRelations|Out-Null
        Reset-StoryboardShotQuality -State $script:State -Shot $shot -Reason "镜头详情已人工修改：$($shot.shot_id)"|Out-Null
        Set-ProjectDirty $true;$statusLabel.Text='镜头修改已记录；质量状态和旧提示词已标记为需要复核。';return $true
    }
    return $false
}

function Show-ShotInEditor {
    param($Shot)
    $script:ShotEditorLoading=$true
    try{
        $script:ShotEditorCurrent=$Shot
        foreach($name in @($script:ShotEditorFields.Keys)){$script:ShotEditorFields[$name].Text=Get-ShotEditorValue $Shot $name}
    }finally{$script:ShotEditorLoading=$false}
}

function Update-QualityIssueDetail {
    $issue=$(if($null-ne$qualityGrid.CurrentRow){$qualityGrid.CurrentRow.Tag}else{$null})
    if($null-eq$issue){$qualityIssueTitle.Text='当前没有待处理问题';$qualityIssueMeta.Text='运行质量检查后会在此显示证据。';$qualityAdvice.Text='';$repairHistory.Text='';$qualitySourceBox.Text='';$qualityGeneratedBox.Text='';return}
    $qualityIssueTitle.Text=Get-FriendlyQualityTitle $issue
    $qualityIssueTitle.ForeColor=$(if($issue.severity-eq'error'){$palette.Error}elseif($issue.severity-eq'warning'){$palette.Warning}else{$palette.Text})
    $qualityIssueMeta.Text="镜头 $($issue.shot_id) · $($issue.status)`r`n规则：$($issue.rule_code)"
    $qualityAdvice.Text="问题说明：`r`n$($issue.message)`r`n`r`n建议：`r`n$($issue.suggested_fix)"
    $shot=@($script:State.storyboard.shots|Where-Object shot_id -eq $issue.shot_id|Select-Object -First 1)
    if($shot.Count){
        foreach($row in $shotGrid.Rows){if($null-ne$row.Tag-and$row.Tag.shot_id-eq$issue.shot_id){$shotGrid.CurrentCell=$row.Cells['Shot'];break}}
        $shot=$shot[0];$qualitySourceBox.Text=$(if($issue.source_evidence){[string]$issue.source_evidence}else{[string]$shot.source_excerpt})
        $qualityGeneratedBox.Text="画面：$($shot.picture)`r`n动作：$($shot.action)`r`n人物：$($shot.characters)`r`n对白：$($shot.dialogue)`r`n音效：$($shot.audio)`r`n连续性：$($shot.continuity)"
        $records=@($shot.repair_attempts);$repairHistory.Text=$(if($records.Count){"自动修复记录（$($records.Count)/2）：`r`n"+(@($records|ForEach-Object{"第$($_.attempt)次 · $($_.status) · $($_.created_at)"})-join"`r`n")}else{'自动修复记录：尚未尝试（最多2次）'})
    }
}

function Set-TaskStripState {
    param([string]$Name='空闲',[string]$Stage='可随时切换页面并继续编辑',[bool]$CanCancel=$false,[int]$ElapsedSeconds=0)
    $taskNameLabel.Text=$(if($Name-eq'空闲'){'后台任务：空闲'}else{"后台任务：$Name · $ElapsedSeconds 秒"});$taskStageLabel.Text=$Stage;$cancelTaskButton.Enabled=$CanCancel
}

function Close-GlobalTaskUi {
    if($null-ne$script:UiTaskTimer){$script:UiTaskTimer.Stop();$script:UiTaskTimer.Dispose();$script:UiTaskTimer=$null}
    if($null-ne$script:UiTask){Close-WorkbenchBackgroundTask $script:UiTask}
    $script:UiTask=$null;$script:UiTaskComplete=$null;Set-TaskStripState
}

function Start-GlobalTask {
    param([string]$Name,[string]$Stage,[scriptblock]$Worker,[object[]]$Arguments,[scriptblock]$OnComplete)
    if($null-ne$script:UiTask){throw '已有后台任务正在运行，请等待完成或先取消。'}
    $script:UiTask=New-WorkbenchBackgroundTask -Name $Name -Script $Worker -Arguments $Arguments;$script:UiTaskComplete=$OnComplete;$script:UiTaskStage=$Stage
    Start-WorkbenchBackgroundTask $script:UiTask|Out-Null;Set-TaskStripState $Name $Stage $true 0
    $script:UiTaskTimer=New-Object Windows.Forms.Timer;$script:UiTaskTimer.Interval=400
    $script:UiTaskTimer.Add_Tick({
        if($null-eq$script:UiTask){return};$elapsed=[int]((Get-Date)-$script:UiTask.StartedAt).TotalSeconds;Set-TaskStripState $script:UiTask.Name $script:UiTaskStage $true $elapsed
        if($script:UiTask.Async.IsCompleted){
            $task=$script:UiTask;$callback=$script:UiTaskComplete;$received=Receive-WorkbenchBackgroundTask $task
            $script:UiTaskTimer.Stop();$script:UiTaskTimer.Dispose();$script:UiTaskTimer=$null;$script:UiTask=$null;$script:UiTaskComplete=$null
            if($received.Cancelled){$repairCurrentQuality.Enabled=$true;$statusLabel.Text="$($task.Name)已取消；原有有效结果没有被覆盖。";Set-TaskStripState;return}
            if(@($received.Errors).Count){$repairCurrentQuality.Enabled=$true;$statusLabel.Text="$($task.Name)未完成：$($received.Errors[-1])";[Windows.Forms.MessageBox]::Show($received.Errors[-1],"$($task.Name)未完成",'OK','Error')|Out-Null;Set-TaskStripState;return}
            try{&$callback $received.Result}catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,"$($task.Name)结果处理失败",'OK','Error')|Out-Null}
            Set-TaskStripState
        }
    });$script:UiTaskTimer.Start()
}

function Start-ModelHealthTask {
    $worker={param($ProductionModule,$Model);$ErrorActionPreference='Stop';Import-Module $ProductionModule -Force;$s=Get-LocalTextModelStatus -Model $Model;if($Model -eq 'qwen3.5-local:4b' -and -not $s.Online){$s=Start-LocalTextModelService -Model $Model};return $s}
    Set-WorkbenchStatusAppearance $modelStatus '文本：启动中' 'Working'
    Start-GlobalTask -Name '文本模型启动' -Stage "正在加载 $($modelBox.Text)，首次冷启动可能需要数分钟" -Worker $worker -Arguments @((Join-Path $script:ToolDir 'production_engine.psm1'),$modelBox.Text) -OnComplete {param($items);$s=$items[-1];if($s.ModelReady){Set-WorkbenchStatusAppearance $modelStatus '文本：可用' 'Success';$statusLabel.Text='本地文本模型已就绪。'}else{Set-WorkbenchStatusAppearance $modelStatus '文本：启动失败' 'Error';$statusLabel.Text='文本模型未就绪，可再次重试并查看错误摘要。'}}
}

function Start-ShotRepairTask {
    if($null-eq$shotGrid.CurrentRow-or$null-eq$shotGrid.CurrentRow.Tag){throw '请先选择一个镜头。'}
    Save-CurrentShotEditor|Out-Null;Sync-ShotEdits;$shot=$shotGrid.CurrentRow.Tag;$initial=Test-StoryboardShotQuality -State $script:State -Shot $shot
    if(@($shot.repair_attempts).Count-ge2){throw '当前镜头已达到2次自动修复上限，请人工修改后重新检查。'}
    $forceRegenerate=($initial.error_count-eq0);$confirmText=$(if($forceRegenerate){'当前镜头没有阻塞错误。是否仍依据事实表只重新生成这一镜？'}else{'只会把当前镜头及其错误发送给本地文本模型，最多修复2次。是否继续？'})
    if([Windows.Forms.MessageBox]::Show($confirmText,'定向自动修复','YesNo','Question')-ne'Yes'){return}
    $stateJson=$script:State|ConvertTo-Json -Depth 80 -Compress;$shotId=[string]$shot.shot_id;$currentPath=$script:ProjectFilePath
    $worker={
        param($ProductionModule,$UnifiedModule,$QualityModule,$StateJson,$ShotId,$Model,$ForceRegenerate)
        $ErrorActionPreference='Stop';Import-Module $ProductionModule -Force -DisableNameChecking;Import-Module $UnifiedModule -Force -DisableNameChecking;Import-Module $QualityModule -Force -DisableNameChecking
        $state=ConvertTo-AIMangaProjectState ($StateJson|ConvertFrom-Json);$shot=@($state.storyboard.shots|Where-Object shot_id -eq $ShotId|Select-Object -First 1)
        if(-not$shot.Count){throw "找不到待修复镜头：$ShotId"};$shot=$shot[0]
        $invoker={param($repairPrompt,$repairModel)Invoke-LocalJsonChat -Prompt $repairPrompt -Model $repairModel -Predict 1800 -Think $false}
        $result=Invoke-StoryboardShotRepair -State $state -Shot $shot -ModelInvoker $invoker -Model $Model -MaxAttempts 2 -ForceRegenerate:([bool]$ForceRegenerate)
        Resolve-ShotEntityLinks -State $state -Shot $shot|Out-Null
        [PSCustomObject]@{State=$state;RepairResult=$result;ShotId=$ShotId}
    }
    $repairCurrentQuality.Enabled=$false
    $complete={
        param($items);$payload=$items[-1];$payload.State.current_step=3;Set-WorkbenchProjectState -State $payload.State -ProjectFilePath $currentPath -Dirty $true
        foreach($row in $shotGrid.Rows){if($row.Tag.shot_id-eq$payload.ShotId){$shotGrid.CurrentCell=$row.Cells['Shot'];break}}
        $statusLabel.Text=$(if($payload.RepairResult.success){"当前镜头自动修复完成；累计尝试 $($payload.RepairResult.attempts_used) 次。"}else{"自动修复未通过；累计尝试 $($payload.RepairResult.attempts_used) 次，请人工处理。"});$repairCurrentQuality.Enabled=$true
    }.GetNewClosure()
    Start-GlobalTask -Name '单镜自动修复' -Stage "正在依据原文定向修复 $shotId；取消不会覆盖原镜头" -Worker $worker -Arguments @((Join-Path $script:ToolDir 'production_engine.psm1'),(Join-Path $script:ToolDir 'unified_state.psm1'),(Join-Path $script:ToolDir 'quality_engine.psm1'),$stateJson,$shotId,$modelBox.Text,$forceRegenerate) -OnComplete $complete
}

function Update-ShotGrid {
    $selectedId=$(if($null-ne$shotGrid.CurrentRow-and$null-ne$shotGrid.CurrentRow.Tag){[string]$shotGrid.CurrentRow.Tag.shot_id}else{''})
    $script:ShotEditorLoading=$true;$shotGrid.Rows.Clear();if($null -eq $script:State){$script:ShotEditorLoading=$false;return}
    foreach($shot in @($script:State.storyboard.shots)){
        $characterNames=@($script:State.characters|Where-Object{@($shot.character_ids)-contains$_.character_id}|ForEach-Object canonical_name)
        if(-not $characterNames.Count){$characterNames=@(@($shot.characters)|ForEach-Object{[string]$_ -split '[、，,]'}|ForEach-Object{$_.Trim()}|Where-Object{$_})}
        $propNames=@($script:State.props|Where-Object{@($shot.prop_ids)-contains$_.prop_id}|ForEach-Object name)
        $assetNames=@($script:State.assets|Where-Object{@($shot.asset_ids)-contains$_.asset_id}|ForEach-Object file_name)
        $validation=$(if(@($shot.entity_validation_issues).Count){@($shot.entity_validation_issues)-join'；'}else{[string]$shot.entity_validation_status})
        $i=$shotGrid.Rows.Add($shot.shot_id,$shot.scene_id,$shot.duration_seconds,$shot.shot_size,$shot.picture,($characterNames-join'、'),($propNames-join'、'),($assetNames-join'、'),$shot.dialogue,$shot.audio,$shot.risk,$validation,$shot.quality_status,$shot.review_status)
        $shotGrid.Rows[$i].Tag=$shot
        if($shot.review_status -eq '已确认'){$shotGrid.Rows[$i].DefaultCellStyle.BackColor=[Drawing.Color]::FromArgb(27,48,39)}
        elseif($shot.review_status -eq '需修改'){$shotGrid.Rows[$i].DefaultCellStyle.BackColor=[Drawing.Color]::FromArgb(57,32,36)}
        if($shot.entity_validation_status -ne '通过'){$shotGrid.Rows[$i].Cells['Validation'].Style.ForeColor=[Drawing.Color]::Firebrick}
        if($shot.quality_status -in @('阻塞错误','自动修复失败')){$shotGrid.Rows[$i].Cells['Quality'].Style.ForeColor=[Drawing.Color]::Firebrick}
        elseif($shot.quality_status -eq '存在警告'){$shotGrid.Rows[$i].Cells['Quality'].Style.ForeColor=[Drawing.Color]::DarkOrange}
        elseif($shot.quality_status -in @('检查通过','人工确认通过')){$shotGrid.Rows[$i].Cells['Quality'].Style.ForeColor=[Drawing.Color]::ForestGreen}
    }
    $storySummary.Text="$($script:State.storyboard.episode_id)｜场景 $(@($script:State.scenes).Count)｜镜头 $(@($script:State.storyboard.shots).Count)｜质量阻塞 $(@($script:State.storyboard.shots|Where-Object quality_status -in @('阻塞错误','自动修复失败')).Count)"
    if($selectedId){foreach($row in $shotGrid.Rows){if($row.Tag.shot_id-eq$selectedId){$shotGrid.CurrentCell=$row.Cells['Shot'];break}}};$script:ShotEditorLoading=$false
    if($null-ne$shotGrid.CurrentRow-and$null-ne$shotGrid.CurrentRow.Tag){Show-ShotInEditor $shotGrid.CurrentRow.Tag}else{$script:ShotEditorCurrent=$null}
    Update-DashboardSummaries;Update-WorkflowNavigation
}
function Update-QualityGrid {
    $qualityGrid.Rows.Clear();if($null -eq $script:State){$qualitySummary.Text='尚未检查';return}
    $filter=[string]$qualityFilter.SelectedItem
    $issues=@($script:State.storyboard.shots|ForEach-Object{@($_.validation_issues)})
    if($filter -eq '错误'){$issues=@($issues|Where-Object severity -eq 'error')}
    elseif($filter -eq '警告'){$issues=@($issues|Where-Object severity -eq 'warning')}
    elseif($filter -eq '提示'){$issues=@($issues|Where-Object severity -eq 'info')}
    foreach($issue in $issues){
        $level=$(switch([string]$issue.severity){'error'{'错误'}'warning'{'警告'}default{'提示'}})
        $i=$qualityGrid.Rows.Add($level,$issue.rule_code,$issue.shot_id,$issue.field,$issue.message,$issue.source_evidence,$issue.suggested_fix,$issue.status);$qualityGrid.Rows[$i].Tag=$issue
        if($issue.severity -eq 'error'){$qualityGrid.Rows[$i].DefaultCellStyle.ForeColor=[Drawing.Color]::Firebrick}elseif($issue.severity -eq 'warning'){$qualityGrid.Rows[$i].DefaultCellStyle.ForeColor=[Drawing.Color]::DarkOrange}
    }
    $qualitySummary.Text="错误 $(@($script:State.validation_issues|Where-Object severity -eq 'error').Count)｜警告 $(@($script:State.validation_issues|Where-Object severity -eq 'warning').Count)｜当前显示 $($issues.Count)"
    if($qualityGrid.Rows.Count){$qualityGrid.CurrentCell=$qualityGrid.Rows[0].Cells['QSeverity']};Update-QualityIssueDetail;Update-WorkflowNavigation
}
function Update-ProductionGrid {
    $productionGrid.Rows.Clear();if($null -eq $script:State){return}
    foreach($row in @($script:State.production_rows)){$i=$productionGrid.Rows.Add($row.shot_id,$row.storyboard_status,$row.reference_status,$row.prompt_status,$row.image_status,$row.video_status,$row.edit_status,$row.attempts,$row.usable,$row.cost,$row.note);$productionGrid.Rows[$i].Tag=$row}
    Update-DashboardSummaries;Update-WorkflowNavigation
}
function Sync-ShotEdits {
    foreach($row in $shotGrid.Rows){
        if($null -eq $row.Tag){continue};$x=$row.Tag
        $before=@($x.scene_id,$x.duration_seconds,$x.shot_size,$x.picture,$x.characters,(@($x.prop_ids)-join','),(@($x.asset_ids)-join','),$x.dialogue,$x.audio,$x.risk,$x.review_status)-join'|'
        $x.scene_id=[string]$row.Cells['Scene'].Value;$x.duration_seconds=[double]$row.Cells['Duration'].Value;$x.shot_size=[string]$row.Cells['Size'].Value;$x.picture=[string]$row.Cells['Picture'].Value;$x.characters=[string]$row.Cells['Characters'].Value;$x.props=[string]$row.Cells['Props'].Value;$x.dialogue=[string]$row.Cells['Dialogue'].Value;$x.audio=[string]$row.Cells['Audio'].Value;$x.risk=[string]$row.Cells['Risk'].Value;$x.review_status=[string]$row.Cells['Review'].Value
        $assetTokens=@(([string]$row.Cells['Assets'].Value)-split'[、，,；;]'|ForEach-Object{$_.Trim()}|Where-Object{$_})
        $x.asset_ids=@($script:State.assets|Where-Object{$assetTokens-contains$_.asset_id-or$assetTokens-contains$_.file_name}|ForEach-Object asset_id)
        Resolve-ShotEntityLinks -State $script:State -Shot $x -ReplaceNamedRelations|Out-Null
        $after=@($x.scene_id,$x.duration_seconds,$x.shot_size,$x.picture,$x.characters,(@($x.prop_ids)-join','),(@($x.asset_ids)-join','),$x.dialogue,$x.audio,$x.risk,$x.review_status)-join'|'
        if($before-ne$after){$x.visual_description=$x.picture;$x.sound_effect=$x.audio;$x.updated_at=(Get-Date).ToString('o');Reset-StoryboardShotQuality -State $script:State -Shot $x -Reason "分镜内容或实体关联已修改：$($x.shot_id)"|Out-Null}
    }
}
function Sync-ProductionEdits {
    foreach($row in $productionGrid.Rows){if($null -eq $row.Tag){continue};$x=$row.Tag;$x.storyboard_status=[string]$row.Cells['PBoard'].Value;$x.reference_status=[string]$row.Cells['PRef'].Value;$x.prompt_status=[string]$row.Cells['PPrompt'].Value;$x.image_status=[string]$row.Cells['PImage'].Value;$x.video_status=[string]$row.Cells['PVideo'].Value;$x.edit_status=[string]$row.Cells['PEdit'].Value;$x.attempts=[int]$row.Cells['PAttempts'].Value;$x.usable=[string]$row.Cells['PUsable'].Value;$x.cost=[double]$row.Cells['PCost'].Value;$x.note=[string]$row.Cells['PNote'].Value}
}

function Update-ProjectChrome {
    $name=$(if($null -ne $script:State -and $script:State.project_name){[string]$script:State.project_name}else{'未命名项目'})
    $currentProjectLabel.Text="当前项目：$name"
    $currentProjectPathLabel.Text="项目文件：$(Get-CompactDisplayPath $script:ProjectFilePath 58)";$currentProjectPathLabel.Tag=$script:ProjectFilePath
    if($script:IsDirty){$saveStateLabel.Text='● 有未保存修改';$saveStateLabel.ForeColor=$palette.Error}else{$saveStateLabel.Text='✓ 已保存';$saveStateLabel.ForeColor=$palette.Success}
    $form.Text="AI漫剧生产工作台｜$name$(if($script:IsDirty){' *'}else{''})"
    Update-DashboardSummaries;Update-WorkflowNavigation
}

function Set-ProjectDirty {
    param([bool]$Dirty=$true)
    if($script:SuppressDirty){return}
    $script:IsDirty=$Dirty
    Update-ProjectChrome
}

function Update-CharacterRecordsFromStoryboard {
    if($null -eq $script:State -or $null -eq $script:State.storyboard){return}
    Resolve-AllShotEntityLinks -State $script:State|Out-Null
}

function Sync-StateFromUi {
    if($null -eq $script:State){return}
    Sync-ShotEdits
    Sync-ProductionEdits
    $script:State.project_name=$projectBox.Text.Trim()
    $script:State.reference_library=$refBox.Text
    $script:State.episode_hint=$episodeBox.Text.Trim()
    $script:State.export_output_root=$outputBox.Text
    $script:State.source_file=$scriptFile.Text
    $script:State.source_text=$scriptText.Text
    $script:State.current_step=$tabs.SelectedIndex
    if(-not$script:State.PSObject.Properties['ui_layout_version']){$script:State|Add-Member -NotePropertyName ui_layout_version -NotePropertyValue 'six-step-v1'}else{$script:State.ui_layout_version='six-step-v1'}
    if($null -ne $script:State.storyboard){$script:State.missing_assets=@($script:State.storyboard.missing_assets)}
    if($null -ne $script:State.model_info){$script:State.model_info.selected_text_model=$modelBox.Text}
    Update-CharacterRecordsFromStoryboard
    Test-UnifiedProjectState -State $script:State|Out-Null
}

function Update-MissingAssetText {
    if($null -eq $script:State){$missingBox.Text='';return}
    $missing=@()
    $questions=@()
    if($null -ne $script:State.storyboard){
        $missing=@($script:State.storyboard.missing_assets|ForEach-Object{"[$($_.category)] $($_.name)：$($_.reason)｜单独生图：$($_.need_separate_image)"})
        $questions=@($script:State.storyboard.open_questions|ForEach-Object{"待确认：$_"})
    }
    $validation=@($script:State.validation_issues|ForEach-Object{"[$($_.level)] $($_.message)｜建议：$($_.suggestion)"})
    $missingBox.Text=(@($missing)+@('')+@($questions)+@('')+@($validation)-join "`r`n").Trim()
}

function Show-LoadedPrompt {
    $script:CurrentPrompt=$null
    $directorBox.Clear();$promptBox.Clear();$promptShotLabel.Text='尚未生成'
    if($null -eq $script:State -or @($script:State.prompts).Count -eq 0){return}
    $script:CurrentPrompt=@($script:State.prompts)[-1]
    $result=$script:CurrentPrompt.result
    $content=[string]$script:CurrentPrompt.content
    if(-not $content -and $null -ne $result){$content=[string]$result.prompt_en}
    $mode=[string]$script:CurrentPrompt.generation_mode;$promptStatus=[string]$script:CurrentPrompt.status
    $reasons=@($script:CurrentPrompt.invalidation_reasons|ForEach-Object{if($_.PSObject.Properties['reason']){[string]$_.reason}else{[string]$_}})-join '；'
    $fallbackText=$(if($null -ne $result -and $result.fallback_used){"`r`n`r`n本次使用稳定模板：$($result.fallback_reason)"}else{''})
    $qualityText=$(if($null -ne $result -and $null -ne $result.quality_report){"`r`n`r`n质量复核：`r`n$($result.quality_report|ConvertTo-Json -Depth 8)"}else{''})
    $directorNote=$(if($null -ne $result){[string]$result.director_note_zh}else{''})
    $language=$(if($null -ne $result){[string]$result.prompt_language}else{'未记录'})
    $settings=$(if($null -ne $result -and $null -ne $result.settings){$result.settings|ConvertTo-Json -Depth 5}else{'未记录'})
    $acceptance=$(if($null -ne $result){@($result.acceptance_criteria)-join "`r`n"}else{'未记录'})
    $staleText=$(if($reasons){"`r`n失效原因：$reasons"}else{''})
    $directorBox.Text="镜头：$($script:CurrentPrompt.shot_id)`r`n语言：$language`r`n生成方式：$mode`r`n状态：$promptStatus$staleText`r`n`r`n$directorNote$fallbackText`r`n`r`n设置：$settings`r`n`r`n验收：`r`n$acceptance$qualityText"
    $promptBox.Text=$content
    $promptShotLabel.Text="$($script:CurrentPrompt.shot_id)｜$($script:CurrentPrompt.surface)｜$mode｜$promptStatus"
}

function Set-WorkbenchProjectState {
    param([Parameter(Mandatory)]$State,[string]$ProjectFilePath='',[bool]$Dirty=$false)
    $script:SuppressDirty=$true
    try{
        $script:State=ConvertTo-AIMangaProjectState $State
        Test-UnifiedProjectState -State $script:State|Out-Null
        $script:ProjectFilePath=$ProjectFilePath
        $projectBox.Text=[string]$script:State.project_name
        $refBox.Text=[string]$script:State.reference_library
        $episodeBox.Text=[string]$script:State.episode_hint
        $outputBox.Text=$(if($script:State.export_output_root){[string]$script:State.export_output_root}else{$script:DefaultOutputRoot})
        $scriptFile.Text=[string]$script:State.source_file
        $scriptText.Text=[string]$script:State.source_text
        if($script:State.model_info -and $script:State.model_info.selected_text_model){$modelBox.Text=[string]$script:State.model_info.selected_text_model}
        Update-ShotGrid;Update-ProductionGrid;Update-MissingAssetText;Update-QualityGrid;Show-LoadedPrompt
        if($assetWorkspace.RefreshFromState){& $assetWorkspace.RefreshFromState}
        $step=[int]$script:State.current_step
        if(-not$script:State.PSObject.Properties['ui_layout_version']){
            if(-not[string]::IsNullOrWhiteSpace([string]$script:State.source_text)-or@($script:State.storyboard.shots).Count){$legacyMap=@{0=1;1=0;2=2;3=4;4=5};if($legacyMap.ContainsKey($step)){$step=$legacyMap[$step]}}else{$step=0}
            $script:State|Add-Member -NotePropertyName ui_layout_version -NotePropertyValue 'six-step-v1'
        }
        $step=[math]::Max(0,[math]::Min($tabs.TabPages.Count-1,$step))
        $tabs.SelectedIndex=$step
    }finally{$script:SuppressDirty=$false}
    $script:IsDirty=$Dirty
    Update-ProjectChrome
}

function Get-SafeProjectFileName {
    $name=$(if($projectBox.Text.Trim()){$projectBox.Text.Trim()}else{'未命名项目'})
    foreach($char in [IO.Path]::GetInvalidFileNameChars()){$name=$name.Replace([string]$char,'_')}
    return ($name+'.aimanju.json')
}

function Save-CurrentEditableProject {
    param([switch]$SaveAs,[switch]$Quiet)
    try{
        Sync-StateFromUi
        $path=$script:ProjectFilePath
        if($SaveAs -or [string]::IsNullOrWhiteSpace($path)){
            if(-not (Test-Path -LiteralPath $script:ProjectFilesRoot -PathType Container)){[IO.Directory]::CreateDirectory($script:ProjectFilesRoot)|Out-Null}
            $dialog=New-Object Windows.Forms.SaveFileDialog
            $dialog.Title=$(if($SaveAs){'项目另存为'}else{'保存AI漫剧项目'})
            $dialog.Filter='AI漫剧项目 (*.aimanju.json)|*.aimanju.json|JSON文件 (*.json)|*.json'
            $dialog.InitialDirectory=$script:ProjectFilesRoot
            $dialog.FileName=Get-SafeProjectFileName
            if($dialog.ShowDialog() -ne 'OK'){return $false}
            $path=$dialog.FileName
        }
        $script:State=Save-AIMangaProjectFile -State $script:State -Path $path -ProjectRoot $script:ToolDir
        $script:ProjectFilePath=$path
        Clear-AIMangaRecoveryFile -RecoveryRoot $script:RecoveryRoot -ProjectId $script:State.project_id
        Set-ProjectDirty $false
        $statusLabel.Text="项目已保存：$path"
        if(-not $Quiet){[Windows.Forms.MessageBox]::Show("项目已安全保存：`r`n$path",'保存完成','OK','Information')|Out-Null}
        return $true
    }catch{
        [Windows.Forms.MessageBox]::Show("项目保存失败，当前内容仍保留在界面中。`r`n`r`n$($_.Exception.Message)",'保存失败','OK','Error')|Out-Null
        $statusLabel.Text='项目保存失败；当前内容未清空。'
        return $false
    }
}

function Confirm-UnsavedProject {
    param([string]$Action='继续',[string]$Decision='')
    if(-not $script:IsDirty){return $true}
    $choice=$(if($Decision){$Decision}elseif($script:UnsavedDecisionOverride){$script:UnsavedDecisionOverride}else{[Windows.Forms.MessageBox]::Show("当前项目有未保存修改。`r`n`r`n选择 是 先保存，选择 否 不保存并$Action，选择 取消 返回当前项目。",'未保存修改','YesNoCancel','Warning')})
    if($choice -eq 'Cancel'){return $false}
    if($choice -eq 'Yes'){return [bool](Save-CurrentEditableProject -Quiet)}
    if($null -ne $script:State){Clear-AIMangaRecoveryFile -RecoveryRoot $script:RecoveryRoot -ProjectId $script:State.project_id}
    return $true
}

function Start-NewEditableProject {
    if(-not (Confirm-UnsavedProject -Action '新建项目')){return}
    $newState=New-AIMangaProjectState -ProjectName '未命名项目' -ReferenceLibrary $script:DefaultReferenceRoot -SelectedModel $modelBox.Text
    Set-WorkbenchProjectState -State $newState -Dirty $true
    $tabs.SelectedTab=$inputPage
    $projectBox.Focus();$projectBox.SelectAll()
    $statusLabel.Text='已新建项目，请填写项目名称和剧本。'
}

function Open-EditableProject {
    if(-not (Confirm-UnsavedProject -Action '打开其他项目')){return}
    $dialog=New-Object Windows.Forms.OpenFileDialog
    $dialog.Title='打开AI漫剧项目'
    $dialog.Filter='AI漫剧项目 (*.aimanju.json;*.json)|*.aimanju.json;*.json|所有文件 (*.*)|*.*'
    if(Test-Path -LiteralPath $script:ProjectFilesRoot -PathType Container){$dialog.InitialDirectory=$script:ProjectFilesRoot}
    if($dialog.ShowDialog() -ne 'OK'){return}
    try{
        $loaded=Read-AIMangaProjectFile -Path $dialog.FileName -ProjectRoot $script:ToolDir
        Set-WorkbenchProjectState -State $loaded.State -ProjectFilePath $dialog.FileName -Dirty $false
        $message="项目已打开：$($loaded.State.project_name)"
        if($loaded.OriginalSchema -eq '1.0'){$message+='｜旧版1.0已在内存兼容，主动保存时才会升级'}
        $statusLabel.Text=$message
        if(@($loaded.Warnings).Count){[Windows.Forms.MessageBox]::Show((@($loaded.Warnings)-join "`r`n"),'项目已打开，但部分外部路径缺失','OK','Warning')|Out-Null}
    }catch{
        [Windows.Forms.MessageBox]::Show("项目加载失败，当前正在编辑的内容没有被替换。`r`n`r`n$($_.Exception.Message)",'无法打开项目','OK','Error')|Out-Null
    }
}

function Show-RecoveryChoice {
    param([string]$Message)
    $dialog=New-Object Windows.Forms.Form;$dialog.Text='检测到自动恢复记录';$dialog.Size=New-Object Drawing.Size(620,230);$dialog.StartPosition='CenterParent';$dialog.FormBorderStyle='FixedDialog';$dialog.MaximizeBox=$false;$dialog.MinimizeBox=$false
    $label=New-Object Windows.Forms.Label;$label.Text=$Message;$label.Location=New-Object Drawing.Point(20,20);$label.Size=New-Object Drawing.Size(565,92);$dialog.Controls.Add($label)
    foreach($spec in @(@('恢复','Recover',120),@('忽略','Ignore',250),@('删除记录','Delete',380))){$button=New-Object Windows.Forms.Button;$button.Text=$spec[0];$button.Tag=$spec[1];$button.Location=New-Object Drawing.Point([int]$spec[2],130);$button.Size=New-Object Drawing.Size(110,38);$button.Add_Click({$dialog.Tag=$this.Tag;$dialog.Close()}.GetNewClosure());$dialog.Controls.Add($button)}
    $dialog.ShowDialog($form)|Out-Null
    return [string]$dialog.Tag
}

function Check-AutomaticRecovery {
    $files=@(Get-AIMangaRecoveryFiles -RecoveryRoot $script:RecoveryRoot)
    if($files.Count -eq 0){return}
    $file=$files[0]
    try{
        $loaded=Read-AIMangaProjectFile -Path $file.FullName -ProjectRoot $script:ToolDir
        $choice=Show-RecoveryChoice "发现异常关闭或未保存的恢复记录：`r`n$($loaded.State.project_name)`r`n保存时间：$($file.LastWriteTime)`r`n`r`n恢复后仍需点击 保存 写入正式项目文件。"
        if($choice -eq 'Recover'){
            $projectPath=[string]$loaded.ProjectFilePath
            if($projectPath -and -not [IO.Path]::IsPathRooted($projectPath)){$projectPath=Join-Path $script:ToolDir $projectPath}
            Set-WorkbenchProjectState -State $loaded.State -ProjectFilePath $projectPath -Dirty $true
            $statusLabel.Text='已从自动恢复记录恢复；请检查后保存。'
        }elseif($choice -eq 'Delete'){Remove-AIMangaRecoveryFile -Path $file.FullName;$statusLabel.Text='已删除所选自动恢复记录。'}
    }catch{
        if([Windows.Forms.MessageBox]::Show("恢复记录已损坏，是否删除？`r`n`r`n$($_.Exception.Message)",'恢复失败','YesNo','Warning') -eq 'Yes'){Remove-AIMangaRecoveryFile -Path $file.FullName}
    }
}

# 素材整理与生产工作台共享同一项目上下文。相等性检查可避免双向同步递归。
$assetWorkspace.ProjectText.Add_TextChanged({if($projectBox.Text -ne $assetWorkspace.ProjectText.Text){$projectBox.Text=$assetWorkspace.ProjectText.Text}})
$projectBox.Add_TextChanged({if($assetWorkspace.ProjectText.Text -ne $projectBox.Text){$assetWorkspace.ProjectText.Text=$projectBox.Text}})
$assetWorkspace.ReferenceText.Add_TextChanged({if($refBox.Text -ne $assetWorkspace.ReferenceText.Text){$refBox.Text=$assetWorkspace.ReferenceText.Text}})
$refBox.Add_TextChanged({if($assetWorkspace.ReferenceText.Text -ne $refBox.Text){$assetWorkspace.ReferenceText.Text=$refBox.Text}})
$assetWorkspace.ScriptText.Add_TextChanged({if($scriptText.Text -ne $assetWorkspace.ScriptText.Text){$scriptText.Text=$assetWorkspace.ScriptText.Text}})
$scriptText.Add_TextChanged({if($assetWorkspace.ScriptText.Text -ne $scriptText.Text){$assetWorkspace.ScriptText.Text=$scriptText.Text}})
$assetWorkspace.ScriptFileText.Add_TextChanged({if($scriptFile.Text -ne $assetWorkspace.ScriptFileText.Text){$scriptFile.Text=$assetWorkspace.ScriptFileText.Text}})
$scriptFile.Add_TextChanged({if($assetWorkspace.ScriptFileText.Text -ne $scriptFile.Text){$assetWorkspace.ScriptFileText.Text=$scriptFile.Text}})
$projectBox.Add_TextChanged({if(-not $script:SuppressDirty -and $null -ne $script:State){$script:State.project_name=$projectBox.Text;Set-ProjectDirty $true}})
$refBox.Add_TextChanged({Set-ProjectDirty $true})
$episodeBox.Add_TextChanged({Set-ProjectDirty $true})
$outputBox.Add_TextChanged({Set-ProjectDirty $true})
$scriptText.Add_TextChanged({Set-ProjectDirty $true})
$scriptFile.Add_TextChanged({Set-ProjectDirty $true})
$modelBox.Add_SelectedIndexChanged({Set-ProjectDirty $true})
$assetWorkspace.AssetGrid.Add_CellEndEdit({Set-ProjectDirty $true})
$promptBox.Add_TextChanged({
    if(-not $script:SuppressDirty -and $null -ne $script:CurrentPrompt){
        $script:CurrentPrompt.content=$promptBox.Text
        if($null -ne $script:CurrentPrompt.result){$script:CurrentPrompt.result.prompt_en=$promptBox.Text}
        $script:CurrentPrompt.generation_mode='人工编辑'
        if($script:CurrentPrompt.status -ne '需重新生成'){
            $script:CurrentPrompt.status='可用'
            $shot=@($script:State.storyboard.shots|Where-Object shot_id -eq $script:CurrentPrompt.shot_id|Select-Object -First 1);if($shot.Count){$shot[0].prompt_status='可用'}
            $row=@($script:State.production_rows|Where-Object shot_id -eq $script:CurrentPrompt.shot_id|Select-Object -First 1);if($row.Count){$row[0].prompt_status='可用'}
        }
        Set-ProjectDirty $true
    }
})
$tabs.Add_SelectedIndexChanged({
    if($null-ne$script:ShotEditorCurrent){Save-CurrentShotEditor|Out-Null}
    Update-WorkflowNavigation
    if(-not $script:SuppressDirty -and $null -ne $script:State -and $script:State.current_step -ne $tabs.SelectedIndex){$script:State.current_step=$tabs.SelectedIndex;Set-ProjectDirty $true}
})

function Reset-AnalyzeUi {
    $analyze.Enabled=$true;$cancelAnalyze.Enabled=$false;$analyzeProgress.Visible=$false
    if($null -ne $script:AnalyzeTimer){$script:AnalyzeTimer.Stop();$script:AnalyzeTimer.Dispose()}
    if($null -ne $script:AnalyzePowerShell){$script:AnalyzePowerShell.Dispose()}
    $script:AnalyzeTimer=$null;$script:AnalyzePowerShell=$null;$script:AnalyzeAsync=$null;$script:AnalyzeStartedAt=$null;Set-TaskStripState
}

function Finish-StoryboardAnalysis {
    $request=$script:AnalyzeRequest
    try {
        $results=@($script:AnalyzePowerShell.EndInvoke($script:AnalyzeAsync))
        if($script:AnalyzeCancelled){$statusLabel.Text='已取消分镜生成。';return}
        if($results.Count -eq 0){
            $detail=@($script:AnalyzePowerShell.Streams.Error|ForEach-Object{$_.Exception.Message}) -join "`r`n"
            if(-not $detail){$detail='模型没有返回分镜结果。'}
            throw $detail
        }
        $board=$results[-1]
        $storyAnalysis=$request.StoryAnalysis
        if($null -eq $script:State){$script:State=New-AIMangaProjectState -ProjectName $request.ProjectName -ReferenceLibrary $request.ReferenceLibrary -SelectedModel $request.Model}
        $oldPrompts=@($script:State.prompts)
        $oldProduction=@($script:State.production_rows)
        $script:State.project_name=$request.ProjectName;$script:State.reference_library=$request.ReferenceLibrary;$script:State.episode_hint=$episodeBox.Text.Trim();$script:State.export_output_root=$outputBox.Text;$script:State.source_file=$request.SourceFile;$script:State.source_text=$request.ScriptText
        $script:State.storyboard=$board
        Merge-StoryAnalysisIntoProject -State $script:State -StoryAnalysis $storyAnalysis -Mode $request.MergeMode|Out-Null
        Resolve-AllShotEntityLinks -State $script:State|Out-Null
        $script:State.story_facts=$request.FactTable
        Initialize-StoryboardQualityState -State $script:State|Out-Null
        $qualityResult=Test-AllStoryboardQuality -State $script:State
        $newProduction=@(New-ProductionRows -Shots $board.shots)
        if($request.MergeMode -eq 'Update'){
            foreach($row in $newProduction){
                $old=@($oldProduction|Where-Object shot_id -eq $row.shot_id|Select-Object -First 1)
                if($old.Count){foreach($field in @('storyboard_status','reference_status','prompt_status','image_status','video_status','edit_status','attempts','usable','elapsed_minutes','cost','note')){if($old[0].PSObject.Properties[$field]){$row.$field=$old[0].$field}}}
            }
            $script:State.production_rows=$newProduction
            $validShotIds=@($board.shots|ForEach-Object shot_id)
            $script:State.prompts=@($oldPrompts|Where-Object{$validShotIds -contains $_.shot_id})
            Convert-LegacyPromptsToUnified -State $script:State
            foreach($shotId in @($script:State.prompts|ForEach-Object shot_id|Select-Object -Unique)){Set-DependentPromptsStale -State $script:State -EntityType 'Shot' -EntityId $shotId -Reason '剧本重新分析后需复核提示词'|Out-Null}
        }else{$script:State.prompts=@();$script:State.production_rows=$newProduction}
        $script:State.missing_assets=@($board.missing_assets);$script:State.current_step=2
        $script:State.model_info.selected_text_model=$request.Model;$script:State.updated_at=(Get-Date).ToString('o')
        Test-UnifiedProjectState -State $script:State|Out-Null
        Update-ShotGrid;Update-ProductionGrid;Update-MissingAssetText;Update-QualityGrid
        if($assetWorkspace.RefreshFromState){& $assetWorkspace.RefreshFromState}
        $tabs.SelectedTab=$storyPage
        $statusLabel.Text=$(if($qualityResult.error_count){"分镜已生成并检查：阻塞错误 $($qualityResult.error_count)，请在质量检查页修复。"}elseif($qualityResult.warning_count){"分镜已生成并检查：警告 $($qualityResult.warning_count)，需人工确认。"}else{'分镜已生成并通过质量检查。'})
        Set-ProjectDirty $true
    }
    catch {
        if(-not $script:AnalyzeCancelled){[Windows.Forms.MessageBox]::Show($_.Exception.Message,'分析失败','OK','Error')|Out-Null;$statusLabel.Text='分析失败；剧本原文未被修改。'}
    }
    finally {Reset-AnalyzeUi;$script:AnalyzeRequest=$null;$script:AnalyzeCancelled=$false}
}

function Start-StoryboardAnalysis {
    if([string]::IsNullOrWhiteSpace($scriptText.Text)){throw '请先粘贴或选择剧本。'}
    $mergeMode='Update'
    $hasExisting=$null -ne $script:State -and (@($script:State.storyboard.shots).Count -gt 0 -or @($script:State.characters).Count -gt 0 -or @($script:State.scenes).Count -gt 0)
    if($hasExisting){
        $choice=[Windows.Forms.MessageBox]::Show("当前项目已经有分镜或资产设定。`r`n`r`n选择【是】：更新分析并保留人工设定。`r`n选择【否】：替换分析结果并清除旧实体关联。`r`n选择【取消】：不执行。",'重新分析方式','YesNoCancel','Warning')
        if($choice -eq 'Cancel'){return}
        if($choice -eq 'No'){$mergeMode='Replace'}
    }
    $modelState=Get-LocalTextModelStatus -Model $modelBox.Text
    if(-not $modelState.Online){throw '本地文本模型仍在后台启动。你可以继续编辑剧本，待顶部显示「文本：可用」后再开始分析。'}
    if(-not $modelState.ModelReady){throw "本地模型尚未安装：$($modelBox.Text)"}
    if(-not $hasExisting -and [Windows.Forms.MessageBox]::Show('将使用本地模型在后台生成分镜草案，不会修改原剧本。确认开始吗？','确认分析','YesNo','Question') -ne 'Yes'){return}
    $storyAnalysis=Get-StoryAnalysis -Text $scriptText.Text -ReferenceRoot $refBox.Text -ProjectName $projectBox.Text.Trim() -SourceName $(if($scriptFile.Text){$scriptFile.Text}else{'粘贴文本'})
    $factState=ConvertTo-AIMangaProjectState ($script:State|ConvertTo-Json -Depth 50|ConvertFrom-Json)
    Merge-StoryAnalysisIntoProject -State $factState -StoryAnalysis $storyAnalysis -Mode $mergeMode|Out-Null
    $factState.source_text=$scriptText.Text
    $factTable=New-StoryboardFactTable -State $factState -ScriptText $scriptText.Text
    $script:AnalyzeRequest=[PSCustomObject]@{ScriptText=$scriptText.Text;ProjectName=$projectBox.Text.Trim();EpisodeHint=$episodeBox.Text.Trim();Model=$modelBox.Text;ReferenceLibrary=$refBox.Text;SourceFile=$scriptFile.Text;MergeMode=$mergeMode;StoryAnalysis=$storyAnalysis;FactTable=$factTable}
    $worker=@'
param($ModulePath,$ScriptText,$ProjectName,$EpisodeHint,$Model,$FactTable)
$ErrorActionPreference='Stop'
Import-Module $ModulePath -Force -DisableNameChecking
Invoke-StoryboardDraft -ScriptText $ScriptText -ProjectName $ProjectName -EpisodeHint $EpisodeHint -Model $Model -FactTable $FactTable
'@
    $script:AnalyzeCancelled=$false
    $script:AnalyzePowerShell=[System.Management.Automation.PowerShell]::Create()
    [void]$script:AnalyzePowerShell.AddScript($worker).AddArgument((Join-Path $script:ToolDir 'production_engine.psm1')).AddArgument($script:AnalyzeRequest.ScriptText).AddArgument($script:AnalyzeRequest.ProjectName).AddArgument($script:AnalyzeRequest.EpisodeHint).AddArgument($script:AnalyzeRequest.Model).AddArgument($script:AnalyzeRequest.FactTable)
    $script:AnalyzeAsync=$script:AnalyzePowerShell.BeginInvoke()
    $script:AnalyzeStartedAt=Get-Date
    $script:AnalyzeTimer=New-Object Windows.Forms.Timer;$script:AnalyzeTimer.Interval=500
    $script:AnalyzeTimer.Add_Tick({
        if($null -eq $script:AnalyzeAsync){return}
        $elapsed=[int]((Get-Date)-$script:AnalyzeStartedAt).TotalSeconds
        $statusLabel.Text="模型正在后台拆解剧本… 已用时 $elapsed 秒（窗口可操作，可取消）";Set-TaskStripState '剧本分析与分镜生成' '正在本地模型中拆解场景、人物和镜头' $true $elapsed
        if($script:AnalyzeAsync.IsCompleted){Finish-StoryboardAnalysis}
    })
    $analyze.Enabled=$false;$cancelAnalyze.Enabled=$true;$analyzeProgress.Visible=$true;$script:AnalyzeTimer.Start();Set-TaskStripState '剧本分析与分镜生成' '正在本地模型中拆解场景、人物和镜头' $true 0
    Set-TaskStripState '剧本分析与分镜生成' '正在本地模型中拆解场景、人物和镜头' $true 0
}

function Reset-PromptUi {
    $toPrompt.Enabled=$true;$generatePrompt.Enabled=$true;$cancelPrompt.Enabled=$false
    if($null -ne $script:PromptTimer){$script:PromptTimer.Stop();$script:PromptTimer.Dispose()}
    if($null -ne $script:PromptPowerShell){$script:PromptPowerShell.Dispose()}
    $script:PromptTimer=$null;$script:PromptPowerShell=$null;$script:PromptAsync=$null;$script:PromptStartedAt=$null;Set-TaskStripState
}

function Finish-PromptGeneration {
    $request=$script:PromptRequest
    try {
        $results=@($script:PromptPowerShell.EndInvoke($script:PromptAsync));if($results.Count -eq 0){throw '模型没有返回提示词结果。'};$result=$results[-1]
        $old=@($script:State.prompts|Where-Object shot_id -eq $request.Shot.shot_id|Select-Object -First 1)
        $promptId=$(if($old.Count -and $old[0].prompt_id){$old[0].prompt_id}else{New-StableUnifiedId 'PROMPT' ($script:State.project_id+'|'+$request.Shot.shot_id)})
        $mode=$(if($result.fallback_used){'模板降级'}else{'真实AI生成'})
        $promptStatus=$(if($result.fallback_used){'模板降级'}else{'可用'})
        $now=(Get-Date).ToString('o')
        $script:CurrentPrompt=[PSCustomObject]@{prompt_id=$promptId;shot_id=$request.Shot.shot_id;scene_id=$request.Shot.scene_id;character_ids=@($request.Shot.character_ids);prop_ids=@($request.Shot.prop_ids);asset_ids=@($request.Shot.asset_ids);content=[string]$result.prompt_en;generation_mode=$mode;status=$promptStatus;generated_at=$now;source_updated_at=[string]$request.Shot.updated_at;invalidation_reasons=@();surface=$request.Surface;result=$result}
        $script:State.prompts=@($script:State.prompts|Where-Object shot_id -ne $request.Shot.shot_id)+@($script:CurrentPrompt)
        $request.Shot.prompt_status=$promptStatus;$prod=@($script:State.production_rows|Where-Object shot_id -eq $request.Shot.shot_id|Select-Object -First 1);if($prod.Count){$prod[0].prompt_status=$promptStatus}
        $script:SuppressDirty=$true;try{Show-LoadedPrompt}finally{$script:SuppressDirty=$false}
        Update-ProductionGrid;$tabs.SelectedTab=$promptPage
        $statusLabel.Text=$(if($result.fallback_used){'本地模型结果未通过，已明确使用模板降级结果。'}else{'提示词已由本地模型生成，尚未调用视频平台。'})
        Set-ProjectDirty $true
    }
    catch {[Windows.Forms.MessageBox]::Show($_.Exception.Message,'提示词生成失败','OK','Error')|Out-Null;$statusLabel.Text='提示词生成失败。'}
    finally {Reset-PromptUi;$script:PromptRequest=$null}
}

function Start-PromptGeneration {
    if($null -eq $shotGrid.CurrentRow -or $null -eq $shotGrid.CurrentRow.Tag){throw '请选择一个镜头。'}
    Sync-ShotEdits;$shot=$shotGrid.CurrentRow.Tag
    if([string]$shot.review_status -ne '已确认'){throw '只有「已确认」的镜头才能生成正式提示词。'}
    $gate=Test-StoryboardPromptGate -State $script:State -Shot $shot
    if($gate.requires_confirmation){
        if([Windows.Forms.MessageBox]::Show("该镜头存在质量警告。`r`n`r`n是否人工确认警告并继续？",'质量检查警告','YesNo','Warning') -ne 'Yes'){Update-ShotGrid;Update-QualityGrid;throw $gate.message}
        Confirm-StoryboardWarnings -State $script:State -Shot $shot|Out-Null
        $gate=Test-StoryboardPromptGate -State $script:State -Shot $shot
        Update-ShotGrid;Update-QualityGrid;Set-ProjectDirty $true
    }
    if(-not $gate.allowed){Update-ShotGrid;Update-QualityGrid;throw $gate.message}
    Resolve-ShotEntityLinks -State $script:State -Shot $shot|Out-Null
    $context=Get-ShotAssetContext -State $script:State -Shot $shot
    if(@($context.missing_settings).Count){
        $warning="以下设定不完整：`r`n- "+(@($context.missing_settings)-join "`r`n- ")+"`r`n`r`n是否仍继续生成？生成结果会保留缺失提示。"
        if([Windows.Forms.MessageBox]::Show($warning,'资产设定不完整','YesNo','Warning') -ne 'Yes'){return}
    }
    $script:PromptRequest=[PSCustomObject]@{Shot=$shot;Surface=$surfaceBox.Text;Model=$modelBox.Text;Context=$context}
    $worker=@'
param($ModulePath,$Shot,$Surface,$Model,$Context)
$ErrorActionPreference='Stop'
Import-Module $ModulePath -Force -DisableNameChecking
Invoke-SeedancePromptDraft -Shot $Shot -Surface $Surface -Model $Model -AssetContext $Context
'@
    $script:PromptPowerShell=[System.Management.Automation.PowerShell]::Create()
    [void]$script:PromptPowerShell.AddScript($worker).AddArgument((Join-Path $script:ToolDir 'production_engine.psm1')).AddArgument($shot).AddArgument($surfaceBox.Text).AddArgument($modelBox.Text).AddArgument($context)
    $script:PromptAsync=$script:PromptPowerShell.BeginInvoke();$script:PromptStartedAt=Get-Date
    $script:PromptTimer=New-Object Windows.Forms.Timer;$script:PromptTimer.Interval=500
    $script:PromptTimer.Add_Tick({$elapsed=[int]((Get-Date)-$script:PromptStartedAt).TotalSeconds;$statusLabel.Text="正在单镜双轮精修：导演稿 → 质量复核 → 规则验收… 已用时 $elapsed 秒";Set-TaskStripState '提示词生成' '导演稿 → 质量复核 → 规则验收' $true $elapsed;if($script:PromptAsync.IsCompleted){Finish-PromptGeneration}})
    $toPrompt.Enabled=$false;$generatePrompt.Enabled=$false;$cancelPrompt.Enabled=$true;$script:PromptTimer.Start();Set-TaskStripState '提示词生成' '导演稿 → 质量复核 → 规则验收' $true 0
}

$refBrowse.Add_Click({$d=New-Object Windows.Forms.FolderBrowserDialog;$d.SelectedPath=$refBox.Text;if($d.ShowDialog() -eq 'OK'){$refBox.Text=$d.SelectedPath}})
$outputBrowse.Add_Click({$d=New-Object Windows.Forms.FolderBrowserDialog;$d.SelectedPath=$outputBox.Text;if($d.ShowDialog() -eq 'OK'){$outputBox.Text=$d.SelectedPath}})
$loadScript.Add_Click({$d=New-Object Windows.Forms.OpenFileDialog;$d.Filter='剧本文本 (*.txt;*.md)|*.txt;*.md|所有文件 (*.*)|*.*';if($d.ShowDialog() -eq 'OK'){$scriptFile.Text=$d.FileName;$scriptText.Text=[IO.File]::ReadAllText($d.FileName)}})
$checkModel.Add_Click({try{Start-ModelHealthTask}catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'无法启动模型检查','OK','Warning')|Out-Null}})
$analyze.Add_Click({try{Start-StoryboardAnalysis}catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'无法开始分析','OK','Error')|Out-Null;$statusLabel.Text='未开始分析。'}})
$cancelAnalyze.Add_Click({if($null -ne $script:AnalyzePowerShell){$script:AnalyzeCancelled=$true;$cancelAnalyze.Enabled=$false;$statusLabel.Text='正在取消…';$script:AnalyzePowerShell.Stop()}})
$shotGrid.Add_SelectionChanged({if($script:ShotEditorLoading){return};Save-CurrentShotEditor|Out-Null;if($null-ne$shotGrid.CurrentRow-and$null-ne$shotGrid.CurrentRow.Tag){Show-ShotInEditor $shotGrid.CurrentRow.Tag}})
$shotGrid.Add_CellEndEdit({Sync-ShotEdits;Update-ShotGrid;Update-QualityGrid;Update-ProductionGrid;Set-ProjectDirty $true;$statusLabel.Text='已记录人工修改；当前镜头需重新检查，旧提示词已保留并标记需重新生成。'})
$qualityFilter.Add_SelectedIndexChanged({Update-QualityGrid})
$qualityGrid.Add_CellDoubleClick({
    if($null -eq $qualityGrid.CurrentRow -or $null -eq $qualityGrid.CurrentRow.Tag){return}
    $shotId=[string]$qualityGrid.CurrentRow.Tag.shot_id
    foreach($row in $shotGrid.Rows){if($null -ne $row.Tag -and [string]$row.Tag.shot_id -eq $shotId){$shotGrid.CurrentCell=$row.Cells['Shot'];$tabs.SelectedTab=$storyPage;$detailTabs.SelectedTab=$detailPage;break}}
})
$qualityGrid.Add_SelectionChanged({Update-QualityIssueDetail})
$checkCurrentQuality.Add_Click({
    if($null -eq $shotGrid.CurrentRow -or $null -eq $shotGrid.CurrentRow.Tag){return}
    try{Sync-ShotEdits;$result=Test-StoryboardShotQuality -State $script:State -Shot $shotGrid.CurrentRow.Tag;Update-ShotGrid;Update-QualityGrid;Set-ProjectDirty $true;$statusLabel.Text="当前镜头检查完成：$($result.quality_status)，错误 $($result.error_count)，警告 $($result.warning_count)。"}catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'质量检查失败','OK','Error')|Out-Null}
})
$checkAllQuality.Add_Click({
    try{Sync-ShotEdits;$result=Test-AllStoryboardQuality -State $script:State;Update-ShotGrid;Update-QualityGrid;Set-ProjectDirty $true;$statusLabel.Text="全部镜头检查完成：错误 $($result.error_count)，警告 $($result.warning_count)。"}catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'质量检查失败','OK','Error')|Out-Null}
})
$confirmQualityWarning.Add_Click({
    if($null -eq $shotGrid.CurrentRow -or $null -eq $shotGrid.CurrentRow.Tag){return}
    try{Confirm-StoryboardWarnings -State $script:State -Shot $shotGrid.CurrentRow.Tag|Out-Null;Update-ShotGrid;Update-QualityGrid;Set-ProjectDirty $true;$statusLabel.Text='已记录人工警告确认；该镜头可进入提示词生成。'}catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'不能确认','OK','Warning')|Out-Null}
})
$repairCurrentQuality.Add_Click({
    try{Start-ShotRepairTask}catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'自动修复未开始','OK','Warning')|Out-Null;$repairCurrentQuality.Enabled=$true}
})
$confirmSelected.Add_Click({if($null -eq $shotGrid.CurrentRow -or $null -eq $shotGrid.CurrentRow.Tag){return};$shotGrid.CurrentRow.Tag.review_status='已确认';$shotGrid.CurrentRow.Cells['Review'].Value='已确认';$shotGrid.CurrentRow.DefaultCellStyle.BackColor=[Drawing.Color]::FromArgb(231,247,238);$prod=@($script:State.production_rows|Where-Object shot_id -eq $shotGrid.CurrentRow.Tag.shot_id|Select-Object -First 1);if($prod.Count){$prod[0].storyboard_status='已确认'};Update-ProductionGrid;Set-ProjectDirty $true})
$confirmAll.Add_Click({if($null -eq $script:State){return};if([Windows.Forms.MessageBox]::Show('确认所有镜头都已经人工检查了吗？','确认全部','YesNo','Warning') -ne 'Yes'){return};foreach($x in $script:State.storyboard.shots){$x.review_status='已确认'};foreach($x in $script:State.production_rows){$x.storyboard_status='已确认'};Update-ShotGrid;Update-ProductionGrid;Set-ProjectDirty $true})
$markModify.Add_Click({if($null -eq $shotGrid.CurrentRow -or $null -eq $shotGrid.CurrentRow.Tag){return};$shotGrid.CurrentRow.Tag.review_status='需修改';Update-ShotGrid;Set-ProjectDirty $true})
$toPrompt.Add_Click({try{Start-PromptGeneration}catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'无法开始提示词生成','OK','Error')|Out-Null;$statusLabel.Text='未开始提示词生成。'}})
$generatePrompt.Add_Click({try{Start-PromptGeneration}catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'无法开始提示词生成','OK','Error')|Out-Null;$statusLabel.Text='未开始提示词生成。'}})
$prevPrompt.Add_Click({if($shotGrid.Rows.Count-eq0){return};$index=$(if($null-ne$shotGrid.CurrentRow){$shotGrid.CurrentRow.Index}else{0});$index=[Math]::Max(0,$index-1);$shotGrid.CurrentCell=$shotGrid.Rows[$index].Cells['Shot'];$tabs.SelectedTab=$promptPage})
$nextPrompt.Add_Click({if($shotGrid.Rows.Count-eq0){return};$index=$(if($null-ne$shotGrid.CurrentRow){$shotGrid.CurrentRow.Index}else{0});$index=[Math]::Min($shotGrid.Rows.Count-1,$index+1);$shotGrid.CurrentCell=$shotGrid.Rows[$index].Cells['Shot'];$tabs.SelectedTab=$promptPage})
$cancelPrompt.Add_Click({if($null -ne $script:PromptPowerShell){$cancelPrompt.Enabled=$false;$statusLabel.Text='正在取消提示词生成…';$script:PromptPowerShell.Stop()}})
$copyPrompt.Add_Click({if($promptBox.Text){[Windows.Forms.Clipboard]::SetText($promptBox.Text);$statusLabel.Text='提示词已复制。'}})
$savePrompt.Add_Click({if($null -eq $script:CurrentPrompt){return};$d=New-Object Windows.Forms.SaveFileDialog;$d.Filter='文本文件 (*.txt)|*.txt';$d.FileName="$($script:CurrentPrompt.shot_id)_Seedance25.txt";if($d.ShowDialog() -eq 'OK'){[IO.File]::WriteAllText($d.FileName,$promptBox.Text,(New-Object Text.UTF8Encoding($false)))}})
$productionGrid.Add_CellEndEdit({Sync-ProductionEdits;Set-ProjectDirty $true;$statusLabel.Text='生产状态已修改，保存项目后落盘。'})
$exportProduction.Add_Click({
    try{
        if($null-eq$script:State){throw'请先分析剧本。'};Save-CurrentShotEditor|Out-Null;Sync-StateFromUi
        $shots=@($script:State.storyboard.shots);$blocked=@($shots|Where-Object quality_status -in @('阻塞错误','自动修复失败'));if($blocked.Count){throw"有 $($blocked.Count) 个镜头仍被质量检查阻塞，不能导出生产包。请先在质量检查页修复。"}
        $stale=@($script:State.prompts|Where-Object status -eq '需重新生成').Count;$fallback=@($script:State.prompts|Where-Object generation_mode -eq '模板降级').Count;$missing=@($script:State.missing_assets).Count
        $summary="导出前检查：`r`n阻塞镜头：0`r`n过期提示词：$stale`r`n缺失素材：$missing`r`n模板降级：$fallback`r`n`r`n导出位置：`r`n$($outputBox.Text)`r`n`r`n继续导出当前项目快照和 CSV 生产表吗？"
        if([Windows.Forms.MessageBox]::Show($summary,'导出生产包','YesNo','Question')-ne'Yes'){return}
        $script:State.updated_at=(Get-Date).ToString('o');$saved=Save-ProductionPackage -State $script:State -OutputRoot $outputBox.Text;$script:LastOutput=$saved.Root;$openOutput.Enabled=$true;$statusLabel.Text="生产包已导出：$($saved.Root)";[Windows.Forms.MessageBox]::Show("生产包已导出：`r`n$($saved.Root)",'导出完成','OK','Information')|Out-Null
    }catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'导出未完成','OK','Error')|Out-Null}
})
$exportTopButton.Add_Click({$exportProduction.PerformClick()})
$openOutput.Add_Click({if($script:LastOutput -and (Test-Path -LiteralPath $script:LastOutput)){Start-Process explorer.exe -ArgumentList ('"'+$script:LastOutput+'"')}})
$newProject.Add_Click({Start-NewEditableProject})
$openProject.Add_Click({Open-EditableProject})
$saveProjectFile.Add_Click({[void](Save-CurrentEditableProject)})
$saveProjectAs.Add_Click({[void](Save-CurrentEditableProject -SaveAs)})
$cancelTaskButton.Add_Click({
    if($null-ne$script:AnalyzePowerShell){$script:AnalyzeCancelled=$true;$cancelAnalyze.Enabled=$false;$statusLabel.Text='正在停止剧本分析…';try{$script:AnalyzePowerShell.Stop()}catch{};return}
    if($null-ne$script:PromptPowerShell){$cancelPrompt.Enabled=$false;$statusLabel.Text='正在停止提示词生成…';try{$script:PromptPowerShell.Stop()}catch{};return}
    if($null-ne$script:UiTask){$script:UiTaskStage='正在停止当前请求；原结果将保留';Stop-WorkbenchBackgroundTask $script:UiTask}
})
$startupStatusTimer=New-Object Windows.Forms.Timer
$startupStatusTimer.Interval=1500
$script:StartupStartedAt=Get-Date
$startupStatusTimer.Add_Tick({
    $textReady=$false
    $visionReady=$NoVision
    try{$textReady=[string](Invoke-RestMethod -Uri 'http://127.0.0.1:11435/health' -TimeoutSec 1).status -eq 'ok'}catch{}
    if(-not $NoVision){try{$null=Invoke-RestMethod -Uri 'http://127.0.0.1:11434/api/version' -TimeoutSec 1;$visionReady=$true}catch{}}
    $wait=[int]((Get-Date)-$script:StartupStartedAt).TotalSeconds
    if($textReady){Set-WorkbenchStatusAppearance $modelStatus '文本：可用' 'Success'}else{Set-WorkbenchStatusAppearance $modelStatus '文本：启动中' 'Working'}
    if($NoVision){Set-WorkbenchStatusAppearance $visionStatus '视觉：仅文本模式' 'Neutral'}elseif($visionReady){Set-WorkbenchStatusAppearance $visionStatus '视觉：可用' 'Success'}else{Set-WorkbenchStatusAppearance $visionStatus '视觉：启动中' 'Working'}
    if($textReady -and $visionReady){
        $statusLabel.Text=$(if($NoVision){'文本模型已就绪｜当前为仅文本模式'}else{'文本与识图服务已就绪｜所有AI结果先审核，不自动调用视频生成额度'})
        $startupStatusTimer.Stop()
    }elseif($textReady){$statusLabel.Text="文本模型已就绪｜视觉模型仍在后台加载 · 已等待 $wait 秒"}else{$statusLabel.Text="工作台可用｜正在后台加载 $($modelBox.Text) · 已等待 $wait 秒 · 首次冷启动可能需要数分钟"}
})
$script:RecoveryTimer=New-Object Windows.Forms.Timer
$script:RecoveryTimer.Interval=60000
$script:RecoveryTimer.Add_Tick({
    if(-not $script:IsDirty -or $null -eq $script:State){return}
    try{Sync-StateFromUi;$null=Save-AIMangaRecoveryFile -State $script:State -ProjectFilePath $script:ProjectFilePath -RecoveryRoot $script:RecoveryRoot -ProjectRoot $script:ToolDir;$statusLabel.Text='已写入自动恢复记录；正式项目文件尚未保存。'}
    catch{$statusLabel.Text="自动恢复失败：$($_.Exception.Message)"}
})
$form.Add_Shown({if(-not$PortfolioPreview){$startupStatusTimer.Start();$script:RecoveryTimer.Start();Check-AutomaticRecovery}else{$tabs.SelectedIndex=$PreviewPage;Update-WorkflowNavigation}})
$form.Add_FormClosing({
    if(-not$PortfolioPreview-and-not $script:AllowClose){
        if(-not (Confirm-UnsavedProject -Action '关闭程序')){$_.Cancel=$true;return}
        $script:AllowClose=$true
    }
    $script:RecoveryTimer.Stop();$script:RecoveryTimer.Dispose()
    $startupStatusTimer.Stop();$startupStatusTimer.Dispose()
    if($null -ne $script:AnalyzePowerShell){$script:AnalyzeCancelled=$true;try{$script:AnalyzePowerShell.Stop()}catch{}}
    if($null -ne $script:PromptPowerShell){try{$script:PromptPowerShell.Stop()}catch{}}
    if($null-ne$script:UiTask){Stop-WorkbenchBackgroundTask $script:UiTask;Close-GlobalTaskUi}
    if($assetWorkspace.CancelBackground){&$assetWorkspace.CancelBackground}
})

function New-PortfolioPreviewState {
    $demo=New-AIMangaProjectState -ProjectName '雾港来信 · 演示项目' -ReferenceLibrary $script:DefaultReferenceRoot -SelectedModel $modelBox.Text
    $demo.source_file='演示剧本.txt';$demo.source_text="场景一 旧港站台 夜 内雨。`r`n林澈站在检票口，攥紧一封没有署名的信。广播：末班列车即将进站。`r`n苏遥从雨幕中跑来：别上车，那封信不是给你的。`r`n林澈抬头，列车灯光掠过他的脸。"
    $demo.episode_hint='EP01';if(-not$demo.PSObject.Properties['ui_layout_version']){$demo|Add-Member -NotePropertyName ui_layout_version -NotePropertyValue 'six-step-v1'}else{$demo.ui_layout_version='six-step-v1'};$demo.current_step=$PreviewPage
    $demo.characters=@(
        [PSCustomObject]@{character_id='CHAR-LINCHE';canonical_name='林澈';aliases=@('阿澈');identity='调查记者';appearance='短黑发，神情克制';clothing='深灰风衣';status='已确认';updated_at=(Get-Date).ToString('o')},
        [PSCustomObject]@{character_id='CHAR-SUYAO';canonical_name='苏遥';aliases=@();identity='失踪案知情人';appearance='长发被雨打湿，神色急切';clothing='米白色雨衣';status='待确认';updated_at=(Get-Date).ToString('o')}
    )
    $demo.scenes=@([PSCustomObject]@{scene_id='EP01-SC01';name='旧港站台';location='海港旧车站';time_of_day='夜';environment_description='冷雨、雾气、钨丝站灯与驶近的列车';status='已确认';updated_at=(Get-Date).ToString('o')})
    $demo.props=@([PSCustomObject]@{prop_id='PROP-LETTER';name='匿名信';aliases=@('信封');description='边角被雨浸湿的旧信封';owner_character_id='CHAR-LINCHE';importance='关键';status='已确认';updated_at=(Get-Date).ToString('o')})
    $shots=@(
        [PSCustomObject]@{shot_id='EP01-SC01-SH001';scene_id='EP01-SC01';duration_seconds=4;shot_size='全景';picture='雨夜中的旧港站台，林澈独自站在检票口，远处列车灯穿透雾气。';visual_description='雨夜中的旧港站台，林澈独自站在检票口，远处列车灯穿透雾气。';start_state='空站台与雨幕';action='林澈握紧信封';end_state='列车灯出现';camera='固定机位，缓慢推近';characters='林澈';character_ids=@('CHAR-LINCHE');props='匿名信';prop_ids=@('PROP-LETTER');asset_ids=@();dialogue='';voice_over='';audio='雨声、远处列车轰鸣';sound_effect='雨声、远处列车轰鸣';on_screen_text='';continuity='信封始终在右手';risk='低';source_excerpt='林澈站在检票口，攥紧一封没有署名的信。';review_status='已确认';prompt_status='可用';quality_status='检查通过';repair_attempts=@();validation_issues=@();updated_at=(Get-Date).ToString('o')},
        [PSCustomObject]@{shot_id='EP01-SC01-SH002';scene_id='EP01-SC01';duration_seconds=3;shot_size='中近景';picture='苏遥冲出雨幕，停在林澈身后，急促喘息。';visual_description='苏遥冲出雨幕，停在林澈身后，急促喘息。';start_state='林澈背对雨幕';action='苏遥跑近并喊住林澈';end_state='林澈准备回头';camera='手持跟随，轻微摇移';characters=$(if($PreviewScenario-in@('Blocking','RepairBefore')){'苏遥、广播'}else{'苏遥'});character_ids=@('CHAR-SUYAO');props='';prop_ids=@();asset_ids=@();dialogue='苏遥：别上车，那封信不是给你的。';voice_over='';audio='急促脚步声、广播声';sound_effect='急促脚步声、广播声';on_screen_text='';continuity='苏遥雨衣湿透，位置在林澈后方';risk='对白口型';source_excerpt='苏遥从雨幕中跑来：别上车，那封信不是给你的。';review_status='待审核';prompt_status='未生成';quality_status='待检查';repair_attempts=$(if($PreviewScenario-eq'RepairAfter'){@([PSCustomObject]@{attempt=1;status='通过';created_at=(Get-Date).ToString('o')})}else{@()});validation_issues=@();updated_at=(Get-Date).ToString('o')},
        [PSCustomObject]@{shot_id='EP01-SC01-SH003';scene_id='EP01-SC01';duration_seconds=2.5;shot_size='特写';picture='林澈抬头，移动的列车灯光从眼睛与湿润的脸颊上掠过。';visual_description='林澈抬头，移动的列车灯光从眼睛与湿润的脸颊上掠过。';start_state='林澈低头';action='林澈抬眼';end_state='视线锁定苏遥';camera='正面特写，列车光扫过';characters='林澈';character_ids=@('CHAR-LINCHE');props='匿名信';prop_ids=@('PROP-LETTER');asset_ids=@();dialogue='';voice_over='';audio='列车制动声';sound_effect='列车制动声';on_screen_text='';continuity='信封仍在画面下缘';risk='光线连续性';source_excerpt='林澈抬头，列车灯光掠过他的脸。';review_status='已确认';prompt_status='模板降级';quality_status='存在警告';repair_attempts=@();validation_issues=@();updated_at=(Get-Date).ToString('o')}
    )
    $demo.storyboard=[PSCustomObject]@{episode_id='EP01';episode_title='雾港来信';summary='匿名信引出的站台阻拦';scenes=@($demo.scenes);shots=$shots;missing_assets=@([PSCustomObject]@{category='场景';name='旧港站台雨夜参考';reason='尚未关联参考图';need_separate_image=$true});open_questions=@('匿名信封蜡印样式待确认');created_at=(Get-Date).ToString('o')}
    $demo.production_rows=@(New-ProductionRows -Shots $shots);$demo.production_rows[0].storyboard_status='已确认';$demo.production_rows[0].prompt_status='可用'
    $demo.prompts=@([PSCustomObject]@{prompt_id='PROMPT-DEMO-001';shot_id='EP01-SC01-SH001';scene_id='EP01-SC01';character_ids=@('CHAR-LINCHE');prop_ids=@('PROP-LETTER');asset_ids=@();content='Cinematic rainy old harbor station at night, wide shot, Lin Che in a dark gray trench coat holding a wet anonymous letter, restrained tension, train headlights cutting through fog, slow push-in, realistic film lighting.';generation_mode='真实AI生成';status='可用';surface='即梦';generated_at=(Get-Date).ToString('o');invalidation_reasons=@();result=[PSCustomObject]@{prompt_en='Cinematic rainy old harbor station at night, wide shot, Lin Che in a dark gray trench coat holding a wet anonymous letter, restrained tension, train headlights cutting through fog, slow push-in, realistic film lighting.';fallback_used=$false;director_note_zh='突出雾、雨与列车灯形成的压迫感。';prompt_language='英文';settings=[PSCustomObject]@{ratio='16:9'};acceptance_criteria=@('人物服装一致','信封位于右手')}})
    $demo=ConvertTo-AIMangaProjectState $demo;Initialize-StoryboardQualityState -State $demo|Out-Null;$null=Test-AllStoryboardQuality -State $demo;foreach($s in $demo.storyboard.shots){$s.validation_issues=@()};$demo.validation_issues=@();$demo.storyboard.shots[0].quality_status='检查通过';$demo.storyboard.shots[1].quality_status='待检查';$demo.storyboard.shots[2].quality_status='存在警告'
    if($PreviewScenario-in@('Blocking','RepairBefore')){$bad=$demo.storyboard.shots[1];$bad.validation_issues=@([PSCustomObject]@{severity='error';rule_code='VOICE_ONLY_AS_CHARACTER';shot_id=$bad.shot_id;field='characters';message='广播属于系统音，不应列为出镜人物。';source_evidence='广播：末班列车即将进站。';suggested_fix='从人物列表移除“广播”，保留在音效或画外音。';status='未处理'});$bad.quality_status='阻塞错误';$demo.validation_issues=@($bad.validation_issues)}
    if($PreviewScenario-eq'RepairAfter'){$fixed=$demo.storyboard.shots[1];$fixed.quality_status='检查通过';$fixed.validation_issues=@([PSCustomObject]@{severity='info';rule_code='AUTO_REPAIR_RESOLVED';shot_id=$fixed.shot_id;field='characters';message='已从出镜人物中移除广播。';source_evidence='广播：末班列车即将进站。';suggested_fix='自动修复完成，建议人工复核。';status='已修复'});$demo.validation_issues=@($fixed.validation_issues)}
    return $demo
}

if($PortfolioPreview){$script:State=New-PortfolioPreviewState;Set-WorkbenchProjectState -State $script:State -ProjectFilePath (Join-Path $script:ProjectFilesRoot '雾港来信-演示.aimanju.json') -Dirty ($PreviewScenario-eq'RepairBefore');$tabs.SelectedIndex=$PreviewPage;if($PreviewScenario-eq'ModelStarting'){Set-WorkbenchStatusAppearance $modelStatus '文本：启动中' 'Working';Set-WorkbenchStatusAppearance $visionStatus '视觉：等待启动' 'Neutral';Set-TaskStripState '文本模型启动' "正在加载 $($modelBox.Text) · 已等待 02:14 · 工作台仍可编辑" $true 134};if($PreviewScale-ne100){$factor=[single]($PreviewScale/100.0);$form.Scale((New-Object Drawing.SizeF($factor,$factor)));$form.MinimumSize=New-Object Drawing.Size(1100,700);$form.Size=New-Object Drawing.Size($PreviewWidth,$PreviewHeight);$mainFrame.Dock='None';$mainFrame.Anchor='Top,Bottom,Left,Right';$mainFrame.Location=New-Object Drawing.Point(0,0);$mainFrame.Size=New-Object Drawing.Size(($PreviewWidth-16),($PreviewHeight-39));$form.PerformLayout();$mainFrame.PerformLayout();$headerLayout.PerformLayout();$modelFlow.PerformLayout();$actionFlow.PerformLayout()}}else{Set-WorkbenchProjectState -State $script:State -Dirty $false}

if($SelfTest){
    $fake=[PSCustomObject]@{episode_title='测试';summary='';scenes=@([PSCustomObject]@{scene_id='';shots=@([PSCustomObject]@{shot_id='';duration_seconds=3;picture='测试画面';characters=@('甲')})});missing_assets=@();open_questions=@()}
    $normalized=Normalize-StoryboardResult -Result $fake -EpisodeCode 'EP99'
    if($normalized.shots.Count -ne 1 -or $normalized.shots[0].shot_id -ne 'EP99-SC01-SH001'){throw '分镜标准化自检失败'}
    if($tabs.TabPages.Count -ne 6 -or $navButtons.Count-ne6-or$script:ShotEditorFields.Count-lt14-or$shotGrid.Columns.Count -ne 14 -or $detailTabs.TabPages.Count -ne 2 -or $qualityGrid.Columns.Count -ne 8 -or $productionGrid.Columns.Count -ne 11 -or $assetWorkspace.AssetGrid.Columns.Count -ne 8 -or $assetWorkspace.CharacterGrid.Columns.Count -ne 7 -or $assetWorkspace.SceneGrid.Columns.Count -ne 6 -or $assetWorkspace.PropGrid.Columns.Count -ne 7 -or $assetWorkspace.ValidationGrid.Columns.Count -ne 6 -or $null -eq $cancelAnalyze -or $null -eq $analyzeProgress -or $null -eq $newProject -or $null -eq $openProject -or $null -eq $saveProjectFile -or $null -eq $saveProjectAs -or $null -eq (Get-Command Get-LocalVisionStatus -ErrorAction SilentlyContinue)){throw '界面结构自检失败'}
    $expectedReference=Join-Path $script:ToolDir '素材库';if($refBox.Text -ne $expectedReference){throw '动态盘符自检失败'}
    $assetWorkspace.ProjectText.Text='同步测试项目';if($projectBox.Text -ne '同步测试项目'){throw '项目名称双向同步自检失败'}
    $scriptText.Text='同步测试剧本';if($assetWorkspace.ScriptText.Text -ne '同步测试剧本'){throw '剧本文本双向同步自检失败'}
    $lifecycleState=New-AIMangaProjectState -ProjectName '生命周期自检' -ReferenceLibrary $expectedReference
    if(-not $lifecycleState.project_id -or $lifecycleState.schema_version -ne '1.3'){throw '项目生命周期状态自检失败'}
    $testShot1=[PSCustomObject]@{shot_id='EP99-SC01-SH001';scene_id='EP99-SC01';duration_seconds=3;shot_size='中景';picture='甲走入画面';start_state='画面为空';action='甲走入';end_state='甲停下';characters='甲';dialogue='甲：测试';audio='脚步声';camera='固定';required_references='';risk='无';source_excerpt='测试一';review_status='已确认';prompt_status='已生成';production_status='未开始'}
    $testShot2=[PSCustomObject]@{shot_id='EP99-SC01-SH002';scene_id='EP99-SC01';duration_seconds=2;shot_size='近景';picture='乙抬头';start_state='乙低头';action='乙抬头';end_state='乙看向甲';characters='乙';dialogue='';audio='环境声';camera='固定';required_references='';risk='无';source_excerpt='测试二';review_status='待审核';prompt_status='未生成';production_status='未开始'}
    $lifecycleState.source_text='中文生命周期自检剧本';$lifecycleState.storyboard=[PSCustomObject]@{episode_id='EP99';episode_title='自检';summary='';scenes=@([PSCustomObject]@{scene_id='EP99-SC01';characters=@('甲','乙')});shots=@($testShot1,$testShot2);missing_assets=@();open_questions=@();raw_result=$null;created_at=(Get-Date).ToString('o')};$lifecycleState.production_rows=@(New-ProductionRows -Shots $lifecycleState.storyboard.shots)
    $lifecycleState.prompts=@([PSCustomObject]@{shot_id=$testShot1.shot_id;surface='即梦';created_at=(Get-Date).ToString('o');result=[PSCustomObject]@{prompt_en='中文测试提示词';prompt_language='中文';director_note_zh='自检';settings=[PSCustomObject]@{surface='即梦'};acceptance_criteria=@('通过');fallback_used=$false}})
    Set-WorkbenchProjectState -State $lifecycleState -ProjectFilePath (Join-Path $script:ToolDir '仅用于界面自检.aimanju.json') -Dirty $false
    if($projectBox.Text -ne '生命周期自检' -or $scriptText.Text -ne '中文生命周期自检剧本' -or $shotGrid.Rows.Count -ne 2 -or $productionGrid.Rows.Count -ne 2 -or $promptBox.Text -ne '中文测试提示词'){throw '项目加载后界面刷新自检失败'}
    $promptBox.Text='中文修改后提示词';if(-not $script:IsDirty -or $script:CurrentPrompt.result.prompt_en -ne '中文修改后提示词' -or $script:CurrentPrompt.content -ne '中文修改后提示词' -or $script:CurrentPrompt.generation_mode -ne '人工编辑'){throw '提示词修改状态自检失败'}
    $beforeCancel=$script:State.source_text;$beforeCancelId=$script:State.project_id;$script:UnsavedDecisionOverride='Cancel'
    Start-NewEditableProject;if($script:State.project_id -ne $beforeCancelId -or $script:State.source_text -ne $beforeCancel){throw '新建项目取消保护自检失败'}
    Open-EditableProject;if($script:State.project_id -ne $beforeCancelId -or $script:State.source_text -ne $beforeCancel){throw '打开项目取消保护自检失败'}
    $cancelResult=Confirm-UnsavedProject -Action '关闭程序';if($cancelResult -or $script:State.source_text -ne $beforeCancel){throw '关闭程序取消保护自检失败'}
    $script:UnsavedDecisionOverride=''
    Write-Output 'AI_MANGA_INTEGRATED_WORKBENCH_SELF_TEST_OK'
    exit 0
}

[void]$form.ShowDialog()
