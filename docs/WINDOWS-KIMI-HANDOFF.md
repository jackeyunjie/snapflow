# SnapFlow Windows Kimi Code 交接与实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在真实 Windows 上验收 SnapFlow，修复基础截图问题，再按用户价值逐步实现 OCR、滚动截图和录屏/GIF，不把 macOS 编译结果当成 Windows 可用证据。

**Architecture:** Windows 是独立 .NET 8 WinForms 客户端，与 macOS Swift 代码共享命令语义和 JSON 契约，不强行共享 UI 或系统 API。先验收现有里程碑，再做小步升级；每阶段都必须留下真实 Windows 证据。

**Tech Stack:** Windows 10 19041+ x64、.NET 8 SDK、WinForms、Win32、System.Drawing、PowerShell 5.1+。

**Spec:** `windows/SnapFlow.Windows/README.md`、`docs/superpowers/specs/2026-12-06-capture-upgrade-design.md`、`docs/superpowers/specs/2026-12-20-windows-capture-communication-upgrade-design.md`、`docs/superpowers/plans/2026-12-20-windows-capture-communication-upgrade.md`。

更新日期：2026-12-20。

## 1. 当前真实状态

已在真实 **Windows 10.0.22631.6199**、**.NET SDK 8.0.205** 下完成：

- GUI 和独立控制台 CLI 编译，均为 0 警告、0 错误；win-x64 自包含发布成功。
- `build.ps1` 增加 UTF-8 BOM，PowerShell 5.1 中文脚本解析失败已按同一命令 RED→GREEN 复验。
- `doctor`、窗口枚举、全屏/窗口/区域截图、覆盖保护、JSON stdout/stderr 和退出码验收。
- GUI 三种截图、区域取消、两行中文、箭头、撤销、PNG/JPEG 导出、本地历史、150% DPI、最小化与完全遮挡窗口验收。
- 本机 `Windows.Media.Ocr`：正常中英文、小图 2 倍放大、真实标注截图、空白退出码 7、缺失/损坏/超限输入错误均已实测。

发布目录：`windows/SnapFlow.Windows/artifacts/win-x64/`；验收输出：`windows/SnapFlow.Windows/artifacts/acceptance/`。

**当前只覆盖一台物理显示器和 150% DPI。多显示器、有效负坐标显示器布局、更多 OCR 语言环境及真实微信失败用户名原图仍未验证；不得称为“Windows 全功能平齐”。** 未上传公开安装包，未签名，也未 commit/push。

macOS 的 `table-export` 仍只有 macOS 实现，不能移植为 Windows 能力声明。

## 2. 在 Windows 的 Kimi Code 中打开哪里

### 使用本交接源码包（推荐）

当前最新代码位于 Mac 本机 `feature/capture-upgrade`，且有未提交修改；远程 GitHub 没有该分支。**不要直接 clone 公共仓库来代替交接包，否则只能得到旧代码。**

1. 将 `dist/SnapFlow-Source-Handoff-20261206.zip` 复制到 Windows。
2. 解压到 `D:\work\snapflow`。
3. 在 Kimi Code 中选择 **Open Folder / 打开文件夹**：`D:\work\snapflow`。
4. 先打开本文件：`docs/WINDOWS-KIMI-HANDOFF.md`。
5. Windows 源码位于：`windows/SnapFlow.Windows/`。

路径约定：今后 Windows Kimi Code 交接统一使用 `D:\work\snapflow`，除非用户另行指定；不要在 C 盘另建第二份工作副本。

原始交接包不包含 `.git`、`.build`、`dist`、`Artifacts`、`.tools` 或本机凭据。当前 `bin/`、`obj/`、`artifacts/` 等产物是在 Windows 本机后续生成的，不应误当作原始源码档案。

### 目录约定

- Kimi Code 工作区根目录：`D:\work\snapflow`
- PowerShell 构建目录：`D:\work\snapflow\windows\SnapFlow.Windows`
- 发布输出：`D:\work\snapflow\windows\SnapFlow.Windows\artifacts\win-x64`
- 测试输出：`D:\work\snapflow\windows\SnapFlow.Windows\artifacts\acceptance`

