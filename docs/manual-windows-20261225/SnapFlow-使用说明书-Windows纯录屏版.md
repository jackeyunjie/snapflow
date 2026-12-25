# 瞬图 SnapFlow 使用说明书与关系图（Windows 纯录屏版核对版）

## 0. 30 秒速查（先看这一节就能用）

<div class="callout info"><strong>本版说明书适用谁？</strong>专门给 <strong>Windows 10 / 11（64 位）用户</strong> 编写，逐条对照已安装并上线的 Windows 纯录屏版 <code>0.3.2-preview.3</code> 源码与实测结果。Mac 版快捷键（<code>⌃⌥S</code> 等）和 Mac CLI 命令（<code>transcribe</code>、<code>edit</code>、<code>table-export</code>）<strong>不适用</strong>于 Windows，详见第 9 章双端对照表。</div>

<div class="callout danger"><strong>截图后去微信粘贴不出来？记住这一条：</strong>Windows 截图后默认打开「标注编辑器」，文件已存进本机历史但<strong>不会自动进剪贴板</strong>。请在编辑器里点「完成并复制」（或「复制图片」），再去微信按 <code>Ctrl+V</code>。</div>

| 你想做什么 | 最快的做法（Windows 纯录屏版 `0.3.2-preview.3`） | 结果在哪 |
|---|---|---|
| 录腾讯会议 1 小时并出文字稿 | 点主窗口红色「录制视频 MP4」（或按 `Ctrl+Alt+R`）→ 点选「腾讯会议」窗口卡或屏幕卡 → 声音默认「系统声音」（要录自己讲话选「系统+麦克风」）→ 点「● 开始录制」→ 开完点控制舱「■ 停止并保存」（或再按 `Ctrl+Alt+R`）→ 保存卡片点「📝 导出文字稿」（先配置 DeepSeek Key 并确认费用） | 视频在「此电脑 → 视频 → SnapFlow」；文字稿 `*-文字稿.txt` 在同一文件夹 |
| 只想要会议录音不要视频 | 按上面步骤录完保存 → 保存卡片点「🎵 导出声音」→ 选 `.m4a`（快、推荐）或 `.mp3` | 你自己选的位置（纯本机处理、免费、不上传） |
| 截微信窗口（被别的窗口挡住） | 主窗口点「窗口截图」选微信；或按 `Ctrl+Alt+S` 框选可见部分 | 标注编辑器里点「完成并复制」后去微信 `Ctrl+V` |
| 截超宽表格（不想左右拉滑轨） | 先在网页/Excel/飞书里复制表格（`Ctrl+C`）→ 按 `Ctrl+Alt+T` | 右下角结果卡可「复制图片」「另存为」「打开所在目录」 |
| 截长网页（双模式） | 按 `Ctrl+Alt+S` 或主窗口点「长截图」→ 框选正文 → 点「开始长截图」（自动/手动可随时切换）→ 点「✓ 完成」 | 长图存本机历史并弹结果卡（上限 120 秒 / 60 屏） |
| 遇到问题发给作者排错 | 主窗口最下面一排点「问题反馈」→ 写一句问题 → 核对预览 → 点「复制全部反馈信息」 | 去微信 `Ctrl+V` 粘贴，并附 `Win+Shift+S` 截的问题图 |

## 1. 下载、安装、版本与运行环境

### 1.1 三个 Windows 版本怎么选（别下错）

| 版本 | 适用电脑 | 大小与 SHA256 | 下载入口 |
|---|---|---|---|
| **Windows 纯录屏版 `0.3.2-preview.3`（推荐）** | Windows 10（19041+）/ 11 x64 | `157,732,204` 字节（150.4 MiB）；SHA256 `134a96d56705f26d12a67b6c9bd242aacf45f8110e39da984649de581e5170d7` | 阿里云官网：https://snapflow.superalpha.com.cn/ （直链 `…/downloads/SnapFlow-Windows-0.3.2-preview.3-win-x64.zip`） |
| **老电脑专版 `0.3.2-legacy.1`** | Windows 7 SP1 / 8.1（小内存 2GB/4GB 也能跑，需 .NET Framework 4.8） | `46,311,442` 字节（44.2 MiB）；SHA256 `982794fd91b169e6ef64ce128c5c7107b86e11e7aba5d0f2a2ce77001a62ad56` | 同一官网中间橙色卡片，或直链 `…/downloads/SnapFlow-Windows-0.3.2-legacy.1-win7-win8-x64.zip` |
| 历史回滚版 `0.3.1-preview` / Mac `beta.7` | 仅供新版不适应时回滚 | 见官网「历史版本与技术资料」链接 | 官网底部历史版本链接（原文件保留在 OSS，未删除） |

<div class="callout warning"><strong>为什么 GitHub 上写着「Windows 当前公开版 0.3.1-preview.1」？</strong>GitHub Releases 上的最新 Windows 公开 Release 仍是旧版 <code>0.3.1-preview.1</code>（SHA256 <code>250c92d0…</code>，commit <code>c28fb29</code>）；而 <strong><code>0.3.2-preview.3</code> 纯录屏版目前通过阿里云官网分发</strong>（已上传 OSS 并全量核验 SHA256，代码在 GitHub 分支 <code>feature/windows-pure-recording-preview3</code>）。从国内官网下载更快、拿到的才是带纯录屏新界面的版本。</div>

