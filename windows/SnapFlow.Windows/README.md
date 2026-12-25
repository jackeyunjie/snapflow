# SnapFlow Windows 0.3.2-preview.3（纯录屏版）

> 当前版本 `0.3.2-preview.3`：主打**不限时长纯录屏**——像飞书会议「共享」一样选屏幕或单个窗口录屏，录完可单独**导出声音**（M4A/MP3）或用自己的 DeepSeek Key **导出文字稿**（纯文字 `.txt`）；同时保留截图、双模式长截图、`Ctrl+Alt+T` 宽表分带图、`doctor` 动态能力自检 CLI，并新增主窗口「问题反馈」一键复制脱敏诊断信息。发布包已自带 `tools\ffmpeg`（含 `libmp3lame`），无需另装 .NET 或 ffmpeg。

> **已停更 Windows 兼容分支（Legacy / .NET Framework 4.8）**：面向 Windows 7 SP1 / Windows 8.1 / 早期 Win10 的独立 `net48` 工程（线上已发布稳定轻量版为 `0.3.2-legacy.1`，OCR 用随包捆绑的 Tesseract，录屏帧源为 GDI 抓帧）见 `Legacy/README-Legacy.md`。本包是 Windows 10/11 主线版。

> Windows 原生内测预览版。目标为 Windows 10 19041+ x64，使用 .NET 8 WinForms；截图、长截图拼接、录屏、导出声音和 OCR 均在本机处理。只有当你主动点击「导出文字稿」并在确认弹窗点确定后，音频切片才会上传到你配置的 DeepSeek 官方语音识别接口。
> 本版真机验收环境为 Windows 11 23H2（内核 10.0.22631）、单显示器、150% DPI；多显示器、更多 DPI 组合仍在回归中。

## 功能

- **录制视频 MP4（主入口）**：主窗口红色「录制视频 MP4」大卡片，或快捷键 `Ctrl+Alt+R`，打开「选择录制内容」面板（和飞书会议共享一样点卡片选）：
  - 「屏幕」卡片：录整个显示器（上面显示什么录什么，适合录多窗口切换）。
  - 「窗口」卡片（带窗口缩略图、支持右上角搜索窗口名、智能推荐当前前台窗口）：只录选中的单个窗口；主线 WGC 可用时其他弹窗盖住也不影响录制画面（**不要最小化该窗口**，最小化会停画面，程序有守护恢复但保持窗口开着最稳）。若系统不支持 WGC 自动回退 GDI 兼容模式，面板标题会明确提示「勿遮挡、移动或最小化窗口」。
  - 也可点「手动框选区域」拖框录局部，或选 GIF 动图（无声）。
- **不限时长，没有 2 分钟限制**：面板里没有分钟设置框，一直录到你手动点深色控制舱「■ 停止并保存」或**再按一次 `Ctrl+Alt+R`**。内部每 300 秒分段录制、结束后自动无损合并并清理临时分段目录（内部单段防失控上限 24 小时；会议录 1~2 小时正常使用）。点「放弃」（带二次确认）则不发布成品；直接 Alt+F4 关控制舱按「停止并保存」处理。
- **声音四选一**：系统声音（默认）/ 麦克风 / 系统+麦克风 / 静音。MP4 音轨为 AAC 48 kHz 双声道；音频队列按样本序号连续排列并对纯静音断流补静音帧，保存卡片会显示「✓ 音轨完整无丢帧」或丢帧提示。
- **深色实体录制控制舱**：显示录制目标与 `hh:mm:ss` 计时，不抢焦点，带 `■ 停止并保存` 与 `放弃` 按钮。
- **录屏已保存卡片**（默认保存到 `此电脑 → 视频 (Videos) → SnapFlow`）：
  - `▶ 播放视频`、`📋 复制视频文件`、`打开所在文件夹`。
  - `🎵 导出声音`：把 MP4 音轨单独导出为 `.m4a`（默认，快且不重编码）或 `.mp3`（通用），本地用随包 ffmpeg 处理。
  - `📝 导出文字稿`：用 **DeepSeek 官方语音识别**（固定端点 `https://api.deepseek.com/v1/tools/asr`）转成**纯文字 `.txt`**（保存在视频同一文件夹，文件名 `<视频名>-文字稿.txt`，已存在自动加 `-2` 不覆盖）。先把音频切成约 100 秒段、并发 3 上传，失败段自动退避重试，支持「重试未完成段」和「取消转写」；完成后可点「打开文字稿」「复制文字」。静音片段自动跳过不上传。
  - **DeepSeek Key 管理**：首次点「导出文字稿」或主窗口「语音转写设置」粘贴你自己的 DeepSeek API Key，用 Windows DPAPI 加密存于本机 `%LOCALAPPDATA%\SnapFlow\deepseek-asr.key`（不明文落盘、不写日志）。每次转写都先弹窗列出音频时长、分段数、计费与隐私提示，**你亲手点确认才会上传音频**；不点确认绝不上传、不扣费。费用按你的 DeepSeek 账户标准收取。
  - 主窗口「已有视频转文字稿」按钮：选一个**以前录好的 MP4**，直接打开同一个导出工具（导出声音或转文字稿），不用重新录。
- **问题反馈（主窗口底部按钮）**：在本地生成纯文本预览（软件版本、Windows 版本与位数、物理内存总量/可用、主屏分辨率、内置 ffmpeg 状态、最近一次程序内报错摘要、你选填的一句话描述）；报错与描述里的 `sk-...`、`token`/`api_key`/`password`/`authorization` 自动替换成 `***`，报错最长保留 600 字。只有你亲手点「复制全部反馈信息」才放进剪贴板（去微信 `Ctrl+V` 发给作者），软件不上传任何信息，也不读取录音或文字稿内容。
- 全屏、窗口和区域截图；文字、箭头、撤销、PNG/JPEG 导出；完成并复制图片、复制文件；编辑器本机 OCR（需系统中文/英文 OCR 语言包）。
- 双模式长截图（`Ctrl+Alt+S` 后工具条选「长截图」或主窗口「长截图」按钮）：自动/手动滚动随时互切、暂停/继续；完成后进图片历史并弹结果卡。
- 剪贴板表格一键出图：`table-shot` CLI、主窗口「表格出图 Ctrl+Alt+T」「整宽表图」按钮；只读剪贴板，不改写剪贴板原文。
- 默认快捷键：`Ctrl+Alt+S` 区域截图（框选后点「完成截图」或按 Enter，松手不会自动开录/开截）、`Ctrl+Alt+R` 打开录制面板（录制中再按为停止并保存）、`Ctrl+Alt+T` 表格分带图；可在「快捷键设置」修改。

## 快速使用（录腾讯会议 / 网课 / 访谈）

1. **启动**：完整解压 ZIP 整个文件夹，双击里面的 `SnapFlow.Windows.exe`（无需安装 .NET；SmartScreen 蓝色提示点「更多信息」→「仍要运行」，无需关闭系统防护）。
2. **开录（3 步）**：点主窗口红色「录制视频 MP4」（或按 `Ctrl+Alt+R`）→ 在「屏幕」或「窗口」卡片里点选「腾讯会议」（声音默认「系统声音」，要用自己的话筒说话讲解就改成「系统+麦克风」）→ 点右下角「● 开始录制」。
3. **停录与导出**：开完会点屏幕上的深色控制条「■ 停止并保存」（或按 `Ctrl+Alt+R`）→ 在「录屏已保存」卡片点 `▶ 播放视频` 回看，或点 `🎵 导出声音` 拿 `.m4a`/`.mp3`，或点 `📝 导出文字稿`（首次按提示粘贴你的 DeepSeek Key、看清费用确认框点确认）拿同名 `-文字稿.txt`。

本机数据位置：

- 新录的 MP4 / GIF 与导出的文字稿：`%USERPROFILE%\Videos\SnapFlow`（即资源管理器「此电脑 → 视频 → SnapFlow」，可用 `SNAPFLOW_HOME` 改变应用数据根目录）
- 图片历史：`%LOCALAPPDATA%\SnapFlow\Captures`
- 快捷键设置：`%LOCALAPPDATA%\SnapFlow\settings.json`
- DeepSeek Key（DPAPI 加密）：`%LOCALAPPDATA%\SnapFlow\deepseek-asr.key`
- CLI 截图和录制只写显式 `--output`，不额外写 GUI 历史。

