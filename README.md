# 瞬图 SnapFlow

一款 Mac 原生截图工具，目标是在静态截图工作流中对标 CleanShot X：截图之后立即复制、拖拽、标注和美化，不必先去找文件。

当前公开试用版为 **`v0.3.0-beta.9`（build 14）内测版**（Pre-release），不是完整功能平替。代码仓库公开（Source-Available），提供 Mac beta DMG；Apple Developer ID 正式签名和公证仍待补齐。

> **许可与内测 / Pro 边界**：本仓库采用根目录 [LICENSE](LICENSE)（专有 **Source-Available** 许可，**源码公开可见但不是 OSI 开源软件**）：官方内测安装包免费下载使用、源码公开可见供审阅与学习，未经版权方书面许可不得以商业方式再分发或二次售卖安装包。GitHub 上的免费内测版继续免费更新、不锁死已下载版本；规划中独立的「Pro 省心版」（官方 Apple Developer ID 公证签名 + 自动更新 + 独占本地高级能力，计划 **¥19/年** 买断当前版 + 1 年更新，**尚未开售、不预售、不收定金**）将另附独立商业 EULA。

`0.3.0-beta.5` 在 `0.3.0-beta.4` 基础上新增「剪贴板表格一键出分带图」：不改写剪贴板、不依赖屏幕录制权限，按 `⌃⌥5` 即可把剪贴板表格渲染为分带可读图，并提供 `table-shot` Agent CLI 子命令。`0.3.0-beta.4` 包含飞书风格框选标注工具条（✓ 鼠标确认）、新设计的应用图标与可切换的 Dock 图标、小图 OCR 增强、多行字体编辑、有声/无声录屏、取消与再次录制、分钟窗口提前停止保留 partial、滚动截图、飞书公开多维表格结构化导出，并提供 Windows 原生里程碑源码。`0.3.0-beta.1` 开发分支的能力与证据作为历史记录保留。Windows 分支的真机结果仍以其自身验收记录为准。

`0.3.0-beta.8`（build 11）同步对齐「纯录屏 + 文字稿」产品语义：像飞书会议「共享」一样点卡片选屏幕或单窗口（单窗口被遮挡也干净）→ 选系统声音开始录 → **不限分钟手动停止** → 在保存卡片本地导出 **M4A** 或确认后转写为 DeepSeek 纯文字 **`.txt`**，并新增「已有视频转文字稿」入口、「语音转写设置」（Keychain 存 Key）与「问题反馈」脱敏预览；CLI 的 `--duration-minutes` 同步放宽为 **1–120 分钟**直接可用，并新增后台单窗口 `record --mode window`、信号优雅停止保存成品与 `transcribe` 原子接口。既有截图、长截图、剪贴板宽表分带、`table-export` 等能力全部保留（详见下方「0.3.0-beta.8 内测版新增」）。定位边界：SnapFlow 只提供原子能力，不内建视频号解析、AI 摘要、自动总结成 Skill 或 Obsidian 写入；上层流程由 Agent 组合专门 Skill 编排。

历史版本：`0.3.0-beta.7`（build 10）重点修复「截微信等跨桌面/被遮挡窗口时界面卡在 Kimi Code、无法切换也截不到」的问题（详见下方「0.3.0-beta.7 内测版新增」）。飞书式长截图（自 `0.3.0-beta.6` 起沿用）：在 `⌃⌥1` 框选工具条点击「长截图」（或按 `L`）进入长截图；悬浮控制条常驻「自动滚动 / 手动滚动」分段切换、随时互切且已拼保留；菜单「滚动截图…」一次框选即可开始。

`0.3.0-beta.9`（build 14）在 `0.3.0-beta.8` 纯录屏与文字稿之上，新增：截图默认直接把纯图复制进剪贴板（不弹卡片、不混文件 URL、焦点还原）与 `T` 键本机 OCR 提取文字；选框内原地方框/圆圈/箭头/画笔/马赛克/文字/序号与 8 色色板；纯净录屏「智能备选区域」「重录上次区域」「纯净画面录制」、外置红框（不进成片）、可拖可缩计时胶囊、带「录像画面，不是实时桌面」横幅的专用播放器；以及默认关闭的可选「播完自动停 → 定时自动停」。

## 下载试用（普通用户推荐）

**Mac（Apple Silicon，macOS 14+）**

