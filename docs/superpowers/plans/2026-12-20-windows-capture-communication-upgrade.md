# SnapFlow Windows Capture & Communication Upgrade Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 为 SnapFlow Windows 0.2.0-preview.1 增加统一捕获入口、滚动截图、MP4/GIF、复制即完成、GUI OCR 和媒体历史，并完成真实 Windows 验收。

**Architecture:** 保留 .NET 8 WinForms 与现有截图/OCR，选区层只负责交互。滚动截图由会话控制器与独立拼接器组成；录制由 Windows.Graphics.Capture 采集，经有界队列进入 Media Foundation MP4 或应用内 GIF 编码器，临时文件验证后原子发布。

**Tech Stack:** .NET SDK 8.0.205、Windows 10 19041+ x64、WinForms、Win32、Windows.Graphics.Capture、Media Foundation、System.Drawing、Windows.Media.Ocr、PowerShell 5.1+；ffprobe 仅用于验收。

**Spec:** `docs/superpowers/specs/2026-12-20-windows-capture-communication-upgrade-design.md`

## Global Constraints

- 所有路径相对于 `windows/SnapFlow.Windows/`，规格与验收文档路径相对于交接包根目录。
- 运行时不依赖 FFmpeg，不引入替代系统能力的新依赖，不修改 macOS Swift。
- 默认拒绝覆盖；物理像素、顶部原点；最多 120 秒；长图最多 60 屏、32768 像素高、5000 万像素。
- 自动滚动与录制只能由用户显式开始；取消不发布成品；处理与 OCR 均在本机。
- 当前项目无测试工程，不新增测试脚手架；每个任务用同一真实 CLI/GUI 操作做 RED→GREEN，并保留必要验收输出。
- 交接包无 `.git`，不初始化仓库、不提交；每个任务以构建与验收检查点收尾。
- 只有实际通过的能力才写入 `doctor.capabilities`、README 或内测说明。

## Review Focus

- DPI/负坐标/跨屏：物理选区必须映射到正确采集帧；Task 2、3、4 分别验证坐标转换。
- 动态或重复滚动内容：不得静默错位拼接；Task 3 验证低置信度、底部与固定浮层。
- 异步停止/取消竞争：只能发布一次或零次；Task 4 验证 preparing/recording/stopping 的重复操作。
- GIF 编码拥塞：内存必须有界且 droppedFrames 真实；Task 5 验证队列、回读和帧延时。
- 未保存标注与历史路径：复制不能丢标注或引用任意路径；Task 1、6 验证自动保存和目录限制。

---

### Task 1: 图片复制与编辑器 OCR

**Files:**
- Create: `ClipboardService.cs`
- Modify: `AnnotationEditorForm.cs`、`Program.cs`、`OcrService.cs`（仅在临时流释放需要调整时）

**Interfaces:**
- Produces: `ClipboardService.CopyImage(Bitmap image)`、`ClipboardService.CopyFiles(IReadOnlyList<string> paths)`。
- Produces: `AnnotationEditorForm(Bitmap source, string? historyPath = null)`；后续截图与长图都传历史路径。
- Consumes: `OcrService.RecognizeAsync(string path)`、`CaptureHistory.Save(Bitmap image)`。

- [ ] **Step 1: 记录 RED 基线。** 构建现状并打开一张历史截图，确认工具条没有“完成并复制”“复制文件”“提取文字”；保存基线构建输出。
- [ ] **Step 2: 实现剪贴板边界。** `CopyImage` 使用独立位图副本，`CopyFiles` 使用 `DataFormats.FileDrop` 并校验所有文件存在；STA 异常向调用者传播为可读错误。
- [ ] **Step 3: 实现复制前保存。** 编辑器跟踪 `historyPath` 与标注脏状态；有标注或无历史路径时先 `Render()` 并保存为新的 Captures PNG，再复制，原图保持不变；完成并复制成功后关闭。
- [ ] **Step 4: 接入 GUI OCR。** 将当前渲染图原子写入 SnapFlow 临时目录，异步调用 OCR，在可编辑多行面板显示文本、复制全文按钮和 attempts 摘要；关闭面板只清理本任务临时文件。
- [ ] **Step 5: GREEN 验收。** 构建 GUI/CLI；带中文与箭头标注复制到画图，原历史 SHA256 不变且新增渲染版；FileDrop 粘贴到资源管理器；OCR 可复制部分/全文，空白图返回 NO_TEXT 且不崩溃。
- [ ] **Step 6: 检查点。** 重跑现有 `ocr` CLI 正常图、空白图与缺失文件，确认退出码 0/7/4；未实际通过前不声明 clipboard/gui-ocr。

