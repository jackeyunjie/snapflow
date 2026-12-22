# 瞬图 SnapFlow

一款 Mac 原生截图工具，目标是在静态截图工作流中对标 CleanShot X：截图之后立即复制、拖拽、标注和美化，不必先去找文件。

当前公开试用版为 **`v0.3.0-beta.5` 内测版**（Pre-release），不是完整功能平替。代码仓库公开，提供 Mac beta DMG；Apple Developer ID 正式签名和公证仍待补齐。

`0.3.0-beta.5` 在 `0.3.0-beta.4` 基础上新增「剪贴板表格一键出分带图」：不改写剪贴板、不依赖屏幕录制权限，按 `⌃⌥5` 即可把剪贴板表格渲染为分带可读图，并提供 `table-shot` Agent CLI 子命令。`0.3.0-beta.4` 包含飞书风格框选标注工具条（✓ 鼠标确认）、新设计的应用图标与可切换的 Dock 图标、小图 OCR 增强、多行字体编辑、有声/无声录屏、取消与再次录制、分钟窗口提前停止保留 partial、滚动截图、飞书公开多维表格结构化导出，并提供 Windows 原生里程碑源码。`0.3.0-beta.1` 开发分支的能力与证据作为历史记录保留。Windows 分支的真机结果仍以其自身验收记录为准。

## 下载试用（普通用户推荐）

**Mac（Apple Silicon，macOS 14+）**