1. 打开 [0.3.0 Beta 9 下载页](https://github.com/jackeyunjie/snapflow/releases/tag/v0.3.0-beta.9)（或官网 https://jackeyunjie.github.io/snapflow/ ）。
2. 下载 `SnapFlow-0.3.0-beta.9.dmg`（可选下载 `.sha256` 用 `shasum -a 256 -c` 核对完整性）。
3. 打开 DMG，把 SnapFlow 拖进“应用程序”文件夹，然后从“应用程序”或“启动台”启动。
4. 首次启动若提示“无法验证开发者”：在“应用程序”里右键 SnapFlow 选“打开”，在弹窗中再点“打开”（这是 macOS 内置的未公证应用确认方式，无需执行任何终端命令）。
5. 公开 DMG（Beta 9 build 14）按 `⌃⌥S`（或 `⌃⌥1`）框选区域，按自己的意愿允许“屏幕录制”权限；松手后按 `Enter` / 双击选框 / 点「✓ 完成复制」即把纯图复制进剪贴板，框选后按 `T` 或点「提取文字」直接复制识别出的文字，框内可按 `R`/`O`/`M`/`A`/`P` 原地标注（见下方「截图即复制与提取文字」）。

### 截图即复制与提取文字（自公开内测版 `0.3.0-beta.9` build 14 起默认启用）

以下为 `AppDelegate.swift`、`AreaSelectionWindow.swift`、`CaptureStore.swift`、`OCRService.swift`、`EditorWindow.swift` 的实际实现（自公开 `v0.3.0-beta.9` build 14 起默认包含；旧公开 `v0.3.0-beta.8` build 11 及更早 DMG 不含本组改动）：

- **截图即复制（默认主路径）**：区域截图（`⌃⌥S` / `⌃⌥1`）、全屏截图（`⌃⌥F` / `⌃⌥2`）、窗口截图（`⌃⌥W` / `⌃⌥3`）完成后，默认立即把**纯 PNG 图像数据**写入系统剪贴板（只 `setData(.png)`、绝不混入 `NSURL` 文件 URL），静默保存本机历史（历史保存失败不阻塞复制），关闭全部框选浮层，**不默认弹 Quick Access 卡片、不自动打开编辑器、不弹主面板**，并把焦点还给截图前的原前台 App；右上角显示约 1.6 秒自动消失的小轻提示（`nonactivatingPanel`、`canBecomeKey=false`、`ignoresMouseEvents=true`，绝不抢键盘焦点、鼠标穿透）。菜单栏新增「截图后显示预览卡片」勾选项，**默认关闭**，开启后才恢复弹右下角 Quick Access 卡片（卡片的「复制」和历史列表的「复制」也已改为只复制纯图、不混文件 URL）。
- **三种完成手势**：拖框后 **① 双击选框内部**（默认「选择」工具下，点在选框外不触发）、**② 按 `Enter` / `Return`**、**③ 鼠标点工具条主按钮「✓ 完成复制」**（蓝底），三者等价走复制图片。若用户先用工具条图标工具在选框内联画了箭头/马赛克等，完成时内联标注会一并合成进复制图。
- **提取文字（OCR）一级入口**：
  - 框选后按无修饰键 **`T`**（`keyCode 17`）或鼠标点工具条一级 **「提取文字」** 按钮：立即用本机 Apple Vision 离线识别（免费、不上传、无需 API Key），文字直接写入剪贴板（纯文本 `.string`，不含文件 URL），浮层全收、焦点还给原前台 App，右上角轻提示「已提取并复制 N 个字，可直接粘贴」，直接 `⌘V` 粘贴。带 `Cmd/Ctrl/Option/Shift` 的 `T` 不触发 OCR；无选区按 `T` 无动作。
  - 菜单栏「截图提取文字」（「区域截图」下方）与主面板「截图提取文字」按钮：进入框选时默认动作为提取文字，此时 `Enter` 或主按钮（文案变为「✓ 提取文字」）= 提取文字，**双击选框内部仍保底复制图片**，顶部提示文案写明两者区别。
  - **中文空格清洗与重试**：`OCRService.cleanOCRText` 在 `OCRService` 输出处统一删除汉字（CJK）/常用中文标点之间的空格、制表符、全角空格，保留英文单词间空格与 `\n` 换行（GUI 与 CLI `ocr` 共用同一出口）；`copyText` 与纯图复制均带最多 5 次、间隔 60ms 重试。
  - **无字/异常保底**：识别不到文字或识别异常时，自动把刚框选的原图复制进剪贴板保底，轻提示「未识别到清晰文字，已改为复制图片（可直接粘贴）」，**绝不弹 `NSAlert` 报错框**（错误只记入本机反馈日志 `RuntimeErrorLog`）。「复制给 AI」仍保留在编辑器/卡片次级入口，不占主路径。
- **Space 兼容规则（飞书式原地标注）**：无选区且无修饰键时按 `Space` 保持旧习惯**生成默认选区**（不完成）；已有有效选区时按无修饰键 `Space` **原地激活「方框」工具在选框内直接画**（不再跳去编辑器窗口；`Ctrl/Cmd/Option/Shift+Space` 组合放行给系统切换输入法，不拦截）。
- **标注编辑器减阻（按需进入）**：日常画方框/圆圈/马赛克/箭头直接在选框内完成；需要裁切、背景、阴影等精修时，点工具条「精修」按钮进入 `EditorWindow`。打开编辑器第一件事把当前图复制进剪贴板保底；非文本输入焦点（且无待确认裁切）时按 **`Return` / `Cmd+Return` / `Cmd+C`** 或点底部「完成并复制 (Return)」复制当前效果图并立即关闭；按 **`Esc`** 直接关闭编辑器（剪贴板仍保留保底图；若正在待确认裁切则第一次 `Esc` 优先取消裁切，文字编辑弹窗内 `Return`/`Esc` 交给弹窗处理）。关闭后**不弹主面板/欢迎窗**，焦点还给截图前的原前台 App。
- **取消与稳定性**：`Esc` 取消框选立即关闭浮层、**不修改剪贴板、不弹主面板/欢迎窗**、焦点还给原前台 App；区域截图浮层已打开时再按区域截图热键只把已有浮层激活到前台，**不叠开第二个全屏浮层**（按一次 `Esc` 即退出）；框选为单一自绘 `NSView`（按钮无子控件抢事件），拖拽穿过工具条位置不断流、不误触按钮。

**Windows（0.3.1 预览版，x64 自包含，无需另装 .NET）**

1. 打开 [SnapFlow Windows 0.3.1 Preview 下载页](https://github.com/jackeyunjie/snapflow/releases/tag/v0.3.1-windows-preview)，下载 `SnapFlow-Windows-0.3.1-preview-win-x64.zip`（也可直接点 [ZIP 直链](https://github.com/jackeyunjie/snapflow/releases/download/v0.3.1-windows-preview/SnapFlow-Windows-0.3.1-preview-win-x64.zip)，76,243,668 字节 ≈ 72.7 MiB）与可选的 [.sha256 校验文件](https://github.com/jackeyunjie/snapflow/releases/download/v0.3.1-windows-preview/SnapFlow-Windows-0.3.1-preview-win-x64.zip.sha256)。
2. **完整解压整个 ZIP**，进入解压后的文件夹双击 `SnapFlow.Windows.exe`（GUI）或 `SnapFlow.Windows.Cli.exe`（JSON CLI）；**不要只把单个 exe 拷出来运行**。包内附有 `先读我.txt`。
3. 包未做代码签名：首次若弹出 SmartScreen「Windows 已保护你的电脑」，点 **「更多信息」→「仍要运行」**。
4. 可选完整性核对（PowerShell）：`Get-FileHash .\SnapFlow-Windows-0.3.1-preview-win-x64.zip -Algorithm SHA256`，应输出 `250c92d0afe4edca1aaf902b5a3d77031141b0cec50199607b26203ecb6e4132`（注意 `.sha256` 附件为 Windows CRLF 行尾，Windows PowerShell 直接按哈希比对即可；若在 Mac/Linux 上核对需先去掉行尾 `\r`）。
5. 上手：按 `Ctrl+Alt+S` 框选（选区工具条可选「截图 / 长截图 / MP4 / GIF」），截图后在编辑器做文字/箭头标注、本机 OCR、复制或保存；复制宽表后按 `Ctrl+Alt+T` 一键出分带图。

- 对应版本号 `0.3.1-preview.1`、提交 `c28fb29e04db1abdbaf999d6ea154f049a41c2ee`（分支 `feature/windows-ux-sync-beta2`），在上一版 Windows 预览基础上升级。Windows 与 Mac 版本节奏独立；本版已在 Windows `10.0.22631.6199`（23H2）、单显示器 2560×1600、150% DPI 完成真机验收（长截图 A–D 回归、`table-shot` CLI 17 项与 GUI 热键 E2E、单测 28 项）。
- **0.3.1 相比上一版的升级**：① `doctor --json` 新增动态能力自报——原 `capabilities` 保持 30 项代码级支持（向后兼容），新增 **`availableCapabilities`**（本机此刻真实可用子集，推荐 Agent 优先读取）、`unavailableCapabilities`、`capabilityDetails`（含中文 `reason` 与 `evidence` 路径）和 `probes`（只读/内存探针，有超时保护、不写历史、不改剪贴板；已实测无 `ffmpeg` 与剪贴板被占用负例）；② 长截图重叠拼接扫描等价提速（标准测试 `1020×6630` 自动长截图会话由 11.11s 降到 6.40s、高度比仍为 1.0，手动跳变重对齐由约 9.55s 降到约 3.46s）；③ 补测了全局 `Enter`/`Esc` 钩子吞键与卸载、手动连续 15 次跳变 `Reanchor` 重对齐、真实 Chrome 复杂嵌套/吸顶克隆表复制出 `table-shot`。
- Windows 默认快捷键：`Ctrl+Alt+S` 区域截图、`Ctrl+Alt+R` 区域录屏、`Ctrl+Alt+T` 剪贴板表格分带图（均可在主窗口「快捷键设置」修改，与 Mac 的 `⌃⌥1` / `⌃⌥5` 不同属有意沿用 Windows 快捷键体系）。
- Windows 长截图边界：上限 60 屏 / 120 秒 / 高 32768 像素 / 5000 万像素；选区建议覆盖滚动内容全宽与可视区全高、下沿贴近窗口底部，避开固定顶边线、滚动条与浮层动画；目标程序以管理员身份运行时受系统 UIPI 限制，可切「手动滚动」或以管理员身份运行 SnapFlow。
- 仍存在的平台差异与未验证项：Windows 为截图后在编辑器标注（选区工具条用于选模式），**不含** Mac 的框选冻结层内联标注工具条、钉图、`.snapflow` 可编辑工程与飞书公开多维表格 `table-export` 整表导出；多显示器/负坐标副屏、非 150% DPI 组合、UIPI 管理员组合仍未充分验证；`doctor` 未在本机重跑 30 分钟录制与完整知识萃取（相关 `reason` 已注明依据）。

Mac 内测包未做 Apple Developer ID 公证（本机发布构建使用固定自签名证书 `SnapFlow Local CodeSign` 签名，SHA-1 指纹 `F06E18D882B772F9938A3EAE4D48295344D0F838`；跨机器安装首次按上方右键「打开」处理）；Windows 预览包未做代码签名（按上方 SmartScreen 说明处理）。如果遇到其他安全拦截提示或权限异常，请用 App 内「问题反馈」或把完整提示截图和系统版本发到 Issues。

## 已实现

- 标准 macOS App 形态：默认同时显示菜单栏图标与程序坞（Dock）图标，支持 `⌘Tab` 切换与标准 `⌘Q` / 编辑快捷键；菜单栏「在程序坞显示图标」可随时切回纯菜单栏常驻。配有新设计的极光玻璃取景框应用图标；区域、当前显示器全屏、窗口截图。
- 区域冻结画面框选、八向调整，选区下方提供高仿飞书紧凑悬浮工具条（共 13 个按钮、宽约 670pt，互不重叠且文字不截断）：8 个工具均为「清晰图标 + 中文标签」，依次为选择（`V`）、**方框（`R`）**、**圆圈（`O`/`E`）**、箭头（`A`）、画笔（`P`）、**马赛克/打码（`M`）**、文字（点选后在框内点击输入）、序号；选中工具后直接在选框内拖动鼠标原地绘制，按 `⌫` 或 `⌘Z` 撤销上一笔。选中绘图工具（方框/圆圈/箭头/画笔/文字/序号）时工具条上方浮出 **8 色圆点色板**（红/橙/黄/绿/蓝/紫/黑/白），点击即换后续标注颜色。右侧依次为「提取文字」（`T` 本机 OCR）、「精修」（进入编辑器美化）、「长截图」（`L`）、「取消」（`Esc`）和蓝色「✓ 完成」（`Enter` / 双击选框内部同效，将方框/圆圈/马赛克等标注按像素合成进纯图复制进剪贴板，绝不混文件 URL）。
- 飞书式长截图（`0.3.0-beta.6` 起）：悬浮条常驻「自动滚动 / 手动滚动」分段选择器，默认自动模式并支持中途随时切换到手动模式（手动模式绝不自动滚屏，只跟随用户滚轮自动拼接，由用户点完成结束；切回自动滚动需已授予辅助功能权限，未授权时给出清晰提示与「开启权限」按钮）。自动模式滚到底或连续无新内容时自动完成；滚动中显示不抢键盘焦点、不被截进画面的蓝色选区描边框与小胶囊悬浮条，支持「暂停/继续」和「✓ 完成」「取消」；有辅助功能权限时长按 `Enter` / `Esc` 也可结束并生成（点「取消」放弃不保存）。未授予辅助功能权限、或自动滚动遇到画面跳变多次微调失败时，自动切为「手动滚轮自动拼接」（用户直接滚鼠标滚轮即可，无需点「下一屏」），开启权限后可自动/一键恢复自动滚。结果进入本地历史并弹出 Quick Access 悬浮卡（复制/另存/编辑/钉图），不再强制打开编辑器。建议框选覆盖到窗口可视区底部——若选区底边比窗口可视区底部高很多，页面滚到底时选区下方未进入框内的内容物理上无法被截到（与飞书长截图同理）。
- 窗口截图（`⌃⌥3` / 菜单「窗口截图」）：弹出「选择窗口」搜索面板，列出所有真实应用主窗口（含被遮挡、最小化或在**其他桌面空间 Space** 的窗口，如微信主窗口），支持输入应用名/标题搜索；选中后可选：
  - **切到该窗口并框选**（双击或 Enter，推荐）：自动关闭选择面板、激活目标 App 切到它所在桌面并置前，等画面稳定后重新抓取实时屏幕并**自动框好该窗口**，可拖动边缘微调后直接点 ✓ / Enter 完成（支持工具条标注或长截图）；
  - **直接截整窗**（按钮或 `⌘Enter`）：自动切到目标窗口置前并整屏直抓裁剪出完整窗口；默认直接把纯图复制进剪贴板并还原焦点（beta.8 build 11 及更早公开版仍弹 Quick Access）。
  - 抓取统一走「激活置前 → 等窗口 onScreen 稳定 → 整屏直抓按最新窗口框裁剪」，避开部分 App（如微信多面板窗口）用独立窗口接口截不全或后台流启动失败的问题；若候选是子进程窗口 ID 会自动兜底定位同应用主窗口。
- 区域截图（`⌃⌥1`）中的窗口切换能力：
  - **切换 macOS 桌面空间（Space）**：按 `Ctrl+←` / `Ctrl+→` 切桌面后，选择层保留在顶层并自动重新抓取当前桌面实时画面刷新背景（同时清空旧选框防错位，重新拖框即可截新桌面画面，不会截到旧背景）。
  - **当前桌面快速选窗口**：鼠标悬停出现蓝色窗口吸附框与名称提示，单击（未拖动）即选中整个窗口；按 `Tab` / `Shift+Tab` 在候选窗口间循环切换选框；从窗口内部拖拽超过 4px 仍按自定义区域框选。
  - **跨桌面选任意窗口**：按 `W`（未在文字输入状态）或点击顶部提示胶囊，打开上述「选择窗口」面板，选微信等任意窗口后自动切过去并预选框。顶部提示胶囊显示「Tab 切换窗口 · 按 W 或点此处选其他窗口（含跨桌面微信）」。
- 右下角 Quick Access 卡片：当前分支默认截图后**不弹出**（菜单「截图后显示预览卡片」默认关闭，开启后恢复弹出）；保留另存、编辑、钉图、关闭与 `···` 菜单 OCR/复制给 AI，「复制」按钮与历史列表「复制」均只写纯 PNG 图像、不再混入文件 URL。长截图与剪贴板表格出图仍保留原有结果卡片流程。
- 本地历史：恢复、复制、编辑、钉图；删除时移入废纸篓。
- 标注：选择、移动、删除、撤销/重做、箭头、矩形、椭圆、文字、递增序号、高亮、画笔、像素化。
- 编辑器提供原生标注列表；选中后可用方向键移动，Shift 加速。
- 美化与导出：裁切、渐变背景、留白、圆角、阴影、PNG/JPEG。
- `.snapflow` 可编辑项目，可通过 macOS 文件关联重新打开。
- Vision 本机中英文 OCR；可复制文本，或把图片和 OCR 文本同时放入剪贴板交给 AI。
- 默认快捷键（自 Beta 9 公开版起字母键与数字键同时默认注册）：区域 `⌃⌥S`（字母 S，兼容 `⌃⌥1`）、全屏 `⌃⌥F`（兼容 `⌃⌥2`）、窗口 `⌃⌥W`（兼容 `⌃⌥3`）、打开剪贴板图片 `⌃⌥4`、剪贴板表格出分带图 `⌃⌥5`、录制视频面板 / 录制中（目标区域外圈之外显示红色录制提示框线与计时角标，鼠标可穿透操作且不会录进视频；停止或取消后自动消失）停止并保存 `⌃⌥R`。
- 剪贴板表格一键出图（`0.3.0-beta.5` 起）：按 `⌃⌥5` 或菜单栏「剪贴板表格出分带图」把剪贴板表格渲染成横向分带长图，每个分带自动重复第 1 列作为锚点列；菜单栏「剪贴板表格出整宽图」输出完整一张原宽图。支持网页/飞书/Excel 表格复制的 HTML `<table>`（跳过隐藏表格、隐藏行列与隐藏单元格，保留单元格内换行，按浏览器实际渲染位置对齐 `colspan`/`rowspan`，自动选最大顶层表格、首行作表头）、Markdown 管道表格（支持 `\|` 转义）、TSV 和 CSV（支持引号转义）。要求 2–100 列、至少 1 行非空数据（超过 5000 行截断），缺列自动补空。剪贴板没有图片但识别到表格时，按 `⌃⌥4` 也会自动生成分带图。生成结果进入本地历史并弹出 Quick Access 悬浮卡，可直接复制、另存、编辑或钉图。
- 内置示例图，未授予截图权限时也能使用编辑器。

## 0.3.0-beta.8 内测版新增

- **选择录制内容面板（GUI 默认主路径）**：菜单栏「录制视频…」或欢迎页主按钮「录制视频 MP4」（快捷键 `⌃⌥R`）打开，替代旧「录制当前显示器…」默认入口（旧参数窗移到菜单「高级录制参数（GIF / 帧率）…」，继续支持 GIF、帧率/宽度微调及旧 `120 秒`/`1 分钟`分段选项，其分钟窗口提前停止仍按旧契约只保留 partial 目录不发布完整文件）。
  - 顶部「和飞书会议『共享』一样：点卡片选屏幕或窗口」+ 实时搜索框（按标题/App 名过滤）。
  - 智能推荐条：默认选中当前前台非自身 App 的主窗口（排除 SnapFlow 自身与系统辅助窗），附「恢复推荐」按钮。
  - 「屏幕」卡片区：每个 `NSScreen` 一张卡（缩略图、物理像素分辨率、「录整个屏幕：上面显示什么录什么」）。
  - 「窗口」卡片区：候选窗口缩略图、标题、App 名与尺寸；使用 ScreenCaptureKit `SCContentFilter(desktopIndependentWindow:)` 单窗口采集——**只录选中窗口，被其他窗口/弹窗遮挡不录进遮挡物**；副标题如实写明「只录选中的窗口：被盖住也干净，别最小化」（窗口最小化会停画面）。
  - 「手动框选区域」入口：松手不偷跑，点「✓ 确认开始录制」或按 Enter 才开录，Esc 取消返回。
  - 底部固定栏（**默认无分钟时长限制**，另有默认关闭的可选「播完自动停」开关，见下条）：声音 `系统声音`（默认）/ `麦克风` / `系统+麦克风` / `静音`（AAC 48 kHz 双声道）；大小 `原始尺寸` / `1080p 上限` / `720p 上限`（等比缩放保持宽高比，原始尺寸按 Retina 物理像素）；鼠标指针开关（默认显示）；保存位置 `~/Movies/SnapFlow/`（自动创建，文件名 `屏幕录制-yyyyMMdd-HHmmss.mp4`，重名 `-2` 递增不覆盖）；蓝色「● 开始录制」与「取消」。
- **智能备选区域与一键重录（2026-12-31）**：打开录制面板（`⌃⌥R`）时顶部展示「智能备选区域」缩略图卡片（满屏、整个窗口、按图像竖直边缘识别去侧栏/去多栏、上次框选区域），单击选中后点开始或直接双击卡片开录；区域录制自动记忆上次框选范围，面板底部「重录上次区域」与菜单栏「纯净画面录制 / 重录上次画面区域 / 停止并保存当前录制」支持只录视频号播放画面、不带微信侧栏，或一键重录同一区域。区域录制提示框线与角标全部外置于被录区域之外，不进成片。
- **播完自动停（可选，默认关闭）**：录制面板底部提供「播完自动停」两选一（默认「手动停止」，保持不限时长手动停不变；设置持久化记忆，菜单栏「纯净画面录制 / 重录上次画面区域」也沿用；早期测试的「换片自动停」因快剪/多镜头场景准确率不达标已下线并清除底层代码）：
  - **定时自动停（录视频号只录一条推荐）**：填这条视频本身的秒数（如视频号标 `01:23` 就填 `83` 秒，另有 30/45/60/90/120/180/300 秒「常用」预设，最小 5 秒防误触），到点自动调用停止并保存合并，不会录进下一条自动连播的视频；计时胶囊实时显示「定时自动停 · 剩余 N 秒」。
  - 自检 `--auto-stop-smoke` 覆盖默认 manual、旧换片配置自动回退 manual、5 秒下限保护，以及定时真录自动停（不手动停止、产出目标时长成片并清理临时目录与完成卡片）。
- **不限分钟与深色悬浮控制舱**：复用加固 `SegmentedRecordingController`（300 秒分段 + 原生合流）与 `ScreenRecorder.allowsEarlyStop`，不点停止就不因分钟数结束（内部防失控安全上限 24 小时，正常 1–2 小时会议不设门槛）。深色实体悬浮控制舱为 `nonactivatingPanel`（不可成为 key/main window、`.statusBar` 层级、`canJoinAllSpaces` 全 Space 可见、切换 App 不隐藏），显示目标名、`HH:mm:ss` 计时、红色「■ 停止并保存」、灰色「取消」（二次确认，确认放弃不发布成品并清理临时分段）。全局 `⌃⌥R` 为 toggle：录制中再按执行「停止并保存」、不开第二个录制。结束后合并为单个 MP4（AAC 48 kHz 双声道），合并成功清理临时分段目录，不在 `~/Movies/SnapFlow/` 留下 `timeline.json` 副文件，并如实给出实际音轨时长/丢帧状态。
- **系统声音说明（单窗口场景的关键实现）**：macOS 的 `desktopIndependentWindow` 过滤器原生只回传该窗口所属 App 的音频；为了让「系统声音」名副其实（录任何扬声器外放人声都能收到），窗口录制选 `系统声音` 或 `系统+麦克风` 时采用双 `SCStream` 分工——主流出纯窗口画面（`capturesAudio=false`），独立显示过滤器音频流只挂 `.audio` 输出采集**系统全局声音**，送入同一 AAC 写入器或现有混音器，全程 ScreenCaptureKit + AVFoundation 原生，无 ffmpeg。
- **保存卡片与导出**：显示 `录屏已保存！时长 mm:ss（或 hh:mm:ss）`、分辨率、文件大小、`含声音（模式）/ 静音`、音轨完整性（正常 / 有少量丢帧或缺口）与全路径。按钮：`▶ 播放视频`、`📋 复制视频文件`（`NSPasteboard` 写文件 URL）、`打开所在文件夹`（Finder reveal）、`🎵 导出声音`（`AVAssetExportSession` 本地导出 **M4A**，`AVAssetExportPresetAppleM4A` 优先、passthrough 回退，纯本地零上传零 ffmpeg，界面只写 M4A）、`📝 导出文字稿`。菜单新增「已有视频转文字稿…」，选 `.mp4` 直接打开同一个导出卡片。
- **DeepSeek ASR 文字稿（严格对齐 Windows 已验证契约）**：
  - `POST https://api.deepseek.com/v1/tools/asr`，Header `Authorization: Bearer <Key>`，multipart **只有 `file` 字段**（`<段名>.wav`、`Content-Type: audio/wav`），**不传 `model`**；响应 JSON 顶层 `"text"` 字符串（空串算成功）。
  - 本地用 `AVAssetReader` + `AVAudioConverter` 提取 **16 kHz 单声道 16 位 PCM WAV**（标准 44 字节头），每段 `100` 秒（<120s，约 3.2 MB < 8 MiB）。**`peak < 250` 静音段本地跳过不上传**（写 result marker 记完成）；全静音时给友好提示并本地生成说明性 `.txt`、零上传。
  - 并发上限 **3**、单段超时 **150 秒**；`429/503/504/408` 与网络异常/超时按 **`{2,5,10}` 秒**退避最多重试 3 次，仍失败记失败段不中断整批。错误中文文案不含 Key：`401/403` Key 无效提示到「语音转写设置」更新、`402` 或含 `Insufficient Balance` 余额不足提示充值、`413` 超 8 MiB、`400` 音频格式不符。
  - 断点目录 `~/Library/Application Support/SnapFlow/Transcriptions/<job>/`，每段写 `result-%05d.txt` / `failure-%05d.txt` marker；支持「重试未完成段」（读 marker 成功段不重传不重复扣费）与「取消转写」。
  - Key 存 macOS **Keychain**（`kSecClassGenericPassword`，service `SnapFlow.DeepSeek`），「语音转写设置…」窗口可填写/更新/清除，绝不写明文到 UserDefaults、日志或仓库。
  - **每次点「导出文字稿」都弹确认框**：显示总时长、段数、参考费用（刊例价 **0.78 元/小时** 估算 `约 ¥X.XX 元`，注明以 DeepSeek 官网实时价格与账户账单为准）与隐私说明（音频段上传到 `api.deepseek.com`，不上传其他文件）；点「确认上传并转写」才发请求，取消零网络零扣费。输出 **UTF-8 无 BOM `.txt`**（`<视频名>-文字稿.txt`，重名 `-文字稿-2.txt`），存视频同一目录，顺序拼接、失败段写 `[第 N 段识别失败：<原因>]`；卡片提供「打开文字稿」「复制文字」。不做 AI 摘要、不写 Obsidian、不后台自动转写。
- **问题反馈**：欢迎页/菜单「问题反馈」弹出可编辑预览窗口：采集 App 版本与 build、macOS 版本、arm64、物理内存总量与可用量（`ByteCountFormatter` GB）、主屏分辨率与缩放、DeepSeek Key 状态（只写「已配置 / 未配置」布尔）、最近错误摘要（脱敏后 600 字截断）与用户手填一句话。正则脱敏 `sk-[A-Za-z0-9_\-]{6,}` → `sk-***`，`api_key/token/password/authorization` 值替换 `***`；**只有亲手点「复制全部反馈信息」才写剪贴板**，提示去微信按 Ctrl/Cmd+V 发给作者并附一张问题截图；不自动上传、不读录音或文字稿内容。
- **Agent CLI 原子接口扩展（无 GUI、可外部编排、默认不扣费）**：
  - `--duration-minutes` 放宽为 **1–120 分钟**直接可用（去掉 `--allow-experimental-duration` 且只能 30 分钟的门槛；该 flag 仍兼容解析但不再设门槛；`--duration` 秒级 1–120 秒兼容且互斥；`--duration-minutes` 只支持 MP4）。
  - 新增 `record --mode window --window-id <id>`：后台静默录指定窗口 **MP4**（不激活窗口、不切桌面、不抢用户焦点，被遮挡只录该窗口；支持 `--duration` 1–120 秒或 `--duration-minutes` 1–120 分钟）。
  - CLI `record` 收到 `SIGINT/SIGTERM` 时**优雅停止并保存已录成品 MP4**（退出码 0，`partial:false`、`stoppedEarly:true` 标记提前信号停止），Agent 可用「长上限 + 视频播完发 SIGINT」全自动录制，无需人按停止。
  - 新增 `transcribe <video.mp4> [--dry-run | --confirm-cost] [--output <txt>] [--overwrite] --json`：不加 `--confirm-cost` 时只返回预算计划 JSON（`dryRun:true, networkUsed:false`，零网络零扣费）；显式加 `--confirm-cost` 才读取钥匙串 Key 转写并输出 `.txt` 与 `segmentCount/completedSegments/failedSegments/skippedSilentSegments/reusedFromCacheSegments/partial` 统计（未配 Key 返回退出码 2 `INVALID_INPUT` 且不联网；全段失败不写 `.txt`）。
- **本版真机验收摘要（Apple Silicon，macOS 26.7.3；详见 Release 说明）**：
  - 构建签名：`0.3.0-beta.8`（`CFBundleVersion` = `11`），固定自签名证书 `SnapFlow Local CodeSign`（SHA-1 `F06E18D882B772F9938A3EAE4D48295344D0F838`，与 beta.7 相同 DR），`codesign --verify --deep --strict` 通过。
  - 真实单窗口遮挡 + 系统人声：目标窗口 `900×620` 点被另一洋红色窗口盖住一半，扬声器循环外放中文 TTS，录到约 63 秒手动停止（跨过 1 分钟无自动停）：MP4 `62.73s`、AAC 48 kHz 双声道音轨 `62.68s`（音画差约 `0.05s`）、`1800×1240`、视频/音频 0 丢帧、非全静音；桌面截图可见约 19.8% 洋红遮挡像素而录制 MP4 抽帧为 0（OCR 仅识别出目标标记 `TARGET-ONLY-MARKER-9527`）；临时分段目录全部清理、无 timeline 副文件。
  - 该 MP4 导出 M4A 为 `62.68s`（`m4af` AAC 48 kHz 双声道，`afinfo` 与 `ffprobe` 均通过）；本地提取 ASR WAV 经 Python `wave` 核验为 16 kHz 单声道 16 位 PCM 且非静音。
  - CLI：`record --duration-minutes 2 --audio system` 不带实验标记真跑 `120.10s` 成功（`experimental=false`、`partial=false`）；`record --mode window` 实测有效且帧 OCR 匹配；SIGINT 提前停止实测优雅落盘退出码 0；`transcribe` 预算零网络 / `--confirm-cost` 本地 Mock 上传契约 / 断点重跑零重传 / 静音跳过 / 缺 Key 退出 2 全过；16 条契约用例与 13+ 项既有 smoke 通过。
  - 未验证项：本机未发现用户 DeepSeek API Key，**真实 Key 云端付费转写未在本机实测**（已用本地 Mock HTTP 服务器完成 11 组契约测试，并在真实请求中偶发验证到 401 中文提示符合预期）；30/60/120 分钟全程未跑满；不做妙记式默认自动云端转写。

- **能力边界原则**：SnapFlow 只提供上述原子能力，**不**把视频号解析/下载、妙记式上层工作流、AI 摘要或「总结成 Skill」塞进 App；上层流程由 Agent 组合专门 Skill（如 `read-wechat-channel-video`、`cangjie-skill`）编排，细节见 `skills/snapflow/SKILL.md`。

## 0.3.0-beta.7 内测版新增

- 修复「想截微信但窗口在其他桌面空间（Space）或被遮挡时，窗口列表里没有微信、截图界面卡在 Kimi Code 无法切换」：窗口候选改为跨桌面收集真实应用主窗口（过滤系统辅助窗与 `.app/Contents/` 嵌套子进程容器窗），抓取统一采用「激活目标 App 切到窗口所在桌面并置前 → 等窗口 onScreen 与绘制稳定 → 整屏直抓按最新窗口框裁剪」，不再依赖对部分多面板窗口不完整的后台独立窗口流。
- `⌃⌥3` 窗口截图改为带搜索框的「选择窗口」面板：列出所有真实主窗口并标注当前是否桌面可见，支持按应用名/标题搜索；「切到该窗口并框选」（双击或 Enter）自动切到目标桌面并框好窗口供微调后点 ✓，「直接截整窗」（`⌘Enter`）立即出整窗进 Quick Access。
- 区域截图 `⌃⌥1` 支持开始后切换：按 `Ctrl+←/→` 切 macOS 桌面后自动重新抓取实时背景并清空旧选框；鼠标悬停窗口蓝框吸附单击选中整窗、按 `Tab`/`Shift+Tab` 循环切换窗口；按 `W` 或点击顶部提示胶囊打开跨桌面窗口选择器选任意窗口。
- Agent CLI 同步受益：`windows list --json` 列出含其他桌面/被遮挡窗口在内的真实主窗口（JSON 字段契约不变），`capture --mode window --window-id <id>` 自动切到目标窗口所在桌面截出完整窗口；子进程窗口 ID 自动兜底定位同应用主窗口。
- 新增 `--window-switch-smoke` 诊断，覆盖候选去重（小窗不顶大窗、有标题优先）、负坐标副屏坐标转换、切背景后裁剪用新像素、Tab 循环、窗口吸附单击与拖拽分流、W/提示胶囊入口。

## 0.3.0-beta.6 内测版新增

- 框选工具条新增「长截图」按钮与 `L` 快捷键；菜单「滚动截图…」改为复用同一框选层（`preferScrollCapture`），一次框选即可启动，去掉旧面板重复框选。
- `ScrollCaptureController` 重写为单异步循环 + 非激活胶囊 HUD（`nonactivatingPanel` 且不 `makeKey`、不逐帧隐藏弹出，内置 `NSSegmentedControl` 自动/手动模式切换与手动 100ms 重叠驱动跟随拼接）+ 鼠标穿透蓝框（`ignoresMouseEvents`），新增 `ScrollStepPlanner` 闭环自适应滚轮步长（像素连续滚轮 `isContinuous=1` 1:1 CSS 点单位，不乘 Retina 倍数），到底自动完成，重叠失配先回滚找回重叠重试再降级手动自动拼接。
- `CaptureService.captureRegion(rect:displayID:)` 优先用 `SCStreamConfiguration.sourceRect` 直接抓选区像素（尺寸异常回退整屏裁剪），抓小条不再每帧截整张 4K 屏。
- 新增离屏诊断 `--selection-scroll-toolbar-smoke`（工具条按钮点击/`L`/`Enter` 路由与工具条渲染，不弹屏）、选区直抓像素对齐诊断 `--region-crop-smoke`，以及本地自动滚动诊断 `--scroll-capture-run`（用环境变量 `SNAPFLOW_SCROLL_RECT`、`SNAPFLOW_SCROLL_DISPLAY`、`SNAPFLOW_SCROLL_OUT` 传参，会真实滚动屏幕，仅限测试使用）。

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
- Windows：`windows/SnapFlow.Windows/` 为独立 .NET 8 WinForms 实现（早期里程碑曾仅在 Mac 交叉编译、未真机验证）。此后 Windows 原生分支持续迭代，现已公开发布 [`v0.3.1-windows-preview`](https://github.com/jackeyunjie/snapflow/releases/tag/v0.3.1-windows-preview)（版本 `0.3.1-preview.1`，commit `c28fb29`，分支 `feature/windows-ux-sync-beta2`），包含截图标注、本机 OCR、MP4/GIF 有声录屏、双模式长截图（0.3.1 拼接扫描提速）、`table-shot` 剪贴板表格分带图、带 `availableCapabilities` 动态自报的 `doctor` 与 JSON CLI，并已在 Windows 真机验收（范围与边界见上方下载区及 Release 说明）。

## 明确未包含

公开 `v0.3.0-beta.9`（build 14）在 `v0.3.0-beta.8`（纯录屏面板、不限分钟手动停、单窗口遮挡隔离与全局系统声、M4A 导出、DeepSeek 文字稿、已有视频转文字稿入口、问题反馈）之上新增截图即复制纯图、`T` 键本机提取文字、框选原地标注、智能备选区域与重录上次区域、外置红框与可拖计时胶囊、防混淆播放器与可选定时自动停；旧公开 `v0.3.0-beta.8`（build 11）不含本组 Beta 9 改动，`beta.7` 及更早不含纯录屏面板与文字稿能力。按设计**刻意不包含**在软件本体内的有：视频号链接解析/下载、AI 摘要、自动总结成 Skill、Obsidian 写入、后台自动转写、MP3 导出（只承诺 M4A）。其他尚未包含/完成的：视频编辑、云分享、团队协作、账号系统和自动更新；Apple Developer ID 正式签名与公证；30/60/120 分钟全程录满验收（本次真机实测手动停止跨 1 分钟约 63 秒与 CLI 2 分钟 120 秒跑满）；真实 Key 云端转写（本机有 Key 时按 Release 说明实测范围为准，无 Key 时仅本地 Mock HTTP 全链路验证）；默认的「妙记式免确认自动转写」开关（当前为每次确认费用，Pro 商业化仍按 LICENSE 标注为未开售、不预售、不收定金）。Windows 各预览版的真机范围与能力差异以各自 Release 说明为准；`Resources/BETA-README.txt` 随 DMG 更新，旧公开 Release 的说明保持原样。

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
- `record` 仅在用户明确要求后启动：`--duration` 为 1–120 秒，默认输出 `.mp4`（`--mode fullscreen` 也支持 `.gif`）；帧率 1–30、GIF 宽度 160–1920，默认 12 fps 与 960 像素。CLI 默认 `--audio none`，MP4 可选 `system`、`microphone`、`mix`；GIF 只允许 `none`。麦克风/混音须先在 App 授权，CLI 不弹权限框。
- `record --duration-minutes N` 只支持 MP4，`N` 为 **1–120 整数直接可用**（不再要求 `--allow-experimental-duration`；该 flag 仍可传但不构成门槛），按 300 秒分段并原生合流并输出 `timeline.json`（紧凑媒体时间轴，`timeBasis` 为 `capture`）。`--duration` 与 `--duration-minutes` 互斥。本版真机实测 `record --duration-minutes 2 --audio system` 不带实验标记跑满成功（H.264 `120.10s` + AAC `120.06s`，`partial=false`，exit 0）；30/60/120 分钟全程本次未跑满。CLI `record` 不提供无限挂起，但若给定长 `--duration-minutes` 上限，可用 `SIGINT`/`SIGTERM` **优雅停止并保存已录成品**（退出码 0，`partial=false`、`stoppedEarly=true`）。
- `record --mode window --window-id <id>`（`windowID` 来自 `windows list --json`）：后台静默录制指定窗口 **MP4**（不激活目标窗口、不切桌面、被遮挡仍只录该窗口，最小化会停画面），支持 `--duration` 或 `--duration-minutes`。`--mode area` / `--rect` 在 CLI 仍保持显式 `NOT_IMPLEMENTED` 拒绝、绝不退化为全屏录制（手动框选录屏请用 GUI 面板「手动框选区域」）。
- `transcribe <video.mp4>` 把已有 `.mp4` 转成 `.txt`：**不加 `--confirm-cost`（或加 `--dry-run`）只输出预算 JSON**（时长、段数、按 0.78 元/小时估算费用，`dryRun:true`、`networkUsed:false`，零网络零扣费）；显式加 `--confirm-cost` 才读取 Key 上传非静音 16 kHz 单声道 WAV 段到 DeepSeek 官方 `api.deepseek.com` 转写并写本地 `.txt`（Key 优先读可选环境变量 `SNAPFLOW_DEEPSEEK_API_KEY` 供脚本/CI 注入，未设则读 App 自己存入钥匙串的 `SnapFlow.DeepSeek` 条目）（默认视频同目录 `<名>-文字稿.txt` 重名递增；`--output` 需 `.txt` 且默认防覆盖）。返回含 `txtPath`、`txtSha256`、`completedSegments`、`failedSegments`、`skippedSilentSegments`、`reusedFromCacheSegments`、`partial`。未配 Key 退出码 2 `INVALID_INPUT` 零网络；全部段失败退出码 5 且不写 `.txt`；部分成功返回退出码 0 但 `partial:true`，需检查 `failedSegments` 并可用同命令重试补传（成功段读 marker 不重传）。
- `doctor.result.displays` 返回平台显示器 ID、全局物理几何、缩放比例和主屏标记；Mac 使用 CGDisplayID，不能照抄 Windows 的显示器序号。
- `windows list --json` 自 `0.3.0-beta.7` 起列出所有真实应用主窗口（含当前不在前台、被遮挡或位于其他桌面 Space 的窗口，已过滤系统辅助窗与子进程容器窗）；`capture --mode window --window-id <id>` 会自动激活对应 App 切到窗口所在桌面、置前稳定后截出完整窗口，因此即使目标窗口此刻被 Kimi Code 挡住或在另一桌面也能直接截到。
- 长截图由用户在 App 界面主动启动（`⌃⌥1` 框选后点工具条「长截图」或按 `L`，或菜单「滚动截图…」后框选并按 Enter/✓）；公开包 `0.3.0-beta.6` 默认在 App 内自动滚动并在到底后自动完成（权限不足时改由用户手动滚轮、程序自动拼接），结果进 Quick Access。面向 Agent 的标准 CLI 子命令仍不提供后台滚动或自动滚屏；`--scroll-capture-run` 等内部诊断参数仅限开发测试，Agent 不应调用它们驱动屏幕滚动。
- CLI 不自动请求权限、不启动菜单栏或热键、从不写剪贴板（仅 `table-shot` 显式加 `--clipboard` 时只读剪贴板表格，其余命令不读剪贴板）；缺权限时返回 `PERMISSION_REQUIRED`，由用户打开 App 授权。
- 编辑操作支持样式、箭头、矩形、椭圆、文字、序号、高亮、画笔、像素化和裁切；坐标为图像像素、顶部原点。

给 Agent 的操作流程和六个示例见 `skills/snapflow/SKILL.md`。该 Skill 只使用仓库内 CLI，不上传、不删除、不发消息、不做后台监控；整表导出只访问用户明确给出的公开链接。

**Windows CLI 对应入口**：解压预览包后调用目录内 `SnapFlow.Windows.Cli.exe`（独立控制台程序，输出 JSON）。包内 `先读我.txt` 列出的子命令包括 `doctor`、`windows list`、`capture`（支持 `--non-interactive --rect`）、`ocr`、`history`、`record`（MP4/GIF、系统声/麦克风/混音、分钟分段）、`scroll`（支持 `--rect ... --automatic --non-interactive` 非交互滚动长截图）、`table-shot`（参数与 Mac 契约对齐：`--clipboard`/`--input`、`--layout banded|full|both`、`--band-width` 560–2400 默认 1160、`--dry-run`、`--overwrite`），以及知识萃取与本地服务方向的 `ingest`、`jobs`、`kb search`、`serve`（这些高级子命令沿用 2026-12-20 Windows 历史验收，本轮未重跑）。Agent 在 Windows 上应先跑 `doctor --json` 并优先读 **`availableCapabilities`**（本机此刻可用能力子集）决定可调用哪些功能，失败原因看 `capabilityDetails`；注意：Windows `table-shot` 文件输入同样只支持 UTF-8 Markdown/TSV/CSV（不支持 HTML 文件），`rowCount` 为不含表头的数据行数，其文档列出的 `table-shot` 退出码为 `0` 成功 / `2` 参数或输入无表格 / `4` 输入文件不存在 / `5` 渲染编码失败 / `6` 输出已存在未加 `--overwrite`；Windows `doctor --json` 的 `--display` 是 Windows `Screen.AllScreens` 本地序号，不能当作 Mac `CGDisplayID` 使用。面向 Agent 的 Mac 官方 Skill（`skills/snapflow/SKILL.md`）目前按 Mac 路径与参数编写，在 Windows 上让 Agent 调用时应改为调用 `SnapFlow.Windows.Cli.exe` 并核对包内说明。

## 使用

1. 从欢迎页点“开始区域截图”，或按 `⌃⌥1`。
2. macOS 请求屏幕录制权限时，按自己的意愿授权。截图只在本机处理。
3. 截图完成后，右下角悬浮卡可以直接复制、另存、编辑或钉图。
4. 在 Quick Access 的“更多”菜单中可做 OCR 或“复制给 AI”。
5. 编辑器中的像素化会进入最终导出像素，但仍建议分享前人工检查敏感信息。

录屏默认从菜单栏「录制视频…」、欢迎页主按钮「录制视频 MP4」或快捷键 `⌃⌥R` 进入新面板：点卡片选屏幕/窗口（或「手动框选区域」确认选区），选声音（默认系统声音）、大小（默认原始尺寸）与鼠标开关后点「● 开始录制」；底部没有分钟下拉框，录制中显示深色非激活悬浮控制舱，点「■ 停止并保存」（或再按 `⌃⌥R`）结束并在保存卡片导出 M4A 或确认后导出文字稿；「取消」需二次确认且不发布成品。需要 GIF 或帧率微调请用菜单「高级录制参数（GIF / 帧率）…」。长截图可从 `⌃⌥1` 框选后的工具条「长截图」按钮（或快捷键 `L`）启动，也可从菜单栏选择「滚动截图…」后框选一次并点「长截图」/✓ 或按 Enter。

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
.build/debug/SnapFlow --selection-scroll-toolbar-smoke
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
- `ScrollCaptureController` / `ScrollStepPlanner` / `ScrollStitcher`：长截图会话与非抢焦悬浮控制条、闭环自适应滚动步长、空间分块重叠拼接与安全上限。
- `WebTableExporter` / `TableExportOutput` / `Resources/FeishuPublicTable.js`：独立公开网页会话、结构化记录与附件提取、整表快照及安全目录发布。
- `TableGridParser` / `ClipboardTableLoader` / `TableSnapshotRenderer`：剪贴板 HTML 表格与 Markdown/TSV/CSV 文本解析、分带/整宽 HTML 排版与 WebKit 高清快照。
- `windows/SnapFlow.Windows/`：独立 .NET 8 WinForms 实现，真机结果以 Windows 环境验收记录为准，不由 Mac 结果代偿。
- `AppDelegate` / `HotKeyService`：菜单栏、文件关联、快捷键和权限恢复。

设计见 `docs/superpowers/specs/2026-12-02-snapflow-v01-design.md`；实施计划见 `docs/superpowers/plans/2026-12-02-snapflow-v01.md`。本轮升级设计与计划见 `docs/superpowers/specs/2026-12-06-capture-upgrade-design.md`、`docs/superpowers/plans/2026-12-06-capture-upgrade.md`。
