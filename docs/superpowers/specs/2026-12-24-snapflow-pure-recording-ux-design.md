# SnapFlow 纯截图录屏版交互重构设计（飞书式选择 + 前后台录并存 + 去 2 分钟）

日期：2026-12-24
状态：已确认（2026-12-24 用户批准，并确认甲 A：录完卡片导出 DeepSeek 官方 ASR 文字稿）
适用工程：`windows/SnapFlow.Windows/SnapFlow.Windows.csproj`（net8 主线）与 `SnapFlow.Windows.Legacy.csproj`（net48 Legacy）共用 UI 代码
交互原型参照：`C:\Users\55473\Desktop\SnapFlow界面预览\SnapFlow纯录屏界面预览-双击打开.html` 及同目录 `1`～`6` 号 PNG（原型仅作视觉参考，真实界面按本 spec 规则实现并适配低分辨率屏幕）

## 1. 背景与目标

用户在实际使用中被现有录屏界面反复卡住（均已核对源码）：

- 主窗口 `MainForm`（`Program.cs:32-40`）没有「录屏」按钮，说明文字未写录屏快捷键 `Ctrl+Alt+R`。
- `RegionSelectionForm` 分钟框默认写死 `Value = 2`（`:13`），计时显示 `elapsed / 00:02:00` 到点自动停。
- MP4/GIF 拖框后松手立即 `Confirm()` 偷跑开录（`:160`）；点「当前屏幕」在 MP4 下立即开录（`:68`）；未框选点「开始」静默 `return`（`:179`）。
- 全窗 `Opacity = 0.72` 把工具条与文字压灰；工具条为 `Dock = Top` 通栏白条，提示 Label 混在按钮末尾（`:39-45, 73`）；选框只有 2px 蓝线且框内外一样暗。
- 录制中屏幕上无任何区域标记，只剩右下角 `SnapFlow 录制` 白底小窗（`RecordingControlForm.cs`）。
- 录完保存到 `AppData\Local\SnapFlow\Recordings\` 且文件名带 32 位 GUID（`RecordingTypes.cs:89-90`）。
- `build.ps1` 不把 `ffmpeg.exe/ffprobe.exe` 打进发布包，而 `FfmpegMediaService.Find` 只查环境变量和 `PATH` 不查软件目录（`FfmpegMediaService.cs:88-107`），换机后分段合并报「未找到 ffmpeg」。

目标：把 SnapFlow 做成**纯本地、零 Key、零云端上传、开箱即用的截图录屏工具**，同时保留**前台录**（选屏幕 / 手动框区域）与**单窗口后台录**（选窗口，被遮挡也能录），彻底去掉 MP4 的 2 分钟默认限制。

## 2. 范围边界

### 本次做

1. 主窗口改版：加醒目的「录制视频 MP4」入口并明示全部快捷键。
2. 新增飞书会议「共享」式录制选择面板（屏幕卡、窗口缩略图卡、手动框选入口、智能推荐预选）。
3. 重写 `RegionSelectionForm` 视觉与鼠标交互（三层分离、实体深色工具条、松手不偷跑、可微调、无分钟框）。
4. 改版录制中控制舱 `RecordingControlForm`（深色实体面板、只往上计时、固定位置规则、防误丢确认、窗口最小化守护、`Ctrl+Alt+R` 停止保存）。
5. 录制启动参数与保存路径改造（MP4 不限时长、窗口捕获接通 `WindowId`、可读文件名、存到 `视频\SnapFlow`、干净保存卡片）。
6. 打包与查找自带 `ffmpeg/ffprobe`（主线包），长录分段合并后清理临时分段目录。
7. **【P0 最高优先级，先于界面落地】修复录音音轨采样丢失/挖洞与音画时间戳错位 Bug**（2026-12-24 真实录音 1 分钟转写实测中发现并定位，详见第 7A 节），确保录多长视频就有多长连续真实声音（含 `Mix` 混音路径）。
8. 录完保存卡片增加 **`导出声音`** 按钮（把 MP4 音轨单独导出为音频文件，纯本地用 ffmpeg 完成）。
9. **录完保存卡片增加 `导出文字稿` 按钮（甲方案）**：采用 **DeepSeek 官方语音识别（ASR）接口**（用户已自备 DeepSeek API Key），将录制音频切片上传到 DeepSeek 官方接口转写，导出**纯文字稿 `.txt`** 到视频同目录。平时录屏纯本地离线；**只有用户亲手点「导出文字稿」并确认后**才上传音频（详见第 7B 节）。

### 明确不做（本期排除）

- **知识萃取 / AI 摘要笔记 / 调用 LLM 总结文字稿 / 写 Obsidian / 自动后台转写**：全部不进 SnapFlow（用户已选定方案 C，另作独立软件）。DeepSeek 文字对话模型**不用于**本期；只用 DeepSeek 官方 ASR 接口把声音转成纯文字 `.txt` 交还给用户自己处理。
- **其他第三方 ASR 接口 / 本机离线 Whisper 模型内置**：本期只接 DeepSeek 官方 ASR（用户已有 Key）；本机自带免费识别器实测不可用且时间戳漂移（见 7A），不用于文字稿功能。
- **多窗口拼接 / 多选窗口**：不做。
- **录制暂停 / 续录**：不做（`IRecordingSession` 只有 `StartAsync/StopAsync/CancelAsync`，避免改动编码器与合并链路）。
- **鼠标在屏幕上悬停识别窗口点选**（手动框选界面不做窗口嗅探，选窗口统一走选择面板缩略图卡或搜索框）。
- **CLI `record` 参数语义变更**：`AgentCLI.cs` 的 `--duration`（1–120 秒）与 `--duration-minutes`（1–默认120 分钟）保持原行为，外部调用方（含 Kimi Code）零影响。
- **GIF 时长放开**：GIF 体积与内存风险大，仍保留最长 120 秒限制并在界面明示，且 GIF 无声（与原契约一致）。
- **录制中截图（2026-12-25 用户明确决策：先不做）**：用户试用后反馈「这个需求不刚性，我还是继续试用、先不做」，进入候选区不实现；当前版本保留录制中 `StartAreaCaptureAsync` 的拦截提示。未来仅当用户在真实使用中明确提出「录制中必须频繁截图」时，再评估「控制舱截图按钮 / 排除视频捕获的选框截图 / 工作条是否可入截图」方案。

## 3. 默认决策（用户未单独指定的小项，已按稳妥值设定，可改）

| 项目 | 默认值 | 说明 |
|---|---|---|
| 界面风格 | 按桌面预览的干净版飞书式面板 + 深色实体工具条/控制舱 | 配色：面板白底、蓝主色 `#3370FF`、录制红 `#F54A45`、工具条 `#22252B` 白字 |
| 暂停按钮 | 无 | 控制舱按钮仅 `■ 停止并保存`、`放弃`（放弃需确认） |
| 默认声音 | 系统声音（`RecordingAudioMode.System`） | 与原软件 `audioSelector.SelectedIndex = 0` 一致；可一键切换为麦克风、系统声音+麦克风、静音 |
| 默认输出大小 | 原始大小 | 可选 `1080P（1920×1080）`、`720P（1280×720）`，等比缩放不变形（黑边补齐） |
| 鼠标指针 | 显示（`ShowCursor = true`） | 选择面板可切换显示/隐藏（WGC 路径已支持 `IsCursorCaptureEnabled`；GDI 路径保持原行为） |
| 文字稿引擎 | DeepSeek 官方 ASR（`POST https://api.deepseek.com/v1/tools/asr`） | 用户已确认「甲 A」：按钮在录完卡片，用其自有 DeepSeek Key；Key 经 DPAPI 加密存本机；端点域名代码写死官方地址 |

## 4. 界面与交互契约

### 4.1 主窗口（`Program.cs` 的 `MainForm`）

- 标题：`SnapFlow 截图与录屏`，保留最小尺寸 `680×420`、默认 `820×540`（按内容自适应高度，必要时加 `AutoScroll` 防低分屏裁切）。
- 顶部两张并排大卡片（可点击）：
  - 蓝色卡：`📷 截图`，快捷键徽标 `Ctrl + Alt + S`，副文案「区域框选 / 窗口 / 全屏」→ 调 `StartAreaCapture(CaptureMode.Screenshot)`（进入 4.3 新框选界面）。
  - 红色卡：`🎥 录制视频 MP4`，快捷键徽标 `Ctrl + Alt + R`，副文案「不限时长，手动停止 · 可单窗口后台录」→ 打开 4.2 的 `RecordingPickerForm`。
- 次级按钮行：`长截图` `窗口截图` `全屏截图` `GIF 动图` `剪贴板表格出分带图 Ctrl+Alt+T`（保留原有功能入口，点击行为不变：`GIF 动图` 调 `StartAreaCapture(CaptureMode.Gif)`）。
- 文件夹卡：`📁 录制视频保存位置：此电脑 → 视频 (Videos) → SnapFlow` + 按钮 `打开文件夹`（打开或创建该目录）。
- 底部工具入口：`截图历史` `录制与截图历史`（沿用现有 `mediaHistory` / `history` 入口或合并说明）、`快捷键设置`。
- 底部蓝色提示条：`录腾讯会议 3 步：点「录制视频 MP4」→ 点选「腾讯会议」卡片点「开始录制」→ 开完点「停止并保存」（想连着框选就按 Ctrl+Alt+S 后切到「录屏」）。`

### 4.2 录制选择面板（新增 `RecordingPickerForm.cs`，点「录制视频 MP4」或按 `Ctrl+Alt+R` 打开）

模态 `ShowDialog` 实体窗口（普通边框、白底、可缩放、`TopMost` 不需要强制，保持普通窗口层级避免开会时遮挡骚扰），点「取消」或右上角 `✕` 返回 `DialogResult.Cancel`，主窗口重新 `Show()`。