## 长截图（双模式）与边界

### 悬浮条与交互规格

- 入口：选区工具条按钮 `长截图`、确认按钮 `开始长截图`（内部 `CaptureMode.Scroll` 不变），主窗口工具栏也有 `长截图` 按钮。框选确认后只框选一次，不弹任何中间窗口、不要求二次框选，默认进入自动滚动。
- 悬浮条外观与位置：无边框圆角深色卡片，单行高约 60 逻辑像素、宽约 600–660 逻辑像素（按 DPI 缩放，本次 150% DPI 实测 600×60 逻辑像素 = 900×90 物理像素）。优先放在选区右侧 `region.Right + 16`，放不下则左侧 `region.Left - hudWidth - 16`，再否则上方或下方外侧；只有屏幕过窄迫不得已重叠时才启用 `SetWindowDisplayAffinity(WDA_EXCLUDEFROMCAPTURE=0x11)` 从捕获中排除。
- 永不抢焦点、不闪屏：`ShowWithoutActivation` + `WS_EX_NOACTIVATE (0x08000000)` + `WM_MOUSEACTIVATE` 返回 `MA_NOACTIVATE` 三重保护；全程只 `Show()` 一次、结束 `Close()` 一次，绝不逐帧 `Hide()/Show()`；按钮点击正常响应。
- 控件从左到右：两行状态文本（自动 `自动滚动 · 已拼 N 屏` / `高 H px · 到底自动完成`；手动 `手动滚动 · 已拼 N 屏` / `滚轮即拼 · 高 H px · 点 ✓ 结束`）、常驻互斥切换器 `自动滚动 | 手动滚动`（当前模式蓝色高亮）、自动专属 `暂停`（点击变 `继续`，手动模式隐藏）、蓝色 `✓ 完成` 与 `取消`。

### 双模式状态机规则

| 项目 | 自动滚动 | 手动滚动 |
|---|---|---|
| 滚轮来源 | 程序分块发送（每块 ≤3 格 `120` 刻度，块间 20ms 且每块前复检模式，切手动立即停止剩余格数） | 程序绝不发送任何滚轮、不移动鼠标；完全由用户滚轮决定 |
| 采样与拼接 | 发滚后每 65ms 抓样，连续两次采样像素完全一致即取正式帧（超时上限 600ms） | 每 100ms 与 `lastAccepted` 像素字节比对（快速去重），有差异才尝试 `Append` |
| 步长与重叠失配 | `ScrollStepPlanner` 闭环调节滚轮格数，目标新增像素比例在帧高 25%～60%（中心约 42%，`<0.12` 乘 1.4、`>0.80` 乘 0.72 并做带内引导）；`OVERLAP_UNRELIABLE` 时向上回滚约 55% 上一步滚量、步长乘 0.55 找回重叠重试；连续 4 次失败自动切到「手动滚动」并移动切换器高亮 | 重叠失败不推进 `lastAcceptedImage`，显示轻提示「滚慢半屏更稳」，不弹模态框；连续失败约 15 次用当前帧重新对齐内部锚点一次并保留此前全部已拼内容 |
| 不动 / UIPI 提示 | 发滚后画面连续不动时显示「目标窗口可能为管理员权限，可切『手动滚动』或以管理员身份运行 SnapFlow」提示（不硬重试死循环） | 权限或目标异常只提示，不自动结束 |
| 到底 / 上限 | 拼接器返回 `End`、连续新增像素低于帧高阈值（判到底）或达到 60 屏 / 120 秒 / 高度与像素上限时**自动完成并保存结束会话** | 到顶/到底/达上限只提示「已到边界 · 点 ✓ 结束」或上限提示，**不自动结束**，由用户主动点完成 |
| 键盘结束 | 会话期间按 Enter/Esc 结束（≥1 帧生成、0 帧取消）：`WH_KEYBOARD_LL` 仅在会话期间安装并只吞 Enter/Esc 两键，投递 UI 线程执行与「✓ 完成」相同路径 | 同左；GUI 默认开启（`EnableKeyboardHook` 默认 true），CLI 强制 false，测试环境默认关闭且可用环境变量 `SNAPFLOW_DISABLE_KEY_HOOK=1` 强制关闭 |

### 完成落点与拼接内核说明

- 完成（用户点击/按键或自动到底）后保存最终长图到 `%LOCALAPPDATA%\SnapFlow\Captures`（可用 `SNAPFLOW_HOME` 隔离）进入图片历史，弹出轻量 `ScrollResultForm`（「复制图片」「另存为」「打开所在目录」「关闭」），**不强制打开完整编辑器**；取消丢弃不保存、历史只新增最终长图。
- 底层仍复用 `ScrollStitcher`：`Append`/`ScrollUpdate` 签名、`Appended / Duplicate / End` 状态、连续重复判 `End`、60 屏 / 32,768 高度 / 50,000,000 像素上限与全部 `ScrollException.Code` 均保持不变；仅做两处有真机证据的最小内部修正并如实披露：
  1. `BestOverlap` 最小重叠候选从 `min(H/5, 96)`（约 7.5% 帧高）改为 `0.35×H`（35% 帧高重叠，即新增像素 ≤65%，覆盖规格要求的 25%～60% 目标步长区间）。原因：第 7 节周期徽标行测试页上，原版甚至对无动画精确 `scrollTo` 步进也会因 7%～11% 微小重叠行段只匹配公共后缀文字而误判真实重叠为「不可靠」并抛 `OVERLAP_UNRELIABLE`（或高置信错拼）。C# 基准实测：原参数在 11 步随机步长游走中出现 3 次 `OVERLAP_UNRELIABLE` 与 3 次错重叠追加；改为 35% 后 **0 异常、0 错重叠、渲染高度 6642 与地面真值 6642 完全一致**。注意：在选区含视口顶边 1px 固定深灰边线时，仍需选区顶部避开该固定边线（本测试顶部内缩 6 物理像素即全通过）。
  2. 新增内部方法 `internal void Reanchor(Bitmap image)`（不对外暴露 CLI 契约），仅供手动模式连续 15 次重叠失败后重新对齐内部参考帧且不丢弃已有 `segments`；未改动 `Append` 公开语义。控制器另增两个只读诊断计数属性 `ManualReanchorCount` 与 `ManualOverlapFailureCount`（不改状态）。
  3. `Difference` / `BestOverlap` 内层循环热路径做**等价性能优化**（打分公式、阈值、并列选取顺序与浮点累加顺序均不变）：去掉每次重叠分配 16 个 `Tile` 对象与 LINQ 排序（改用 `stackalloc` 定长数组与值类型结构体排序），采样列号与列桶号提到重叠循环外、行桶号提到行外计算（消除每次 `Append` 内层数百万次整数除法），每像素对比度在 `Raster` 内缓存只算一次（手动重试复用 `last` 时直接复用缓存）。实测零重叠场景 15 连败重对齐从 **9.55s 降到 3.46s**（单次失败迭代含 100ms 轮询约 220ms），手动滚轮追赶不丢帧能力提升，复测 S1 A–D 高度比与接缝精度不退化（见文末 2026-12-24 段）。

### 非交互滚动 CLI 兼容

- `scroll --rect x,y,width,height --automatic --non-interactive --output <png> --json` 参数、JSON 字段（`path/bytes/pixelWidth/pixelHeight/frameCount/duration/sha256`）与退出码语义保持兼容。
- 非交互内部同样使用自适应步长与稳定采样；遇到 `OVERLAP_UNRELIABLE` 会先回滚缩小步长重试，连续 4 次仍无可靠重叠时按原契约返回 `OVERLAP_UNRELIABLE`（退出码 5），不发布可疑长图。

## 剪贴板表格分带出图（`table-shot`）

补齐 Mac 宽表招牌能力到 Windows，与 Mac `TableShot` CLI 共用参数、结果字段与分带/解析语义（`rowCount` 与 Mac `TableGridModel.rowCount` 一致，指**数据行数（不含表头）**）。