### Task 2: 统一选区与全局快捷键

**Files:**
- Create: `CaptureMode.cs`、`HotkeyService.cs`、`HotkeySettingsForm.cs`
- Modify: `RegionSelectionForm.cs`、`Program.cs`

**Interfaces:**
- Produces: `enum CaptureMode { Screenshot, Scroll, Mp4, Gif }`。
- Produces: `RegionSelectionForm(CaptureMode initialMode = CaptureMode.Screenshot)`、`SelectedMode`、`SelectedRegion`。
- Produces: `HotkeyService.Start(Form owner)`、`CaptureRequested` 事件、`Dispose()`；设置存 `%LOCALAPPDATA%\SnapFlow\settings.json`。

- [ ] **Step 1: 记录 RED 基线。** 确认 `Ctrl+Alt+S`/`Ctrl+Alt+R` 当前不会唤起 SnapFlow，区域选区没有四种模式。
- [ ] **Step 2: 扩展选区层。** 增加模式工具条、录制格式初始选择、选区边角调整和物理尺寸；保留 Esc、Enter 与现有 CLI 默认构造行为。
- [ ] **Step 3: 实现快捷键与设置。** 使用 RegisterHotKey，默认 Ctrl+Alt+S/R；主窗口“快捷键设置”对话框捕获并校验新组合，JSON 原子保存修饰键与键值；冲突显示错误且不影响主窗口；所有会话结束注销热键与输入资源。
- [ ] **Step 4: 接入 MainForm。** 热键只打开可见选区；截图模式复用 CaptureImage，Scroll/Mp4/Gif 暂时显示“该模式将在后续阶段启用”，取消统一恢复主窗口。
- [ ] **Step 5: GREEN 验收。** 从桌面用两个快捷键唤起，调整选区并截图；模拟快捷键占用后提示可修改；150% DPI 输出尺寸与选区一致。现有负坐标代码保持，真实多显示器标为待验证。
- [ ] **Step 6: 检查点。** 重跑全屏、窗口、区域截图和区域取消，确认 CLI `capture --mode area` 行为不变。

### Task 3: 滚动拼接、会话控制与 CLI scroll

**Files:**
- Create: `ScrollStitcher.cs`、`ScrollCaptureController.cs`、`WindowsInputService.cs`
- Modify: `Program.cs`、`AgentCLI.cs`、`SnapFlow.Windows.Cli.csproj`

**Interfaces:**
- Produces: `ScrollStitcher.Append(Bitmap next)` → `ScrollUpdate`、`Render()`、`FrameCount`、`OutputHeight`。
- Produces: `ScrollUpdate(ScrollStatus Status, int Overlap, double Confidence, int OutputHeight)`；状态为 Appended/Duplicate/End。
- Produces: `ScrollCaptureController.CaptureAsync(Rectangle region, bool automatic, bool interactive)` → `ScrollCaptureResult`，结果含 Bitmap、FrameCount、Duration。
- Consumes: Task 2 的 CaptureMode.Scroll、Task 1 的编辑器历史路径。

- [ ] **Step 1: 记录 RED。** 运行 `SnapFlow.Windows.Cli.exe scroll --rect 100,100,800,600 --non-interactive --output long.png --json`，预期退出码 2、USAGE_ERROR，且不写 long.png。
- [ ] **Step 2: 实现纯拼接器。** 移植 macOS 已定义的采样思路：32bpp 光栅、重复检测、最小重叠、4×4 对比度加权 tile、最佳/次佳候选阈值、分段裁剪；严格限制尺寸与帧数。
- [ ] **Step 3: 实现输入适配器。** 只在活动会话监听选区内滚轮；自动模式用 SendInput 滚动约 65% 区域高度，稳定后捕获；Dispose 注销 hook，取消不发送额外滚动。
- [ ] **Step 4: 实现控制器和预览。** 支持下一屏、滚轮、显式自动、完成、取消；显示缩略图、屏数、高度、置信度和具体错误；低置信度保留已有段，连续重复停止自动推进。
- [ ] **Step 5: 接入 GUI/CLI。** GUI 最终图写 Captures 并打开编辑器；CLI `--non-interactive` 必须同时有 `--automatic`，输出 PNG 与约定 JSON；解析 --automatic 并映射 OVERLAP_UNRELIABLE/NO_FRAMES/CANCELLED。
- [ ] **Step 6: GREEN 功能验收。** 对真实网页执行手动下一屏、滚轮和自动三种会话，对长文档执行自动会话；用 Image 解码和目验确认无重复/错位，预览与成品一致，历史只增最终 PNG。
- [ ] **Step 7: GREEN 失败验收。** 覆盖静止底部、无关画面、含视频区域、取消、重复输出和参数缺失；用足够长内容触发 60 屏或 120 秒上限，并用宽选区触发像素上限；同参数重跑原 RED 命令需有真实结果，失败时不发布错图。
- [ ] **Step 8: 检查点。** 构建 GUI/CLI 0 警告、0 错误；将 scroll 能力留到最终统一声明，保存代表长图和 JSON。