**自适应屏幕尺寸（保护 1366×768 等 Win7 老本）**：
- 目标尺寸 `1080×700`，但宽高上限分别为 `当前屏幕 WorkingArea.Width - 32` 和 `WorkingArea.Height - 24`；最小尺寸 `(920, 580)` 与工作区尺寸取小。
- 面板用外层主容器 `TableLayoutPanel`（Header 固定行高、内容区 `Percent 100` 且 `AutoScroll = true`、底部参数操作栏固定行高）保证**无论屏幕多矮，底部「开始录制」栏永远固定可见，内容区卡片可滚动**，绝不把主按钮顶出屏幕外。

**内容区从上到下**：
1. 标题行：`🎥 选择录制内容` + 副标「点卡片选屏幕或窗口」+ 右侧搜索输入框（占位「🔍 搜窗口名，如：微信」，实时过滤窗口卡片，匹配 `Application` 与 `Title`，不区分大小写；输入时不打断焦点与光标）。
2. 智能推荐条（浅蓝 `#EEF4FF` 圆角横条）：
   - 智能推荐命中窗口时：`✨ 智能推荐：已自动选中当前活动窗口「{窗口名}」，可直接点开始`；若用户已手动改选其他项，则右侧提供 `恢复智能推荐` 按钮。
   - 智能推荐命中屏幕时（前台是桌面等无法匹配窗口时）：`✨ 智能推荐：已为你选中鼠标所在显示器「{屏幕名}」`。
3. 分区一 `▣ 前台录屏幕（录整个显示器，上面显示什么就录什么）`：
   - 为 `Screen.AllScreens` 每台显示器生成一张屏幕卡（缩略图、名称如 `屏幕 1（主屏）` / `屏幕 2`、分辨率 `宽 × 高 像素`）。屏幕缩略图用 `capture.CaptureFullscreen(displayIndex)` 立即截取缩略图并释放原大图。
   - 右侧一张虚线卡片 `✂️ 手动框选区域（自己拖鼠标框一块）`。
4. 分区二 `▤ 单窗口后台录（只录选中的窗口，前台可继续办公）`（右侧说明随系统能力变化，见下）：
   - 数据来自 `capture.ListWindows()`（`ListWindows()` 本身的排序与返回结构**不改**，避免影响 CLI `windows` 命令和 `WindowPickerForm`）；面板内部排序副本把 `Id == 当前前台窗口句柄` 的项放第一，其余保持原顺序。最多展示前 24 个窗口（过滤最小化窗口：`IsIconic(hwnd)` 的窗口不在卡片列表显示，避免选中一个最小化窗口导致黑屏）。
   - 每张卡片显示：缩略图（异步加载，骨架先显示应用名与图标；用 `capture.CaptureWindow(id)` 抓原图后等比缩到 `252×162` 像素并立即 `Dispose` 原图，切回 UI 线程更新；窗体关闭时通过 `CancellationTokenSource` 取消未完成的缩略图任务并释放全部已缓存 `Image`）、应用名、窗口短标题（超 14 字截断加省略号）、像素尺寸 `W × H`。
   - 分区右侧说明按捕获能力区分：
     - 真窗口捕获可用（`#if !NETFRAMEWORK` 且 `!OsVersionGate.UseGdiCaptureSource`）：`被其他窗口盖住也不影响录制，但别点最小化（最小化会停画面）`。
     - Legacy 或强制 GDI（`#if NETFRAMEWORK` 或 `OsVersionGate.UseGdiCaptureSource`）：`当前为兼容抓屏模式：录制窗口所在屏幕区域，录制中请勿遮挡或移动窗口`。

**底部固定参数栏（白灰底 `#F8F9FB` 带顶部 1px 分隔线，只放参数，绝无分钟框）**：
- 第一行：声音下拉（`系统声音`默认、`麦克风`、`系统声音 + 麦克风`、`静音`，仅 MP4 用途显示）+ `录制大小` 三选一按钮（`原始 {W}×{H}` / `1080P` / `720P`，默认原始）+ `鼠标指针` 开关（默认显示）。
- 第二行：实时摘要（如 `已选：腾讯会议（窗口 2000×1292）→ 输出 2000×1292（原始尺寸） · 单窗口后台录 · ⏱ 不限时长`；若所选大小预设与原始相同仍显示所选预设文案；未选时红字提示 `⚠️ 请先点选一个屏幕或窗口卡片，或点「手动框选区域」`）。
- 第三行小字灰字：`📁 保存位置：此电脑 → 视频 (Videos) → SnapFlow 文件夹`。
- 右侧固定两按钮：`取消`、蓝色主按钮 `● 开始录制`。

**点击「开始录制」行为**：
- 未选任何卡：只把第二行摘要切为红字错误提示（不弹模态报错框、不关闭面板）。
- 选中窗口卡：先检查 `IsWindow(hwnd)`（若窗口已被用户关掉，刷新窗口卡片列表并红字提示 `该窗口已关闭，请重新选择`），通过后返回 `DialogResult.OK`，并封装 `RecordingLaunchRequest`（见 5.1）。
- 选中屏幕卡：返回 `RecordingLaunchRequest`（类型 `Display`，`DisplayIndex` 为该卡显示器序号，`Region` 为该屏 `Bounds`，`SourceLabel = 屏幕录制`）。
- 点击「手动框选区域」卡：本面板先 `Hide()`，打开 `RegionSelectionForm(CaptureMode.Mp4)`（4.3）：
  - 框选取消（Esc）：本面板重新 `Show()` 回到选择面板（用户不会一下退回主窗口找不着北）。
  - 框选确认且模式为 `Mp4`：返回 `RecordingLaunchRequest`（类型 `Region`，`Region` 为框选矩形，`DisplayIndex` 为框选中心点所在显示器序号，`SourceLabel = 区域录制`）。
  - 若用户在框选工具条把模式切成了 `截图 / 长截图 / GIF` 并确认：按所选模式走原截图/长截图/GIF 流程（框选界面四种模式互通，与原来习惯兼容）。

### 4.3 改版框选界面 `RegionSelectionForm.cs`（截图 / 长截图 / MP4 / GIF 共用）

**实现方式（避免 WinForms 透明陷阱）**：
- 进入时先用 `capture.CaptureRegion(SystemInformation.VirtualScreen)` 抓一张全屏静态截图保存为字段 `backgroundImage`（窗体关闭时 `Dispose`），全屏窗体 `FormBorderStyle.None`、`Opacity = 1.0`（**必须改为 1.0**，这样所有子控件 100% 不透明）、`DoubleBuffered = true`、`KeyPreview = true`、`ShowInTaskbar = false`、`TopMost = true`。
- `OnPaint` 先绘制 `backgroundImage`（对齐 `VirtualScreen` 原点），再画四块 `Color.FromArgb(122, 0, 0, 0)`（约 48% 不透明黑）遮罩覆盖选框外区域，再用 `g.SetClip(localRect)` 在选框内重绘一次原图对应区域（选框内 100% 原色明亮清晰、框外变暗），最后画 3px `#3370FF` 边框、8 个手柄（4 角 + 4 边中点，`12×12` 白底蓝框方块）和左上角深色尺寸徽标（`{W} × {H} 像素`，物理像素，宽高用整数）。
- 工具条与提示胶囊都是**全屏窗体内的固定尺寸子控件**（因主窗 `Opacity=1.0`，子控件颜色 100% 实心，不会发灰）：
  - `hintPanel`（白底圆角视觉 Panel + 纯文字 Label，高度 36，不放任何按钮）：显示当前模式一句提示（MP4：「松手不会开录 · 拖边角可微调 · 点下方『开始录制』或按 Enter」；截图/长截图/GIF 给对应短句），位置在选框正上方外侧 10px 居中（上方空间不足 46px 时放到工具条上方 8px）。
  - `toolPanel`（深色实心 `BackColor = #22252B`、`ForeColor = White` 的固定尺寸 `Panel`，**不 `Dock=Top`、不 `FlowLayoutPanel` Wrap**，内部控件按计算好的固定 `Location` 一字排开不折行），内容从左到右：
    `截图` `长截图` `录屏` `GIF` 四个分段切换按钮（当前模式高亮蓝底白字）｜（MP4 时显示）声音下拉框（170px）｜（MP4 时显示）绿色标签 `不限时长 · 手动停`（GIF 时显示橙色标签 `GIF 最长 2 分钟`）｜`全屏` 按钮｜主按钮（MP4 红底 `● 开始录制`，其他模式蓝底 `✓ 完成截图` / `✓ 开始长截图` / `✓ 开始 GIF`）｜`取消` 小按钮。
  - 工具条总宽度按内容计算约 `860px`（小于 1366px 老屏宽度），高度 `58px`。定位规则：优先放选框正下方外侧 12px 居中；若下方剩余高度不够（含任务栏工作区），放选框正上方外侧 12px 居中；若上下都不够（如全屏选框），固定在屏幕底部 `WorkingArea` 居中偏上 64px 处。水平方向始终夹在屏幕 `WorkingArea` 左右边界内。
- **彻底删除 `durationSelector`（NumericUpDown）与 `durationLabel` 控件**。
- `SelectedDurationSeconds` 改为：`SelectedMode == CaptureMode.Mp4 ? 86400 : 120`（86400 秒 = 24 小时安全上限，仅供内部到点保护，不显示给用户）。

