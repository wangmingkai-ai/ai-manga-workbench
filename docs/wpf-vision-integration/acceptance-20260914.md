# 第五阶段 C.1：WPF 视觉素材真实界面验收报告

日期：2026-09-14  
唯一主项目：`D:\AI漫剧便携工作流`

## 1. 结论

第五阶段 C.1 已完成，可以进入最终封版阶段。四个硬条件均已通过：

- GPU 热识别无退化：RTX 4060 Laptop GPU 为 `100% GPU`，8 张真实请求平均 2.8 秒/张，快于此前约 5.4 秒/张基线。
- 原图安全：授权测试来源 `E:\新建文件夹` 前后均为 47 个文件，名称、大小、时间和 SHA-256 全部一致。
- WPF 批量任务稳定：暂停、继续、完成当前图片后停止、取消和失败重试均真实运行；已完成结果在暂停和取消后保留，窗口可移动、缩放和切页。
- 保存恢复和仓库状态：识别、确认及稳定实体 ID 已跨进程恢复；全部测试通过后形成单一本地提交，未 push。

本阶段没有接入正式提示词、生产包导出和生产统计；这些仍是最终阶段的明确范围，不属于本次缺陷。

## 2. 基线、分支和改动

- 开发前基线：`9e838264edfcc89be2645a94b2bafda9a468a410`。
- 本轮开始 HEAD：`4b41a5eb3ed9b197505552357cc696a120790a23`。
- 分支：`test/wpf-vision-acceptance`。
- 最终提交 ID：见本报告末尾提交后的补充记录及 `git log -1`。

实际修改：

- `wpf-workbench/wpf_asset_adapter.psm1`：用强类型 `ImageSource` 行对象修复真实 WPF 缩略图空白；缩略图解码后冻结，不长期锁定原文件。
- `wpf-workbench/wpf_vision_adapter.psm1`：扫描和识别前刷新文件指纹；内容变化时保留 `asset_id`、清除失效判断与确认；同步重复关系；后台任务继续复用原视觉引擎。
- `wpf-workbench/Start-Workbench.ps1`：修复 PowerShell 5.1 JSON 缓存数组嵌套；把新鲜记录和重复关系回写唯一状态；首次选中素材立即刷新“重新识别选中”等按钮状态。
- `asset_workspace.psm1`：修复 WinForms 旧版完成计时器位于短生命周期点击事件中，导致模型已返回但结果不进入表格的问题；完成轮询改为工作区级持久计时器。
- `tests/wpf-thumbnail-tests.ps1`、`tests/wpf-vision-cache-freshness-tests.ps1`、`tests/wpf-vision-selection-tests.ps1`、`tests/winforms-vision-completion-tests.ps1`：新增对应回归。
- `tests/wpf-active-close-acceptance.ps1`、`tests/wpf-ui-driver.ps1`：保留指定进程的关闭验收和 UI 驱动工具。

## 3. WPF 完整素材流程

实际界面流程已验证：选择图片或文件夹 → 扫描登记 → 按需启动视觉模型 → 顺序识别 → 筛选/分页查看 → 人工修改分类与稳定实体关联 → 单张或批量确认 → 预览复制计划 → 用户确认后安全复制 → 查看整理报告。

文件夹扫描真实补测：不含子目录时显示 11/11，跳过 1 个 GIF；打开“包含子文件夹”后显示 12/12，并出现子目录图片。扫描阶段模型状态保持“未启动”。四十多张图片分页限制问题已在上一提交修复：每页最多 24 张，页数按当前筛选结果动态计算，不再固定两页。

## 4. 模型、GPU与性能

- 模型按需启动：主窗口和扫描阶段不启动模型，仅点击“开始 AI 识别”时启动项目自带便携 Ollama。
- 运行器：便携 Ollama 0.33.1；模型 `qwen3-vl:4b`。
- GPU：NVIDIA GeForce RTX 4060 Laptop GPU；驱动 591.59。
- `ollama ps`：`100% GPU`；日志显示 CUDA 后端，37/37 层卸载到 GPU。
- 推理期间整卡显存采样约 5680–5771 MiB；这是整卡占用，不冒充为 Ollama 单进程精确值。
- 点击到首张请求开始约 19 秒，包含服务进程启动、健康检查和模型准备，不等同于纯模型加载时间。

| 图片 | 真实请求耗时（秒） |
| --- | ---: |
| 01-character-large.jpg | 2.9 |
| 02-character.jpg | 3.1 |
| 03-character.png | 2.4 |
| 04-scene.png | 3.1 |
| 05-scene.jpg | 2.1 |
| 06-prop.png | 2.9 |
| 07-prop.png | 2.7 |
| 08-unclear.png | 3.2 |
| **热模型平均** | **2.8** |

识别期间没有 CPU 降级，也没有逐张重启或重复加载模型。重复图片缓存命中时实际图片请求数为 0。

## 5. 批量任务、缓存与确认