### GUI 入口、快捷键与剪贴板纪律

- 主窗口工具栏新增两个按钮：「剪贴板表格出分带图」（`banded`）与「剪贴板表格出整宽图」（`full`）。
- 快捷键设置新增第 3 项「剪贴板表格分带图」，默认 **`Ctrl+Alt+T`**（避开 `Ctrl+Alt+S` 区域截图与 `Ctrl+Alt+R` 录制视频，三项两两不能相同），可在「快捷键设置」中修改并持久化到 `%LOCALAPPDATA%\SnapFlow\settings.json`。旧版只有两项快捷键的 `settings.json` 会自动补齐 `TableModifiers=Ctrl+Alt`、`TableKey=T`，不丢用户原有自定义键。这里默认 `Ctrl+Alt+T` 与 Mac 的 `Ctrl+Option+5` 不同，是有意沿用 Windows 现有自定义快捷键体系。
- **剪贴板纪律（重要）**：表格读取只读剪贴板（优先 Win32 读取原始 `HTML Format` 字节按 UTF-8 严格解码、失败回退 ANSI 代码页，其次回退读 `UnicodeText`；在 STA 线程完成，CLI 亦显式切 STA 线程取快照），**绝不改写剪贴板**。生成后原表格文字仍能继续粘贴到别处。
- 与剪贴板图片的一致行为约定（本机 Windows 版原先没有「打开剪贴板图片」工具栏入口，现选定的统一行为如下）：表格按钮与 `Ctrl+Alt+T` 只处理表格内容；当剪贴板无表格但含图片时，弹出明确提示「剪贴板里当前是图片而非表格……未改动剪贴板」，不抢占、不修改图片剪贴板，也不自动把图片转成其他处理。
- GUI 生成成功后把成品 PNG 保存进本机图片历史（`%LOCALAPPDATA%\SnapFlow\Captures`，可用 `SNAPFLOW_HOME` 隔离），并弹出轻量 `TableResultForm` 结果卡（显示布局、像素尺寸、保存路径，提供「复制图片」「另存为」「打开所在目录」「关闭」）。只有用户主动点击结果卡上的「复制图片」才会把图片写入剪贴板。

### 输入来源与解析规则

- 来源二选一：
  - `--clipboard`：优先读剪贴板 HTML（解析 `<!--StartFragment-->`/`<!--EndFragment-->` 注释标记取片段；无注释标记时回退解析 CF_HTML 头 `StartFragment:` / `EndFragment:` 按 UTF-8 字节偏移切片），用纯 C# 解析器提取**顶层最大面积**非隐藏 `<table>`；HTML 中无有效表格时回退剪贴板 `UnicodeText` 纯文本解析。
  - `--input <path>`：读取文件字节并用严格 UTF-8 解码（非 UTF-8 字节序列返回退出码 **2 / `INVALID_INPUT`**；支持 UTF-8 BOM），**仅解析 Markdown 管道表、TSV、CSV，不支持 HTML 文件输入**。
- 文本识别顺序：Markdown 管道表 → TSV → CSV。
  - Markdown：支持首尾竖线，跳过 `|---|` / `|:---|---:|` 分隔行，支持 `\|` 转义竖线（转为字面 `|`，非 `|` 的反斜杠序列保留反斜杠，与 Mac `splitPipeLine` 一致）。支持带分隔行的标准块与无分隔行但 ≥2 行含 `|` 的连续块两种识别路径。
  - TSV：过滤空白行后至少 2 行、首行列数 2–100、与首行同列数行占比 ≥80% 时取该列数组；`MakeModel` 统一补空/截断。
  - CSV：支持引号包裹字段内的逗号、换行与 `""` 双引号转义；至少 2 行、首行 ≥2 列后进入统一 `MakeModel` 网格规整（行短补 `""`、行长截到表头列数）。
- HTML `<table>` 纯解析器规则：
  - 隐藏判定：`hidden` 属性、`aria-hidden="true"`、内联 `style` 中 `display:none` 或 `visibility:hidden`（忽略大小写与空格）；判定沿祖先链向下传播（外层 `<div style="display:none">` 内整张表/行/单元格一并跳过）。纯解析器不启动浏览器、不执行外部 CSS 样式表或 JS 计算 `computed style`（与规格允许的内联隐藏纯解析方案一致；隐藏样式只写在外部 class 而未写内联的场景不在覆盖范围，见未验证项）。
  - `<br>` / `<br/>` 转为单元格内换行 `\n`；文本经 HTML 实体解码（`HtmlDecode`）、`\u00A0` 转普通空格、行内多余空格折叠与首尾去空白。
  - `colspan` / `rowspan` 展开网格对齐：值放在左上角原点格，其余被跨行/跨列覆盖的网格槽位一律填空字符串 `""`（跨行下方留空），与 Mac `TableSnapshotDiagnostics` 的 `rowspan` / `colspan` 断言逐格一致。
  - 避开嵌套内层表格（内层 `<table>` 既不参与外层行收集，也不把内层文字混入外层单元格）；顶层表按展开后网格 `非空有效行数 × 最小行格数` 面积排序取最大有效表（吸顶小克隆表若缺数据行或面积小会被过滤/落选）；首行作表头。
- 规格边界：列数 **2–100**（以表头列数为准），至少 **1 行非空数据**（全空数据行过滤，超过 **5000** 数据行截前 5000，缺列补 `""`；表头全空、列数 <2 或 >100 均判无表格）。

### 分带与 GDI+ 出图规则

- `--layout`：`banded`（默认）/ `full` / `both`。
- `--band-width`：默认 **1160**，整数范围 **560–2400**（非整数或越界返回 2 `INVALID_INPUT`）。
- 列宽估算与 Mac 公式一致：每列取样（表头 + 各数据行，每格最多前 6 行、每行最多前 60 个 Unicode 码点）最大视觉宽度（码点值 >255 计 `1.75`，否则计 `1.0`），`px = round(maxVisual × 8.5 + 34)`，夹紧在 **96～320** 逻辑像素。
- 贪心分组：锚点列宽取 `min(第0列宽, 200)`，其余列宽取 `min(列宽, 260)`；非锚点列加入时若 `组内除锚点外非空` 且 `当前组宽 + 新列宽 > 目标带宽` 则开新组；**每组开头重复第 0 列锚点**。`full` 不分组（`bandCount = 1`），自然逻辑宽 `max(200, round(Σ列宽))`。
- 标题与视觉（GDI+ 绘制，与 Mac 视觉体系一致）：
  - 浅灰蓝页面背景 `#f4f7fb`（外卡片边距 `28×26` 逻辑像素）、白底圆角表框（圆角 12、边框 `#dbe4f0`，带间距 20 逻辑像素）、表头 `#eef4fc` 浅蓝底加粗 `#0f172a` 文字、第 1 列锚点 `#f8fbff` 浅蓝底蓝字 `#1d4ed8` 加粗、网格线 `#e2e8f0`、单元格文字 `#1e293b`（字体 `Microsoft YaHei UI`，13.5 逻辑像素、1.5 倍行距、自动换行、`<br>` 换行保留）。
  - 标题条：分带首带深蓝 `#1d4ed8`、多带后续带青绿 `#0d9488`；整宽表对齐 Mac 用石板灰 `#334155`。单带标题 `表格（共 N 列）`，多带标题 `分带 i/N（含锚点列「<首列名>」，共 M 列）`（M 为该带含锚点的列数），整宽标题 `完整整宽表（N 列全展开 · 逻辑宽 Xpx）`。
- 输出像素：默认 **2 倍清晰度**渲染 PNG。单带宽度 `bandWidth + 2 + 2×28` 逻辑像素 → 默认带宽下约 **2436 物理像素宽**（实测 18 列 `banded` 输出精确为 **2436** 像素宽）。内存保护：设像素预算 **4500 万像素**且单边逻辑宽/高对应物理像素不超过 **32000**（同时满足 `ImageOutput` 的 ≤32768 边长与 ≤5000 万像素限制），超预算时按 `min(2.0, 边长上限缩放, 像素预算缩放)` 等比缩小绘制。