**鼠标与键盘行为**：
- `OnMouseDown`：若按下点在工具条/提示条区域（子控件自身处理点击，主窗 `OnMouseDown` 不会被触发；注意子控件空白处点击须拦截，给 `toolPanel` 与 `hintPanel` 的 `MouseDown` 订阅空处理并设 `Capture`，确保不会穿透成新画选框）。非工具条区域：
  - 若命中 8 个手柄 8px 半径热区 → 进入对应方向缩放（支持边中点单边缩放、角点双向缩放），记录 `resizeAnchor`（对侧固定点）与缩放方向。
  - 否则若点在现有选框内部（选框 `W>=4 && H>=4`）→ 进入**整体拖动选框**模式（`movingSelection = true`，记录偏移量）。
  - 其余位置按下 → 开始新画选框（`dragging = true`）。
- `OnMouseUp`：**只结束当前拖拽/移动/缩放状态并刷新重绘，绝不调用 `Confirm()`**。任何模式（含 MP4、GIF）松手都不偷跑。
- `全屏` 按钮点击：只把 `selected` 设为鼠标当前所在屏幕的 `Bounds` 并刷新重绘，**不立即 `Confirm()`**。
- `Confirm()`：当 `selected.Width < 4 || selected.Height < 4` 时，在 `toolPanel` 上方显示醒目的红底白字提示标签「请先用鼠标拖出一块区域，或点工具条上的『全屏』」（`errorLabel.Visible = true`，3 秒后或下次框选时隐藏）并 `return`，**不再静默无反应**；选区有效时隐藏错误提示，设置 `DialogResult.OK` 并 `Close()`。
- 键盘：`Enter` 调 `Confirm()`；`Esc` 设置 `DialogResult.Cancel` 并 `Close()`；方向键（无 Ctrl）将选框整体微移 1px（有 Ctrl 移动 10px，选框有效时），提升微调手感。

### 4.4 录制中控制舱（重写 `RecordingControlForm.cs`）

- 外观：`FormBorderStyle.None`、`StartPosition.Manual`、`TopMost = true`、`ShowInTaskbar = false`、新属性 `ShowWithoutActivation` 重写返回 `true`（点击停止/放弃按钮外的空白状态区不抢前台应用焦点；按钮正常可点）。深色实心圆角底 `#1F2329`（在 `OnPaint` 自绘圆角矩形边框与背景，`BackColor` 用 `#1F2329` 防闪烁），约 `width = 680, height = 74`（按内容自适应宽度但固定不换行）。
- 左侧状态区（鼠标按住此区可拖动控制舱换位，松手后停留原位）：
  - 闪烁红点（用现有 200ms `Timer` 奇偶切换透明度/画亮暗红点）+ `正在录制`（粗体白字）+ 第二行小字 `范围 {W}×{H} · {窗口名或屏幕名} · {音频模式中文}`。
  - 大号计时 Label：显示 `recorder.Elapsed` 格式化 `hh:mm:ss`（固定宽防抖动），**彻底去掉 `/ {duration}`**。
- 右侧操作区（之间画 1px 竖分隔线）：
  - `■ 停止并保存`（红底白字大按钮，`Click` 调 `Finish(false)` 即 `recorder.StopAsync()`）。
  - `放弃`（灰字小按钮，`Click` 弹 `MessageBox.Show(this, $"确定丢弃已录的 {elapsed} 吗？丢弃后无法恢复。", "放弃录屏", MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2)`，默认焦点在「否」，选「是」才调 `Finish(true)` 走 `CancelAsync()`）。
  - 不再显示 `暂停` 按钮。
- 位置规则（不再写死主屏右下角）：
  - 目标为区域/窗口且非全屏：优先放目标矩形正下方外侧 12px 水平居中（夹在当前屏幕工作区水平边界内）；下方空间不足控制舱高度 + 12px 时放目标矩形正上方外侧 12px；上下都不够时放当前屏幕 `WorkingArea` 底部居中。
  - 目标为整屏：放该屏 `WorkingArea` 底部居中。
- 捕获排除与防入镜：
  - 保留现有 `OnHandleCreated` 中 `if (OsVersionGate.SupportsExcludeFromCapture) SetWindowDisplayAffinity(Handle, 0x00000011);`（Win10 2004+ 控制舱不进 WGC/屏幕画面）。
  - 若不支持排除捕获（如 Win7 Legacy GDI）且控制舱与录制区域相交：把控制舱挤到录制区域外或屏幕最底部边缘，并在状态第二行追加短提示 `按 Ctrl+Alt+R 可停止`；若全屏录制实在避不开，允许相交但必须在用户首次全屏录制时于开始前的选择面板/提示中说明「此系统不支持控制舱画面排除，可按 Ctrl+Alt+R 盲停」。
- 关闭保护：重写 `OnFormClosing`（沿用现有逻辑）：若是用户点系统关闭且任务仍在录制（本期为无边框窗体，无系统关闭按钮，但 `Alt+F4` 仍可触发），调 `recorder.StopAsync()`（**保存已录内容而不是丢弃！** 现有代码 `CancelAsync()` 在误关时会丢掉全部录制，改为 `StopAsync` 保存更安全；只有点「放弃」并二次确认才 `CancelAsync`）。

### 4.5 `Ctrl+Alt+R` 录制中再按一次 = 停止并保存

在 `MainForm` 中，当前 `hotkeys.CaptureRequested` 处理（`Program.cs:50`）：当 `eventArgs.Mode == CaptureMode.Mp4` 且 `activeRecorder is not null` 且 `activeRecorder.State` 为 `Preparing` 或 `Recording` 时，不弹「已有录制任务」对话框、不新开框选，直接异步调用 `recordingControl.Finish(false)` 停止并保存。其他模式重复触发仍按原逻辑忽略并提示。

### 4.6 录完保存卡片（改版 `RecordingCompletionForm.cs`）

- 普通实体白底圆角视觉窗（保留标准边框方便关闭），尺寸约 `600×340`（不超出工作区），居中显示。
- 绿色勾图标区：标题 `✅ 录屏已保存！时长 {mm:ss（超 1 小时 hh:mm:ss）}`，副标题一行 `{MP4} · {宽}×{高} 像素 · {文件大小 MB，1 位小数} · {音频中文说明}`（去掉帧数/字节数/掉帧数/SHA 等技术堆叠）。
- 路径框：第一行加粗人话 `位置：此电脑 → 视频 (Videos) → SnapFlow 文件夹`，第二行加粗文件名 `腾讯会议-20261224-213000.mp4`（示例），第三行小字等宽完整路径（只读）。
- 底部按钮区（两行布局，整齐清晰）：
  - 第一行 3 个主按钮（等宽横排）：
    1. `▶ 播放视频`（蓝色主按钮）：`Process.Start(new ProcessStartInfo(descriptor.Path) { UseShellExecute = true })` 调系统默认播放器；失败时在底部状态行显示原因（不崩程序）。
    2. `🎵 导出声音`：把 MP4 音轨单独导出到同目录（见 7A「导出声音」）；找不到 ffmpeg 时按钮禁用并在提示里写明原因（Win7 Legacy 未自带 ffmpeg 时禁用并提示「兼容版未内置音频转换组件」）。若该次录制为静音模式（`AudioMode.None` 或 `HasAudio == false`），按钮禁用并提示「本次录制未包含声音」。
    3. `📝 导出文字稿`（DeepSeek 官方 ASR，见 7B）：流程与音频按钮一致（无声录制或缺 ffmpeg 时禁用并说明原因；未配 Key 首次弹出 Key 设置窗；已配 Key 每次导出前弹「上传与费用确认窗」）。
  - 第二行：`📋 复制视频文件`（沿用 `MediaHistory().CopyFile`）与 `打开文件夹`（沿用 `OpenContainingDirectory`）两个普通次要按钮，以及下方一行状态提示文字（显示导出进度/结果/错误原因，**所有导出操作都不额外弹模态成功框打断用户**）。
- 另在主窗口次级工具行增加小按钮 `语音转写设置`（打开 7B 的 DeepSeek Key 设置对话框，供用户提前配置、测试或更换 Key）。

## 5. 底层接口与数据流改动

### 5.1 新增不可变启动请求 `RecordingLaunchRequest`（可放 `RecordingTypes.cs` 或独立小文件）

字段：
- `CaptureTargetKind Kind`（枚举：`Region`, `Window`, `Display`）。
- `Rectangle? Region`（`Kind == Region` 时非空，或 `Display` 时该屏 `Bounds`；`Window` 在 WGC 下可为空）。
- `long WindowId`（`Kind == Window` 时非 0）。
- `int DisplayIndex`（目标所在显示器序号）。
- `string SourceLabel`（用于文件名：`腾讯会议` / `屏幕录制` / `区域录制` 等可读标签）。
- `RecordingAudioMode AudioMode`、`bool ShowCursor`、`int OutputWidth`、`int OutputHeight`（原始大小传 `0, 0`；1080P 传 `1920, 1080`；720P 传 `1280, 720`）。

**从请求到 `RecordingOptions` 的映射（写成纯静态方法 `RecordingOptions BuildRecordingOptions(CaptureMode mode, RecordingLaunchRequest req, bool useTrueWindowCapture)` 便于单测）**：
- `format`：`Mp4`（`GIF` 走原 `RecordingOptions`，`DurationSeconds = 120`、`AudioMode = None`）。
- `DurationSeconds`：MP4 固定 `86400`（20 万秒以内均在 validator `1..86400` 允许范围）。
- **真窗口捕获判定**：`useTrueWindowCapture = req.Kind == CaptureTargetKind.Window && !OsVersionGate.UseGdiCaptureSource`（注意 `ScreenRecorder.CreateFrameSource()` 在 `NETFRAMEWORK` 下恒返回 GDI，故在 `Program.cs` 调用处须满足 `#if !NETFRAMEWORK` 且 `!OsVersionGate.UseGdiCaptureSource` 才传 `useTrueWindowCapture = true`）。
  - `useTrueWindowCapture == true`：`Region = null`，`WindowId = req.WindowId`，`DisplayIndex = req.DisplayIndex`。此时 `WindowsGraphicsCaptureSource` 走 `CreateForWindow(hwnd)`，`CaptureRectangle` 返回整窗（已有代码 `:57-60, :148`），实现**被遮挡也只录该窗口**。
  - `useTrueWindowCapture == false`（Legacy 或强制 GDI）：`WindowId = 0`，`Region = 实时 GetWindowRect(hwnd)` 得到的窗口矩形（若窗口中途已关闭则直接报错提示重选）。此时录的是该屏幕区域（GDI 抓屏会带入遮挡物，UI 已如实提示）。
