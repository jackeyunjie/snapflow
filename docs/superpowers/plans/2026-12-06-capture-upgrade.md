# SnapFlow Capture Upgrade Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 交付更强的小图 OCR 与文字编辑、可验证的录屏/GIF、滚动截图，以及明确未验证边界的 Windows 原生里程碑源码。

**Architecture:** macOS 继续扩展现有 SwiftPM 可执行目标；媒体与滚动逻辑拆成独立服务，复用现有捕获、历史、渲染和 JSON CLI。Windows 使用独立 .NET 8 WinForms 项目，不做伪跨平台 UI 抽象。

**Tech Stack:** Swift 6、AppKit、SwiftUI、ScreenCaptureKit、AVFoundation、ImageIO、Vision；Windows .NET 8 / WinForms。

**Spec:** `docs/superpowers/specs/2026-12-06-capture-upgrade-design.md`

## Global Constraints

- macOS 14+，现有功能与 JSON 错误码保持兼容，零第三方 macOS 依赖。
- 不自动扩大 OCR 选区，不静默录屏、滚动、上传或修改剪贴板。
- 录屏最多 120 秒；滚动最多 60 屏或 120 秒；GIF 1–30 fps、160–1920 像素宽。
- 不新增独立测试脚手架；使用现有应用内诊断、真实 CLI/UI 和 ffprobe。
- Windows 未在真实 Windows/.NET SDK 上构建运行，必须标记未验证，不生成“已完成安装包”的声明。
- 本轮不 commit、push、修改 Release 或代发消息。

## Review Focus

- 录制权限、取消、停止和 writer 失败不能留下无限任务或半成品；Task 3 诊断和真实录制验证。
- 空白、重复、错位或低置信度滚动帧不能静默拼成巨大错误图片；Task 4 畸形序列诊断。
- 多行 Unicode 文字和旧项目缺少新字段时必须正确布局与回读；Task 2 项目兼容诊断。
- 小图 OCR 不得扩大选区或在失败时覆盖剪贴板；Task 1 小图与空图诊断。
- Windows 源码、README 和最终报告不得把未运行代码称为已验证；Task 5/6 明确检查。

---

### Task 1: 小图 OCR 增强与失败可诊断性

**Files:**
- Modify: `Sources/SnapFlow/OCRService.swift`, `Sources/SnapFlow/CLI/ImageCommands.swift`, `Sources/SnapFlow/main.swift`
- Modify: `skills/snapflow/SKILL.md`

**Interfaces:**
- Produces: `OCRReport`、`OCRAttempt`、`OCRService.recognizeDetailed(image:) async throws -> OCRReport`；保留 `recognize(image:) async throws -> String`。
- CLI `ocr` 保留 `text/characters/path`，增加 `originalWidth/originalHeight/attempts/selectedStrategy`。

- [ ] 新增 `--ocr-small-smoke`，生成正常中文、英文、低对比、极小与空图探针；断言报告包含尝试记录、正常文本正确、空图安全失败。
- [ ] 运行诊断和真实探针，记录增强前失败或缺少诊断字段的 RED 结果。
- [ ] 实现原图→高质量放大→灰度/对比度增强的有限尝试；小图最多 4 倍且不超过现有图片像素上限。
- [ ] 对小图/低置信度候选比较关闭语言纠正的识别结果，按覆盖率与置信度选择；不改用户选区。
- [ ] 无文字提示包含完整文字与边缘留白要求；保持退出码 7 与剪贴板不变。
- [ ] 重跑探针、诊断和 `swift build`，确认正常图片不退化。

### Task 2: 多行文字与字体布局

**Files:**
- Create: `Sources/SnapFlow/TextLayout.swift`
- Modify: `Sources/SnapFlow/Models.swift`, `CaptureRenderer.swift`, `EditorWindow.swift`, `ProjectDocument.swift`
- Modify: `Sources/SnapFlow/CLI/EditOperations.swift`, `Sources/SnapFlow/main.swift`

**Interfaces:**
- Annotation 新增可选 `textWidth/fontName/isBold`，缺省解码保持旧行为。
- Produces: `TextLayout.font(for:)`、`TextLayout.bounds(for:)`、`TextLayout.draw(_:color:)`，供命中与渲染共用。
- JSON text 操作增加 `textWidth/fontName/bold`。

- [ ] 新增 `--text-smoke`，断言多行高度、窄/宽文本框差异、字体字段项目回读以及旧 JSON 缺字段解码。
- [ ] 先运行确认 RED，再用 NSAttributedString 的真实布局替换字符数估算。
- [ ] 将单行 TextField 改为多行 TextEditor，加入字号、粗体、字体风格和换行宽度控件。
- [ ] 校验宽度、字体名长度、字号与像素上限；CLI 和 UI 使用同一字段。
- [ ] 运行诊断、真实编辑/导出/回读和完整构建。

### Task 3: 录屏、MP4 与 GIF