### Task 4: Windows.Graphics.Capture 与 MP4

**Files:**
- Create: `RecordingTypes.cs`、`WindowsGraphicsCaptureSource.cs`、`IRecordingSink.cs`、`Mp4Sink.cs`、`ScreenRecorder.cs`、`RecordingControlForm.cs`、`MediaOutput.cs`
- Modify: `Program.cs`、`AgentCLI.cs`、`SnapFlow.Windows.Cli.csproj`

**Interfaces:**
- Produces: `RecordingOptions(RecordingFormat Format, Rectangle? Region, int DisplayIndex, int Fps, int MaxWidth, bool ShowCursor, int DurationSeconds)`。
- Produces: `IRecordingSink.AppendAsync(CapturedFrame frame)`、`CompleteAsync()`、`AbortAsync()`。
- Produces: `ScreenRecorder.StartAsync(RecordingOptions options, string output, bool overwrite)`、`StopAsync()` → `RecordingDescriptor`、`CancelAsync()`。
- Produces: `RecordingDescriptor` 字段与规格一致；Task 5 复用同一状态机和源。

- [ ] **Step 1: 记录 RED。** 运行 `record --display 0 --format mp4 --duration 2 --output probe.mp4 --json`，预期 USAGE_ERROR 且无文件。
- [ ] **Step 2: 实现参数与原子输出。** 校验 rect/display 二选一、1–30 fps、1–120 秒、扩展名和覆盖；MediaOutput 提供临时路径、SHA256、发布和本任务清理；启动时只清理 SnapFlow 自己超过 24 小时的临时任务目录。
- [ ] **Step 3: 实现 WGC 源。** 创建 Direct3D 设备与帧池，映射物理选区、裁剪、鼠标开关和帧时间戳；对自己的控制条隐藏或排除采集，释放 COM/WinRT 资源。
- [ ] **Step 4: 实现 MP4 sink。** 用 Media Foundation H.264 Sink Writer 写入等比例偶数尺寸帧；无音轨；Complete 可回读，Abort 不发布。
- [ ] **Step 5: 实现状态机与控制条。** 用任务代次忽略旧回调，有界队列背压；preparing/recording/stopping 的停止与取消幂等；120 秒自动 Stop，计时与错误对用户可见；捕获中途失败时 MP4 尝试完成已写部分，错误中明确可解码部分文件的路径。
- [ ] **Step 6: 接入 GUI/CLI。** GUI 默认写 Recordings，CLI 只写 output；record 必须显式 duration；无帧 NO_FRAMES，编码错误 ENCODING_FAILED，成功输出完整 descriptor。
- [ ] **Step 7: GREEN 视频验收。** 分别录制 3–5 秒区域和全屏 MP4；ffprobe 验证 h264、偶数尺寸、时长、帧数与无音轨，播放目验裁剪、鼠标开关和中文界面。
- [ ] **Step 8: GREEN 竞争验收。** 覆盖 preparing 取消、录制中取消、重复停止、自动到时、无帧、受保护/失败源和输出冲突；成品最多发布一次，取消无输出。
- [ ] **Step 9: 检查点。** 重跑 Task 1–3 构建与截图/OCR 冒烟，保存 MP4、ffprobe JSON 与 CLI JSON。

### Task 5: GIF 编码与有界帧队列

**Files:**
- Create: `GifSink.cs`、`GifLzwEncoder.cs`
- Modify: `ScreenRecorder.cs`、`RecordingTypes.cs`（仅需补充诊断时）、`AgentCLI.cs`

**Interfaces:**
- Consumes: Task 4 的 `IRecordingSink`、`CapturedFrame`、`MediaOutput`。
- Produces: GIF89a 循环文件与真实 frameCount/droppedFrames；采集线程只入队，不执行量化/LZW。