- `OutputWidth` / `OutputHeight`：透传给 `RecordingOptions` 新字段（默认 `0` 表示自动尺寸）。

### 5.2 `RecordingOptions` 与 `ScreenRecorder` 改动（最小兼容）

- `RecordingOptions` 记录末尾追加两个带默认值的位置参数：`int OutputWidth = 0, int OutputHeight = 0`（放在 `long WindowId = 0` 之后）。所有现有构造调用（`Program.cs`、`SegmentedRecordingService`、`BrowserPlaybackSource`、`AgentCLI.cs`）不传这两参数时行为完全不变。
- `RecordingOptionsValidator.Validate` 补充：`OutputWidth` 与 `OutputHeight` 要么都为 `0`，要么都在 `160..3840` 范围内，否则抛 `INVALID_INPUT`「输出尺寸超出支持范围（160–3840）」。另加：若 `options.WindowId != 0` 且窗口句柄无效（用 `IsWindow` 检查，跨平台/单元测试可通过纯辅助函数或仅在录制启动时检查），启动时给出中文错误 `目标窗口已关闭，请重新选择录制窗口`。
- `ScreenRecorder.StartAsync`（`:50-54`）创建 `Mp4Sink` 的尺寸：当 `recordingOptions.OutputWidth > 0 && recordingOptions.OutputHeight > 0` 时使用这两个值作为 `frameSize`；否则沿用 `GdiCaptureSource.ResolveCaptureRect(recordingOptions).Size`。
- `Mp4Sink.Scale`（`:190-199`）改为**等比缩放、黑边补齐**：若输入尺寸与目标 `Width×Height` 完全一致直接返回拷贝；否则先新建 `Width×Height` 位图并用黑色填满，按比例 `scale = Math.Min((double)Width / source.Width, (double)Height / source.Height)` 计算居中绘制矩形（宽高向下取偶、起点居中），用 `HighQualityBicubic` 绘制。这样窗口比例与 16:9 不同时不会拉伸变形，且任意时刻窗口被拖动改变大小后新帧尺寸变了也**不会弄坏编码器尺寸**（`Mp4Sink` 固定输出分辨率）。

### 5.3 录制服务选择（`Program.cs`）

- **MP4 在主线（`#if !NETFRAMEWORK`）**：一律使用 `new SegmentedRecordingService()`（每 300 秒自动分段落盘保护，手动点停即中断循环并把已录段合并成一个 MP4）。`DurationSeconds = 86400` 对应 288 段容量上限，正常手动停在任意时刻立即收尾。
- **MP4 在 Legacy（`#if NETFRAMEWORK`）**：本期使用 `new ScreenRecorder()` 单段直录（`DurationSeconds = 86400`），手动点停 `StopAsync()` 由 Media Foundation 正常封装收尾出 MP4，**不依赖 ffmpeg 合并**。理由：Win7 上 bundled ffmpeg 兼容性尚未真机验证，单段直录能把「去掉 2 分钟限制」先稳稳交付，不引入新崩溃点；同时 Legacy 包不强制增加 ffmpeg 体积（保持小体积）。Legacy 界面/说明书如实注明：「兼容版长时间录制请避免强制关机/断电，重要录制建议分段手动保存」。
- `SegmentedRecordingService` 合并收尾加固：
  - `Merge` 成功后（`outputPath` 存在且长度 > 0）尝试删除临时分段工作目录 `work`（`.segments` 目录）；删除失败静默忽略（不抛出异常影响已生成 MP4 返回）。
  - 若 `Merge` 失败或抛错：保留 `work` 目录不动（现有 `PARTIAL_OUTPUT` 已带分段保留路径提示，方便找回），不清理现场。
- `ScreenRecorder` 手动 `StopAsync` 提前结束分段循环时，`SegmentedRecordingService.cs:77` 已有 `stopRequested ? await recorder.StopAsync() : ...` 分支，能将当前未录满 5 分钟的尾段正确收尾计入 `timeline.Segments` 后合并——保持不变。

### 5.4 保存路径与文件名（替换 GUI 的 `RecordingOptionsValidator.NewOutputPath` 调用）

新增静态方法 `RecordingOutputPaths.CreateDefaultPath(string sourceLabel, RecordingFormat format)`：
- 目录：`Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyVideos), "SnapFlow")`（`MyVideos` 在用户配置目录下即「视频 (Videos)」库对应物理目录，系统语言中文/英文都对），不存在则 `Directory.CreateDirectory`。
- 文件名：`{SanitizeLabel(sourceLabel)}-{DateTime.Now:yyyyMMdd-HHmmss}{RecordingOptionsValidator.Extension(format)}`。
  - `SanitizeLabel`（纯静态可单测）：去掉路径非法字符 `\/:*?"<>|` 与控制字符、去掉首尾空格与点、多个连续空白合并为一个空格，截断到 24 个字符；结果为空则回退 `录屏`。
  - 若目标文件已存在（同一秒重录等），追加 `-2`、`-3` 递增直到不重名，**永不覆盖已有文件**。
- `RecordingOptionsValidator.NewOutputPath` 保留不动，继续供 CLI 或旧逻辑兼容调用。

### 5.5 智能推荐与窗口句柄辅助

在 `CaptureService` 或新增内部静态辅助类中提供（`user32.dll` P/Invoke，`IsWindow`、`IsIconic`、`GetForegroundWindow`）：
- `GetForegroundWindowHandle()` → `long`（返回 `GetForegroundWindow().ToInt64()`）。
- 智能推荐选择纯逻辑（可单测）：传入 `IReadOnlyList<WindowInfo> windows`、`long foregroundHwnd`、`Rectangle cursorBounds`：
  - 若 `windows` 中存在 `w.Id == foregroundHwnd && !IsMinimized` 的项 → 推荐该项（默认 `pickerSel` 选中该窗口卡，显示智能推荐横幅）。
  - 否则推荐 `DisplayIndex` 等于 `Screen.FromPoint(cursorPosition)` 对应显示器序号的屏幕卡（纯函数用传入的 `cursorDisplayIndex` 参数传入，保证单测不依赖真屏幕）。
- 窗口句柄打开检查、最小化检查走同一辅助方法，供 `RecordingPickerForm` 和录制守护定时器共用。

## 6. 窗口最小化守护（仅真窗口捕获 `WindowId != 0` 时启用）

在 `MainForm`（或 `RecordingControlForm` 持有回调）启动一个 `System.Windows.Forms.Timer`（间隔 2000ms），仅当当前活动录制是 `Window` 真窗口捕获且状态为 `Recording` 时工作：
- 若 `!IsWindow(hwnd)`（目标窗口被关闭）：自动调 `activeRecorder.StopAsync()` 保存已录部分，停止守护计时器，保存完成后在保存卡片/提示里注明 `目标窗口已关闭，已为你保存此前录制的内容`（**不抛未处理异常、不把已录文件丢掉**）。
- 若 `IsIconic(hwnd)`（被最小化）：调用 `ShowWindow(hwnd, 4 /* SW_SHOWNOACTIVATE */)` 尝试**不抢焦点地恢复窗口显示**，并在控制舱副标题短暂提示 `已恢复被最小化的窗口（窗口最小化会停画面）`（5 秒后恢复原文案）。同时本轮弹一次非模态/轻提示（不反复弹窗骚扰，整个录制过程最多提示一次，或在状态栏文字提示）。
  - 实现注意：`SW_SHOWNOACTIVATE` 在多数 Win10/11 上对最小化窗口可不激活还原；**必须在真机测试中专门验收「最小化后能恢复且前台焦点不被抢走」**。若真机实测 `SW_SHOWNOACTIVATE` 不能还原最小化窗口，则降级为 `ShowWindow(hwnd, 9 /* SW_RESTORE */)`，并在恢复后立刻将焦点还给之前的前台窗口（`GetForegroundWindow` 先记录句柄、`SetForegroundWindow(prevHwnd)` 归还焦点），代码注释标明原因。
- Legacy（`NETFRAMEWORK`）用 GDI 区域录时不启用此守护（因为录的是固定屏幕区域，窗口最小化后录到的是该区域后方画面——属于前台区域语义，Legacy 已在选择面板提示「请勿最小化/遮挡窗口」，不擅自改用户窗口状态）。**同时修正 Legacy 选择面板提示**：在 Legacy/GDI 下也提示「请勿遮挡或最小化该窗口」，保持提示与实际行为一致。

## 7A. P0 音频完整性修复与「导出声音」设计（实测证据驱动）

### 实测证据（2026-12-24，对桌面真实会议 `SnapFlow-Meeting-212601-saved.mp4` 只读检测）