- 暂停/继续：至少完成 2 张后暂停，当前张结束后稳定停在 3 张；等待期间完成数不增长，继续后恢复队列。
- 取消：已完成结果保留，未处理项保持未识别；移动、缩放、切页和取消时 WPF 保持响应。
- 失败重试：损坏的临时测试图片修复后，从失败入口重新识别为道具，耗时 2.9 秒，服务 PID 未重启。
- 缓存：相同内容复用结果；文件内容替换后重新扫描保留稳定 `asset_id`，但清除旧分类、确认和缓存，未错误复用。
- 重复检测：重复文件只建立提示关系，不自动删除。
- 人工确认：真实界面完成了人物、场景、道具稳定 ID 关联、退回待确认和批量确认。批量确认会排除失败、缺失、冲突、无法匹配及低置信度项。
- 低置信度：分支逻辑和批量排除由回归测试覆盖；这批真实模型输出未自然产生低置信度样本，因此不把人工构造分支冒充真实模型准确率结果。

## 6. 原图、复制与报告安全

- E 盘授权测试来源前后均为 47 个文件，文件名、大小、修改时间和 SHA-256 全部不变。
- 受保护正式项目 `项目输出\可编辑项目\未命名项目.aimanju.json` 的 SHA-256 仍为 `CE6D3014A960EE42BCFAC09D358C05757A1B76F6F5B9481CA1F16A4A110E431D`。
- WPF 实际复制 10 张，10/10 目标哈希与来源一致；原图未移动、删除、改名或改内容。
- 同名冲突的真实复制引擎测试结果为 1 成功、1 明确失败，既有目标文件哈希未变化，没有覆盖。
- WPF 与 WinForms 均真实生成 `素材整理清单.csv`、`复制校验日志.csv`、`剧本角色缺图清单.csv`、`统一整理计划.json` 和 `整理报告摘要.json`。

## 7. 保存恢复和兼容性

WPF 实际项目 `real-vision.aimanju.json` 已保存并跨进程重新打开，恢复 11 条识别记录，其中 7 条已确认、4 条待确认；人物、场景、道具关联继续使用原稳定实体 ID，列表和缩略图同步恢复。

WinForms 旧版已用 3 张真实临时图片完成识别、人工确认和复制，结果分别进入人物、场景、道具文件夹并生成五份报告。旧版调用的仍是原视觉引擎；修复后不再出现“后台已结束但表格一直为 0”的问题。

## 8. 回归测试

以下 16 个脚本在 Windows PowerShell 5.1 实际运行均返回退出码 0：

`background-task-tests`、`owned-process-cleanup-tests`、`quality-engine-tests`、`unified-state-tests`、`vision-performance-tests`、`wpf-core-integration-tests`、`wpf-assets-storyboard-quality-tests`、`wpf-unsaved-dialog-tests`、`wpf-vision-integration-tests`、`wpf-vision-background-scan-tests`、`wpf-vision-pagination-tests`、`wpf-vision-batch-confirm-tests`、`wpf-vision-cache-freshness-tests`、`wpf-thumbnail-tests`、`wpf-vision-selection-tests`、`winforms-vision-completion-tests`。

三项正式自检也全部通过：

- `portable-launcher.ps1 -SelfTest`
- `wpf-workbench\Start-Workbench.ps1 -SelfTest -NoModelStart`
- `AI漫剧生产工作台.ps1 -SelfTest`

前五阶段的项目生命周期、统一状态、分镜、质量门禁、未保存提醒和视觉集成回归均通过。回归脚本和 UI 夹具只证明对应逻辑；GPU 性能结论仅引用真实模型运行证据。

## 9. 截图、证据和清理

- 有效恢复截图：`项目输出\验收记录\第五阶段C1_20260914_最终验收\screenshots\07-full-recovery.png`。
- 完整小型证据归档：`项目输出\验收记录\第五阶段C1_20260914_最终验收`。
- 归档含 GPU 日志、逐图耗时、暂停/取消/重试/缓存/关闭记录、项目文件、哈希对照及 WPF/WinForms 复制报告。
- 没有把被其他窗口遮挡的截图当成通过证据；WinForms 最终通过以真实 JSON、复制文件和报告为证。
- 本轮自建 C 盘临时根目录在证据归档后清理；不清理已有自动恢复记录。
- 最终确认 WPF/WinForms 工作台进程为 0，11434、11435 无监听；本轮启动的 Ollama、llama-server 和后台任务均已释放。

## 10. 未完成或降级项

没有影响四个硬条件的降级实现。以下是证据边界，不是伪装成已测的结果：

- 本批真实图片没有自然触发低置信度，低置信度处理由确定性回归和人工待确认操作覆盖。
- 同名不覆盖由真实复制引擎完成，未额外重复完整 WPF 冲突对话流程。
- 没有保存一张修复后 WinForms 最终界面截图；最终 JSON、三张哈希一致的复制文件和五份报告可复核。
- 正式提示词、生产包导出和生产统计仍未接入 WPF，按阶段计划留到最终封版。

## 11. 最终验收判断

第五阶段 C.1 具备进入最终封版阶段的条件。最终封版应只接入既定的提示词、生产导出和演示收尾，不再新增业务模块；不得回退本次 GPU、原图安全、批量任务和唯一状态保存机制。