### 选型与理由（纯 GDI+ 绘制 + 纯 C# HTML 解析）

选择**纯 GDI+ 绘制表格 PNG + 纯 C# HTML 解析器**，不使用 WebView2、不启动浏览器进程。理由：

1. 零额外运行时/进程依赖：目标机器无需安装 WebView2 Runtime，不依赖 Chrome/Edge 是否可启动，也没有子进程残留、窗口可见性、GPU 沙箱或 10 秒导航超时风险。
2. 同步确定性高：在 STA 下同步测量文字、换行与绘制位图并原子写临时文件再改名发布，速度快（实测整组 18 列双布局与多轮剪贴板用例总共十余秒完成）、像素尺寸可精确预测、内存预算可严格封顶。
3. 代价与边界如实说明：纯解析器不执行网页外部 CSS/JS，因此隐藏判断覆盖内联 `display:none`/`visibility:hidden`、`hidden` 与 `aria-hidden`（含祖先链），不覆盖只存在于外部 class 样式表中的隐藏。若后续出现此类网页复制占比高的需求，再评估是否加可选 WebView2 回退。

### CLI 契约、JSON 与退出码

命令：

```powershell
SnapFlow.Windows.Cli.exe table-shot --clipboard --output .\clip.png --json
SnapFlow.Windows.Cli.exe table-shot --input .\table.md --layout both --output .\table.png --json
SnapFlow.Windows.Cli.exe table-shot --input .\table.tsv --band-width 1200 --overwrite --json
SnapFlow.Windows.Cli.exe table-shot --input .\table.md --layout both --output .\table.png --dry-run --json
```

- 必填与互斥：`--clipboard`（flag）与 `--input <path>` 必须且只能提供一个；`--output <path>` 必填。可选 `--layout banded|full|both`（默认 `banded`）、`--band-width`（默认 1160，560–2400）、`--dry-run`、`--overwrite`、`--json`。
- `--output` 规则：
  - 单布局（`banded`/`full`）：扩展名必须 `.png`（大小写不敏感），否则返回 2。
  - `both`：`--output` 作路径前缀或给 `.png` 路径（扩展名仅允许为空或 `.png`）；去掉 `.png` 后加后缀产出 `<前缀>-banded.png` 与 `<前缀>-full.png`（例如 `--output .\table.png` 产出 `table-banded.png` 与 `table-full.png`），`outputs` 顺序固定为 `banded` 然后 `full`。
- 默认拒绝覆盖：输出文件已存在且未传 `--overwrite` 时返回退出码 **6 / `OUTPUT_EXISTS`**；`both` 在写任何文件前先对两个目标一起预检，避免写一半失败。只有显式 `--overwrite` 才替换目标文件（内部仍走临时文件 + 原子改名）。
- `--dry-run`：只解析输入并计算分带计划，**不截图、不滚动、不渲染 PNG、不写任何文件**；返回 `dryRun: true`，`outputs[]` 每项含 `layout`、`bandCount`、`path`，不含像素/字节/哈希字段。
- 成功时 stdout 输出单个 `ok: true` JSON（`command` 为 `"table-shot"`），`result` 字段为：`dryRun`、`layout`、`bandWidth`、`rowCount`（数据行数，不含表头）、`columnCount`、`source`（`clipboard` 或输入文件绝对路径）、`outputs[]`（每项含 `layout`、`bandCount`、`path`，真跑另含 `pixelWidth`、`pixelHeight`、`bytes`、`sha256` 小写十六进制）。失败时 stderr 输出单个 `ok: false` JSON（`error.code` 与 `error.message`），stdout 为空，构建/诊断信息不污染 stdout。
- 退出码与 `error.code`（严格按 4.2 契约）：

| 场景 | 退出码 | `error.code` |
|---|---|---|
| 成功 | 0 | — |
| 参数互斥失败（只给 `--output` 不给来源 / 同时给 `--clipboard` 与 `--input`）、缺参数、非 UTF-8 输入、文件或剪贴板无表格、`--layout` 或 `--band-width` 越界、输出扩展名不合法 | 2 | `INVALID_INPUT`（缺必填参数名为 `USAGE_ERROR`，同为退出码 2） |
| 输入文件不存在 | 4 | `NOT_FOUND` |
| 渲染或编码失败 | 5 | `RENDER_FAILED` |
| 输出已存在未加 `--overwrite` | 6 | `OUTPUT_EXISTS` |

- 校验顺序（保证复用同一路径做错误测试也不误判）：先查参数互斥/带宽/布局/扩展名 → 再读来源并解析表格（无表格 2、缺文件 4、非 UTF-8 2）→ 计算计划 → `--dry-run` 直接返回（不做覆盖拒绝、不写文件）→ 非 dry-run 才做输出存在性预检（6）→ 渲染写入。CLI 只写显式 `--output` 目标路径，**绝不往 GUI 图片历史目录或 `SNAPFLOW_HOME` 写中间帧或成品**。

## 录制边界

- 主线默认 `Windows.Graphics.Capture`（WGC）采集，Media Foundation H.264 输出 MP4；不支持 WGC 的系统版本回退 GDI 帧源并在选择面板标注兼容模式。GIF 使用应用内 GIF89a/LZW 编码（无声）。
- GUI 录制不设分钟限制，由用户手动停止（内部按 300 秒分段录制后合并为单个 MP4）；**CLI 自动化录制为固定时长**：`--duration 1–120` 秒或 `--duration-minutes 1–N` 分钟（`N` 默认 120，可用 `SNAPFLOW_MAX_RECORD_MINUTES` 调整，范围 1–1440），二者互斥。
- 默认 12 fps，可选 1–30 fps；GIF 默认最大宽度 960，可选 160–1920。
- WGC 按画面变化提供帧，静态屏幕的帧数可能明显少于“秒数 × fps”；描述文件和验收以实际帧数为准。录整个屏幕（前台）时若系统持续无画面变化，播放器仍按时间轴正常播放。
- 取消/放弃不发布成品；输出先写临时文件，再原子发布。
- MP4 音频使用 WASAPI 采集与 AAC 48 kHz 双声道编码；CLI 默认 `--audio none`，可选 `system`、`microphone`、`mix`。
- 不包含摄像头画中画、鼠标点击特效、录后剪辑或 AI 摘要生成（导出文字稿只产出纯文字 `.txt`；如需 AI 整理摘要，可把 `.txt` 发给你自己的 AI 助手处理）。

## 构建

需要 .NET 8 SDK。本目录 `global.json` 使用 .NET 8 功能带；真机验收版本为 8.0.205。

```powershell
dotnet build .\SnapFlow.Windows.csproj
dotnet build .\SnapFlow.Windows.Cli.csproj
powershell -ExecutionPolicy Bypass -File .\build.ps1 -FfmpegDir "D:\path\to\ffmpeg\bin"
```