- 容器标称音轨 `duration = 1800.20s`、视频 `duration = 1800.18s`（看起来同步）；但 AAC 包共 `78,636` 帧（每帧 1024 采样），**ffmpeg 纯解码出的真实 PCM 音频长度只有 `1677.57` 秒**——**少录了约 `122.6` 秒（6.8%）的真实声音采样**。
- 音频包 PTS 存在 **207 处大于 1.5 倍帧长的异常间隔** 和 **25 处重叠/非单调时间戳**。
- 在 3、12、22 分钟处精确切 60.00 秒连续 PCM 做波形检查：50ms 窗内近静音小块占比约 **8.4%**，波形中散布 **100–350ms 的静音洞**（声音被挖洞/吞字）。平均电平正常（RMS 约 6400），不是用户没开声音。
- 用软件现有 `WindowsSpeechTranscriptionProvider` 原脚本实测这些片段：60 秒只输出 16～49 个字的碎句（如「所而是那头这儿了我这儿而是我呕心儿……」「华华总哪儿呢远而近而远而是……」），**且脚本在只消费了 28.8s 或 46.9s 时因 `catch [InvalidOperationException]` / `$null` 直接 `break` 提前退出**，60 秒里有 13～31 秒根本没送进识别器。
- 结论：**一、录音器本身丢音频样本并产生时间戳跳变（P0 必修，直接影响会议录屏回放质量）；二、现有免费转写脚本有遇停顿提前退出 Bug，且 SAPI 引擎在该受损音频上输出完全不可用；三、自带识别是否能在修好声音后达到可用粗稿水平，必须在干净录音上重测后再下结论，不预设。** 完整证据保留在 `D:\work\snapflow\Artifacts\asr-test-1min\`。

### 根因定位（源码行号均已核对）

1. **音频时间戳用回调墙钟而非样本计数**：`WasapiAudioSource.cs:67` 用 `recordingClock()`（`clock.Elapsed` 回调执行时刻）作为每块 PCM 的 `Timestamp`，但 `AudioPcmConverter` 的 `Duration` 是样本数折算的真实时长；OS 音频回调触发时机与视频编码抢 CPU 时的调度抖动不一致。
2. **队列满直接丢真实声音帧**：`AudioFrameQueue.cs:28-31` 队列长度 ≥32 时 `queue.Dequeue()` 丢最老音频帧；`AudioMixer.cs:20` 混音队列同样超 32 直接丢。
3. **用墙钟位置裁剪真实样本、塞纯零静音**：`AudioFrameQueue.cs:60-76`（`WriteTimeline`）当 `frame.Timestamp < timelineEnd` 时，用 `Array.Copy` **从当前帧开头裁掉 `end - frame.Timestamp` 毫秒的真实采样**（`:68-75`）；当 `frame.Timestamp > end + 20ms` 时插入一段全零字节模拟静音（`:62-67`）。被丢的帧又使后续帧到达时钟进一步前跳，形成反复裁切，导致编码器收到的真实 PCM 总采样数缩水。
4. **音视频共用一把锁且视频在锁内做逐像素软件转换**：`Mp4Sink.cs:148` 与 `:180` 音视频 `AppendAsync` 都用同一把 `lock (sync)`；视频 `AppendAsync` 在锁内执行 `ToNv12`（`:224-234` 起的纯 C# 逐像素嵌套循环，2560×1600 约 410 万像素/帧），长时间占锁 → 音频写入线程 `AppendAudioAsync` 排队等锁 → 音频队列积压超 32 丢帧。
5. **错误时间戳直接写给编码器**：`Mp4Sink.cs:162-163` `SetSampleTime(frame.Timestamp)` / `SetSampleDuration(frame.Duration)` 按被裁切/塞零后的到达时间戳写入，Media Foundation 输出非连续 PTS，封装后容器时长与真实采样数脱节。

### 修复方案（最小、标准、可验证）

1. **音视频写流分锁**：`Mp4Sink` 将视频写入与音频写入拆成两把独立锁（`videoLock` 与 `audioLock`；`started/ended` 状态标志用轻量读写锁或 `volatile` + 收尾屏障保护，收尾 `Stop/Complete` 在停止接收新帧后排空两流并 `Finalize` 只执行一次）。音频 `WriteSample` 不再被视频 `ToNv12` 逐像素循环阻塞。
2. **音频队列改纯 FIFO 不丢帧**：`AudioFrameQueue` 移除 `WriteTimeline` 中所有按 `Timestamp` 裁剪样本（`:68-76`）和按 `Timestamp` 塞零静音（`:62-67`）的逻辑；队列容量从 32 提升到 `512` 个缓冲（约数秒余量），正常编码下不丢帧。若极端慢机仍触发容量上限，必须累加 `DroppedFrames` 并在录音结束 `RecordingDescriptor.DroppedAudioFrames` 如实上报。`CompleteAsync` 继续排空队列写出所有剩余帧后再结束。
3. **音频 PTS 改为样本计数器连续递增（核心）**：在音频输出侧维护 `long audioSamplesWritten`（立体声按「每通道采样帧数」计，48kHz 下每秒 48,000 个样本帧），每写出一块 PCM（样本帧数 `n = samples.Length / 4`）时：
   - 本次写入 PTS = `TimeSpan.FromSeconds((double)audioSamplesWritten / 48_000.0)`（换算用整数 ticks `audioSamplesWritten * TimeSpan.TicksPerSecond / 48_000` 避免浮点累积误差）；
   - Duration = `TimeSpan.FromTicks((long)n * TimeSpan.TicksPerSecond / 48_000)`；
   - 写完后 `audioSamplesWritten += n`。
   这样进入 `Mp4Sink` 的音频样本时间戳**严格连续、不重叠、无空洞**，编码出的 AAC 采样总时长与真实送入样本严格相等。`Mp4Sink.AppendAudioAsync` 增加一个可选的连续时间戳保障（或在调用前由队列/录音器统一重打连续时间戳，推荐在 `ScreenRecorder` 的音频写入管线出口统一重打 PTS，使 `ScreenRecorder` 单段与 `SegmentedRecordingService` 分段都受益）。
4. **启动偏移与音画同步**：以第一块有效 PCM 写入为音频零点（PTS 从 0 开始），视频第一帧时间戳基准保持现有 `clock.Elapsed` 机制；由于音频不再按到达抖动伸缩，录音全程音画漂移被限制在启动时刻的一次性偏移（几十毫秒级）内，不再随时间累积。
5. **`AudioMixer` 混音对齐**：在 `Mix`（系统声+麦克风）路径下，输入给混音器的两路 `Timestamp` 改用各自流的**样本序号时间戳**（每路各自维护已收样本数计数），使 `Mix` 里的 `relative = time - frame.Timestamp` 不再受回调抖动错位影响；同时提高混音输入队列上限至 256 并对单路短暂缺失补零时以实际输出样本数连续推进输出时间戳（与第 3 点输出重打 PTS 配合）。混音算法主体（按重叠区间采样相加截幅）保持不变，控制改动面。
6. **识别脚本 Bug 记录（不在本期主包实现文字稿，仅修复或隔离测试使用）**：`WindowsSpeechTranscriptionProvider` 的 PowerShell 脚本中 `catch [InvalidOperationException] { if ($items.Count -gt 0) { break } }` 与 `$null` 直接 `break` 会导致停顿后剩余音频不识别。由于本期不做文字稿功能、也不改 `ingest` 行为，本期**不修改** `WindowsSpeechTranscriptionProvider.cs` 的生产代码（保持 CLI `ingest` 行为不变）；后续做文字稿测试或独立软件时，再单独按异步 `RecognizeAsync` 事件模型重写该 Provider 并补单测。
7. **录完卡片状态提示增加音频健康信息（不显示技术帧数黑话）**：在 `RecordingCompletionForm` 状态区用一句人话展示音频健康——当 `descriptor.DroppedAudioFrames == 0` 时显示绿色小字 `✓ 音轨完整无丢帧`；当 `DroppedAudioFrames > 0` 时显示黄色小字 `⚠ 本次录音有少量音频丢帧，回放可能出现短暂卡顿`（具体丢帧数仍保留在 `RecordingDescriptor` 供诊断，不在卡片正文堆数字）。此健康提示与 4.6 的简洁标题副标题不冲突，放在按钮下方的状态提示区。

### 导出声音

新增静态辅助方法 `ExportAudioFromVideo(string videoPath, string targetFormat, IFfmpegLocator...)`（直接复用 `FfmpegMediaService` 的查找逻辑，给 `FfmpegMediaService` 增加一个公开方法 `ExportAudioAsync(string inputVideo, string outputAudio, string codecMode, CancellationToken)` 或在 GUI 层调用 `ExternalProcess`）：
- 默认导出 `.m4a`：`ffmpeg -v error -y -i "<mp4>" -vn -c:a copy "<m4a>"`（直接复制原 AAC 音轨，不重编码、无损、通常 < 2 秒完成）。
- 可选导出 `.mp3`：点击「导出声音」按钮弹出简单小菜单/两个按钮或 `SaveFileDialog` 过滤器（`M4A 无损音频（快，推荐）|*.m4a|MP3 通用音频|*.mp3`），默认文件名 `<视频文件名去扩展名>.m4a` 与视频同目录，已存在时询问覆盖或自动加序号（选自动加序号不覆盖，最稳）。
- MP3 命令：`ffmpeg -v error -y -i "<mp4>" -vn -c:a libmp3lame -q:a 4 "<mp3>"`（打包的 ffmpeg 构建须包含 `libmp3lame`；若打包的精简 ffmpeg 不带 `libmp3lame`，仅提供 `.m4a` 选项，打包脚本用 `-encoders` 校验并写明）。超时设为 10 分钟，后台 `Task.Run` 执行不卡 UI，按钮执行期间显示「正在导出…」防重复点击；完成后在状态行提示 `已导出声音：<完整路径>` 并提供「打开所在文件夹」。

### 7A 验收标准（修复后硬指标，纯后台可验证）

1. **时长 1:1**：用修复后的程序录 3 段各 60 秒 MP4（`--audio system` 系统声、`--audio mix` 混音、窗口模式 MP4 各一，录音源播放已知连续语音或 1kHz 测试音）：ffmpeg 解码纯 PCM 时长与视频流时长误差 **≤ 0.5 秒**（修复前 30 分钟偏差达 122 秒、60 秒偏差约 4 秒）。
2. **PTS 连续**：音频包相邻 PTS 间隔等于 AAC 帧时长（仅允许编码器收尾最后 1 帧正常差异），无 >1.5 倍帧长的空洞间隔、无重叠负间隔（对比修复前 207 处空洞 + 25 处重叠）。
3. **丢帧计数**：正常桌面负载下 `DroppedAudioFrames == 0`。
4. **导出声音**：录制完成后点「导出声音」导出 `.m4a`，用 ffprobe 验证可解码、时长与视频音轨一致（误差 ≤ 0.5 秒）。
5. **干净录音重测免费识别（后续文字稿决策依据）**：在时长对齐的新录音上截取 3 个 60 秒片段，用修正后的连续读取逻辑（仅测试脚本，不改生产 CLI）重跑 Windows 自带识别，把真实原文拿给用户看；同时如实告知 Whisper 本地方案作为对照选项，由用户看过两份样本后拍板文字稿是否进产品。

## 7B. DeepSeek 官方 ASR「导出文字稿」设计（甲方案）

### 官方接口事实（2026-12-24 读取 DeepSeek 官方文档核实）

来源：`https://api-docs.deepseek.com/zh-cn/guides/asr/` 与 `https://api-docs.deepseek.com/zh-cn/quick_start/pricing/`。

