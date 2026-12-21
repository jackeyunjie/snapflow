# SnapFlow Windows Kimi Code 交接与实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在真实 Windows 上验收 SnapFlow，修复基础截图问题，再按用户价值逐步实现 OCR、滚动截图和录屏/GIF，不把 macOS 编译结果当成 Windows 可用证据。

**Architecture:** Windows 是独立 .NET 8 WinForms 客户端，与 macOS Swift 代码共享命令语义和 JSON 契约，不强行共享 UI 或系统 API。先验收现有里程碑，再做小步升级；每阶段都必须留下真实 Windows 证据。

**Tech Stack:** Windows 10 19041+ x64、.NET 8 SDK、WinForms、Win32、System.Drawing、PowerShell 5.1+。

**Spec:** `windows/SnapFlow.Windows/README.md`、`docs/superpowers/specs/2026-12-06-capture-upgrade-design.md`、`docs/superpowers/specs/2026-12-06-structured-table-export-design.md`。

更新日期：2026-12-06；2026-12-20 补充跨平台集成基线；2026-12-21 补充 Mac CLI 5 分钟分段、GUI 录制验收与 0.3.0-beta.2 本地候选包结果。

## 0. 2026-12-20 集成前必读

- GitHub `feature/windows-capture-communication-upgrade` 已前进到 `ba2765072dcaf8bad3251e427187913a23f4bf66`，包含本文之后的 OCR、滚动、录屏/GIF、系统声音/麦克风/混音、分钟分段、本地视频知识萃取、Job 和本地 API。本文其余部分是 2026-12-06 的历史交接，不能再用它推断 Windows 只有基础截图。
- 当前统一规格为 `docs/superpowers/specs/2026-12-20-cross-platform-integration-design.md`，Mac 有声录制实施计划为 `docs/superpowers/plans/2026-12-20-macos-audio-integration.md`。本轮只修改 Mac，不宣称这些计划已在 Windows 实现或验收。
- 继续在 `D:\work\snapflow` 工作。任何 fetch、patch 或交接包应用前，先运行 `git status`、`git log -1` 并保存额外改动；不得用旧 ZIP 或直接 clone 覆盖 Windows 本机成果。没有 `.git` 时必须先做完整文件清单和哈希对比。
- 远程代码流转、commit 和 push 均需用户单独明确授权。Windows 验收仍在真实 Windows 执行，Mac 编译或静态阅读不能替代。

## 1. 当前真实状态

### 2026-12-21 Mac 候选进度（未形成发布基线）