### 1.2 安装与首次打开（Windows 10 / 11 纯录屏版）

1. 下载 ZIP 后**完整解压整个文件夹**，不要只把里面的 `SnapFlow.Windows.exe` 拖到桌面单独运行（运行依赖同目录 DLL 和 `tools\ffmpeg`）。
2. 双击文件夹里的 `SnapFlow.Windows.exe` 打开图形界面；命令行工具是同一个文件夹里的 `SnapFlow.Windows.Cli.exe`。
3. **无需另装 .NET 或 ffmpeg**：包为自包含 .NET 8，并已内置 `tools\ffmpeg\ffmpeg.exe` 与 `ffprobe.exe`（含 `libmp3lame`，支持 MP3 导出）。
4. **SmartScreen 蓝色提示**：本包未做商业代码签名。出现「Windows 已保护你的电脑」时点「更多信息」→「仍要运行」即可本次运行，**无需关闭杀毒软件或 Windows 安全中心**。
5. **覆盖升级**：如果旧版正在运行，先点「停止并保存」或退出旧版再解压覆盖；你以前的录制文件、图片历史和已保存的 DeepSeek Key 都在用户目录下，不受覆盖程序文件影响。
6. **Mac 的 `.dmg` 不能装在 Windows 上**；Windows 的 ZIP 也不能直接拷到 Mac 运行。

### 1.3 Win7 / 8.1 老电脑专版特别说明

- 需先安装微软官方 **.NET Framework 4.8**；Win7 SP1 需先打补丁 `KB4490628` 与 `KB4474419` 再装 .NET 4.8 并重启。
- 解压后先双击包内 `run-self-check.bat` 跑一次自检（约 30 秒，不动鼠标、不改剪贴板），把 `self-check-output\self-check-summary.txt` 发回给推荐人。
- 老电脑专版的卖点是轻量截图/标注/长截图/表格图与内置 Tesseract OCR（主界面空闲约 40 MB 内存）；**它的界面与验收口径以包内 `README-Legacy.txt` 和官网 Win7 帮助折叠项为准**。

## 2. 截图、标注编辑器与本机 OCR

### 2.1 区域截图（`Ctrl+Alt+S`）

1. 按 `Ctrl+Alt+S` 或点主窗口「区域截图」，屏幕出现框选层。
2. 拖出矩形选区——**松开鼠标不会自动截图，也不会直接开录**！选框四周有 8 个手柄可微调大小，按住框内可整体移动，旁边显示物理像素尺寸。
3. 选框工具条可切换模式（截图 / 长截图 / 录屏或 GIF 等模式项）；选「截图」后点「完成截图」（或按 `Enter`）确认；按 `Esc` 或点取消退出。
4. 确认后图片自动保存到本机图片历史，并打开 `AnnotationEditorForm` 标注编辑器。

### 2.2 标注编辑器里能做什么

- **标注**：文字（多行）、箭头、撤销。
- **保存与导出**：PNG / JPEG 另存、完成并复制（写图片到剪贴板并关闭）、复制文件（文件引用形式，可粘贴到资源管理器或聊天窗口）。
- **本机 OCR（提取文字）**：点「提取文字」调用 Windows 自带 WinRT OCR（优先中文简体、支持英文回退），需要系统装有对应语言包；图片在本机识别不上传。识别结果可编辑后复制；纯空白图返回「无文字」（CLI 退出码 `7` / `NO_TEXT`）。
- **未保存标注保护**：带未保存标注执行复制时会先另存一张新的历史 PNG，不破坏原图。

### 2.3 与 Mac 截图体验的主要差异（如实说明）

Windows 是「**先框选确认 → 后进编辑器标注**」，没有 Mac 的框选冻结层内联 8 图标工具条、没有 Quick Access 右下角可拖拽缩略图卡片、没有「钉图」置顶贴图、没有 `.snapflow` 可编辑图层工程、也没有「复制给 AI（图片＋文字）」合并按钮。需要 OCR 文字和图片一起发给 AI 时，可在编辑器先复制图片，再把 OCR 文字一并粘贴给 AI。

## 3. 纯录屏完全指南（本版核心：不限时长 + 单窗口后台录）

### 3.1 录制选择面板（像飞书会议「共享」一样选）

按 `Ctrl+Alt+R` 或点主窗口红色「录制视频 MP4」打开「选择录制内容」面板：

- **屏幕卡片区**：每个显示器一张缩略图卡——「录整个显示器：上面显示什么录什么」（适合多窗口来回切换演示）。
- **窗口卡片区**：每张卡显示窗口缩略图、标题与程序名；右上角有**搜索框**可输入「腾讯会议」「微信」过滤；面板顶部有**智能推荐条**（默认推荐当前前台非自身窗口，附「恢复推荐」按钮）。
  - 在主线系统支持 WGC 窗口流时：只录目标窗口画面，**被其他弹窗、通知或聊天框盖住也不会把遮挡物录进去**。
  - **不要最小化目标窗口**：最小化会停画面；程序内置了守护（检测到最小化会尝试无激活恢复并在控制舱提示），但保持窗口开着最稳。若系统不支持 WGC 回退到 GDI 兼容模式，窗口区标题会明确变成「兼容模式：勿遮挡、移动或最小化窗口」，此时被盖住会录到遮挡画面。