- 端点：`POST https://api.deepseek.com/v1/tools/asr`（一次请求发完整音频，非流式）。
- 鉴权与编码：Header `Authorization: Bearer <API_KEY>`；`multipart/form-data` 中字段名 **`file`**（无需 `model` 字段）。
- 音频格式：**16 位 PCM WAV**（采样率支持 8000/16000/22050/24000/32000/44100/48000）或 Ogg Opus（按文件内容判断）。声道支持单/双声道（双声道只认左声道，故我们统一转成单声道）。
- 硬限制：单文件 **最大 8 MiB**、**单条时长最长 120 秒**、上传需在 10 分钟内完成。
- 响应 JSON：`{"request_id": "...", "text": "完整转写文本", "duration_ms": 3200}` —— 只有整段 `text` 与音频总毫秒数，**无分句时间戳**（符合纯 `.txt` 文字稿需求）。
- 计费（官方公示，以用户账户后台实时价格为准）：刊例价 **0.78 元/小时音频**，限时 5 折 **0.39 元/小时音频**，精确到秒。
- 限速：单账号最多 **50 并发**，超出返回 `429`；其他错误码 `400`（格式不符/缺 file）、`408`（上传超时）、`413`（超 8 MiB）、`503`（繁忙）、`504`（识别超时）。

### 切片策略（严格满足 DeepSeek 限制，零压缩格式风险）