**Files:**
- Create: `Sources/SnapFlow/Media/GIFEncoder.swift`, `ScreenRecorder.swift`, `RecordingWindowController.swift`, `Sources/SnapFlow/CLI/RecordingCommands.swift`
- Modify: `Package.swift`, `AppDelegate.swift`, `Sources/SnapFlow/CLI/AgentCLI.swift`, `CLIError.swift`, `main.swift`

**Interfaces:**
- Produces: `GIFEncoder.encode(frames:to:loopCount:) throws`。
- Produces: `ScreenRecorder.start(displayID:format:fps:maxWidth:outputURL:) async throws`、`stop() async throws -> RecordingDescriptor`、`cancel() async`。
- CLI: `record --mode fullscreen --display <id> --duration <1...120> --output <mp4|gif> [--fps 1...30 --width 160...1920] [--overwrite] --json`。

- [ ] 新增 `--gif-smoke`，用 6 个已知帧断言 GIF 帧数、循环和尺寸；先观察 RED。
- [ ] 实现 ImageIO GIF 编码，验证空帧、重复时间戳、非法参数与原子发布。
- [ ] 用 SCStream + AVAssetWriter 录制临时 MP4，首帧启动时间轴，串行写入并处理背压。
- [ ] stop 完成后按帧率和宽度抽取 MP4 帧生成 GIF；失败保留源视频，取消不发布输出。
- [ ] 增加 App 录制菜单、计时/停止/取消面板和 CLI 固定时长录制；所有路径检查权限、120 秒上限与覆盖规则。
- [ ] 用真实 1–2 秒录制和 ffprobe 验证 MP4/GIF 可解码、多帧、尺寸、时长与 JSON。

### Task 4: 固定选区滚动截图与拼接

**Files:**
- Create: `Sources/SnapFlow/Scrolling/ScrollStitcher.swift`, `ScrollCaptureController.swift`
- Modify: `CaptureService.swift`, `Models.swift`, `AppDelegate.swift`, `main.swift`

**Interfaces:**
- CaptureResult 增加可选 `region/displayID`，原调用保持兼容。
- Produces: `ScrollStitcher.append(_:) throws -> ScrollStitchUpdate`、`render() throws -> NSImage`。
- Controller 提供 `begin/captureNext/finish/cancel`；自动滚动只能由用户显式开启。

- [ ] 新增 `--scroll-smoke`，使用已知重叠彩色图验证精确输出高度；重复帧、宽度不一致和模糊匹配必须安全处理。
- [ ] 先运行 RED，再实现等宽校验、有限重叠搜索、重复/底边检测和 32768 像素输出上限。
- [ ] 首次交互选区返回 region/displayID；后续复用同一区域，不污染 App 主 CaptureService 回调。
- [ ] 浮动面板提供下一屏、自动滚动开关、完成和取消；最多 60 屏或 120 秒，无 AX 权限时保持手动。
- [ ] 最终长图单独进入历史与编辑器；失败保留可恢复的当前结果。
- [ ] 用真实滚动文档完成手动拼接，检查内容顺序、接缝和取消路径。

### Task 5: Windows 原生里程碑源码

**Files:**
- Create: `windows/SnapFlow.Windows/SnapFlow.Windows.csproj`, `Program.cs`, `CaptureService.cs`, `AgentCLI.cs`, `RegionSelectionForm.cs`, `AnnotationEditorForm.cs`, `build.ps1`, `README.md`

**Interfaces:**
- .NET 8 WinForms，Windows 10 19041+；基础 JSON 字段与 macOS doctor/windows/capture 对齐。

- [ ] 先记录本机 `dotnet` 不存在，Windows 构建测试状态为 BLOCKED，不伪造运行结果。
- [ ] 实现全屏/窗口/区域捕获、文字和箭头、PNG/JPEG、本地历史与基础 CLI。
- [ ] 默认拒绝覆盖、限制输入尺寸，不上传，不声称 OCR、录屏/GIF 或全功能平齐。
- [ ] 构建脚本只面向真实 Windows PowerShell；静态检查项目/XML/JSON 与文件清单。
- [ ] README 明确列出“源码已提供，构建与运行未验证”和真实 Windows 验收步骤。

### Task 6: 文档、真实验收与独立审查

**Files:**
- Modify: `README.md`, `skills/snapflow/SKILL.md`, `Resources/BETA-README.txt`（只描述开发分支，不改公开 Release 宣称）。

- [ ] 更新开发分支能力、命令和未验证边界；公开 beta 仍指向现有 Release，不伪造新下载包。
- [ ] 跑全部旧/新诊断、debug/release、codesign、CLI 与 Skill 校验。
- [ ] 真实执行小图 OCR、多行文字、录屏 GIF、滚动长图与取消/覆盖错误。
- [ ] 清理临时文件并检查 git 状态；不提交或推送。
- [ ] 独立 reviewer 检查完整工作树；Critical/Important 做一次修复与全量复验，Minor 记录延后。