- [ ] **Step 1: 记录 RED。** 用 Task 4 record 命令请求 gif，预期 INVALID_INPUT/USAGE_ERROR 且不写文件。
- [ ] **Step 2: 实现 GIF 编码。** 写 GIF89a 头、逻辑屏幕、循环扩展、每帧本地 256 色调色板、图形控制延时和 LZW 数据；所有帧同尺寸，最短延时按 GIF 百分之一秒量化。
- [ ] **Step 3: 接入有界队列。** 后台依次缩放、量化和编码；队列满时丢弃待编码旧帧并计数；Complete/Abort 幂等，取消删除临时文件。
- [ ] **Step 4: 开放 CLI/GUI GIF。** 校验 max-width 160–1920、默认 960/12fps；GIF 描述返回实际编码帧与 droppedFrames，不将目标 fps 冒充实际值。
- [ ] **Step 5: GREEN 验收。** 录制区域和全屏 GIF，ffprobe/Image 回读多帧、尺寸、时长和循环并播放目验；高负载场景验证内存有界、掉帧计数和停止后完整尾块。
- [ ] **Step 6: 失败与检查点。** 覆盖 1 帧、无帧、取消、编码失败、重复输出；重跑 MP4，确认新增 sink 未改变 MP4 状态机。

### Task 6: 媒体历史与录制完成页

**Files:**
- Create: `MediaHistory.cs`、`RecordingCompletionForm.cs`
- Modify: `Program.cs`、`CaptureService.cs`（组合旧图片历史时）、`AgentCLI.cs`

**Interfaces:**
- Produces: `MediaHistory.List()` → `IReadOnlyList<MediaHistoryEntry>`，条目含 kind/path/createdAt/尺寸及可空 duration/frameCount。
- Produces: 完成页复制文件、保存为、打开所在目录；复用 Task 1 ClipboardService 与 Task 4 MediaOutput。

- [ ] **Step 1: 记录 RED。** 当前历史只枚举 PNG，录制完成没有复制/另存界面。
- [ ] **Step 2: 实现受限媒体索引。** 枚举 Captures/Recordings，最多 200 条；坏文件单条跳过并给状态提示；所有打开/复制路径规范化后必须仍位于对应根目录。
- [ ] **Step 3: 更新 HistoryForm 与 CLI。** 图片进入编辑器，媒体可复制文件或打开目录；JSON 保留旧图片字段并增加 kind、duration、frameCount。
- [ ] **Step 4: 实现完成页。** 复制 FileDrop、保存为默认拒绝覆盖、打开所在目录；关闭完成页不删除已发布成品。
- [ ] **Step 5: GREEN 验收。** 同一历史列表显示 PNG/MP4/GIF；复制到资源管理器或飞书，保存为冲突返回 OUTPUT_EXISTS，手工构造根目录外路径必须被拒绝。
- [ ] **Step 6: 检查点。** 重跑原始 history CLI 与图片重新打开，确认中文路径和旧 Captures 仍可读。

### Task 7: 能力声明、文档与独立验收包

**Files:**
- Modify: `SnapFlow.Windows.csproj`、`SnapFlow.Windows.Cli.csproj`、`AgentCLI.cs`、`README.md`、`build.ps1`（仅打包路径需要时）
- Modify: `../../README.md`、`../../docs/WINDOWS-KIMI-HANDOFF.md` 及实际仍含旧能力声明的文档
- Create: `artifacts/package-acceptance/SnapFlow-Windows-0.2.0-preview.1/` 内的新交付副本与内测说明；保留 preview.2

- [ ] **Step 1: 对齐真实能力。** 逐项核对前六任务证据后更新版本、help 和 doctor.capabilities；未通过项继续明确标注边界。
- [ ] **Step 2: 更新使用文档。** 写明快捷键、统一选区、滚动三种推进、MP4/GIF、复制、GUI OCR、媒体历史、CLI 示例、限制和故障提示；删除已过时的“不包含”声明。
- [ ] **Step 3: 全量构建。** 使用 .NET SDK 8.0.205 运行两个 `dotnet build` 与 `build.ps1`，预期均 0 警告、0 错误，发布目录包含全部依赖。
- [ ] **Step 4: 全量回归。** 重跑 doctor、windows list、三种截图、history、OCR、scroll、MP4/GIF、覆盖保护、取消、剪贴板与真实 GUI 主流程。
- [ ] **Step 5: 独立打包。** 将刚验收的完整发布目录复制到 0.2.0-preview.1 新目录，更新先读我/内测说明；旧 preview.2 不动，核对 exe 时间戳和 SHA256。
- [ ] **Step 6: 最终检查。** 从新目录运行 doctor、截图和 2 秒 MP4/GIF；确认桌面 SnapFlow 启动的是新构建；文档只记录真实结果与剩余多显示器等待验证项。

## Completion Criteria

只有前七任务的实际验收均完成，才能将 0.2.0-preview.1 称为可试用版本。最终回复列出修改文件、构建结果、真实媒体证据、复制/OCR/滚动验收、已验证环境和仍待覆盖的硬件场景。