所有文档中的仓库相对命令，默认从 `windows/SnapFlow.Windows` 执行，除非另有说明。

## 3. 先读这些文件

- `windows/SnapFlow.Windows/README.md`：当前能力、CLI 和验收边界。
- `windows/SnapFlow.Windows/SnapFlow.Windows.csproj`：GUI 目标与依赖。
- `windows/SnapFlow.Windows/SnapFlow.Windows.Cli.csproj`：独立控制台目标。
- `windows/SnapFlow.Windows/Program.cs`：GUI 主流程。
- `windows/SnapFlow.Windows/AgentCLI.cs`：JSON CLI 参数、输出和错误码。
- `windows/SnapFlow.Windows/CaptureService.cs`：截图与窗口逻辑。
- `windows/SnapFlow.Windows/AnnotationEditorForm.cs`：中文文字、箭头和导出。
- `windows/SnapFlow.Windows/RegionSelectionForm.cs`：区域选择与多显示器。
- `windows/SnapFlow.Windows/build.ps1`：自包含发布脚本。
- 仓库根目录 `AGENTS.md`：工作纪律，尤其是不经用户同意不得 commit/push。

如果修改任何文档已描述的行为，必须同步修改对应文档；不要保留过时的“未包含”或“已验证”声明。

## 4. 环境与构建

安装 **.NET 8 SDK**，不是只装 Runtime。不要以 .NET 9/10 代替本基线。