- **手动框选卡**：手动拖框选一块区域录制（框完确认后才开录，不会松手就偷跑）。
- **底部设置栏**（没有分钟时长框！）：
  - 声音下拉：`系统声音`（默认，录电脑扬声器外放，腾讯会议对方声音选这个）/ `麦克风` / `系统+麦克风`（边放会议边加自己讲解选这个）/ `静音`。
  - 录制大小：`原始` / `1080p` / `720p` 三档（等比缩放带黑边保护不变形）。
  - 鼠标指针：默认勾选显示。
- 确认后点右下角蓝色「● 开始录制」。

### 3.2 录制中：深色实体控制舱与停止方式

- 开录后屏幕出现深色实体控制舱：显示「正在录制」、目标名称、`HH:mm:ss` 计时和副标题提示「按 Ctrl+Alt+R 停」。
- 控制舱不抢焦点，显示计时与操作按钮（`■ 停止并保存` 红色按钮、`放弃` 灰色按钮）。
- **三种正常结束方式**（都会保存成品 MP4）：
  1. 点控制舱红色「■ 停止并保存」；
  2. 再按一次全局快捷键 `Ctrl+Alt+R`；
  3. 直接按 `Alt+F4` 关控制舱（按停止并保存处理）。
- **放弃录制**：点「放弃」会弹二次确认，确认放弃后不发布成品文件。
- **不限时长机制**：界面不设分钟上限，内部按每 300 秒分段录制，停止后自动无损合并为一个 MP4 并清理 `.segments` 临时目录（内部单段防失控上限 24 小时，日常会议 1~2 小时放心用）。
- **保存位置**：`此电脑 → 视频 (Videos) → SnapFlow`（即 `%USERPROFILE%\Videos\SnapFlow`）。文件名如 `屏幕录制-20261225-080300.mp4` 或按目标窗口命名，重名自动加序号不覆盖已有文件。

### 3.3 录制中的已知边界（如实告知）

- **录制中暂不能同时发起区域截图**：录制中按 `Ctrl+Alt+S` 会提示「当前正在录制中，请先停止并保存当前录屏」。这一「录制中截图」需求经评估非刚性，当前明确不做。
- **音频模式异常**：若系统声卡被独占或设备拔出导致开录失败，主窗口会弹出原因并建议切换声音模式（例如改「静音」或「麦克风」）后重试。下次打开「问题反馈」可自动带出这条报错摘要。
- 快捷键设置里若把录屏键改成了别的组合，以你自定义的键为准；默认三项 `Ctrl+Alt+S`、`Ctrl+Alt+R`、`Ctrl+Alt+T` 两两不能相同。

## 4. 导出声音、DeepSeek 文字稿与「已有视频转文字稿」

### 4.1 录屏已保存卡片上的 5 个主要按钮

停止并保存后会弹出「录屏已保存」卡片（顶部显示绿色 ✓、时长、分辨率、文件大小与音轨状态）：

| 按钮 | 作用 | 联网与费用 |
|---|---|---|
| `▶ 播放视频` | 用系统默认播放器播放刚录的 MP4 | 纯本地，免费 |
| `📋 复制视频文件` | 把视频文件引用写进剪贴板（可在微信/资源管理器 `Ctrl+V` 粘贴文件） | 纯本地，免费 |
| `打开所在文件夹` | 打开资源管理器并定位到保存目录 | 纯本地，免费 |
| `🎵 导出声音` | 弹出另存窗口，可选 **M4A（默认、不重编码快）** 或 **MP3（libmp3lame 通用格式）**，用随包内置 ffmpeg 抽取音轨 | 纯本地，零上传、零费用 |
| `📝 导出文字稿` | 把视频里的声音转成**纯文字 `.txt`**（DeepSeek 官方语音识别） | 需自备 DeepSeek Key；每次弹确认框，点确认才上传非静音音频段并按 DeepSeek 计费 |

<div class="callout info"><strong>Mac 没有 MP3，Windows 有！</strong>Mac 版导出声音只出原生 M4A；Windows 纯录屏版因为内置了含 <code>libmp3lame</code> 的 ffmpeg，<strong>M4A 和 MP3 两种格式都能本地免费导出</strong>。</div>

### 4.2 DeepSeek 文字稿：首次配置、确认门禁与输出规则

1. **配置 Key**：在主窗口点「语音转写设置」（或保存卡片首次点「导出文字稿」按提示）粘贴你自己的 DeepSeek API Key（在 DeepSeek 开放平台充值后使用）。
   - Key 用 Windows **DPAPI** 按当前 Windows 用户加密后保存在 `%LOCALAPPDATA%\SnapFlow\deepseek-asr.key`，**不明文写进配置文件、不写进日志、不会出现在问题反馈里**。