`build.ps1` 会把可正常运行且带 `libmp3lame` 的 `ffmpeg.exe`、`ffprobe.exe` 连同许可证复制进 `artifacts\win-x64\tools\ffmpeg\`（找不到时默认报错阻止打包，避免发出导出声音/转写不可用的包），并把本 `README.md` 复制为包内 `先读我.txt`。

发布输出为 `artifacts\win-x64\`。使用时复制整个目录，而不只是 exe。发布为 win-x64 自包含，不要求目标机器另装 .NET Runtime；不创建安装器，也不签名。

## CLI

以下命令假设当前目录为 `artifacts\win-x64`：

```powershell
.\SnapFlow.Windows.Cli.exe doctor --json
.\SnapFlow.Windows.Cli.exe windows list --json
.\SnapFlow.Windows.Cli.exe capture --mode fullscreen --display 0 --output .\screen.png --json
.\SnapFlow.Windows.Cli.exe capture --mode window --window-id 123456 --output .\window.png --json
.\SnapFlow.Windows.Cli.exe capture --mode area --non-interactive --rect 100,100,800,600 --output .\area.png --json
.\SnapFlow.Windows.Cli.exe history --json
.\SnapFlow.Windows.Cli.exe ocr .\window.png --json
.\SnapFlow.Windows.Cli.exe scroll --rect 100,100,800,600 --automatic --non-interactive --output .\long.png --json
.\SnapFlow.Windows.Cli.exe record --display 0 --format mp4 --audio system --duration 5 --output .\demo.mp4 --json
.\SnapFlow.Windows.Cli.exe record --rect 100,100,800,600 --format gif --fps 12 --max-width 960 --duration 5 --output .\demo.gif --json
```

- 坐标为物理像素、顶部原点；`--display` 是 `Screen.AllScreens` 序号。
- `scroll --non-interactive` 必须同时传 `--automatic`；不传非交互时打开双模式悬浮条（该 CLI 路径键盘钩子关闭，点击按钮结束）。
- `record` 用 `--duration 1–120`（秒）或 `--duration-minutes 1–N`（分钟，默认 `N=120`，受 `SNAPFLOW_MAX_RECORD_MINUTES` 约束）指定时长，二者只能传一个；`--rect` 与 `--display` 二选一。
- `--hide-cursor` 可在录制时隐藏系统鼠标。
- 输出扩展名必须与格式一致；`--overwrite` 才允许替换已有文件。
- `--dry-run` 只验证参数，不截图、不滚动、不录制、不写输出。

录制成功 JSON 包含 `path`、`format`、`bytes`、尺寸、时长、帧数、`droppedFrames`、`sha256`，以及 `audioMode`、`hasAudio`、`audioFrameCount`、`droppedAudioFrames`。历史条目包含 `kind`，媒体可包含 `duration` 或 `frameCount`。

## 工作台与 Agent 接入

其他工作台不需要引用 DLL，也不需要驱动 GUI。直接以参数数组启动 `SnapFlow.Windows.Cli.exe` 的完整路径，等待进程退出并读取标准输出：

```text
SnapFlow.Windows.Cli.exe doctor --json
SnapFlow.Windows.Cli.exe capture --mode area --non-interactive --rect 100,100,800,600 --output D:\captures\area.png --json
SnapFlow.Windows.Cli.exe record --rect 100,100,800,600 --format mp4 --duration 5 --output D:\captures\demo.mp4 --json
```

接入约定：

- 启动参数使用 argv 数组，不把多条命令拼成 shell 字符串；输出路径和可执行文件使用完整路径。
- 成功时 stdout 为单个 `ok: true` JSON，错误时 stderr 为单个 `ok: false` JSON；始终检查退出码，不解析界面文字。
- 自动化区域截图使用 `--non-interactive --rect ...`；自动滚动使用 `--automatic --non-interactive`；录制必须给固定 `--duration`。
- 先调用 `doctor --json` 读取能力（**推荐读 `availableCapabilities` 判断本机此刻可用能力**；`capabilities` 为代码级支持列表、保持向后兼容；不可用的具体原因查 `capabilityDetails.<name>.reason` 与 `probes`），再调用 `windows list --json` 获取真实 `windowID`，不要硬编码窗口句柄。
- `--dry-run` 用于前置参数与输出冲突检查；默认拒绝覆盖，只有用户明确允许时才添加 `--overwrite`。
- 工作台可用 `SNAPFLOW_HOME` 隔离 GUI 图片/录制历史。CLI 仍只写显式输出路径。
- 建议进程超时：截图/OCR 60 秒，滚动 180 秒，录制为 `duration + 60` 秒。超时先终止自己启动的子进程，再报告超时。
- 交互式 `scroll`（不带 `--non-interactive`）用于用户在场场景；无人值守工作台使用非交互命令。

PowerShell 调用示例：

```powershell
$cli = "D:\SnapFlow\SnapFlow.Windows.Cli.exe"
$json = & $cli doctor --json
if ($LASTEXITCODE -ne 0) { throw "SnapFlow doctor failed: $LASTEXITCODE" }
$capabilities = ($json | ConvertFrom-Json).result.capabilities
```

Python 调用示例：

```python
import json
import subprocess