- 音频数据通路已修正：每源串行输入、真实 PTS、独立转换器、单源前缀与缺流推进、writer 有界背压、零真实输入失败；麦克风同一控制器两轮启停已实际通过。
- 13 个录制/显示器契约用例通过。合成双段合流、原生重编码、完整读取、提交回滚与 partial 恢复通过，合流 FFmpeg 无时间戳警告。`PARTIAL_OUTPUT` 的 artifacts 在错误 envelope 顶层 `result`，旧 `error.result` 兼容保留。
- MP4 使用紧凑采集内容时间轴；timeline 的 `timeBasis=capture`，以 `firstSamplePTS`、`lastSampleEndPTS`、`gapBefore` 记录真实边界。不要把无采集墙钟间隔当作媒体内容。
- 最新一分钟真实混音已通过：60.267 秒、715 帧、AAC 60.260 秒、零丢帧，timeline 与 SHA256 一致；真实双段、partial 和末尾取消回滚也已通过。
- 按用户要求只验收 5 分钟，停止 30 分钟长测：后台任务确认 `CANCELLED`、进程已退出，完整 30 分钟成品未发布。复用停止前独立保存的首个完整 300 秒分段：300.168 秒、3562 帧、AAC 48 kHz 双声道、零丢帧/零丢 PCM 样本；SHA256 与源 timeline 一致，全片 FFmpeg 解码零警告。该证据只覆盖 CLI 系统音频分段，其他段和完整 30 分钟不验收。
- 最终候选包（ad-hoc CDHash `d2e2e540ff30a0a826af8114e76907bf75123efb`）GUI 已真实通过：移除旧绑定并把同一 `dist/SnapFlow.app` 重新登记到“录屏与系统录音”和“仅系统录音”后，真实保存面板启动录制、约 4.8 秒手动停止保存成功（644315 字节，H.264 4.767 秒/56 帧 + AAC 48 kHz 双声道，全片解码零警告）；同进程取消录制显示未生成文件且无产物；取消后再次录制约 1.9 秒保存成功（260127 字节，H.264 1.917 秒/22 帧 + AAC 48 kHz 双声道，全片解码零警告）。证据见 `.superpowers/sdd/2026-12-20-macos-audio-integration/gui-verification-state.json`。
- GUI 修复与回归：`bin/snapflow` 仅在 App 缺失或构建输入比 App 可执行文件新时构建，不再因工作树 dirty 反复重签；GUI 提前停止不再被固定 120 秒契约拒绝。分钟窗口控制器在 60 秒窗口提前停止时保留真实 `PARTIAL_OUTPUT`，最终签名包 `--segmented-early-stop-smoke`、`--recording-state-smoke`、`--audio-timestamp-smoke`、`--microphone-lifecycle-smoke` 均通过；20 项诊断中 18 项 debug 直接通过，另两项因 debug 未打包的麦克风权限门禁改由最终签名包通过，13 个契约用例与表格网页 smoke 通过。
- **`0.3.0-beta.2` 本地候选包（2026-12-21 最终冻结）：** `dist/SnapFlow-0.3.0-beta.2.dmg`（build 4，ad-hoc CDHash=`91e3e1fada873c072c11e63636ae312ea0e92e64`，DMG SHA256=`4b550d94ddd53d1afd245b568aa141edb92714f3cb753030953453dd98790835`）。`hdiutil verify`、只读挂载副本签名/`doctor`/`record --dry-run` 均通过；最终 App 直接运行 21/21 项诊断、13/13 录制契约、CLI 固定 2 秒 `system`/`microphone`/`mix` 全部通过。
- 最终包 GUI 真机补测：1 分钟窗口提前停止按钮可用，点击后保留真实 partial 目录与 timeline（2.25 秒 partial，根输出不存在，全片解码零警告）；普通 120 秒窗口保存 2.1 秒成功；取消显示零产物；取消后同进程再录 2.0 秒成功。走查同时修复：分钟停止按钮一直禁用、`AVAssetReader` 音频 PCM 校验卡 CoreAudio 队列（改为后台压缩音轨校验）、16 kHz 蓝牙 `Plus 5.0` 麦克风输入 PTS 被错误倍乘 3（修复后 `audio-timestamp-smoke` 实际收到 16000 Hz/1 声道缓冲并零丢样，CLI microphone/mix 2 秒均通过）、优化构建诊断指针崩溃。证据见 `.superpowers/sdd/2026-12-21-beta2-candidate/candidate-state.json` 与 `progress.md`。
- 仍未验证：真人讲话听感/人工听回放、设备拔出、多显示器、Windows 真机/WGC/WASAPI/Media Foundation/Windows 新功能移植、Speech/Job/知识包/浏览器采集、Apple Developer ID 签名与公证；`--scroll-real-smoke` 因原真实网页样本目录缺失未重跑。5 分钟 CLI 系统音频分段沿用同一源树的先前证据，完整 30 分钟未恢复验收。未 commit/push，未改公开 Release/公开 beta DMG；Windows 真机仍在 `D:\work\snapflow` 验收。

### 2026-12-06 历史交接构建记录

已在 macOS 上使用隔离的 **.NET SDK 8.0.428** 完成：

- GUI 和独立控制台 CLI 编译，0 警告、0 错误。
- `win-x64` 自包含发布和 ZIP/PE 文件检查。
- 预览包 `dist/SnapFlow-Windows-0.1.0-preview.zip`，SHA256：
  `6c0cb9ce136fdbd62ba31696809c8677e2507862e2968634bad95159b29c4851`。

**Mac 本机未执行任何真实 Windows 启动、截图、中文标注、CLI、DPI、多显示器或保存验收。** 上述内容只是 2026-12-06 历史交接包的构建记录；`ba27650` 分支的 Windows 真机结果以该分支的验收记录和后续回传为准，不在本轮重跑，也不因这里的旧交接文字而否定。

已有 macOS 的 `table-export` 已完成真实飞书公开表验收，但它使用系统 WebKit，不能将这一结果移植为 Windows 能力声明。

## 2. 在 Windows 的 Kimi Code 中打开哪里

### 使用本交接源码包（推荐）