2. **每次必弹费用与隐私确认框**：显示本次音频时长、预计切成的段数（每段 100 秒）、参考费用估算（按刊例价 **0.78 元/小时** 估算，实际以 DeepSeek 官网实时价格与账户账单为准）和隐私说明（音频段会发到 DeepSeek 官方 `api.deepseek.com`）。**你点确认才上传，点取消零网络、零扣费**。软件不做后台免确认自动转写。
3. **后台怎么工作（已实现）**：
   - 用内置 ffmpeg 先抽取 `16 kHz 单声道 16 位 PCM WAV`，再按 **100 秒**切分成段（单段 ≤120 秒、≤8 MiB，符合接口限制）。
   - 本地判定 PCM 峰值 `< 250` 的**纯静音段直接跳过不上传**（不花冤枉钱）。
   - 并发上限 **3**、单段超时 **150 秒**；遇到限流/服务繁忙（`429/503/504/408`）或网络异常按 **2/5/10 秒**退避自动重试。
   - 已成功段写本地断点缓存，支持「**重试未完成段**」（只补传失败段，不重复传成功段扣费）和「**取消转写**」。
4. **输出结果**：纯文字 UTF-8 `.txt` 文件，保存在**视频同一文件夹**，文件名 `<视频名>-文字稿.txt`（已存在自动加 `-2` 不覆盖）。完成后卡片上出现「打开文字稿」（直接用系统记事本 `notepad.exe` 打开）和「复制文字」按钮。失败段会如实写入占位行。
5. **不做的事**：导出文字稿只给纯文字，**不自动做 AI 摘要、不写 Obsidian、不改写你的笔记库**。需要整理成会议纪要时，把 `.txt` 发给你的 AI 助手处理。
6. **实测状态说明**：本机（这台 Windows）已完成真实录制音轨完整性实测（60 秒 PCM 解码 59.925 秒、0 丢帧）、内置 ffmpeg 导出 M4A/MP3 与抽 16k WAV/分段实测全部通过，用户本机已做过真实转写并确认「文字对」。**建议第一次正式转长篇会议前，先拿 1～2 分钟片段试一次识别效果和扣费情况**。Win7 Legacy 专版为轻量兼容分支，文字稿功能以其实际界面为准。

### 4.3 「已有视频转文字稿」（以前录的视频不用重录）

主窗口底部工具行点「**已有视频转文字稿**」→ 在文件选择框里选中任意已有的 `.mp4`（默认打开录制保存目录）→ 直接打开同一个导出工具窗口 → 可点「🎵 导出声音」或「📝 导出文字稿」，输出规则与上面完全一致。


## 5. 双模式长截图（真实上限与避坑指南）

### 5.1 怎么用最稳

1. 入口：主窗口点「长截图」，或按 `Ctrl+Alt+S` 在工具条选「长截图」。
2. 框选滚动正文的**全宽与可视区全高**（下沿贴近窗口可视底部，避开顶边固定边框线、横向滚动条、固定浮层、动画和视频）——只框一次，点「开始长截图」（或按 `Enter`）直接进入实时会话，默认是「自动滚动」。
3. 选区外侧悬浮深色圆角控制条（不抢键盘焦点、默认不遮挡选区）：
   - 可点「自动滚动 / 手动滚动」随时互切，**已拼内容保留**；自动模式有「暂停 / 继续」。
   - 遇到需要勾选、展开或跳转的位置：切到「手动滚动」，自己用鼠标滚轮慢慢滚（建议每次滚半屏左右），程序自动识别拼接，再切回自动或直接点「✓ 完成」。

### 5.2 真实上限与按键语义（Windows 口径）

- **硬上限**：最多 **60 屏** 或 **120 秒**，单图高度上限 **32,768 像素**、像素总量上限 **50,000,000 像素（5,000 万像素）**。到点/到屏数会自动保存当前已拼内容，想截更长请分段截。
- **按键结束语义**：会话期间按 `Enter` 或 `Esc` 都是**「结束并保存已拼内容」**（已有 ≥1 帧时生成，0 帧才取消），**按 Esc 不等于丢弃！** 不想要本次结果请点悬浮条上的「**取消**」按钮（或关窗取消）。CLI 非交互路径键盘钩子强制关闭，不会误吞你的 Enter/Esc。
- **Windows 与 Mac 长截图状态不同（重要）**：Mac `beta.8` 说明书提到的「手动大幅跳屏后参考帧未更新导致拼不下去」是 **Mac Swift 代码自己的未修 bug**（Mac 补丁尚未上线）。Windows 使用独立的拼接器实现：重叠失配会先回滚缩小步长重试，连续 4 次不可靠自动切手动；手动模式连续约 15 次失败会触发内部 `Reanchor` 重对齐参考帧且**保留此前全部已拼内容**（该重对齐耗时经优化已降到约 3.46 秒，本机实测通过）。Windows 长截图**本就没有 2 分钟录屏限制**——120 秒是长截图滚动会话的上限，与录视频不限分钟是两回事，别混。
- **已完成产物去哪**：保存到图片历史并弹出轻量结果卡（复制图片 / 另存为 / 打开所在目录 / 关闭），不强制打开大编辑器。