```powershell
cd D:\work\snapflow\windows\SnapFlow.Windows
dotnet --list-sdks
dotnet build .\SnapFlow.Windows.csproj
dotnet build .\SnapFlow.Windows.Cli.csproj
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

预期：两个项目均 0 警告、0 错误，生成完整 `artifacts\win-x64`。该目录必须整体使用，不能只复制 exe。

`build.ps1` 不自动清空发布目录。反复构建后应检查文件时间戳；交付前使用新目录或确认旧文件没有混入。不要为清理而删除不明确的目录。

## 5. 第一阶段：真实 Windows 基线验收（本轮已完成）

本阶段已于 2026-12-06 在真实 Windows 上完成，实际证据保存在 `windows/SnapFlow.Windows/artifacts/acceptance/`。以下命令保留用于后续改动后的复验；第二台物理显示器仍未覆盖。

```powershell
cd D:\work\snapflow\windows\SnapFlow.Windows\artifacts\win-x64
.\SnapFlow.Windows.Cli.exe doctor --json
.\SnapFlow.Windows.Cli.exe windows list --json
.\SnapFlow.Windows.Cli.exe capture --mode fullscreen --display 0 --output .\screen.png --json
.\SnapFlow.Windows.Cli.exe capture --mode area --rect 100,100,800,600 --output .\area.png --json
.\SnapFlow.Windows.Cli.exe history --json
Start-Process .\SnapFlow.Windows.exe
```

窗口截图使用 `windows list` 返回的真实 `windowID`：

```powershell
.\SnapFlow.Windows.Cli.exe capture --mode window --window-id <真实ID> --output .\window.png --json
```

覆盖保护：再次输出到同一个 `area.png`，第二次必须拒绝替换且 `$LASTEXITCODE` 为 6；原文件哈希必须保持不变。

GUI 必测：

- 全屏、窗口和区域截图；取消区域选择不写文件。
- 两行中文文字、箭头、撤销；导出 PNG/JPEG 并重新打开目验。
- GUI 截图进入历史；CLI 截图不额外写 GUI 历史。
- 主屏/副屏、DPI 缩放、负坐标、遮挡窗口和最小化窗口。
- 非法矩形、错误窗口 ID、不可写目录均安全失败，不出现无 JSON 的进程崩溃。

若失败，先保留完整错误、调用参数和系统环境，修复后重跑同一失败用例。不要靠静态阅读标记通过。

## 6. 当前实现边界

- 已有：全屏/窗口/区域截图、多行文字、箭头、撤销、PNG/JPEG、图片/文件复制、GUI 与本机 OCR、滚动截图、MP4/GIF、统一媒体历史和 JSON CLI。
- 当前版本：`0.3.0-preview.1`。旧 `record --duration` 保持 1–120 秒；新增分钟级分段 MP4，已实测 30 分钟。MP4 支持系统声音、麦克风、系统声音+麦克风或静音，GUI 默认系统声音，CLI 默认 `--audio none`；GIF 无声。
- 没有：`.snapflow` 项目编辑、云同步、安装器、自动更新、代码签名。
- `table-export` 目前只有 macOS 实现，Windows 不得通过 `doctor.capabilities` 或文档宣称支持。
- CLI 与 GUI 是不同进程入口：GUI 为 `SnapFlow.Windows.exe`，控制台为 `SnapFlow.Windows.Cli.exe`。PowerShell 调用 CLI 必须同步等待并保留 stdout/stderr 与退出码。

## 7. 第二阶段：本机 OCR（本轮已完成）

本阶段已于 2026-12-06 完成实现和真实样本验收。当前机器只有 `zh-Hans-CN` 识别语言，中文引擎创建成功、独立英文引擎不可用；测试中的英文由中文引擎识别。以下契约和边界继续作为后续回归基线。

建议契约：

```powershell
.\SnapFlow.Windows.Cli.exe ocr .\window.png --json
```

- 使用 Windows 自带 `Windows.Media.Ocr`，优先中文（简体）+英文；依赖本机语言包，缺失时给出明确错误，不上传图片。
- 对齐 macOS 核心字段：`path`、`text`、`characters`、`originalWidth`、`originalHeight`、`selectedStrategy`、`attempts`。
- 小图只做有限放大和对比度尝试，不扩大用户选区，不读取屏幕其他区域。
- 无文字返回退出码 7；输入错误、权限/对象不存在、识别失败和输出冲突应分别处理，不统一报“无文字”。
- 使用真实中文用户名、小字号、低对比、模糊、emoji、装饰字体和截断样本。合成测试通过不等于真实用户名问题已解决。
- 更新 `AgentCLI.cs` 的 help、Windows README 和 `doctor.capabilities`，同时保留识别边界。

实施步骤：

- [x] 先运行当前 `ocr`，记录 `USAGE_ERROR` 的 RED 结果。
- [x] 建立系统 OCR 探针，确认 Windows 语言包和位图转换真实可用。
- [x] 实现本机识别与有限小图候选，保持 JSON/退出码契约。
- [x] 用真实样本验证成功、空图、独立英文语言缺失探针和实际流释放异常；中英文语言包同时缺失的分支仍待其他环境验证。
- [x] 重跑第一阶段全部截图与 GUI 验收，避免回归。

## 8. 功能顺序与 2026-12-20 结果

### 第三阶段：滚动截图（已实现并完成单显示器走查）

- 固定选区，用户明确开始、下一屏、完成和取消；自动滚动只能由用户主动开启。
- 使用 `SendInput` 和帧拼接，设置屏数、时间、像素和内存上限。
- 重复、宽度变化、低置信度和无关画面必须安全停止，不能生成重复或错位长图。

### 第四阶段：录屏与 GIF（已实现并完成单显示器走查）

- 使用 `Windows.Graphics.Capture` 和 Media Foundation；GIF 使用应用内 GIF89a/LZW。
- 2026-12-20 真机结果：区域 640×480 与全屏 2560×1600 H.264 MP4 可解码；区域 640×480 与全屏缩放 960×600 GIF 通过多帧回读。
- 真实滚轮保存 1300×1017 长图；自动预览达到 7 屏。图片/文件复制、GUI OCR 和统一媒体历史已同步落地。
- 只在用户明确要求后录制，必须有停止和取消，取消不发布输出。
- 先 MP4，再 GIF；验证帧数、时长、尺寸、解码和覆盖保护。

### 第五阶段：飞书整表导出与分发

- 先确定 Windows 网页会话方案及 WebView2 Runtime 边界，再实现连接器；不要直接把 macOS WebKit 代码或 `table-export` 声明复制过来。
- 安装器、自动更新和签名是独立任务，未签名预览包必须明确提示，不关闭 SmartScreen。

## 9. 工作纪律与评审重点

- 不引入新依赖来代替已有系统能力；确实缺少时必须先在交接报告中说明原因和体积影响。
- 不修改 macOS Swift 代码，除非用户另行要求；Windows 与 macOS 只对齐语义，不做伪跨平台 UI。
- 不读取或上传凭据、浏览器 Cookie、无关窗口内容；测试数据只保存在本机。
- 不关闭 SmartScreen、杀毒、系统权限或安全策略。
- 不自动 commit、push、发布 Release 或代发群消息；这些操作需要用户明确同意。
- 不新增“已通过”的验收文字，除非该命令在真实 Windows 上执行并留下输出。
- 重点审查：DPI/负坐标、遮挡与最小化窗口、中文编码、stdout/stderr、取消、重复输出、异步进程退出和旧文件清理。

## 10. 每阶段交付物

- 修改后的源码与同步更新的 README/help。
- `dotnet build` 和 `build.ps1` 的真实输出。
- 真实 Windows 验收记录：系统版本、SDK、命令、退出码、图片尺寸和失败原因。
- 至少一张全屏图、一张区域图、一张窗口图和一张中文标注图；敏感内容先脱敏。
- 未验证项和下一阶段建议，不掩盖阻塞。

## 11. 可直接粘贴给 Windows Kimi Code 的下一阶段指令

```text
你在真实 Windows 上工作。工作区是 D:\work\snapflow。
先阅读 docs/WINDOWS-KIMI-HANDOFF.md 和 windows/SnapFlow.Windows/README.md。