复用 `FfmpegMediaService` 现有的 `ExtractAudioAsync` 与 `SplitAudioAsync` 逻辑，但做参数化兼容（不改原方法默认行为以免影响旧 `ingest`）：
- `ExtractAudioAsync` 原实现输出 **16kHz 单声道 16-bit PCM WAV**（`-ac 1 -ar 16000 -c:a pcm_s16le`），正好符合 DeepSeek 支持格式。
- 给 `SplitAudioAsync(string audioPath, string directory, CancellationToken)` 增加一个带默认值的可选参数 `int segmentSeconds = 600`（默认 600 与原 `-segment_time 600` 完全一致，旧调用方行为不变）；DeepSeek 导出路径传 `segmentSeconds = 100`。
- 100 秒 16kHz 单声道 16-bit PCM WAV 理论大小约 `100 × 16000 × 2 + 44 ≈ 3.2 MB`，远小于 `8 MiB` 上限，且单段 100 秒 < `120` 秒上限，留足安全余量。切片命令输出扩展名为 `.wav`（DeepSeek 按内容判断格式，扩展名合规）。
- 临时切片目录放在系统临时目录 `%TEMP%\SnapFlowAsr\<Guid>\`：正常全部成功或用户取消时立即在 `finally` 中删除；若存在失败段且用户未取消，则**仅当本次保存卡片窗口仍打开期间**保留该目录供「重试未完成段」补传，当卡片窗口关闭（或重试全部成功）时立即清理删除该目录（不建后台守护清理器）。

### 专用客户端 `DeepSeekAsrClient`（独立新文件，不改旧 `OpenAiTranscriptionProvider`）

新建 `DeepSeekAsrClient.cs`（同时兼容 net48 与 net8，`HttpClient` 用法参照现有 `OpenAiTranscriptionProvider.cs`）：
- 常量端点：`private const string Endpoint = "https://api.deepseek.com/v1/tools/asr";`（**硬编码写死官方域名，设置界面不提供 URL 修改框**，杜绝用户被钓鱼指引改填假地址导致 Key 和会议音频外泄）。
- 单段调用 `TranscribeChunkAsync(string wavPath, string apiKey, CancellationToken ct)`：
  - 每次请求新建 `MultipartFormDataContent`，加入 `file`（`Content-Type: audio/wav`），**只传这一个字段**（不加 model / response_format / timestamp_granularities，避免 400）；
  - `HttpClient.Timeout` 设为 `TimeSpan.FromSeconds(150)`（略大于服务端 120 秒识别上限，留网络余量）；
  - 解析响应 JSON 的 `text` 字段（空字符串允许返回空串，例如纯静音段返回空是正常的，不当作失败）；失败时抛带状态码的 `DeepSeekAsrException(statusCode, friendlyMessage)`。
- **并发与重试**（批量 `TranscribeBatchAsync`）：
  - 用 `SemaphoreSlim(3, 3)` 限制**同时最多 3 个请求**（远低于官方 50 并发上限，对老机器网络也更温和）；
  - 对 `429`、`503`、`504`、`408` 以及 `HttpRequestException` 网络错误执行**指数退避重试**：第 1 次失败后等 2 秒、第 2 次等 5 秒、第 3 次等 10 秒，最多重试 3 次；重试间隔检查 `CancellationToken` 支持用户取消；
  - 对 `401 / 403`：提示 `DeepSeek API Key 无效或已过期，请在「语音转写设置」中检查更新`；对 `402`（若返回）及账户余额不足错误信息：提示 `DeepSeek 账户余额不足，请前往 DeepSeek 开放平台充值后重试`；对 `413`（理论上切片后不会发生）：提示 `音频切片超过大小限制`；这类客户端/鉴权错误不重试，直接标记该段失败并汇总。
- **进度与部分失败保护（不整批报废、不重复扣费）**：
  - 批量回调 `IProgress<AsrProgress>`（已完成段数 / 总段数 / 当前阶段），GUI 进度窗实时显示进度条与 `正在转写第 X / N 段…`；
  - 每处理完一段（含成功但内容为空白的静音段）立即把该段文本写入临时目录 `seg-0001.txt` 作为「已完成标记」（空白文本写空文件即代表已完成该静音段，后续重试判断用 `File.Exists(segPath)` 而不靠非空判断）；
  - 全部段尝试完毕后按顺序拼接写入最终文字稿（段落之间空一行），存在最终失败段时在对应位置插入占位行 `【第 X 段（约 mm:ss 起）转写失败：原因】` 并在状态区提供 `重试未完成段` 按钮（**仅当本次保存卡片仍打开时可用**，重试只发失败段、已成功段不重新上传；卡片关闭后临时切片目录清理，之后重新导出即整任务新跑一次，旧 `.txt` 不覆盖自动加序号保留）。

### 文字稿输出格式与文件位置

- 路径：与视频同一目录（`视频\SnapFlow\`），文件名为 `<视频文件名去扩展名>-文字稿.txt`；若文件已存在且不是当前任务重试生成的文件，自动追加 `-2`、`-3` 不覆盖。
- 编码：**UTF-8 with BOM**（`new UTF8Encoding(true)`），保证 Windows 7 / Windows 11 记事本双击直接打开中文不乱码。
- 内容：**干净的纯文字正文**（各段 `text.Trim()` 之间空一行分隔，不添加时间戳黑话、不添加 AI 总结、不插入 frontmatter——用户要纯文字版，拿去做任何用途都干净）。若存在失败段，按上文插入明确的失败占位说明。

### DeepSeek API Key 存储（DPAPI 加密，零明文落盘）

新建 `DeepSeekKeyStore.cs`（双框架兼容）：
- 存储文件：`%LOCALAPPDATA%\SnapFlow\deepseek-asr.key`（放在用户 AppData 下，不在仓库目录、不随任何压缩包分发）。
- 加密方式：通过 P/Invoke 调用 Windows 自带 `crypt32.dll` 的 **`CryptProtectData` / `CryptUnprotectData`**（DPAPI，`CRYPTPROTECT_UI_FORBIDDEN` 标志禁止系统弹确认框，`DataProtectionScope.CurrentUser` 等价范围，仅当前 Windows 用户账户可解密）——用 P/Invoke 而不引 `System.Security.Cryptography.ProtectedData` NuGet 包，避免给 net48 增加绑定重定向负担。
- 写入文件内容为密文的 Base64 字符串（不含 Key 明文、不含前后缀说明）；读取失败或文件不存在返回 `null`（视为未配置，弹设置窗让用户重新输入）。
- 保存设置小窗 `DeepSeekAsrSettingsForm`（主窗口「语音转写设置」按钮或首次点「导出文字稿」打开）：
  - 标签说明：`输入你的 DeepSeek API Key（仅保存在本机并加密，上传仅发送至 DeepSeek 官方接口 api.deepseek.com）`，下方小字显示官方 ASR 文档与获取 Key 控制台地址文字（不做可点击外跳骚扰或仅普通文字展示）；
  - Key 输入框默认 `PasswordChar = '●'`，旁边一个 `显示` 复选框可临时明文查看；
  - 按钮：`保存`（非空校验：`sk-` 开头或长度 ≥ 20 的宽松校验，不硬卡格式）、`清除已保存的 Key`（删除本机 `.key` 文件）、`关闭`。

### 导出文字稿交互流程（严格「主动点击 + 知情确认」）

1. 用户在录完卡片点 `📝 导出文字稿`：
   - 若视频无声（无音轨）或找不到 ffmpeg：状态行显示原因（如「兼容版未内置音频处理组件，暂不能转文字」），不弹错框轰炸。
   - 若未保存 DeepSeek Key：打开 `DeepSeekAsrSettingsForm`，保存成功才进入下一步；用户取消则停留在保存卡片。
2. **转写前确认窗（每次导出都弹一次，信息一目了然）**：普通小对话框显示：
   - 音频总时长（`约 XX 分 XX 秒`）与切片数（`将分成 N 段上传`）；
   - 上传目标：`DeepSeek 官方语音识别（api.deepseek.com）`；
   - 参考费用估算：按官方刊例价 `0.78 元/小时` 估算本次约 `¥X.XX` 元，并标注一行小字 `（官方常有折扣价，具体以 DeepSeek 官网实时价格与账户账单为准）`；
   - 隐私提醒：`音频将上传至 DeepSeek 云端服务器识别。请确认会议其他参会人同意将发言上传云端转写。`
   - 按钮：`确认并开始转写`（主蓝）与 `取消`。
3. 确认后弹出非模态进度小窗（不阻塞用户操作电脑其他窗口，`TopMost = false` 或按需置顶，带 `取消任务` 按钮调 `CancellationTokenSource.Cancel()`）：
   - 阶段文字：`正在抽取音频…` → `正在切片…` → `正在转写（已完成 X / N 段）` → `正在写入文字稿…`；
   - 用户点取消：尽快停止后续切片请求并清理本次临时目录（已写入的最终文件未生成则不产生半截假文件；失败段重试场景除外）。
4. 完成后在保存卡片状态区显示：`✅ 文字稿已生成：<完整路径>`，并提供两个文字按钮/小按钮：`打开文字稿`（`Process.Start` 用系统默认程序打开 `.txt`）和 `复制文字`（将完整文字稿文本读入剪贴板，提示「已复制文字稿内容，可直接粘贴到笔记或微信/飞书」）；若存在失败段，状态区显示黄色 `部分段落未完成（X 段已保留），点击此处重试未完成段`（不重复上传已成功段）。

### Legacy（Win7）边界

- 主线包自带 `ffmpeg.exe`（见第 7 节），`导出声音` 与 `导出文字稿` 完整可用。
- Legacy 默认不强制捆绑大体积 ffmpeg（保持 Win7 包小、单段录屏不依赖 ffmpeg）。若未在软件 `tools\ffmpeg\` 或 PATH 找到 `ffmpeg.exe`，Legacy 录完卡片上 `导出声音` 与 `导出文字稿` 按钮点击时给出明确说明：`当前兼容版未附带音频处理组件（ffmpeg），如需单独导出声音或转文字，请将支持 Win7 的 ffmpeg.exe 放入软件目录 tools\ffmpeg\ 下`（程序会在放入后自动识别，不用重启系统）。若用户后续要求 Win7 开箱即用文字稿，再为 Legacy 单独打包经过 Win7 SP1 实测的 ffmpeg 构建（压缩包增加约 20–35MB），届时只需补打包脚本参数与真机验收。

## 7. ffmpeg 自带与查找顺序（主线打包加固）

- `FfmpegMediaService.Find(string name)` 查找顺序改为（两个 `find` 共用同一候选列表逻辑）：
  1. `Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "tools", "ffmpeg", name)`
  2. `Path.Combine(AppDomain.CurrentDomain.BaseDirectory, name)`（兼容用户把 exe 放同目录）
  3. 环境变量 `SNAPFLOW_FFMPEG_DIR` 指向目录
  4. 系统 `PATH` 各目录（原有逻辑）
  使用 `AppDomain.CurrentDomain.BaseDirectory` 保证 net48 与 net8 都能编译（不使用 `AppContext` 以避免旧参考程序集差异）。
- `build.ps1` 修改：
  - 新增参数 `[string]$FfmpegDir = ""` 与 `[switch]$AllowMissingFfmpeg`（供开发调试）。
  - 构建后从 `$FfmpegDir`（未指定则从 PATH 查 `ffmpeg.exe` 所在目录）复制 `ffmpeg.exe` 和 `ffprobe.exe` 到 `$output\tools\ffmpeg\`；找不到时，若未加 `-AllowMissingFfmpeg` 直接 `throw` 终止构建（**不再打出缺 ffmpeg 的正式 ZIP**）。
  - 在 `tools\ffmpeg\` 写入 `ffmpeg-NOTICE.txt`：注明所打包 ffmpeg 二进制未修改、来源 URL（官方下载页或构建提供方链接）、GPL/LGPL 许可证说明与对应源码获取方式，并附带或复制许可证文本文件。
  - 主线版本号递增建议：`0.3.2-preview.1`（修改 `SnapFlow.Windows.csproj` 的 `<Version>`；Legacy 若同步 UI 改动则版本号也相应递增，具体发版号在打包前与用户确认）。
- 打包发布前验证：在隔离临时目录模拟「无 PATH ffmpeg」环境（`PATH` 只保留 `C:\Windows\System32` 后运行解压后目录内的 `SnapFlow.Windows.Cli.exe record --format mp4 --duration-minutes 3 --dry-run` 与真实短视频合并测试），确认自带 `tools\ffmpeg\ffmpeg.exe` 被命中并完成合并。

## 8. 双工程兼容纪律（net8 主线 + net48 Legacy 共用源码）

`SnapFlow.Windows.Legacy.csproj` 默认编译目录下除 `CliProgram.cs`、`AgentCLI.cs` 外的全部 `.cs` 文件，因此新增 `RecordingPickerForm.cs` 与修改的 `Program.cs` / `RegionSelectionForm.cs` / `RecordingControlForm.cs` / `RecordingTypes.cs` / `Mp4Sink.cs` / `ScreenRecorder.cs` / `SegmentedRecordingService.cs` / `CaptureService.cs` / `FfmpegMediaService.cs` **都会同时被两个工程编译**，必须遵守：

1. 不使用 net8 专属 API（如 `Task.WaitAsync`、`Stream.ReadExactly`、`DateOnly`、`Process.WaitForExitAsync(CancellationToken)` 直调等）；需要时复用项目已有 `Compat` 方法或 `#if NETFRAMEWORK` 分支（参照 `ExternalProcess.cs` 现有写法）。
2. 不使用 C# 12 里 net48 BCL 不支持的运行时特性（如默认参数 `params ReadOnlySpan` 等）；普通 record、`init` 已有 `LegacyRangePolyfills.cs` 支持可沿用，但新增 record 优先用简单 `sealed record` 位置参数或普通类属性（已有代码大量使用 record，保持同风格即可）。
3. WinForms 布局优先用基础 `Panel` / `Label` / `Button` / `ComboBox` / `TableLayoutPanel` 与明确 `Location`/`Size`，避免依赖 .NET 8 新控件属性；圆角绘制用 `System.Drawing.Drawing2D.GraphicsPath`。
4. 每次改动必须同时跑通两条编译命令：
   - 主线：`dotnet build windows/SnapFlow.Windows/SnapFlow.Windows.csproj -c Release`（或 `build.ps1 -FfmpegDir ...`）
   - Legacy：`windows/SnapFlow.Windows/build-legacy.ps1`（或 `dotnet build windows/SnapFlow.Windows/SnapFlow.Windows.Legacy.csproj -c Release`）

## 9. 错误处理与用户提示契约

| 场景 | 界面行为（不静默、不白录、不丢已录） |
|---|---|
| 框选界面没框选/框太小就点开始 | 工具条上方红底提示「请先拖出一块区域，或点『全屏』」，不关闭界面 |
| 选择面板未选卡就点开始 | 底部摘要变红字提示，不关闭面板 |
| 选择窗口在开始前已被关闭 | 刷新窗口列表并红字提示「该窗口已关闭，请重新选择」，不启动失败任务 |
| 窗口录制中被最小化 | 守护定时器自动无焦点恢复窗口显示并在状态区提示一次 |
| 窗口录制中窗口被关闭 | 自动停止并保存此前已录内容，保存卡片/提示注明原因 |
| 音频设备启动失败（如麦克风被独占/无设备） | 录制启动失败弹窗显示原始原因与建议，**不静默降级成无声录制**；提供「重试」或「改静音」指引（用户手动切换后重试） |
| 录制中用户按 `Alt+F4` 或误关控制舱 | 执行 `StopAsync` **保存已录内容**，绝不默认 `CancelAsync` 丢弃 |
| 用户点「放弃」 | 弹二次确认（默认按钮为「否/继续录」），确认才丢弃 |
| 合并分段失败（主线 ffmpeg 异常） | 已录分段保留在 `.segments` 目录并在错误提示中给出完整路径（沿用 `PARTIAL_OUTPUT` 机制） |
| 已有录制任务时再按 `Ctrl+Alt+R` | 直接停止并保存当前 MP4（见 4.5），不再弹「已有录制任务」模态框 |

## 10. 测试与验收方案