1. 打开 [0.3.0 Beta 5 下载页](https://github.com/jackeyunjie/snapflow/releases/tag/v0.3.0-beta.5)。
2. 下载 `SnapFlow-0.3.0-beta.5.dmg`（可选下载 `.sha256` 用 `shasum -a 256 -c` 核对完整性）。
3. 打开 DMG，把 SnapFlow 拖进“应用程序”文件夹，然后从“应用程序”或“启动台”启动。
4. 首次启动若提示“无法验证开发者”：在“应用程序”里右键 SnapFlow 选“打开”，在弹窗中再点“打开”（这是 macOS 内置的未公证应用确认方式，无需执行任何终端命令）。
5. 按 `⌃⌥1` 框选区域，按自己的意愿允许“屏幕录制”权限；框选后可直接用下方工具条标注，再点蓝色「✓ 完成」。

**Windows（预览版，独立分支构建）**

- 见 [Windows 0.1.0 Preview 下载页](https://github.com/jackeyunjie/snapflow/releases/tag/v0.1.0-windows-preview)。Windows 预览版与 Mac `0.3.0-beta.5` 版本节奏独立，功能暂不含本版 Mac 的剪贴板表格分带图等新能力，以各 Release 说明为准。

内测包采用 ad-hoc 本地签名，尚未完成 Apple 公证。如果遇到其他安全拦截提示或权限异常，请把完整提示截图和 macOS 版本发到 Issues。

## 已实现

- 标准 macOS App 形态：默认同时显示菜单栏图标与程序坞（Dock）图标，支持 `⌘Tab` 切换与标准 `⌘Q` / 编辑快捷键；菜单栏「在程序坞显示图标」可随时切回纯菜单栏常驻。配有新设计的极光玻璃取景框应用图标；区域、当前显示器全屏、窗口截图。
- 区域冻结画面框选、八向调整，选区下方提供飞书风格悬浮工具条：移动选区、矩形、椭圆、箭头、画笔、马赛克、文字、序号图标工具（含悬停提示），可直接在选区内标注并按 Retina 像素合成进截图；右侧「✕ 取消」和蓝色「✓ 完成」按钮鼠标可点（保留 Enter 确认、Esc 取消、`Delete`/`⌘Z` 撤销上一笔标注）；也支持空格创建、方向键移动和 `+`/`-` 调整。
- 窗口高亮、点选和取消；Tab/Shift-Tab 切换、Enter 截取；过滤 WindowManager 辅助表面。
- 截图后右下角 Quick Access：复制 PNG/文件、另存、编辑、钉图、关闭。
- 本地历史：恢复、复制、编辑、钉图；删除时移入废纸篓。
- 标注：选择、移动、删除、撤销/重做、箭头、矩形、椭圆、文字、递增序号、高亮、画笔、像素化。
- 编辑器提供原生标注列表；选中后可用方向键移动，Shift 加速。
- 美化与导出：裁切、渐变背景、留白、圆角、阴影、PNG/JPEG。
- `.snapflow` 可编辑项目，可通过 macOS 文件关联重新打开。
- Vision 本机中英文 OCR；可复制文本，或把图片和 OCR 文本同时放入剪贴板交给 AI。
- 默认快捷键：区域 `⌃⌥1`、全屏 `⌃⌥2`、窗口 `⌃⌥3`、打开剪贴板图片 `⌃⌥4`、剪贴板表格出分带图 `⌃⌥5`。
- 剪贴板表格一键出图（`0.3.0-beta.5` 起）：按 `⌃⌥5` 或菜单栏「剪贴板表格出分带图」把剪贴板表格渲染成横向分带长图，每个分带自动重复第 1 列作为锚点列；菜单栏「剪贴板表格出整宽图」输出完整一张原宽图。支持网页/飞书/Excel 表格复制的 HTML `<table>`（跳过隐藏表格、隐藏行列与隐藏单元格，保留单元格内换行，按浏览器实际渲染位置对齐 `colspan`/`rowspan`，自动选最大顶层表格、首行作表头）、Markdown 管道表格（支持 `\|` 转义）、TSV 和 CSV（支持引号转义）。要求 2–100 列、至少 1 行非空数据（超过 5000 行截断），缺列自动补空。剪贴板没有图片但识别到表格时，按 `⌃⌥4` 也会自动生成分带图。生成结果进入本地历史并弹出 Quick Access 悬浮卡，可直接复制、另存、编辑或钉图。
- 内置示例图，未授予截图权限时也能使用编辑器。

## 0.3.0-beta.5 内测版新增

- 剪贴板表格一键出分带图：新增全局快捷键 `⌃⌥5`、菜单栏「剪贴板表格出分带图」与「剪贴板表格出整宽图」，以及 `⌃⌥4` 在无剪贴板图片但有表格时的自动回退。
- 新增 `TableGridParser` / `ClipboardTableLoader` / `TableSnapshotRenderer`：先尝试非持久 WebKit 提取剪贴板 HTML 中最大的 `<table>`（跳过隐藏整表/隐藏行/隐藏单元格，用 `innerText` 保留 `<br>` 换行，按浏览器渲染矩形位置对齐 `rowspan`/`colspan`），失败回退解析纯文本 Markdown 管道表、TSV、CSV；输出 2 倍 Retina 清晰度 PNG（超大图自动等比缩放像素预算）。
- 新增 Agent CLI `table-shot`（支持 `--clipboard` 或 `--input`、`--layout banded|full|both`、`--band-width`、`--dry-run`、`--overwrite`）与 `--table-shot-smoke` 诊断。

## 0.3.0-beta.4 内测版新增（相对 0.2.0-beta.1）

- 小图 OCR：原图、有限放大、灰度/对比度增强和关闭语言纠正的候选识别；返回 `attempts`、`selectedStrategy` 和原图尺寸，不扩大用户选区、不上传。
- 文字标注：多行输入、自动换行、字号、粗体、系统/圆体/衬线/等宽字体；预览与导出共用 Core Text 布局，旧 `.snapflow` 项目继续可读。
- 屏幕录制：菜单中录制当前显示器，输出 MP4 或 GIF，显示计时、停止和取消；GIF 无声，1–30 fps、宽度 160–1920。MP4 支持系统声音、麦克风和混音，AAC 48 kHz 双声道；GUI 默认系统声音，CLI 默认静音。支持 300 秒分段和原生合流。CLI 已实测 1 分钟与 5 分钟（停止长测后保留的首个完整 300 秒分段）；按用户要求未完成 30 分钟全程验收。取消不发布完整输出，部分结果单独标记。
- 滚动截图：固定选区，默认手动“下一屏”，自动滚动必须由用户主动开启；最多 60 屏或 120 秒。像素分块匹配置信度不足时安全停止，已有内容仍可完成，不把中间帧写入历史。
- 飞书公开整表导出：系统 WebKit 使用独立非持久会话，不读取已有浏览器 Cookie；按视图可见列和原始顺序输出 `table.png`、`table.csv`、`table.json` 与原始附件。首版只支持公开 Base view 分享链接，不支持私有文档或通用网站。
- Windows：`windows/SnapFlow.Windows/` 提供 .NET 8 WinForms 的全屏/窗口/区域截图、文字/箭头、PNG/JPEG、本地历史和基础 JSON CLI **源码**。本机历史版本已在 macOS 使用隔离 .NET SDK 8.0.428 完成 GUI/CLI 编译与 win-x64 自包含发布；本机未执行 Windows 真机验证，`ba27650` 的 Windows 原生验收以远程记录为准，未上传新的公开安装包。

## 明确未包含

公开 `v0.3.0-beta.5` 已包含上述内测能力（不含飞书 `table-export --layout` 与横向像素拼接）；旧公开版 `v0.2.0-beta.1` 不包含。当前版本仍未包含视频编辑、云分享、团队协作、账号系统和自动更新；Apple Developer ID 正式签名、公证、30 分钟完整录屏验收和 Windows 新版真机回归仍待完成。`Resources/BETA-README.txt` 随 DMG 更新，旧公开 Release 的说明保持原样。

## 构建

要求 macOS 14+ 与 Swift 命令行工具，不需要完整 Xcode，无第三方依赖。

```bash
git clone https://github.com/jackeyunjie/snapflow.git
cd snapflow
swift build
./scripts/build-app.sh release
open dist/SnapFlow.app
```

构建脚本会生成图标、组装 `.app`，并默认做 **ad-hoc 本地签名**。这不是 Apple Developer 签名和公证；分享给别人前仍需补齐正式分发流程。本机反复重编译开发时可用 `SNAPFLOW_SIGN_IDENTITY="本地签名证书名" ./scripts/build-app.sh release` 指定固定证书签名，避免每次改代码后因 ad-hoc CDHash 变化导致屏幕录制/辅助功能权限失效。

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
./bin/snapflow table-shot --clipboard --layout banded --output ./clipboard-table.png --json
./bin/snapflow table-shot --input ./table.md --layout both --band-width 1160 --output ./table.png --json
```

- `bin/snapflow` 可从任意当前目录调用；缺少构建产物或源码发生变化时会自动重建，日志写 stderr。
- 成功结果写 stdout，错误 JSON 写 stderr；退出码 0–7 分别表达成功、输入、权限、对象不存在、捕获/编码、输出已存在和 OCR 无文字。
- `--dry-run` 只验证执行计划，不截图、录屏或写文件；默认拒绝覆盖，只有明确指定 `--overwrite` 才替换输出。`table-export` 例外：输出必须是全新目录，首版不支持 `--overwrite`，dry-run 不访问网络。
- `table-export` 仅在用户明确要求时访问给定公开链接，输出完整 PNG、CSV、JSON 和附件；任一记录或附件失败都不发布目录。飞书页面内部接口可能变化，连接器失败时应返回错误而不是空白结果。
- `table-shot` 把表格渲染成 PNG，无需屏幕录制权限、不启动菜单栏或热键、不写剪贴板：必须二选一传 `--clipboard`（显式只读剪贴板表格）或 `--input <UTF-8 文件>`（Markdown / TSV / CSV）。`--layout` 支持 `banded`（默认）、`full`、`both`；`both` 时 `--output` 作路径前缀，写出 `<前缀>-banded.png` 和 `<前缀>-full.png`，否则 `--output` 必须是 `.png` 文件。`--band-width` 为 560–2400 整数，默认 1160。支持 `--dry-run`（只输出计划 JSON，不渲染不写文件）和默认防覆盖（`--overwrite` 才覆盖）。剪贴板或文件里没有表格时返回退出码 2（`INVALID_INPUT`），输入文件不存在返回退出码 4（`NOT_FOUND`），输出已存在返回退出码 6（`OUTPUT_EXISTS`），渲染失败返回退出码 5。
- `record` 仅在用户明确要求后启动，时长 1–120 秒，输出 `.mp4` 或 `.gif`；帧率 1–30、GIF 宽度 160–1920，默认 12 fps 与 960 像素。CLI 默认 `--audio none`，MP4 可选 `system`、`microphone`、`mix`；GIF 只允许 `none`。麦克风/混音须先在 App 授权，CLI 不弹权限框。
- `record --duration-minutes N` 只支持 MP4，按 300 秒分段并原生合流，同时输出 `timeline.json`；CLI 系统音频已实测 1 分钟及首个完整 300 秒分段（5 分钟范围）。按用户要求停止 30 分钟长测且未发布完整输出，不宣称 30 分钟全程通过；60/120 分钟不开放。实验标记只允许 30 分钟验收用途，结果带 `experimental:true`。`--duration` 与 `--duration-minutes` 互斥；不提供无限录制。
- `doctor.result.displays` 返回平台显示器 ID、全局物理几何、缩放比例和主屏标记；Mac 使用 CGDisplayID，不能照抄 Windows 的显示器序号。
- 滚动截图从 App 菜单“滚动截图…”明确启动，由用户控制选区、滚动与完成；CLI 不提供滚动或自动滚屏命令。
- CLI 不自动请求权限、不启动菜单栏或热键、从不写剪贴板（仅 `table-shot` 显式加 `--clipboard` 时只读剪贴板表格，其余命令不读剪贴板）；缺权限时返回 `PERMISSION_REQUIRED`，由用户打开 App 授权。
- 编辑操作支持样式、箭头、矩形、椭圆、文字、序号、高亮、画笔、像素化和裁切；坐标为图像像素、顶部原点。

给 Agent 的操作流程和六个示例见 `skills/snapflow/SKILL.md`。该 Skill 只使用仓库内 CLI，不上传、不删除、不发消息、不做后台监控；整表导出只访问用户明确给出的公开链接。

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
.build/debug/SnapFlow --table-shot-smoke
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
- 独立审查后补充验证了准备阶段取消、成功后再次录制、异步流失败快速返回、失败后恢复、GIF 明确覆盖和 OCR 失败 JSON；旧流回调与新会话隔离。Windows 另设控制台 CLI 目标，但其进程行为仍需真实 Windows 验收。
- `dist/SnapFlow-0.3.0-beta.1.dmg` 已通过 hdiutil 与 SHA256 校验；挂载副本为 `0.3.0-beta.1`（build 3），ad-hoc 签名、`doctor --json` 和 `record --dry-run --json` 均通过。
- 打包后的 `.app` 已将用户给出的飞书公开片单墙导出到 `Artifacts/feishu-table-export-20261206/`：43 行、15 个可见列、43 个链接、43 张附件，CSV 回读 44 行（含表头），PNG 为 1423×12535；首尾行、最右列和附件已目验。
- 隔离 .NET SDK 8.0.428 下，Windows GUI/CLI 编译为 0 警告、0 错误，win-x64 自包含 publish 完成；GUI/Console PE 文件和 ZIP 完整性已检查。**Windows 真机启动与运行仍未验证，未上传公开安装包。**
- 本轮没有修改公开 Release。正式签名、公证、Windows 真机和完整系统保存面板自动化仍未完成。

## 2026-12-20 跨平台集成候选验收

- 新录制 CLI 契约逐条通过，保留旧秒级录制和默认静音；`doctor.displays` 在本机返回 CGDisplayID 5、3840×2160、2 倍缩放，未据此推断多显示器兼容性。
- 音频 writer 已覆盖视频先到的真实顺序：AAC 在 writer 启动前注册，H.264 + AAC 48 kHz 双声道、1 秒时长回读通过。系统测试语音录制约 5 秒，完整解码且峰值约 -4.9 dB。
- 麦克风与混音走真实 AVCaptureSession：默认输入设备为 BlackHole 2ch，3 秒麦克风 MP4 和约 4.13 秒混音 MP4 均可完整解码；混音记录 6 个丢弃音频缓冲，峰值约 -9.9 dB。独立真人讲话、权限拒绝和设备拔出仍未验收，不能把上述设备路径称为真人验收。
- 1 分钟分段 CLI 输出为 60.17 秒、715 帧，AAC 音轨 60.04 秒，0 丢帧，ffmpeg 完整解码通过；30 分钟长测尚在进行，不提前宣称通过。
- 合成 PCM 转换、双路混音、短分段 timeline 和取消零发布均通过；GUI 因本机锁屏尚未完成点击走查。Windows 仍以 `D:\work\snapflow` 原生构建和真机结果为准，本轮没有在该环境执行测试。
- `--scroll-smoke` 的临时目录夹具问题已修复：改用项目内 `Artifacts/scroll-probes` 并显式创建目录，已通过。此前真实网页样本目录已不存在，未伪造 760px 样本或降低 `--scroll-real-smoke` 断言。

## 2026-12-21 音频与分段修正候选

- 修正了混音游标、单源前缀、单路缺流推进、真实 PTS、连续重采样和 writer 背压；非 `none` 音频零真实输入会明确失败，不再用整段合成静音冒充有声成功。`audioFrameCount`/`droppedAudioFrames` 统一为 PCM 样本帧数，不是 CMSampleBuffer 或 AAC packet 数。
- `--audio-correctness-smoke`、`--audio-mixer-smoke`、`--audio-writer-smoke`、`--segmented-export-smoke` 均通过；完整合流文件 H.264/AAC、48 kHz 双声道、2 秒与 24 帧回读通过，`ffmpeg -v warning` 无警告。
- 真实麦克风在同一 `RecordingAudioController` 上完成 start/stop/start/cancel，两轮各收到 20 个输入 buffer。默认设备仍不是独立真人讲话验收，非 48 kHz 实体麦克风、权限拒绝、设备拔出和多显示器尚未验证。
- `PARTIAL_OUTPUT` 在错误 envelope 顶层提供 `result`，列出真实 artifacts、覆盖范围和警告；`error.result` 仍保留用于兼容此前的候选调用方。提前停止、音轨覆盖不足和分段失败不写入完整输出。
- 分钟 MP4 使用**紧凑采集内容时间轴**，不包含未采集的墙钟间隔。timeline 的 `timeBasis` 为 `capture`，各段提供 `firstSamplePTS`、`lastSampleEndPTS`、`gapBefore`；需要墙钟回放时应使用这些映射，不要把媒体时长当作实际墙钟跨度。
- passthrough 失败只允许一次原生重编码；发布前校验完整读取与音视频覆盖。timeline 第二次提交失败已验证恢复旧输出和旧 timeline；partial 不再丢失真实分段路径和根因。
- 13 个 CLI/显示器契约用例通过。debug/release、ad-hoc 签名、截图/OCR/项目/文字/GIF/表格/滚动合成等可运行回归通过。
- 最新一分钟真实混音已通过：60.267 秒、715 帧、AAC 60.260 秒、零丢帧，timeline 与 SHA256 一致；真实双段、partial 和末尾取消回滚也已通过。
- 按用户要求仅验收 5 分钟：30 分钟任务 `bash-fgg5wddx` 确认返回 `CANCELLED`（退出码 4），进程已退出，未发布 `final-thirty-minutes.mp4`。复用停止前独立保存的 `Artifacts/audio/five-minute/segment-0.mp4`：300.168 秒、3562 帧 H.264，AAC 48 kHz 双声道 300.083 秒，源 timeline 标记该段完成、零丢帧/零丢 PCM 样本，独立 SHA256 与源段一致；全片解码退出码 0、零警告。该验收仅覆盖 CLI 系统音频，不代表完整 30 分钟或 GUI 通过。
- **最终候选包 GUI 与权限已通过（ad-hoc 重建后重新绑定）：** 最终包 CDHash=`d2e2e540ff30a0a826af8114e76907bf75123efb`；在系统设置中移除旧绑定后，将同一 `dist/SnapFlow.app` 重新添加到“录屏与系统录音”和“仅系统录音”，两项均回读为开。真实 GUI 录制约 4.8 秒点击“停止并保存”成功（H.264 4.767 秒/56 帧 + AAC 48 kHz 双声道，644315 字节）；随后取消录制显示“已取消，没有生成 MP4 或 GIF。”且无产物；取消后同一进程再次录制约 1.9 秒并保存成功（H.264 1.917 秒/22 帧 + AAC 48 kHz 双声道，260127 字节）。两件产物全片音频+视频解码零警告，见 `gui-verification-state.json`。
- **重复重签根因与分段提前停止修复：** `bin/snapflow` 仅在 App 缺失或 Sources/Resources/Package.swift/scripts/build-app.sh 比 App 可执行文件新时构建，不再因工作树 dirty 每次重建换签；最终包连续 wrapper 调用 stderr 为 0 字节、二进制 mtime 不变。GUI 提前停止不再被固定 120 秒校验拒绝；分钟窗口控制器在 60 秒窗口提前停止时保留真实 `PARTIAL_OUTPUT` artifacts，不发布完整文件。最终签名包 `--segmented-early-stop-smoke` 与 `--recording-state-smoke` 均 exit 0、stderr 0 字节。该段为中间构建记录；1 分钟窗口 GUI 走查随后在 `0.3.0-beta.2` 中补做并修复，见下节。
- **回归与仍须真机验证（当时阶段）：** 20 项诊断中 18 项 debug 直接通过，`audio-timestamp-smoke` 与 `microphone-lifecycle-smoke` 因未打包 debug 二进制麦克风权限门禁改由最终签名包运行均通过；13 个录制契约用例与最终包表格网页 smoke 通过。`--scroll-real-smoke` 的原真实网页样本目录缺失，未重跑或降低断言。当时仍未验证的项目中，1 分钟 GUI 与真实 16 kHz 蓝牙麦克风已在后续 `0.3.0-beta.2` 补测；真人讲话听感、设备拔出、多显示器、Windows 真机及新功能移植、Speech/Job/知识包/浏览器采集、Apple 正式签名与公证仍未验证。真实 Windows 仍在 `D:\work\snapflow` 验收。

## 2026-12-21 0.3.0-beta.2 本地候选包

- 新候选包 `dist/SnapFlow-0.3.0-beta.2.dmg`：版本 `0.3.0-beta.2`（build 4），ad-hoc CDHash=`91e3e1fada873c072c11e63636ae312ea0e92e64`，DMG SHA256=`4b550d94ddd53d1afd245b568aa141edb92714f3cb753030953453dd98790835`。`hdiutil verify`、只读挂载副本 `codesign --verify --deep --strict`、挂载 `doctor` 与 `record --dry-run` 均通过；未修改或覆盖公开 `v0.2.0-beta.1` Release。
- **1 分钟窗口 GUI 走查补齐并修复真实缺陷：** 选择“1 分钟”后录制期间“停止并保存”按钮现在可用；点击后状态显示“仅保留已完成或已验证的部分…”，保留真实 partial 目录与 timeline，根输出不生成。产物 2.25 秒 H.264/26 帧 + AAC 48 kHz 双声道 2.165 秒，全片解码零警告；timeline 标记 `partial=true`、`stoppedEarly=true`，artifacts 含 segment 与 partial-mp4，SHA256 已核对。修复中还发现同步 `AVAssetReader` 音频 PCM 输出会在 CoreAudio 队列等待，已改为后台压缩音轨校验，保留取消传播。
- **普通 GUI 与取消路径最终包复测：** 普通 120 秒窗口提前停止保存 2.1 秒/255204 字节；取消显示“已取消，没有生成 MP4 或 GIF。”且零产物；取消后同进程再录保存 2.0 秒/269036 字节。两件普通产物均 H.264 + AAC 48 kHz 双声道、全片解码零警告。
- **真实 16 kHz 蓝牙麦克风重采样修复：** 回归时默认输入为 `Plus 5.0`（16000 Hz/1 声道）。修复 `AudioSampleConverter` 将输入 PTS 错误按输出/输入采样率倍乘 3 导致音轨拉长 3 倍的问题；`audio-timestamp-smoke` 实际收到 16000 Hz/1 声道麦克风 96 个缓冲，descriptor PCM samples=106010、零丢样；CLI 固定 2 秒 `microphone` 与 `mix` 均通过（约 2.17/2.25 秒，零丢帧/零丢音频）。新增 16 kHz 重采样时间轴诊断并修复优化构建下诊断指针崩溃。
- **最终签名包回归：** 最终 App 二进制直接运行 21 项诊断全部 PASS（含音频、分段、分钟窗口提前停止、取消/状态、项目/文字/OCR/滚动/表格/键盘/安全），`scripts/check-record-contract.py` 13/13 PASS；CLI 2 秒 `system`/`microphone`/`mix` 均通过。
- **仍未验证：** 真人讲话听感/人工听回放、设备拔出、多显示器、Windows 真机与新功能移植、Speech/Job/知识包/浏览器采集、Apple Developer ID 签名与公证；`--scroll-real-smoke` 原真实网页样本目录缺失未重跑。5 分钟 CLI 系统音频分段沿用先前证据，30 分钟长测未恢复。证据：`.superpowers/sdd/2026-12-21-beta2-candidate/candidate-state.json` 与 `progress.md`。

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
- `TableGridParser` / `ClipboardTableLoader` / `TableSnapshotRenderer`：剪贴板 HTML 表格与 Markdown/TSV/CSV 文本解析、分带/整宽 HTML 排版与 WebKit 高清快照。
- `windows/SnapFlow.Windows/`：独立 .NET 8 WinForms 实现，真机结果以 Windows 环境验收记录为准，不由 Mac 结果代偿。
- `AppDelegate` / `HotKeyService`：菜单栏、文件关联、快捷键和权限恢复。

设计见 `docs/superpowers/specs/2026-12-02-snapflow-v01-design.md`；实施计划见 `docs/superpowers/plans/2026-12-02-snapflow-v01.md`。本轮升级设计与计划见 `docs/superpowers/specs/2026-12-06-capture-upgrade-design.md`、`docs/superpowers/plans/2026-12-06-capture-upgrade.md`。