当前 `0.2.0-preview.2` 已包含截图、中文标注、复制、GUI OCR、滚动长图、MP4/GIF 和媒体历史，并完成单显示器验收；不要把这些能力写回“未包含”。多显示器、极限场景和完成页独立按钮流程仍未完整验证。
1. 先重跑现有构建、截图、OCR、滚动和 MP4/GIF 回归，保留真实命令、退出码和输出。
2. 优先补第二台物理显示器、不同 DPI、负坐标、完成页按钮和 60 屏/120 秒/像素极限验收。
3. 修问题时使用本机 Windows SDK 头文件核对 Win32/COM IID、GUID 和 vtbl，不凭记忆修改系统互操作。
4. 不修改 macOS Swift 代码，不上传图片或读取凭据，不把 FFmpeg 变成运行依赖。
5. 更新 README/help/能力声明和真实验收记录。没有实际执行的测试不得写为通过。
6. 不自动 commit、push、发布 Release 或关闭系统安全功能。完成后报告修改文件、真实验收证据、剩余问题和下一步。
```

## 9. 0.3.0-preview.1 视频知识萃取交接

新增独立模块：IngestJobStore、FFmpeg 媒体处理、Windows/OpenAI-compatible ASR、standard/deep 知识包、图片去重分类、浏览器 CDP/WGC 窗口采集、分钟分段录制、本地 API 和文本检索。CLI 入口仍为 `SnapFlow.Windows.Cli.exe`，GUI 不接触模型密钥。

实施与验收规格：
- `docs/superpowers/specs/2026-12-20-windows-video-knowledge-extraction-design.md`
- `docs/superpowers/plans/2026-12-20-windows-video-knowledge-extraction.md`
- `.superpowers/sdd/2026-12-20-windows-video-knowledge-extraction/progress.md`

真实通过：本地中文媒体 standard/deep、可选逐字稿、图片联系表/Obsidian 索引、通用 HTML5 2× 播放、30 分钟 6 段录制、CLI/API 异步与取消、知识检索。默认本地整理器只提供抽取式证据笔记，需复核。

未通过或未覆盖：真实内容平台、云端模型、2× 本地 ASR 质量、60/120 分钟、多显示器。30 分钟 FFmpeg 解码退出 0 但有非单调 DTS 警告。浏览器使用专用短路径 profile、禁用 GPU 和 WGC CreateForWindow；不要退回显示器区域遮挡采集。