项目已有自研轻量测试工程（`windows/tests/OsVersionAndCompat.Tests/Program.cs` 等，`Exe` 控制台 `Run(name, Action)` + 退出码 0/1 模式），本次沿用同一风格新增纯逻辑测试工程，**不引入 xUnit/NUnit 新依赖、测试过程绝不弹出窗口**。

### 10.1 新增纯逻辑单测工程 `windows/tests/RecordingUxPlanner.Tests/`

`Program.cs` 引用主工程，测试纯静态方法（不涉及真实屏幕弹窗/录制）：
1. `Mp4DurationIsAlwaysManualStop`：任意 `RecordingLaunchRequest`（窗口/屏幕/区域）映射出的 MP4 `DurationSeconds == 86400`，且不含 120。
2. `WindowMapping_SelectsTrueWindowOnlyWhenWgcAvailable`：`useTrueWindowCapture = true` 时输出 `Region == null && WindowId == hwnd`；`false`（GDI/Legacy）时输出 `WindowId == 0 && Region` 等于窗口矩形。
3. `OutputSizePresets_Equal1080p720pAndOriginal`：原始预设传 `0,0`；1080P 传 `1920,1080`；720P 传 `1280,720`；`RecordingOptionsValidator.Validate` 对合法与非法尺寸（如 `150×100`）通过/拒绝符合预期。
4. `Mp4SinkScaleMath_LetterboxesWithoutDistortion`：把等比缩放居中矩形计算提取为纯静态方法 `ComputeFitRectangle(srcW, srcH, dstW, dstH)`（返回 `Rectangle`），断言：宽 2000 高 1292 → 目标 1920×1080 时高度为 1080、宽度按比例且居中、左右有黑边且不拉伸；宽 1000 高 500 转 1280×720 时上下留黑边。`Mp4Sink.Scale` 直接调用此纯函数。
5. `SanitizeLabel_RemovesIllegalCharsAndCapsLength`：输入含 `\/:*?"<>|`、控制符、超长中文（30+ 字）时输出合法文件名标签（无非法字符、长度 ≤ 24、非空兜底）。
6. `CreateDefaultPath_NeverOverwritesExisting`：在临时测试目录下预建同名文件时生成 `-2` 后缀新路径（目录参数注入以便测试不碰真实「视频」目录）。
7. `SmartRecommend_PicksForegroundWindowElseCursorDisplay`：前台句柄命中窗口列表时推荐该窗口；不在列表时推荐光标所在 `DisplayIndex` 屏幕。
8. `ToolbarAndDockPlacement_StayInsideWorkingArea`：给定常见 `WorkingArea`（`1920×1040`、`1366×728` 老本、全屏选框 `1280×752`）与目标选框，计算出的工具条/提示条/控制舱矩形均落在 `WorkingArea` 内，且非全屏时控制舱尽量与录制区域不相交（把定位算法做成纯静态函数接收 `Rectangle workingArea` 与 `Rectangle target` 参数以便无屏幕单测）。
9. `LegacyBuild_CompatibilityGate`（人工命令验证，不计入无头单测）：Legacy `net48` 工程 Release 构建零错误。
10. `DeepSeekSliceParams_WithinOfficialLimits`：验证切片参数常量 `SegmentSeconds == 100`（≤ 120 秒上限）且对应 WAV 理论字节数 `< 7.5 MiB`（远小于 8 MiB 官方上限）；`SplitAudioAsync` 默认 `segmentSeconds = 600` 与原默认一致（参数兼容保护）。
11. `DeepSeekErrorPolicy_RetryClassificationAndBackoff`：验证错误分类纯函数——`429/503/504/408` 与网络异常属于可重试且最多 3 次、退避秒数为 `2/5/10`；`401/403` 与 `400/413` 不重试且返回对应友好中文提示；空文本 `text: ""` 被解析为合法空段而非报错。
12. `DeepSeekKeyStore_DpapiRoundTrip`：本机加密写入临时测试路径后立即读取解回，断言与原字符串完全一致且磁盘文件内容**不包含明文 Key 子串**（测试用完即删临时测试文件，不读写用户真实 `.key`）。
13. `TranscriptMerge_MarksFailedChunksAndPreservesOrder`：输入若干段成功文本与失败段记录，断言拼接 `.txt` 文本顺序正确、失败位置有明确占位说明、文本为 UTF-8 with BOM（通过流字节头 `EF BB BF` 断言）。

### 10.2 编译与无头回归验收（开发机自动跑，不弹窗）

- 主线 `dotnet build ... -c Release` 通过；Legacy `build-legacy.ps1` 通过。
- 新测试工程 `dotnet run --project windows/tests/RecordingUxPlanner.Tests -c Release` 返回 0 且 `failed=0`；原有 `OsVersionAndCompat.Tests` 运行通过。
- `SnapFlow.Windows.Cli.exe ingest --dry-run` / `record --duration 10 --dry-run` 等 CLI 干跑确认未破坏现有 CLI JSON 契约。
- 主线 `build.ps1` 打包目录中存在 `tools/ffmpeg/ffmpeg.exe` 与 `ffprobe.exe` 及许可证说明；模拟干净 PATH 环境下 ffmpeg 能被发现。

### 10.3 真机 GUI 验收（须经用户同意时间，提前告知，绝不擅自弹窗/发按键）

安排在用户明确方便的时间，逐项确认（可由用户在旁边操作或明确授权后逐项验证）：
1. 主窗口显示红色「录制视频 MP4」按钮与快捷键；按 `Ctrl+Alt+R` 弹出选择面板。
2. 选择面板默认智能推荐选中前台窗口；搜索「微信」过滤正常；切换到 1366×768 分辨率或缩小窗口时底部「开始录制」按钮始终可见。
3. 选「腾讯会议」窗口卡开始录制：把微信窗口拖到腾讯会议上方完全盖住 30 秒 → 点停止保存 → 播放视频确认画面里**只有腾讯会议，没有微信遮挡画面、没有控制舱**，文件在 `视频\SnapFlow` 且文件名可读。
4. 录制中把腾讯会议最小化一次 → 观察软件在 2 秒内自动恢复窗口显示且**鼠标焦点仍留在原办公窗口**（若失败按 6 节降级逻辑修正）。
5. 录制中按 `Ctrl+Alt+R` → 正常停止并保存，时长正确。
6. 录一段超过 2 分钟（如 2 分 30 秒）的 MP4 → 确认不会在 2 分钟自动停止，手动点停后时长为 2:30 左右且文件可正常播放；合并成功后对应 `.segments` 目录已自动清理。
7. 手动框选 `Ctrl+Alt+R` 面板 → 手动框选：拖框松手不自动开录；拖 8 个手柄缩放、框内拖动移动均正常；没框选点开始就出红字提示；框选窗口下方/上方空间不足时工具条换边且不超出屏幕。
8. 点「放弃」弹出确认框且默认焦点在「否」；点 `Alt+F4` 关闭控制舱时已录内容被保存而非丢弃。
9. 选输出 `1080P` 录制非 16:9 窗口 → 视频分辨率为 `1920×1080`、画面等比有黑边不拉伸；点「复制视频文件」后能在微信输入框 `Ctrl+V` 粘贴出文件。
10. **P0 音频完整性验证**（无头/半自动可先做）：修复后录制 60 秒系统声视频，用 ffprobe/ffmpeg 纯解码测音频 PCM 时长与视频时长误差 ≤ 0.5 秒，`DroppedAudioFrames == 0`，PTS 无空洞跳变。
11. **DeepSeek 真实 Key 联调**（在设置页由用户本人或经授权录入 Key 到 DPAPI 存储，**Key 不通过聊天发送、不硬编码进任何脚本或代码**）：
    - 先在设置页保存 Key，对一段 20 秒左右的真实人声视频点「导出文字稿」，走完确认窗 → 后台转写 → 生成 `.txt`；
    - 用记事本双击打开确认中文无乱码（BOM 生效），文字内容与录音内容吻合度良好（DeepSeek 中文识别质量实测验收）；
    - 验证增量重试：模拟其中一段失败后重试，已成功段不重新上传（日志计数请求次数核对）。
    - 本次联调前先把音频切片与 Key 校验逻辑写好；联调若遇 DeepSeek 接口返回与文档差异，以官方最新响应为准修正并同步记录在本 spec。

## 11. 假设与风险说明

1. 本 spec 只改 GUI 交互路径与 GUI 使用的启动/输出辅助；CLI `AgentCLI.cs` 逻辑不改。
2. 真窗口捕获「被遮挡也干净」依赖 Windows Graphics Capture（Win10 1809+），主线默认走 WGC（`OsVersionGate.UseGdiCaptureSource == false`）；Win10 1809 或用户设置 `SNAPFLOW_FORCE_GDI_CAPTURE=1` 时自动走兼容区域录制并在选择面板提示「请勿遮挡/移动窗口」，界面文案与真实行为一致，不虚标。
3. Legacy（Win7/8.1 net48）本期保证「去 2 分钟、新框选面板、深色控制舱、好找文件」可用；Legacy 窗口模式是 GDI 录窗口所在矩形区域（不支持遮挡免疫），Legacy MP4 为单段直录不依赖 ffmpeg，尚未在真实 Win7 机器上做长录验收——对外发布说明里保持如实标注（延续之前手册「Legacy 尚未完成真实 Win7 真机验收」的诚实口径，除非后续补做）。
4. 桌面预览 HTML 中「2 块屏幕」「6 个固定窗口」是演示数据；真实实现动态读取 `Screen.AllScreens` 和 `ListWindows()`（几台显示器就几张卡，几个窗口就几张卡）。
5. 本轮只写本 spec 文档，不改产品代码；按仓库 `AGENTS.md` 纪律，git commit / push 均需用户明确点头后才执行。