当前最新代码位于 Mac 本机 `feature/capture-upgrade`，且有未提交修改；远程 GitHub 没有该分支。**不要直接 clone 公共仓库来代替交接包，否则只能得到旧代码。**

1. 将 `dist/SnapFlow-Source-Handoff-20261206.zip` 复制到 Windows。
2. 解压到 `D:\work\snapflow`。
3. 在 Kimi Code 中选择 **Open Folder / 打开文件夹**：`D:\work\snapflow`。
4. 先打开本文件：`docs/WINDOWS-KIMI-HANDOFF.md`。
5. Windows 源码位于：`windows/SnapFlow.Windows/`。

路径约定：今后 Windows Kimi Code 交接统一使用 `D:\work\snapflow`，除非用户另行指定；不要在 C 盘另建第二份工作副本。

交接包不包含 `.git`、`.build`、`dist`、`Artifacts`、`.tools`、编译输出或本机凭据。构建产物在 Windows 本机重新生成。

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

## 5. 第一阶段：真实 Windows 基线验收

先验收，不先加功能。记录系统版本、SDK、每个命令的实际输出和失败截图。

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

- 已有：全屏/窗口/区域截图、多行文字、箭头、撤销、PNG/JPEG、本地 GUI 历史、基础 JSON CLI。
- 没有：OCR、录屏/GIF、滚动截图、`.snapflow` 项目编辑、云同步、安装器、自动更新、代码签名。
- `table-export` 目前只有 macOS 实现，Windows 不得通过 `doctor.capabilities` 或文档宣称支持。
- CLI 与 GUI 是不同进程入口：GUI 为 `SnapFlow.Windows.exe`，控制台为 `SnapFlow.Windows.Cli.exe`。PowerShell 调用 CLI 必须同步等待并保留 stdout/stderr 与退出码。

## 7. 第二阶段：优先实现本机 OCR

基线通过后再做 OCR，不同时并行录屏、滚动截图和飞书导出。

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

- [ ] 先运行当前 `ocr`，记录 `USAGE_ERROR` 的 RED 结果。
- [ ] 建立系统 OCR 探针，确认 Windows 语言包和位图转换真实可用。
- [ ] 实现本机识别与有限小图候选，保持 JSON/退出码契约。
- [ ] 用真实样本验证成功、空图、语言包缺失和引擎异常。
- [ ] 重跑第一阶段全部截图与 GUI 验收，避免回归。

## 8. 后续功能顺序

### 第三阶段：滚动截图

- 固定选区，用户明确开始、下一屏、完成和取消；自动滚动只能由用户主动开启。
- 使用 `SendInput` 和帧拼接，设置屏数、时间、像素和内存上限。
- 重复、宽度变化、低置信度和无关画面必须安全停止，不能生成重复或错位长图。

### 第四阶段：录屏与 GIF

- 使用 `Windows.Graphics.Capture` 和 Media Foundation。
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

## 11. 可直接粘贴给 Windows Kimi Code 的指令

```text
你在真实 Windows 上工作。工作区是 D:\work\snapflow。
先阅读 docs/WINDOWS-KIMI-HANDOFF.md、windows/SnapFlow.Windows/README.md、两个 csproj、AgentCLI.cs、Program.cs 和 build.ps1。

当前 GUI/CLI 只在 macOS 上编译过，不能认为 Windows 已跑通。请严格按交接文档执行：
1. 先检查 .NET 8 SDK，构建 GUI 和 CLI，运行 build.ps1。
2. 在真实 Windows 上验收 doctor、windows list、全屏/窗口/区域截图、覆盖保护、GUI 中文标注、历史、取消和 DPI。
3. 先修复阻塞这些基础流程的问题，并重跑相同失败用例。不要先加录屏、滚动截图或飞书导出。
4. 基础验收通过后，只实现下一阶段的本机 OCR，使用 Windows.Media.Ocr，保持文档中的 JSON 与退出码契约。不要上传图片。
5. 每一步保留真实命令、退出码和输出；更新 README/help/能力声明。没有实际执行的测试不得写为通过。
6. 不自动 commit、push、发布 Release 或关闭系统安全功能。完成后报告修改文件、真实验收证据、剩余问题和下一步。
```

收到第二阶段结果后，再继续滚动截图、录屏/GIF 或 Windows 飞书连接器，不要一次铺开全部功能。