## 6. 超宽表格分带图（`Ctrl+Alt+T`）与 CLI `table-shot`

1. 在网页、飞书表格、Excel 或文档里**复制表格**（尽量带上第一行表头）。
2. 按 `Ctrl+Alt+T` 或点主窗口「表格出图 Ctrl+Alt+T」（想要整张不拆段的点「整宽表图」）。
3. 约 1～2 秒弹出结果卡：显示布局（如「分带图（3 带）」）、像素尺寸与保存路径，按钮为「复制图片」「另存为」「打开所在目录」「关闭」。原表格文字剪贴板**不会被改动**。
4. **输入与边界规则**：
   - 支持网页 HTML `<table>`（跳过 `hidden`/`display:none` 等隐藏表、行、列，展开 `colspan/rowspan` 对齐，避开嵌套小表选最大顶层表，`<br>` 保留换行）以及 Markdown 管道表、TSV、CSV。
   - 列数以表头为准 **2–100 列**、至少 1 行非空数据、超过 **5000 数据行**截前 5000。
   - 分带图每段左侧重复第 1 列锚点列，默认 2 倍清晰度 PNG 渲染（超像素预算自动等比缩放）。
   - 若剪贴板里当前是图片而不是表格，会弹提示且不改动你的图片剪贴板。

## 7. 问题反馈、隐私速查与语音口令现状

### 7.1 问题反馈（一键复制脱敏信息给作者）

- 入口：主窗口最底部一排最右边「**问题反馈**」按钮（Win10/11 纯录屏版 `0.3.2-preview.3` 新增）。
- 预览内容（全部本地生成）：软件版本、Windows 版本与位数、物理内存总量/当前可用、主屏分辨率、内置 ffmpeg 状态、最近一次程序内报错摘要（自动记录主窗口各失败弹窗原因）、你选填的一句话补充。
- **脱敏与门禁**：自动把 `sk-...` 密钥和 `token` / `api_key` / `password` / `authorization` 赋值替换为 `***`；报错摘要最长保留 600 字；输入框修改实时刷新预览。**只有你亲手点「复制全部反馈信息」才放进剪贴板**，软件绝不自动上传、不读取你的录音或文字稿内容。复制后去微信 `Ctrl+V` 发给作者，并按 `Win+Shift+S` 截一张问题画面一起发。

### 7.2 隐私数据去向表

| 功能 | 数据去哪里 |
|---|---|
| 截图、标注、本机 WinRT OCR、长图拼接、表格分带图、录屏、导出声音（M4A/MP3） | **全部只在本机处理，不上传** |
| DeepSeek 导出文字稿 | 仅当你点击「导出文字稿」并在确认弹窗点确定后，把**非静音 WAV 音频段**上传到 DeepSeek 官方 `api.deepseek.com`（不传画面、不传其他文件；Key 用 DPAPI 加密存本机） |
| `table-shot` / 剪贴板表格出图 | 只读剪贴板解析，不改写剪贴板原文；不联网 |
| 问题反馈 | 只在本机生成文本并脱敏，亲手点复制才进剪贴板，绝不自动上传 |

### 7.3 语音口令截图（现状与规划，未上线）

- **Windows 当前没有内建「语音口令截图」按钮**，也没有内建语音唤醒开关（Mac 版同样没有，内建属于未实现规划）。
- 今天可行的「动嘴截图」是**外部组合链路**：语音输入/语音助手（如输入法语音输入或语音伴侣）→ 把话传给 Kimi Code 等 Agent → Agent 调用 Windows 版 SnapFlow 的 JSON CLI（`capture`、`windows list`、`ocr`、`table-shot`）。这条链路依赖开着 Agent 对话，有几秒延迟；内建离线语音口令属于规划，**不要当成已上线功能宣传**。

## 8. 让 AI / Agent 调用 SnapFlow（Windows JSON CLI 完整手册）

### 8.1 可执行文件与调用纪律

- CLI 路径：解压目录（或安装目录）下的 **`SnapFlow.Windows.Cli.exe`**（与 GUI `SnapFlow.Windows.exe` 是不同的独立可执行文件；GUI 双击出窗口，CLI 在控制台输出 JSON 后退出）。
- **用 argv 参数数组调用**（例如 Python `subprocess.run([cli, "doctor", "--json"], ...)`），不要把多条命令拼成一个 shell 字符串；CLI 路径和 `--output` 都用绝对路径，并设置合理的进程超时。
- **JSON 与流约定**：成功时 stdout 输出单个 JSON（`"ok": true`），失败时 stderr 输出单个 JSON（`"ok": false`，含 `error.code` 与 `error.message`），**始终先检查退出码与 JSON，不解析界面文字**。
- **安全默认**：默认拒绝覆盖已存在文件（退出码 `6`）；`--overwrite` 只有用户明确允许才加；`--dry-run` 只验证参数并返回计划 JSON，**不截图、不滚动、不录制、不写任何文件**（可用于前置预检）。
- **历史隔离**：CLI 只写你指定的 `--output`，不会往 GUI 图片/视频历史里塞文件；测试时可用环境变量 `SNAPFLOW_HOME` 指向隔离目录，避免影响用户自己的应用数据。

