# 瞬图 SnapFlow

一款 Mac 原生截图工具，目标是在静态截图工作流中对标 CleanShot X：截图之后立即复制、拖拽、标注和美化，不必先去找文件。

当前公开试用版仍为 **v0.2.0-beta.1 群内测版**，不是完整功能平替。代码仓库已公开，提供 beta DMG；正式签名和公证仍待补齐。

当前 `0.3.0-beta.1` 候选内测源码另外实现了小图 OCR 增强、多行字体编辑、录屏/GIF、滚动截图、飞书公开多维表格结构化导出，并提供 Windows 原生里程碑源码。这些开发能力尚未发布为新的公开安装包；Windows `0.3.0-preview.1` 已增加通用本地视频/浏览器播放知识萃取、standard/deep 两档、可选逐字稿、图片 OCR/去重、30 分钟分段录制、本地 API 和知识检索，同时保留滚动截图、MP4/GIF、AAC、快捷键、复制、GUI OCR 和媒体历史。多显示器、真实内容平台和 60/120 分钟仍待验证。

## 下载试用（普通用户推荐）

1. 打开 [0.2.0 Beta 1 下载页](https://github.com/jackeyunjie/snapflow/releases/tag/v0.2.0-beta.1)。
2. 下载 `SnapFlow-0.2.0-beta.1.dmg`。
3. 打开 DMG，把 SnapFlow 拖进“应用程序”，再从启动台打开。
4. 按 `⌃⌥1` 开始区域截图，按自己的意愿授权屏幕录制权限。

仅支持 **Apple Silicon Mac + macOS 14+**。这是 ad-hoc 本地签名的群内测包，尚未完成 Apple 公证；如果系统阻止打开，请不要执行安全绕过命令，把完整提示和系统版本反馈到 Issues。

## 已实现

- 菜单栏常驻；区域、当前显示器全屏、窗口截图。
- 区域冻结画面框选、八向调整、Enter 确认、Esc 取消；Retina 像素裁切；也支持空格创建、方向键移动和 `+`/`-` 调整。
- 窗口高亮、点选和取消；Tab/Shift-Tab 切换、Enter 截取；过滤 WindowManager 辅助表面。
- 截图后右下角 Quick Access：复制 PNG/文件、另存、编辑、钉图、关闭。
- 本地历史：恢复、复制、编辑、钉图；删除时移入废纸篓。
- 标注：选择、移动、删除、撤销/重做、箭头、矩形、椭圆、文字、递增序号、高亮、画笔、像素化。
- 编辑器提供原生标注列表；选中后可用方向键移动，Shift 加速。
- 美化与导出：裁切、渐变背景、留白、圆角、阴影、PNG/JPEG。
- `.snapflow` 可编辑项目，可通过 macOS 文件关联重新打开。
- Vision 本机中英文 OCR；可复制文本，或把图片和 OCR 文本同时放入剪贴板交给 AI。
- 默认快捷键：区域 `⌃⌥1`、全屏 `⌃⌥2`、窗口 `⌃⌥3`、打开剪贴板图片 `⌃⌥4`。
- 内置示例图，未授予截图权限时也能使用编辑器。

## 开发分支新增（尚未发布）

- 小图 OCR：原图、有限放大、灰度/对比度增强和关闭语言纠正的候选识别；返回 `attempts`、`selectedStrategy` 和原图尺寸，不扩大用户选区、不上传。
- 文字标注：多行输入、自动换行、字号、粗体、系统/圆体/衬线/等宽字体；预览与导出共用 Core Text 布局，旧 `.snapflow` 项目继续可读。
- 屏幕录制：菜单中录制当前显示器，输出 MP4 或 GIF，显示计时、停止和取消；不含音频，最长 120 秒，GIF 1–30 fps、宽度 160–1920。取消不发布输出，GIF 转换失败时保留 MP4。
- 滚动截图：固定选区，默认手动“下一屏”，自动滚动必须由用户主动开启；最多 60 屏或 120 秒。像素分块匹配置信度不足时安全停止，已有内容仍可完成，不把中间帧写入历史。
- 飞书公开整表导出：系统 WebKit 使用独立非持久会话，不读取已有浏览器 Cookie；按视图可见列和原始顺序输出 `table.png`、`table.csv`、`table.json` 与原始附件。首版只支持公开 Base view 分享链接，不支持私有文档或通用网站。
- Windows：`windows/SnapFlow.Windows/` 提供 .NET 8 WinForms 的截图、文字/箭头、滚动长图、MP4/GIF、视频知识萃取、本地 API、复制、GUI OCR、媒体历史和 JSON CLI。`0.3.0-preview.1` 已在真实 Windows 10.0.22631、.NET SDK 8.0.205 下完成编译和单显示器 150% DPI 验收；未上传公开安装包。

## 明确未包含

公开 `0.2.0-beta.1` 不包含上述开发分支新增能力。开发分支仍未包含视频编辑、云分享、团队协作、账号系统和自动更新；Apple 正式签名、公证、Windows 多显示器与更多硬件验收仍待完成。`Resources/BETA-README.txt` 随候选包更新，公开 Release 的旧版说明保持原样。

## 构建

要求 macOS 14+ 与 Swift 命令行工具，不需要完整 Xcode，无第三方依赖。

```bash
git clone https://github.com/jackeyunjie/snapflow.git
cd snapflow
swift build
./scripts/build-app.sh release
open dist/SnapFlow.app
```

构建脚本会生成图标、组装 `.app`，并做 **ad-hoc 本地签名**。这不是 Apple Developer 签名和公证；分享给别人前仍需补齐正式分发流程。

重新制作同样的 beta DMG：

```bash
./scripts/package-beta.sh
```

## Agent 调用（本地开发版）

自 `v0.2.0-beta.1` 起提供可组合的 JSON CLI。仓库内的 `bin/snapflow` 面向开发和 Agent 调用；DMG 不安装全局命令，也不修改 PATH。暂不提供 MCP 服务。

```bash
./scripts/build-app.sh release
./bin/snapflow doctor --json
./bin/snapflow windows list --json
./bin/snapflow capture --mode window --window-id <实际ID> --output ./window.png --json
./bin/snapflow record --mode fullscreen --display <实际显示器ID> --duration 5 --output ./demo.mp4 --json
./bin/snapflow record --mode fullscreen --display <实际显示器ID> --duration 5 --fps 8 --width 640 --output ./demo.gif --json
./bin/snapflow ocr ./window.png --json
./bin/snapflow edit ./window.png --operations ./operations.json --output ./edited.png --json
./bin/snapflow history --json
./bin/snapflow table-export "https://my.feishu.cn/share/base/view/<shareToken>" --output ./feishu-table --dry-run --json
./bin/snapflow table-export "https://my.feishu.cn/share/base/view/<shareToken>" --output ./feishu-table --json
```

- `bin/snapflow` 可从任意当前目录调用；缺少构建产物时会自动构建，日志写 stderr。
- 成功结果写 stdout，错误 JSON 写 stderr；退出码 0–7 分别表达成功、输入、权限、对象不存在、捕获/编码、输出已存在和 OCR 无文字。
- `--dry-run` 只验证执行计划，不截图、录屏或写文件；默认拒绝覆盖，只有明确指定 `--overwrite` 才替换输出。`table-export` 例外：输出必须是全新目录，首版不支持 `--overwrite`，dry-run 不访问网络。
- `table-export` 仅在用户明确要求时访问给定公开链接，输出完整 PNG、CSV、JSON 和附件；任一记录或附件失败都不发布目录。飞书页面内部接口可能变化，连接器失败时应返回错误而不是空白结果。
- `record` 仅在用户明确要求后启动，时长 1–120 秒，输出 `.mp4` 或 `.gif`；帧率 1–30、GIF 宽度 160–1920，默认 12 fps 与 960 像素。录制不含音频，不提供后台或无限时长模式。
- 滚动截图从 App 菜单“滚动截图…”明确启动，由用户控制选区、滚动与完成；CLI 不提供滚动或自动滚屏命令。
- CLI 不自动请求权限、不启动菜单栏或热键、不修改剪贴板；缺权限时返回 `PERMISSION_REQUIRED`，由用户打开 App 授权。
- 编辑操作支持样式、箭头、矩形、椭圆、文字、序号、高亮、画笔、像素化和裁切；坐标为图像像素、顶部原点。

给 Agent 的操作流程和五个示例见 `skills/snapflow/SKILL.md`。该 Skill 只使用仓库内 CLI，不上传、不删除、不发消息、不做后台监控；整表导出只访问用户明确给出的公开链接。

## 使用

1. 从欢迎页点“开始区域截图”，或按 `⌃⌥1`。
2. macOS 请求屏幕录制权限时，按自己的意愿授权。截图只在本机处理。
3. 截图完成后，右下角悬浮卡可以直接复制、另存、编辑或钉图。
4. 在 Quick Access 的“更多”菜单中可做 OCR 或“复制给 AI”。
5. 编辑器中的像素化会进入最终导出像素，但仍建议分享前人工检查敏感信息。

开发源码还可从菜单栏选择“录制当前显示器…”：先选 MP4/GIF、帧率和输出位置，再明确开始、停止或取消。选择“滚动截图…”后固定选区，手动滚动并点击“下一屏”，最后“完成长图”；自动滚动只有主动勾选才会启用。上述入口不在公开 beta.1 安装包中。

权限被拒绝时，可以从菜单栏进入“屏幕录制权限设置…”，或先打开示例图。若系统权限状态发生变化，按 macOS 提示重启应用。

## 可重复诊断

所有诊断都可用 `SNAPFLOW_HOME` 把历史数据隔离到项目目录，避免污染真实图库。

```bash
# 渲染示例
.build/debug/SnapFlow --render-sample Artifacts/render-sample.png

# 真实 ScreenCaptureKit 调用
.build/debug/SnapFlow --capture-fullscreen Artifacts/fullscreen.png
.build/debug/SnapFlow --capture-area Artifacts/area.png
.build/debug/SnapFlow --capture-window Artifacts/window.png
.build/debug/SnapFlow --list-windows

# 项目回读、Vision OCR、文字、媒体与安全诊断
.build/debug/SnapFlow --project-smoke
.build/debug/SnapFlow --ocr-sample
.build/debug/SnapFlow --ocr-small-smoke
.build/debug/SnapFlow --text-smoke
.build/debug/SnapFlow --gif-smoke
.build/debug/SnapFlow --recording-writer-smoke
.build/debug/SnapFlow --scroll-smoke
.build/debug/SnapFlow --diagnostic-error-smoke
.build/debug/SnapFlow --table-export-smoke
.build/debug/SnapFlow --table-export-web-smoke
.build/debug/SnapFlow --safety-smoke
.build/debug/SnapFlow --keyboard-smoke

# 真实显示器启动后取消与生命周期；需要已构建并签名的 App 与屏幕录制权限
dist/SnapFlow.app/Contents/MacOS/SnapFlow --recording-cancel-smoke
dist/SnapFlow.app/Contents/MacOS/SnapFlow --recording-state-smoke

# 界面诊断
SNAPFLOW_HOME="$PWD/Artifacts/ui-output" .build/debug/SnapFlow --quick-access-sample
SNAPFLOW_HOME="$PWD/Artifacts/ui-output" .build/debug/SnapFlow --history-sample
SNAPFLOW_HOME="$PWD/Artifacts/ui-output" .build/debug/SnapFlow --editor-sample
SNAPFLOW_HOME="$PWD/Artifacts/ui-output" .build/debug/SnapFlow --recording-sample
SNAPFLOW_HOME="$PWD/Artifacts/ui-output" .build/debug/SnapFlow --scroll-sample
```

`--capture-window-id <SCWindow ID> <output.png>` 可绕开点选层，单独验证指定窗口捕获。

## 本机验收记录（2026-12-02）

- debug/release 构建与 `.app` 本地签名验证通过。
- 真实全屏截图输出 3840×2160。
- 真实区域框选输出 1013×1125，内容、裁切位置和 Retina 比例正确。
- 窗口点选选中 Qoder 并输出 2880×1800；修复了整屏背景窗口抢先命中的问题。
- Esc 取消会正常退出且不生成文件。
- Quick Access 的复制、另存、钉图均已真实点击确认；历史可从磁盘恢复。
- 编辑器中实际绘制箭头、输入中文、撤销/重做、设置 80px 留白并完成裁切。
- 通过保存面板生成 `.snapflow`、`ui-export.png` 和 `ui-export.jpg`；两种图片均目验为 1200×760。
- 通过 `open -a SnapFlow.app ui-project.snapflow` 成功重新打开可编辑项目。
- Vision 实际识别出示例中的中英文，包括 `订单号 SF-20261202`；剪贴板同时包含 OCR 文本和 PNG/TIFF 图片类型。
- 全局热键 `⌃⌥2` 已触发真实截图并显示 Quick Access。
- 审查后修复并复验：同路径另存不再删除源文件；畸形项目会被拒绝；本应用窗口不会进入新截图；快速重复区域截图只保留一个选择层；控制器关闭后释放；撤销位图有 256 MiB 预算；热键失败会明确提示；权限弹窗提供设置、重试和示例入口。
- `--safety-smoke` 在旧同路径实现上实际失败，修复后通过；畸形项目校验同时通过。

### 尚未完成或尚未验证

- 外部应用拖放：已确认 `onDrag` 与原生拖拽会话会启动，但自动验收未证明落到 Finder 后生成文件；因此不把这一项标为通过。
- 多显示器窗口选择目前只做了坐标实现，未在第二台物理显示器上实测。
- 没有模拟“用户拒绝屏幕录制权限”的系统状态；恢复入口已接入，但拒绝分支尚未实测。
- 未做压力测试和完整辅助功能审计；群内测使用 ad-hoc 本地签名，尚未完成 Apple 正式签名和公证。

## 开发分支验收（2026-12-06）

- 小图 OCR 的 8 组合成用户名样本均识别成功，增强路径和空图错误可回读；真实微信用户名失败的唯一根因仍未确定，需要用户失败原图，不能简单归因于“框太小”。
- 真实编辑器输入两行中文并切换粗体成功；Core Text 的上下行顺序由像素回归检查验证，字体字段和旧项目兼容经导出/回读验证。
- 真实 2 秒录制得到 H.264 MP4（1920×1080、13 帧、约 2.17 秒）和 GIF（320×180、13 帧、约 2.21 秒）；`ffprobe` 可解码，GIF 帧序列已目验。真实启动后取消没有发布输出。
- 两张真实滚动网页帧以 760 像素重叠拼为 1040×2360 长图，行序和接缝已目验；重复文本、小重叠、宽度变化、无关画面与高度上限均有诊断。控制器取消及历史保存已观察；受外部人工输入影响，不把本轮称为完整自动 GUI 验收。
- 独立审查后补充验证了准备阶段取消、成功后再次录制、异步流失败快速返回、失败后恢复、GIF 明确覆盖和 OCR 失败 JSON；旧流回调与新会话隔离。Windows 控制台 CLI 与 GUI 已完成独立真机验收，详见下方 2026-12-20 补验。
- `dist/SnapFlow-0.3.0-beta.1.dmg` 已通过 hdiutil 与 SHA256 校验；挂载副本为 `0.3.0-beta.1`（build 3），ad-hoc 签名、`doctor --json` 和 `record --dry-run --json` 均通过。
- 打包后的 `.app` 已将用户给出的飞书公开片单墙导出到 `Artifacts/feishu-table-export-20261206/`：43 行、15 个可见列、43 个链接、43 张附件，CSV 回读 44 行（含表头），PNG 为 1423×12535；首尾行、最右列和附件已目验。
- Windows 已在真实 Windows 上完成下述补验，不再只有 macOS 编译结果。

### Windows 真机补验（2026-12-06）

- Windows 10.0.22631.6199、.NET SDK 8.0.205 下 GUI/CLI 均为 0 警告、0 错误，win-x64 自包含发布成功；`build.ps1` 的 UTF-8 BOM 修复已通过 PowerShell 5.1 同一失败命令复验。
- 全屏 2560×1600、区域 800×600、窗口 2582×1537 均已解码、SHA256 核对并目验；覆盖拒绝保持原文件不变，dry-run 不写文件。
- GUI 已验证三种截图、区域取消、两行中文文字、箭头、撤销、PNG/JPEG 导出和历史重开；最小化安全失败，完全遮挡窗口通过 PrintWindow 截取成功。
- 当前系统为单显示器 150% DPI，已确认输出物理像素正确；第二台物理显示器、有效负坐标显示器布局和更多硬件仍未验证。
- Windows 本机 OCR 已验证正常中英文、小图 2 倍放大、真实标注截图、空白退出码 7、缺失/损坏/超限输入错误。独立英文语言包未安装，测试中的英文由中文引擎识别。
- 本轮没有修改公开 Release、上传安装包、commit 或 push。正式签名、多显示器、真实微信失败用户名原图和更多 OCR 语言环境仍未完成。

### Windows 0.2.0-preview.2 补验（2026-12-20）

- 新增统一选区、可配置全局快捷键、图片/文件复制、编辑器 OCR、滚动实时预览、MP4/GIF 和统一媒体历史。
- 真实滚轮保存 1300×1017 长图；自动预览达到 7 屏。纯文本自动滚动连续接受 28 屏后在底部低置信度处安全停止。
- 区域 640×480 与全屏 2560×1600 MP4 均为可解码 H.264；区域 640×480 与全屏缩放 960×600 GIF 均通过 ffprobe 和 System.Drawing 多帧回读。
- 图片复制、FileDrop 实际粘贴、OCR 空白分支、GUI 停止/取消和统一 image/mp4/gif 历史已走查。多显示器、极限时长/像素、更多硬件和完成页独立按钮流程仍待补验。

## 结构

- `CaptureService` / 选择窗口：系统截图与几何转换。
- `CaptureStore`：本地文件、历史、复制与另存。
- `QuickAccessController`：截图后的即时动作。
- `CaptureDocument` / `CaptureRenderer`：编辑状态与统一预览/导出。
- `AnnotationCanvas` / `EditorWindow`：画布和编辑器。
- `ProjectDocument`：可编辑项目格式。
- `OCRService`：本机 Vision 识别、有限增强尝试与安全剪贴板写入。
- `TextLayout`：预览、命中与导出共用的多行 Core Text 布局。
- `ScreenRecorder` / `VideoFrameWriter` / `GIFEncoder`：有边界的本机 MP4/GIF 录制、时间轴和编码。
- `ScrollCaptureController` / `ScrollStitcher`：固定选区、手动/显式自动滚动、空间分块拼接与安全拒绝。
- `WebTableExporter` / `TableExportOutput` / `Resources/FeishuPublicTable.js`：独立公开网页会话、结构化记录与附件提取、整表快照及安全目录发布。
- `windows/SnapFlow.Windows/`：独立 .NET 8 WinForms `0.3.0-preview.1`，已在真实 Windows 完成截图、滚动长图、MP4/GIF、视频知识萃取、30 分钟分段录制、本地 API、复制、OCR 和媒体历史的单显示器验收。
- `AppDelegate` / `HotKeyService`：菜单栏、文件关联、快捷键和权限恢复。

设计见 `docs/superpowers/specs/2026-12-02-snapflow-v01-design.md`；实施计划见 `docs/superpowers/plans/2026-12-02-snapflow-v01.md`。本轮升级设计与计划见 `docs/superpowers/specs/2026-12-06-capture-upgrade-design.md`、`docs/superpowers/plans/2026-12-06-capture-upgrade.md`。