result = subprocess.run(
    [r"D:\SnapFlow\SnapFlow.Windows.Cli.exe", "doctor", "--json"],
    capture_output=True,
    text=True,
    encoding="utf-8",
    timeout=60,
)
payload = json.loads(result.stdout if result.returncode == 0 else result.stderr)
```

## `doctor --json` 动态能力自报

`doctor` 在本机真实执行一组只读/内存级探针（约 1～1.6 秒完成，有超时保护，不往历史目录写文件、不改写剪贴板、不留临时探针文件），把「代码支持什么」和「这台机器此刻能用什么」分开报告：

| JSON 字段 | 含义 |
|---|---|
| `capabilities` | 代码级支持清单（30 项，保留原字段名与数组结构以向后兼容旧脚本；**不再等同于本机此刻全部可用**） |
| `availableCapabilities` | 本轮动态探针判定 **本机当前可用** 的能力子集（按 `capabilities` 顺序排列；Agent/工作台应优先使用此字段） |
| `unavailableCapabilities` | 本轮探针判定当前不可用的子集（与 `availableCapabilities` 互补、无交集） |
| `capabilityDetails` | 字典，key 为能力名，value 含 `available`（bool）、`reason`（中文具体原因与边界说明）、`evidence`（对应的 `probes.*` 证据路径） |
| `probes` | 各底层探针的结构化实测结果与耗时（`ms`） |
| `mediaTools` | 保留原字段名（`available` 现在要求 `ffmpeg` 与 `ffprobe` 的 `-version` 都真实退出码 0 才为 true，另增 `ffprobeVersion`） |

真实执行的探针（不是拍脑袋写布尔值）：

- `probes.screenGdi`：真实抓取屏幕左上角 16×16 内存位图（不写盘），验证 GDI 桌面捕获会话可用。
- `probes.wgc`：调用 WinRT `GraphicsCaptureSession.IsSupported()` 验证 WGC 采集支持（`record`/`mp4`/`gif` 的底层帧源）。
- `probes.gdiPlusDraw` / `pngEncode` / `jpegEncode`：在内存位图上真实执行 `DrawString`、`DrawLine` 与 PNG、JPEG 编码器编码。
- `probes.ocr`：真实创建 `Windows.Media.Ocr` 引擎并对内存绘制的 `"123"` 测试图执行识别（返回实际识别文本样例、可用语言列表与 `MaxImageDimension`），不读外部图片文件。
- `probes.ffmpeg` / `probes.ffprobe`：通过 `FfmpegMediaService`（`SNAPFLOW_FFMPEG_DIR` 或 PATH）找到可执行文件后分别执行 `-version` 检查退出码与版本行。
- `probes.systemAudio` / `probes.microphoneAudio`：分别用 `WasapiAudioSource` 真实启动系统声回环 / 麦克风 WASAPI 采集流，运行约 220ms 后干净停止，统计 PCM 样本回调次数（捕获蓝牙/独占/设备拔出等真实不可用场景）。
- `probes.clipboard`：在独立 `NativeWindow` 窗口句柄上执行 `OpenClipboard` 重试与关闭（不读写内容）。注意：Win32 的 `OpenClipboard(NULL)` 或传所有进程共享的 `GetDesktopWindow()` 句柄不会产生真正的跨窗口互斥锁，只有传**本进程自己的独立窗口句柄**才能正确检测到其他进程对剪贴板的独占占用（本轮负例测试实测验证）。
- `probes.windowsSpeechAsr`：以 `powershell.exe -NoProfile -NonInteractive -EncodedCommand` 真实加载 `System.Speech` 并查询 `InstalledRecognizers()`，验证 `zh-CN` 识别器是否安装可用。
- `probes.browser` / `probes.loopback` / `probes.localStorage`：检测 Chrome/Edge 可执行文件；真实绑定并立即释放一个 `127.0.0.1` 随机回环端口（验证本地 API 回环网络可用）；在系统临时目录做 3 字节写入/读取/删除探测验证磁盘可写（立即清理）。

能力映射的依赖口径（`BuildCapabilityMap` 纯函数计算，已单测覆盖）：

- `video-ingest` / `standard-extraction` / `deep-extraction` 可用 = `ffmpeg` 可用且 `ffprobe` 可用且 ASR 可用（本地 `zh-CN` System.Speech 可用，或按 `SNAPFLOW_ASR_PROVIDER=openai` / `SNAPFLOW_ASR_API_KEY` 已显式配置云端 ASR）。萃取链路中的 OCR 异常在代码里降级为 `NeedsReview` 不阻断主流程，因此 OCR 缺失只屏蔽 `ocr` / `gui-ocr`，不误杀萃取或 `table-shot`。
- `table-shot` 可用 = 纯 GDI+ 绘制与 PNG 编码可用（`--input` 不依赖剪贴板）；`--clipboard` 当前是否可读在 `reason` 与 `probes.clipboard` 中单独说明（剪贴板被独占时 `clipboard` 能力项会不可用，但 `table-shot` 因 `--input` 仍可用而保留在 `availableCapabilities` 中）。
- `windows-speech-asr` 始终指**本机** `zh-CN` System.Speech 可用性：即使配置了云端 ASR 让 `ingest` 可用，`windows-speech-asr` 仍如实为 false。
- `long-record-30m` 的可用判断基于 WGC、系统声 WASAPI 与存储探针（`reason` 明确注明未在 `doctor` 内真跑 30 分钟，时长实测依据见历史记录）。

## OCR

使用 Windows 自带 `Windows.Media.Ocr`，优先中文（简体），支持英文回退；依赖本机语言包，不上传图片。小图只做有限放大和对比度尝试，不扩大用户选区。

无文字返回退出码 7 / `NO_TEXT`。emoji、模糊和装饰字体可能无法完整识别。Windows OCR API 不提供置信度，因此 `confidence` 为 `null`。

## 真实 Windows 验收记录

2026-12-20 在本机完成：

- GUI/CLI 使用 SDK 8.0.205 编译，0 警告、0 错误。
- 全局快捷键、设置修改与恢复、快捷键占用提示、四种选区模式和边角调整；调整后 572×408 选区输出精确为 572×408。
- 图片剪贴板为 2560×1600；FileDrop 在资源管理器实际粘贴成功；原始历史 SHA256 不变，标注副本单独保存。
- 编辑器 OCR 成功显示可编辑文本；空白图显示 `NO_TEXT`，CLI 正常/空白/缺失退出码为 0/7/4。
- 自动滚动控制器真实显示 7 屏、1750 像素预览；真实滚轮推进后保存 1300×1017 长图，历史只新增最终 PNG。
- 纯文本自动滚动连续接受 28 屏，底部无可靠重叠时安全停止；飞书图片查看器导致无关画面时拒绝错拼。
- 区域 MP4 为 640×480 H.264，全屏 MP4 为 2560×1600 H.264；ffprobe 可解码，原始帧与编码帧方向、颜色一致。
- 区域 GIF 为 640×480、5 帧、1.97 秒；全屏 GIF 缩放为 960×600、5 帧；ffprobe/System.Drawing 回读一致，循环扩展与文件尾完整。
- GUI 停止保存一个 MP4，取消没有新增文件；统一历史实测同时列出 image/mp4/gif，GIF FileDrop 复制成功。

- MP4 已实测系统声音、麦克风路径和混音：均为 H.264 + AAC 48 kHz 双声道；系统测试音峰值 -4 dB，默认麦克风路径峰值 -9.6 dB，混音峰值 -10.4 dB。麦克风与混音通过扬声器播放测试语音验证，独立真人讲话验收仍待补测。
- 旧 CLI 不传 `--audio` 仍输出无音轨 MP4；GIF 非静音参数返回 `INVALID_INPUT`。
- 仍需其他环境或补充场景验证：独立真人讲话、麦克风权限拒绝、录制中设备拔出、长时间混音漂移、第二台物理显示器、负坐标显示器布局、更多 DPI、其他 OCR 语言包、60 屏/120 秒/像素极限、长时间 GIF 高负载掉帧，以及更多硬件的 WGC/H.264 兼容性。录制完成页的独立按钮全流程仍需补充人工走查；本段不把未执行项目写为通过。

## 已知范围

不包含 `.snapflow` 项目编辑、飞书整表导出、云同步、安装器、自动更新和代码签名。旧 `preview.2` 验收包保留；本版为独立内测预览，不声称与 macOS 全功能平齐。

## 0.3.0-preview.1 通用视频知识萃取

### 输入与两档输出

- 本地 MP4：`ingest --input`。
- 可浏览器播放链接：`ingest --url --acquire playback`，使用专用 Chrome/Edge profile 控制 HTML5 video，支持 1×、1.5×、2×。
- `standard`：摘要、章节、代表帧、重点 OCR 和时间引用。
- `deep`：更密集候选帧（单视频最多 240 帧）、感知哈希/OCR 去重、slide/table/workflow/ui/code 分类、裁剪图、联系表、执行清单和 Obsidian 索引。
- `--transcript full` 交付 `transcript.jsonl`；`none` 不交付完整逐字稿，内部识别仍用于整理。

```powershell
SnapFlow.Windows.Cli.exe ingest --input video.mp4 --depth standard --transcript none --output knowledge --json
SnapFlow.Windows.Cli.exe ingest --input video.mp4 --depth deep --transcript full --output deep-knowledge --wait --json
SnapFlow.Windows.Cli.exe ingest --url "https://..." --acquire playback --playback-speed 2 --max-source-minutes 60 --depth standard --transcript none --output link-knowledge --json
SnapFlow.Windows.Cli.exe jobs status <job-id> --json
SnapFlow.Windows.Cli.exe jobs cancel <job-id> --json
```

未传 `--wait` 时 CLI 返回 `jobId` 并由分离进程执行；`--wait` 同步等待。重复提交同一媒体和参数复用 Job。知识包先写临时目录再原子发布，取消不发布成功目录。

### FFmpeg 与识别提供方

主线发布包已自带 FFmpeg/ffprobe（位于软件目录 `tools\ffmpeg\`，含 `libmp3lame` 可用于导出 MP3）。查找顺序：软件目录 `tools\ffmpeg` → 环境变量 `SNAPFLOW_FFMPEG_DIR` → 系统 PATH；都找不到时相关命令返回 `MEDIA_TOOL_UNAVAILABLE`（`doctor --json` 中 `mediaTools.available` 为 false 并写明原因）。

默认使用本机 zh-CN System.Speech 识别器与本地证据整理器，不发送媒体到云端。该基线输出为抽取式笔记，文字和时间轴必须复核，不能等同于高准确率 Whisper 或语义大模型总结。

可选 OpenAI-compatible 提供方：

```text
SNAPFLOW_ASR_PROVIDER=openai
SNAPFLOW_ASR_BASE_URL / SNAPFLOW_ASR_API_KEY / SNAPFLOW_ASR_MODEL
SNAPFLOW_LLM_PROVIDER=openai
SNAPFLOW_LLM_BASE_URL / SNAPFLOW_LLM_API_KEY / SNAPFLOW_LLM_MODEL
```

密钥只从环境读取，不写入 Job、manifest 或日志。配置云端提供方即表示允许把相应音频、转写或 OCR 内容发送到所配置服务。

### 分钟级录制

```powershell
SnapFlow.Windows.Cli.exe record --rect 100,100,640,480 --format mp4 --audio system --duration-minutes 30 --output long.mp4 --json
```

每 300 秒生成一个独立 MP4 和原子 `timeline.json`，完成后 FFmpeg stream-copy 合并。中断段可恢复；手动停止合并已有内容，取消不发布合并成品。默认上限 120 分钟，`SNAPFLOW_MAX_RECORD_MINUTES` 可调整，但超过实测范围只属于实验能力。

### 本地 API 与检索

```powershell
# 启动前设置本地令牌
SnapFlow.Windows.Cli.exe serve --port 8787 --json
SnapFlow.Windows.Cli.exe kb search "需求假设" --root "D:\知识包根目录" --json
```

API 默认绑定 `127.0.0.1`，要求 `Authorization: Bearer <SNAPFLOW_API_TOKEN>`：

- `POST /v1/ingestions`
- `GET /v1/jobs/{jobId}`
- `POST /v1/jobs/{jobId}/cancel`
- `GET /v1/knowledge/search?q=...&root=...`

### 本轮真实证据与边界

- 29.75 秒中文幻灯片样本已生成 standard/deep 知识包；deep 将 15 张候选图归成 3 组并输出联系表。
- 本地 HTML5 页面完成 2× 自动播放、结束停止、窗口画面、AAC、播放事件和知识包；1× 有对照结果。专用浏览器使用 WGC `CreateForWindow`，禁用 GPU 以避免黑帧。
- 30 分钟录制为 6 个 300 秒分段，合并后 1800.08 秒、20,704 帧、0 丢帧，可完整解码；FFmpeg 报告非单调 DTS 警告，时间戳兼容性仍需改善。
- API 已实测鉴权、提交、幂等、轮询、取消、畸形 JSON 和搜索；CLI 已实测异步进程与跨进程取消。
- 60/120 分钟、多显示器、真实视频号/B站/抖音/小红书/YouTube 页面、2× 本地 ASR 质量、云端 ASR/LLM 提供方尚未验收，不得据此宣称支持所有平台或高准确率总结。


## 2026-12-22 本轮真机回归与新增能力验收记录（`feature/windows-ux-sync-beta2`）

本轮在 Windows 笔记本真机（Windows 11 23H2（内核 `10.0.22631`）、SDK `8.0.205`（`global.json` 选定）、单物理显示器 2560×1600、150% DPI）完成验证：

- 构建与发布：GUI 与 CLI `dotnet build`（Debug 默认与 Release）均 **0 警告 0 错误**，`build.ps1` 自包含 `win-x64` 发布成功。
- P0 既有 CLI 在全新临时解压目录复测：`doctor --json`（exit 0）、`windows list --json`（exit 0）、全屏/区域/窗口 `capture`（exit 0，尺寸分别 2560×1600、800×600、窗口外框尺寸精确）、`history`（exit 0）、`ocr`（exit 0）、`record` 5 秒 `audio=none`（exit 0、`hasAudio:false`）与 `audio=system`（exit 0、`hasAudio:true`、`audioFrameCount=500`、`droppedAudioFrames=0`）。`scroll --non-interactive --automatic` 在 `ba27650` 原版上：非周期文本页 exit 0（1380×12901，48 帧，首尾 `段落001`/`段落260` OCR 均在），第 7 节周期徽标 fixture 页 exit 5 `OVERLAP_UNRELIABLE`（原版最小重叠下限过低导致的基线缺陷）。
- S1 长截图：
  - `ScrollStepPlanner` 单元测试 8/8 通过（含闭环仿真多像素尺度收敛）。
  - 用例 A（自动到底 0 次人工点击）：**PASS**。1020×6630，11 屏，用时约 11.1 秒；对基准裁剪高度比 **1.0**、对整页高度比 **0.99819**；对齐偏移 (0,-1) 后 16 横向条带平均 MAE **0.311/255**（最大 0.335）；32 处接缝连续性抽检参考偏移全部恒定为 -1px（最大偏差 0、最大相邻跳变 0）；独立 WinRT `Windows.Media.Ocr` 验证含 `001`、`120` 与页脚字样；全程零抢焦、悬浮条在选区外侧且不截入选区。完成结果卡与隔离历史落盘、复制图片到剪贴板均通过。
  - 用例 B（手动绝不偷滚）：**PASS**。手动启动隐藏 `暂停` 按钮；静候 1.5 秒 `scrollY` 保持 0、外部脚本截取的选区像素 **0 差异完全一致**；外部单进程每 420ms 发 5 格滚轮直至到底后点真实「✓ 完成」按钮，输出 1020×6630、高度比 **1.0**，接缝 32 处偏移恒定、OCR `001`/`120`/页脚全中。
  - 用例 C（中途互切不丢帧）：**PASS**。自动拼到 4 屏点真实「手动滚动」按钮（高亮切手动、隐藏暂停）→ 1 秒内 `scrollY` 变化 0、帧数不减 → 手动滚 2 屏帧数从 4 增至 16 → 点「自动滚动」恢复自动且帧数从 16 继续增至 19 → 点「✓ 完成」出图成功（`sha256` 与文件实测一致）。全程帧数最小值不低于切换起点。
  - 用例 D（不闪不遮挡不截进 HUD）：**PASS**。活跃滚动中 49 次连续高频采样悬浮条 `Visible` 100% 为真且 HWND 不变、焦点始终停留在目标浏览器；用外部 Win32 GDI 脚本（非本应用截屏接口）连截 3 张全屏桌面图，悬浮条在每张外部截图里均可见且在选区外侧（选区内 HUD 颜色像素数为 0、几何相交为 false）；最终长图中 HUD 卡片背景色与按钮蓝/灰色精确像素匹配数为 **0**。
  - 非交互 `scroll` 契约升级后复测：第 7 节 fixture 页与非周期文本页均 **exit 0**，参数与 JSON 字段保持兼容。选区下沿贴近视口底部并避开顶边固定线时，fixture 输出 **1020×6630**（11 屏、10.6 秒、高度比 **1.0**、对齐后 16 条带 MAE 均值 **0.312**、32 处接缝抽检偏移全部恒定为 -1px、独立 WinRT OCR 含 `001`/`120`/页脚）；非周期纯文本页输出 **1380×12897**（23 屏、22.61 秒，24 处接缝二维匹配偏移全在 `{4,5}` 即极差 1px、无行高倍数跳变），明显快于 P0 同页的 96.08 秒。真实 `SnapFlow.Windows.exe` 进程启动正常，主窗口含「长截图」按钮。
  - 说明：自动化测试全部按规格关闭键盘钩子（`keyboardHookActive == false`），点击真实按钮路径 100% 可用。
- S2 `table-shot`：
  - 解析/分带/快捷键核心测试 11/11 通过（含 Mac `TableSnapshotDiagnostics` 同规格 Markdown 转义竖线、TSV、CSV 引号与换行、HTML 隐藏行列/表格、`rowspan`/`colspan`/`<br>` 逐格断言、CF_HTML 片段标记、`Ctrl+Alt+T` 默认与设置窗标签核验）。
  - CLI 验收 17/17 通过：剪贴板 TSV（3 列 3 数据行 → `rowCount=3, columnCount=3`；另验 3 物理行含表头 → `rowCount=2`，与 Mac `rowCount` 定义一致）、Markdown（2 列 2 数据行 → `2/2`）、HTML（源 3 列其中一列 `display:none` 含 `SECRET_HIDDEN_777`、另有 `<br>` 与隐藏行/`aria-hidden` → 可见 `columnCount=2, rowCount=2`，独立 `Windows.Media.Ocr` 识别出 `第一行`、`第二行` 且完全不含 `SECRET_HIDDEN_777` 或 `HIDDEN`）。三组剪贴板测试前后剪贴板文本哈希与原始 HTML 字节哈希完全一致（未改写）。`SNAPFLOW_HOME` 隔离目录 `Captures` 始终为 0 文件（CLI 不污染 GUI 历史）。
  - 18 列 Markdown `--layout both`：`--dry-run` 退出码 0 且两张目标 PNG 均未生成；真跑生成 `table-banded.png`（2436×3142，`bandCount=3`）与 `table-full.png`（5586×1090，`bandCount=1`），`sha256`、`bytes`、像素尺寸回读全部一致。
  - 错误码：不加 `--overwrite` 重跑 → **6** `OUTPUT_EXISTS`；非表格文本/缺来源/双来源 → **2** `INVALID_INPUT`；不存在输入路径 → **4** `NOT_FOUND`；额外验证非 UTF-8 字节 → **2**、`--band-width` 559/2401 越界 → **2**、非 `.png` 扩展名 → **2**、`--overwrite` 显式重跑 → **0**、剪贴板无表格 → **2** 且剪贴板不变。
  - GUI 与快捷键端到端：从后台目标窗口按真实外部按键 `Ctrl+Alt+T` 触发全局热键 → 弹出「剪贴板表格出图完成」结果卡并写入隔离 `Captures` 历史（2436×516），剪贴板原文不变；点击工具栏「剪贴板表格出整宽图」按钮 → 生成整宽 PNG（2036×516）且剪贴板不变；用户真实 `%LOCALAPPDATA%\SnapFlow\settings.json` SHA256 前后不变；测试 GUI 正常退出（exit 0）。已真机验证后，`doctor.capabilities` 新增 `"table-shot"`。
- `doctor.capabilities` 说明：本轮新增只声明了真机通过的 `"table-shot"`；其余既有能力项中，截图/录制/OCR/滚动/快捷键/GUI 入口在本轮或 S1/S2 真机复测通过，`long-record-30m`、分钟分段合并、知识萃取与本地 API 等沿用 2026-12-20 本机历史验收记录（见上文 README 历史记录段），本轮未重跑 30 分钟录制。

### 本轮明确未验证项（不省略已知边界）

- 多显示器布局、负坐标副屏 `--rect`、非 150% DPI（100%/125%/200%）缩放组合未测（本轮仅单物理屏 150% DPI）。`--display` 为 `Screen.AllScreens` 序号（Windows 本地序号，不可与 Mac CGDisplayID 混用硬编码）。
- 长截图 `Enter`/`Esc` 全局低级键盘钩子在真实人工打字环境下未做吞键测试（按规格要求自动化测试与无人值守全程关闭键盘钩子；代码默认 GUI 开启、CLI/测试关闭，按钮路径已 100% 实测）。用户日常在悬浮条会话中可按 Enter/Esc 结束，如与其他软件快捷键冲突可点按钮。
- 目标窗口以管理员身份运行触发 UIPI 拦截的真实场景未构造（代码已实现画面不动时的 UIPI 提示与手动模式切换）；极慢滚动页面（单次平滑动画 >600ms）未专项测试。
- HTML 表格纯解析器只处理内联 style/`hidden`/`aria-hidden` 及祖先隐藏，不加载外部 CSS 或执行 JS 计算 computed style（若网页隐藏规则只写在外部 class 里可能无法过滤）；HTML `<input>` 表单值等非文本节点不作为单元格文字提取。
- `table-shot` 5000 行满量、60 屏长截图满量、120 秒自动长截图超时边界的极限组合未逐一跑满；像素预算缩放公式已用构造计算验证满足 `ImageOutput` 尺寸与像素上限。
- 代码未签名（SmartScreen 提示处理同既有预览版）；本轮只生成本地候选 ZIP，未 push、未打 tag、未发 Release。

## 2026-12-24 #2（doctor 动态自报）与 #3（边界测试）真机验收记录

本段在 `feature/windows-doctor-edge-beta1`（基线 `7a82216`）上真机实测，详情证据在 `Artifacts/acceptance/windows/20261224/`。

- 构建：GUI 与 CLI（Debug 默认与 Release）均 0 警告 0 错误，`build.ps1` 自包含发布通过。
- #2 `doctor` 动态自报：
  - 映射单测 9/9 通过（ffmpeg 缺失只掉萃取与 URL 播放、云端 ASR 兜底使 `ingest` 可用但 `windows-speech-asr` 仍为 false、OCR 缺失只掉 `ocr`/`gui-ocr` 不掉 `table-shot` 与 `ingest`、WGC 缺失只掉 WGC 录制不掉 GDI 截图、单路声卡缺失精确掉 `audio-mix` 保留 `aac`/`mp4`、剪贴板锁定保留 `table-shot --input`、非交互桌面屏蔽抓屏/热键、30 项集合划分精确不重叠）。
  - 真实 `doctor --json`（自包含 CLI，隔离 `SNAPFLOW_HOME`）：基线 exit 0、stderr 0 字节、耗时约 0.9～1.5s，30 项全部可用，OCR 实测识别样例 `123`，WASAPI 系统声与麦克风真实收到样本回调，PowerShell `System.Speech` 查到 `zh-CN`；doctor 运行后**未创建 `SNAPFLOW_HOME` 目录、无残留临时探针文件、剪贴板哈希不变**。
  - 真实负例 1（PATH 只保留系统目录与 PowerShell 目录、`SNAPFLOW_FFMPEG_DIR` 指向空目录）：`availableCapabilities` 精确降为 **26 项**，`unavailableCapabilities` 恰为 `video-ingest`/`standard-extraction`/`deep-extraction`/`html5-playback`，`mediaTools.available=false`，截图/OCR/录制能力仍可用，PowerShell ASR 探针仍正常通过。
  - 真实负例 2（外部线程用独立窗口句柄 `OpenClipboard(hwnd)` 独占剪贴板锁）：`doctor` 的 `clipboard` 探针 `ok=false`，`clipboard` 从 `availableCapabilities` 移除，而 `table-shot` 仍保留可用（`reason` 明确说明 `--input` 可用、`--clipboard` 当前不可读）；释放锁后剪贴板原文一字未变。
- #3 三项边界测试：
  - **1. 键盘钩子真实按键（在测试自有的前台 `ReceiverForm` 接收窗下发送 OS 按键，保证不打扰其他应用）**：`Enter`/`Esc` 会话期间 `keyboardHookActive=true`；先发 `F24` 与 `A`，接收窗均正常收到且会话未关闭（不误吞其他键）；发 `Enter` 后接收窗**未收到** `0x0D`（被钩子吞掉）且会话走完成路径保存出图（尺寸、SHA256 核验通过）、完成后钩子立即卸载（`keyboardHookActive=false`），随后再按 `Enter` 恢复被接收窗正常收到（无残留吞键、测试宿主无卡死）；`Esc` 会话同样验证吞键与完成路径。注意按 §5.3 语义：初始帧同步落库后已有 1 帧，因此会话中按 `Esc` 与 `Enter` 一样走「结束并生成」（0 帧取消分支在初始帧已生成的正常流程里不会触发）。
  - **2. 手动模式 15 连败 `Reanchor` 真机验证**：手动起始 1 帧（`OutputHeight=1268`），外部把页面 `scrollTo` 跳 1800 CSS px（超一屏零重叠）→ 先观察到轻提示「滚慢半屏更稳」且 `lastAcceptedRevision` 不变（锚点不推进）、失败计数一路递增到观测值 14 → 第 15 次连续失败触发 `Reanchor`（`ManualReanchorCount=1`），重对齐瞬间 `FrameCount` 仍为 1、`OutputHeight` 仍为 1268（旧内容完整保留）→ 之后用户滚轮继续下滚可正常 `Append` 至 17 帧、`OutputHeight` 增至 2918px → 点「✓ 完成」出图成功；结构比对证明首段匹配原文顶部（`refY=155`、MAE 0.457）且重对齐后内容接在后面。**性能优化效果**：`Difference` 等价内层优化把同一测试的重对齐触发时间从 **9.55s 降到 3.46s**（15 次零重叠全扫描迭代平均每次约 220ms，含 100ms 轮询间隔）。
  - **3. 真实 Chrome 网页复制复杂表格**：在真实 Chrome 页面通过 Win32 鼠标点击聚焦文档后用真实 OS 级 `Ctrl+A`/`Ctrl+C` 写入系统剪贴板（CF_HTML 同时含吸顶 `position:sticky` 克隆小表、主表和主表内嵌套子表；Chrome 自身序列化时已剥除计算后 `display:none` 的整表/隐藏列）→ 跑 `table-shot --clipboard`：**选中主表而非吸顶克隆表**（`headers=["序号","名称","数值","备注"]`、`rowCount=5`、`columnCount=4`）；`rowspan` 下方格为 `""`、`colspan` 非原点格为 `""`、`<br>` 为 `\n`、`&amp;` 解码为 `&`、嵌套内表文字零混入、克隆标记零混入，CLI 输出 SHA256 与文件一致、独立 WinRT OCR 读出可见尾部行；生成前后剪贴板原始 HTML 与纯文本字节哈希完全不变。外部 CSS class 隐藏列对照实测显示：**Chrome 复制时已把外部 class 的 `display:none` 计算结果直接剥除**，因此剪贴板 CF_HTML 不含隐藏列，`table-shot` 输出同样不含隐藏列（`columnCount=2`）——比原先担心的「外部 class 漏隐藏」在 Chrome 复制场景下表现更好；解析器自身隐藏规则继续由单测兜底。