<div class="callout danger"><strong>切勿把 Mac 的 CLI 用法套到 Windows 上！</strong>Mac 包里的 <code>给Agent的调用提示词.md</code>（写死 <code>/Applications/SnapFlow.app/...</code>、<code>record --mode window</code>、<code>SIGINT</code>、<code>transcribe --confirm-cost</code>、<code>edit</code>）是给 Mac 的。Windows Agent 请直接用本包 <code>示例文件/给Agent的Windows调用提示词.md</code>。</div>

### 8.2 Windows 与 Mac CLI 差异速查

| 能力 | Windows `0.3.2-preview.3` CLI | Mac `0.3.0-beta.8` CLI |
|---|---|---|
| 可执行文件 | `SnapFlow.Windows.Cli.exe` | `/Applications/SnapFlow.app/Contents/MacOS/SnapFlow` |
| 按窗口录制 | **不支持**（`record` 只收 `--rect` 或 `--display`） | 支持 `--mode window --window-id` |
| 长时/分钟录屏 | `--duration-minutes 1–120` 直接可用（默认上限 120，受 `SNAPFLOW_MAX_RECORD_MINUTES` 1–1440 约束，MP4 专用） | 1–120 分钟（在 beta.8 已放开） |
| 提前停止 | 按固定时长自然结束（无 Unix `SIGINT` 契约） | 可发 `SIGINT/SIGTERM` 优雅保存并返回 `stoppedEarly` |
| DeepSeek 文字稿 | **CLI 无 `transcribe`**，请用 GUI 按钮（含人工确认弹窗） | CLI 有 `transcribe`（默认 dryRun，`--confirm-cost` 才上传） |
| JSON 改图 `edit` / `table-export` | **均不支持**（无这两个子命令） | 均支持 |
| 长截图 `scroll` | **支持**（`--rect` 必填；非交互须 `--automatic --non-interactive`） | CLI 不提供滚动长截图子命令 |
| 本机 OCR | `ocr`（WinRT，依赖系统语言包） | `ocr`（Vision） |

### 8.3 Windows CLI 真实子命令与参数（逐条对照 `AgentCLI.cs`）

| 子命令 | 参数与说明 |
|---|---|
| `version` / `help` | 返回当前 CLI 版本（本版为 `0.3.2-preview.3`）与帮助 JSON；也支持 `--version` / `--help` |
| `doctor` | `doctor --json`：返回 30 项代码级 `capabilities`、本机当前可用的 `availableCapabilities`（Agent 优先读这个）、`unavailableCapabilities`、`capabilityDetails`（含中文原因）、`probes`、`mediaTools` |
| `windows list` | `windows list --json`：返回 `coordinateSpace="pixels-top-left-global"` 与 `items[]`（`windowID`、`application`、`title`、`displayIndex`、`frame`） |
| `capture` | `capture --mode fullscreen\|window\|area --output <png或jpg> [--window-id <id>] [--display N] [--rect x,y,w,h] [--non-interactive] [--overwrite] --json`；`window` 模式必须给 `--window-id`；`area` 无人值守加 `--non-interactive --rect` |
| `record` | `record (--rect x,y,w,h \| --display N) --format mp4\|gif (--duration 1..120 \| --duration-minutes 1..N) [--audio none\|system\|microphone\|mix] [--fps 1..30] [--max-width 160..1920] [--hide-cursor] --output <mp4或gif> [--dry-run] [--overwrite] --json`。**注意**：`--rect` 与 `--display` 不能同时传；`--duration` 与 `--duration-minutes` 互斥；`--duration-minutes` 仅支持 MP4；`--audio` 默认 `none`（静音）；GIF 无声；扩展名必须与 `--format` 一致。输出 JSON 含 `bytes`、`duration`、`hasAudio`、`audioFrameCount`、`droppedAudioFrames`、`sha256` 等 |
| `scroll` | `scroll --rect x,y,w,h --output long.png [--automatic --non-interactive] [--overwrite] --json`。非交互必须 `--automatic` 和 `--non-interactive` 一起传；不传非交互时打开悬浮条由用户点按钮结束。上限 60 屏 / 120 秒 |
| `table-shot` | `table-shot (--clipboard \| --input <文件.md/.tsv/.csv>) --output <out.png或前缀> [--layout banded\|full\|both] [--band-width 560..2400] [--dry-run] [--overwrite] --json`。`--input` 只支持 UTF-8 的 Markdown/TSV/CSV，不支持 HTML 文件；`both` 时产出 `<前缀>-banded.png` 与 `<前缀>-full.png`；`rowCount` 不含表头 |
| `ocr` | `ocr <图片路径> --json`：无文字返回退出码 `7`（`NO_TEXT`） |
| `history` | `history --json`：返回本机历史索引（含文件路径，用户要求时再查） |
| 扩展命令（历史链） | `ingest`、`jobs status/result/cancel`、`kb search`、`serve`（需环境变量 `SNAPFLOW_API_TOKEN`）。这是旧的视频知识萃取与本地检索链（走 ffmpeg + System.Speech 或环境变量配置的 OpenAI 兼容接口，输出抽取式笔记），**与 GUI 的 DeepSeek 文字稿按钮不是一回事**，本次纯录屏版未重跑它的全程验收，按需使用 |

### 8.4 退出码表（Windows 专用，与 Mac 不同）

| 退出码 | Windows 含义（先读 `error.code` 确认） |
|---|---|
| `0` | 成功（stdout 返回 `ok: true` JSON） |
| `2` | 参数或输入错误：`USAGE_ERROR`（缺参数/未知选项/互斥冲突）、`INVALID_INPUT`（格式不对、时长越界、剪贴板或文件无表格、扩展名不符等） |
| `3` | 未分类捕获/运行异常兜底（`CAPTURE_FAILED`，具体看 `error.message`） |
| `4` | 文件不存在 `NOT_FOUND`（或 OCR 资源类错误，看 `error.code`） |
| `5` | 渲染/录制/拼接失败：如 `RENDER_FAILED`、`RecordingException` 对应码、`ScrollException` 的 `OVERLAP_UNRELIABLE` 等（以 `error.code` 为准） |
| `6` | 输出文件已存在且未加 `--overwrite`：`OUTPUT_EXISTS`（换文件名或经用户同意加 `--overwrite`） |
| `7` | OCR 无文字：`NO_TEXT`（不要当成识别成功反复重跑，换更大更清晰的选区） |

<div class="callout info"><strong>建议进程超时：</strong>截图 / OCR 给 60 秒；<code>scroll</code> 给 180 秒；<code>record</code> 给「录制秒数 + 60 秒」余量（分段合并大文件适当再多留余量）。超时先终止你自己启动的子进程再向用户报告。</div>

## 9. 双端能力对照与主流工具定位（以及许可边界）

### 9.1 Windows vs Mac 一页对照（最容易搞混的地方全在这张表）

| 项目 | Windows `0.3.2-preview.3` | Mac `0.3.0-beta.8`（公开 build 11） |
|---|---|---|
| 当前推荐下载渠道 | 阿里云官网 `snapflow.superalpha.com.cn`（GitHub 公开 Release 仍停留在旧版 `0.3.1`） | GitHub Release `v0.3.0-beta.8`（build 11）及阿里云官网 Mac 卡片 |
| 默认快捷键 | `Ctrl+Alt+S` 区域 / `Ctrl+Alt+R` 录制面板（录制中再按停）/ `Ctrl+Alt+T` 表格 | `⌃⌥1/2/3` 截图（公开版无字母键）、`⌃⌥R` 录制、`⌃⌥5` 表格；Mac 作者本机另有未公开的 build 12 字母键 `⌃⌥S/F/W` |
| 纯录屏不限时与选屏/选窗口面板 | ✅ 都有（GUI） | ✅ 都有（GUI） |
| 导出声音格式 | **M4A + MP3**（内置 ffmpeg 本地导出） | 仅 **M4A**（AVFoundation 原生导出） |
| DeepSeek 文字稿 | GUI 卡片 + 主窗口已有视频入口；本机用户已真实转写反馈「文字对」 | GUI 卡片 + 主窗口入口 + CLI `transcribe`；发布方仅做 Mock 契约测试与 401 验证，真实付费云端转写未实测 |
| 长截图手动跳屏重对齐 | Reanchor 已实测修复；上限仍 60 屏/120 秒/32768px | 手动跳幅参考帧 bug 未修、120s/60 帧上限未放开（补丁待验收上线） |
| Mac 专属功能（Windows 没有） | 无框选内联 8 工具、无钉图、无 `.snapflow`、无 `table-export`、无 `edit`、无 `transcribe` CLI、无 Quick Access 拖图卡 | 全部具备（`table-export` 仅 CLI；内建语音口令同样未上线） |

### 9.2 竞品定位简表（外部参数 2026-12-22 调研快照，随官网浮动）

- **CleanShot X**（$35 买断起 / 订阅 / Setapp）：商业工作流与云协作标杆，Quick Access 打磨成熟；我们免费内测、包小，聚焦本机纯录屏转写与宽表。
- **Rockshot（乔木）**（免费 BSD-3 开源，Mac 已公证）：内建 AI 标注/翻译、剪贴板全家桶强；我们包体积极小、纯录屏与文字稿链路直接。
- **Snipaste / PixPin / Shottr**：Snipaste 贴图强、Shottr 像素测量强（无录屏）、PixPin 有横长截图与部分 AI 功能；我们补上了不限时录屏、单窗口遮挡录制、DeepSeek 文字稿与宽表分带。
- **飞书 / 微信 / QQ 自带截图**：发进当前聊天框最顺手；我们跨软件、跨桌面录窗口与会议长录更通用。

### 9.3 许可与 ¥19 说明（根目录 `LICENSE` 核对）

- 本仓库为**专有 Source-Available 许可（非 OSI 开源软件）**：官方内测安装包免费下载用于个人或团队内部办公；源码公开可见供审阅学习、可 Fork 提 PR。
- 未经版权方书面许可不得：商业转售/二次打包冒充官方版、删除品牌与版权标识、用源码构建直接竞争的收费截图/表格导出产品商业分发。
- 规划中的「Pro 省心版」（计划 ¥19/年，Developer ID 公证 + 自动更新等，**尚未开售、不预售、不收定金**）；GitHub 免费内测版继续免费更新、不锁死已下载版本。

## 10. 三张 Windows 专用关系图（内嵌高清大图）

<div class="callout info">以下三张图均为本次专门按 <strong>Windows 纯录屏版 0.3.2-preview.3 + Mac beta.8 真实对照</strong>绘制的 3000px 宽高清图（不同于 Mac 原包里按 Swift 架构绘制的三张图，避免把 Mac 命令画进 Windows 手册）。本目录另附 PNG 原图与可无限放大的矢量网页源 <code>关系图-Windows纯录屏版-矢量网页源.html</code>。</div>

### 关系图 1 · Windows 功能全景与使用流程图

![关系图1-Windows功能全景与使用流程](关系图1-Windows功能全景与使用流程.png)

### 关系图 2 · Windows 架构与 Agent JSON CLI 调用边界图

![关系图2-Windows架构与Agent调用边界](关系图2-Windows架构与Agent调用边界.png)

### 关系图 3 · 双端能力对照与主流工具定位图

![关系图3-双端能力对照与竞品定位](关系图3-双端能力对照与竞品定位.png)

## 11. 常见问题 FAQ（点击展开）

<details class="faq"><summary>为什么按 Ctrl+Alt+R 弹出一个选择窗口，而不是直接开录？</summary><p>这是纯录屏版特意做成「像飞书共享一样先选内容」的设计：在面板里点一下屏幕卡或窗口卡再点「开始录制」（或直接回车确认默认推荐窗口）就行。开录以后再按 Ctrl+Alt+R 就是停止并保存。</p></details>

<details class="faq"><summary>截完图去微信按 Ctrl+V 为什么贴不出来？</summary><p>Windows 截图确认后打开的是标注编辑器，默认已存进本机历史但还没写进剪贴板。在编辑器里点「完成并复制」或「复制图片」，再去微信 Ctrl+V 即可。</p></details>

<details class="faq"><summary>录腾讯会议一小时会被自动停掉吗？</summary><p>不会。纯录屏版主面板没有分钟限制框，内部每 300 秒分段录制，只有你手动点「停止并保存」或按 Ctrl+Alt+R 才会结束并合并成单个 MP4。注意区分：长截图（截长网页图片）上限仍是 120 秒 / 60 屏，两者不是一回事。</p></details>

<details class="faq"><summary>录某个窗口时，把别的聊天框盖在它上面会录进去吗？最小化呢？</summary><p>主线 WGC 模式下「只录该窗口」——别的窗口盖在上面不会录进画面（所以叫单窗口后台录）。但把目标窗口最小化会停画面（程序有守护会尝试恢复，但别依赖它，保持窗口正常开着或部分在屏幕上即可）。</p></details>

<details class="faq"><summary>录屏的时候能同时截一张图吗？</summary><p>当前版本不能。录制进行中按 Ctrl+Alt+S 会提示「当前正在录制中，请先停止并保存当前录屏」。这个需求评估为非刚性，目前明确不做。</p></details>

<details class="faq"><summary>导出文字稿会不会在后台偷偷扣我的 DeepSeek 费用？</summary><p>绝不会。每次点「导出文字稿」都会弹出确认框，写清时长、段数和估算费用，只有你亲手点确认才上传非静音音频段到 DeepSeek 官方接口；静音段在本地直接跳过不上传。Key 用 Windows DPAPI 加密存本机，问题反馈也不会带出它。</p></details>

<details class="faq"><summary>我可以用 SnapFlow 的 CLI 自动调 DeepSeek 转文字稿吗？</summary><p>Windows CLI 当前没有 transcribe 子命令（那是 Mac CLI 的）。Windows 转文字稿统一在 GUI 保存卡片或主窗口「已有视频转文字稿」里人工确认执行，这也是为了守住「付费上传必须先给人看确认框」的安全边界。</p></details>

<details class="faq"><summary>长截图按 Esc 怎么给我保存了？</summary><p>长截图会话里 Enter 和 Esc 都被定义成「结束并保存已拼内容」（防止手滑把滚半天的内容弄丢）。如果不想要，请点悬浮条上的「取消」按钮。</p></details>

<details class="faq"><summary>能给 Agent 用 ops-示例.json 或 --mode window 录窗口吗？</summary><p>不能。这两个都是 Mac 包里的用法。Windows CLI 没有 edit 命令，record 只支持 --rect 或 --display。Windows 的 Agent 示例请用本包「示例文件」目录里已实测跑通的脚本和提示词。</p></details>

<details class="faq"><summary>重装了软件或换了版本，DeepSeek Key 要重填吗？</summary><p>一般不用。Key 存在用户目录 %LOCALAPPDATA%\\SnapFlow\\deepseek-asr.key（按 Windows 账户 DPAPI 加密），覆盖更新程序文件不会删掉它；只有换了 Windows 用户账户或手动清理了该目录才需重填。</p></details>
