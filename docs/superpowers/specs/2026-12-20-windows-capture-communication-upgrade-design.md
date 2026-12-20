# SnapFlow Windows 捕获与沟通效率升级设计

日期：2026-12-20
状态：已确认（2026-12-20）
目标版本：0.2.0-preview.1

## 1. 目标与已确认意图

在现有 .NET 8 WinForms 客户端上增加滚动截图、MP4 录屏和 GIF，并借鉴飞书桌面端的交互，把截图从主窗口里的单步功能变成一次完成的沟通流程：

全局唤起 → 框选或选择窗口 → 截图/滚动/录制 → 标注或预览 → 复制/保存。

用户已确认按这项建议推进。本轮以真实 Windows 可用为完成标准，不以源码存在或编译通过代替功能验收。

## 2. 现状与约束

- 现有技术栈为 .NET 8、WinForms、Win32、System.Drawing 和 Windows.Media.Ocr，目标 Windows 10 19041+ x64。
- 已有全屏/窗口/区域截图、多行文字、箭头、撤销、PNG/JPEG、本地图片历史、JSON CLI 和本机 OCR。
- 当前截图从主窗口按钮开始，编辑器只有文字、箭头、撤销和保存，OCR 只有 CLI 入口。
- 当前只有一台物理显示器和 150% DPI 的验收证据，多显示器仍属于待验证环境。
- 保留默认拒绝覆盖、物理像素坐标、本地处理、不上传和显式用户操作等约束。
- 运行时不依赖 FFmpeg。本机 ffmpeg/ffprobe 只用于验收。
- 本交接包没有 .git 元数据，因此本轮不能创建规格或代码提交。
- Windows 项目当前没有测试工程，本轮沿用真实 CLI/GUI 验收与 artifacts/acceptance 证据，不新建测试脚手架。

## 3. 方案取舍

### 采用：Windows 原生采集与编码

- 滚动截图沿用固定区域 CaptureService，自动滚动使用 SendInput，拼接使用像素重叠识别。
- 录屏使用 Windows.Graphics.Capture，MP4 使用 Media Foundation H.264 Sink Writer。
- GIF 与 MP4 共用帧采集管线，分别连接编码输出；GIF 使用应用内 GIF89a、调色板和 LZW 编码器。
- 自己的选区、录制控制条和预览窗口在采集时隐藏，或仅对自己的窗口使用 SetWindowDisplayAffinity 排除采集。

该路线保持自包含、无额外运行时依赖，并与交接文档指定技术方向一致。

### 未采用的路线

- 随程序捆绑 FFmpeg：可减少编码器工作，但增加包体、许可证和分发维护。
- GDI 定时抓屏作为正式录屏管线：实现较短，但高 DPI、帧率、性能和捕获兼容性较弱。

## 4. 本轮范围

### 4.1 统一入口与全局快捷键

- 主窗口保留全屏截图和窗口截图。
- 区域入口统一为带工具条的选区层，可切换普通截图、滚动截图、MP4 和 GIF。
- 选区确定后、开始捕获前仍可拖动边角调整，持续显示物理像素尺寸。
- 默认快捷键：Ctrl+Alt+S 打开区域截图，Ctrl+Alt+R 打开区域录屏。
- 快捷键保存在本机 settings.json，可修改；注册冲突时显示可读提示，主窗口入口仍可使用。
- 从主窗口或快捷键启动后隐藏主窗口，取消时恢复。

### 4.2 滚动截图

- 用户固定一个仅包含滚动内容的区域。
- 支持三种推进方式：点击“下一屏”、在选区中滚动鼠标滚轮、显式开启自动滚动。
- 滚轮监听只在滚动截图会话内启用，只处理选区里的滚轮事件，不记录键盘、点击或其他窗口内容。
- 自动滚动将指针目标定位在选区中心，通过 SendInput 向下滚动约 65% 选区高度，等待画面稳定后捕获。
- 选区旁显示实时长图缩略图、已保留屏数、输出高度和重叠置信度。
- 开始前提示避开滚动条、固定浮层、动画和视频。
- 最多 60 屏或 120 秒；最终图片最高 32768 像素且不超过 5000 万像素。
- 重复画面提示可能到底；连续重复后停止自动滚动，用户仍可完成或手动继续。
- 宽度变化、低置信度、无可靠重叠或无关画面时停止推进并保留已有结果。
- 完成后只把最终长图写入 Captures 并打开编辑器，中间帧不进入历史。
- 取消不发布长图；已完成帧在当前会话内保留到用户完成或明确取消。

### 4.3 MP4 与 GIF 录制

- 默认框选录制区域，可切换当前显示器全屏。
- 录制前选择 MP4 或 GIF，显示区域尺寸、帧率、输出格式和最长时长。
- 默认 12 fps，可选 1–30 fps；GIF 默认最大宽度 960，可选 160–1920。
- MP4 输出 H.264 视频，无音轨；GIF 无音轨并循环播放。
- 默认显示系统鼠标；可关闭鼠标。鼠标高亮、点击波纹、摄像头和音频列入后续候选。
- 录制控制条显示计时、停止和取消；达到 120 秒自动停止并完成编码。
- 选区物理坐标映射到采集帧；H.264 输出按等比例缩放为偶数尺寸，不拉伸画面。
- GIF 在后台有界队列中缩放、量化和编码；采集线程不直接执行 GIF 压缩。
- 队列拥塞时丢弃待编码旧帧并计数，描述文件返回实际帧数和 droppedFrames，不伪造目标帧率。
- CLI 支持指定显示器或矩形、格式、帧率、GIF 宽度和 1–120 秒固定时长。
- GUI 成品保存到 Recordings，CLI 只写显式 output。
- 取消删除本任务临时数据，不发布成品；编码失败保留可读错误和本任务诊断信息。

### 4.4 复制即完成与本地历史

图片编辑器增加：

- 完成并复制图片：把当前标注渲染结果写入系统剪贴板并关闭编辑器；若有未保存标注，先把渲染结果作为新 PNG 原子写入 Captures，保留原始截图。
- 复制文件：把当前已保存图片路径写入 Windows FileDrop 剪贴板；若有未保存标注，先按同一规则保存渲染结果，再复制新文件路径。
- 保存 PNG/JPEG：保留现有导出行为。
- 提取文字：调用现有本机 OcrService，结果显示为可编辑文本，支持复制选中文本或全文。

录制完成页增加：

- 复制文件：复制 MP4/GIF 的 FileDrop 引用，文件仍保留在本机 Recordings。
- 保存为：显式选择输出路径，默认拒绝覆盖。
- 打开所在目录。

历史页统一列出图片、MP4 和 GIF，显示类型、时间、尺寸、时长或帧数。图片可进入编辑器，媒体可复制文件或打开所在目录。CLI history 输出增加 kind 与媒体字段，同时保留原有图片字段。

### 4.5 CLI 契约

新增命令形式：

```text
snapflow scroll --rect x,y,width,height --output long.png --json
snapflow scroll --rect x,y,width,height --automatic --output long.png --json
snapflow record --rect x,y,width,height --format mp4 --duration 10 --output demo.mp4 --json
snapflow record --display 0 --format gif --fps 12 --max-width 960 --duration 5 --output demo.gif --json
```

- 传 --non-interactive 时必须同时传 --automatic；否则返回 USAGE_ERROR。未传 --non-interactive 的 scroll 打开可见控制器，允许手动、滚轮或显式自动推进。
- --automatic 是用户对本次自动滚动的明确授权，只在命令运行期间有效。
- record 必须传 --duration，防止无人值守录制无限运行。
- --rect 与 --display 二选一。
- 输出扩展名必须与格式匹配。
- 成功 JSON 包含 path、format、bytes、pixelWidth、pixelHeight、duration、frameCount、droppedFrames 和 sha256。
- 滚动成功 JSON 包含 path、bytes、pixelWidth、pixelHeight、frameCount、duration 和 sha256。
- 保留现有退出码；无帧、重叠不可靠、捕获失败、编码失败和取消使用可区分的 error.code。
- doctor.capabilities 只在对应功能通过真实验收后加入 scroll、record、mp4、gif、clipboard、gui-ocr。

## 5. 组件划分

### CaptureSelectionForm

扩展现有 RegionSelectionForm，负责模式选择、选区调整、尺寸显示和取消。它不负责截图、滚动或编码。

### HotkeyService

负责 RegisterHotKey/UnregisterHotKey、设置校验、冲突提示和本机设置读写。快捷键回调只发起用户可见的捕获流程。

### ScrollCaptureController

负责会话状态、固定区域、手动/滚轮/自动推进、时间屏数限制、实时预览和取消。滚轮监听与 SendInput 封装在独立 Windows 输入适配器中。

### ScrollStitcher

负责位图光栅化、重复帧检测、候选重叠搜索、置信度判断、分段保留、尺寸限制和最终渲染。它不知道 UI 和 Win32 输入。

### ScreenRecorder

负责 preparing/recording/stopping/cancelled/finished/failed 状态机、120 秒限制、帧队列、停止和取消幂等性。过期回调通过任务代次标识丢弃。

### WindowsGraphicsCaptureSource

负责 WinForms 到 WinRT 的互操作、显示器采集、帧到达、物理区域裁剪和鼠标开关。UI 不直接接触 COM 对象。

### Mp4Sink 与 GifSink

- Mp4Sink 封装 Media Foundation H.264 写入、偶数尺寸和完成/中止。
- GifSink 封装缩放、256 色调色、GIF89a/LZW、帧延时和循环。
- 两者都写临时文件，完成后原子发布；默认拒绝覆盖。

### MediaHistory 与完成页

统一图片/媒体索引和本机打开、复制操作。所有历史路径必须位于 SnapFlow 本机数据目录，避免打开任意路径。

## 6. 数据流

### 滚动截图

选区 → 固定区域位图 → ScrollStitcher → 状态与缩略图 → 下一帧/停止 → 最终位图 → Captures 原子保存 → 标注编辑器 → 复制或导出。

### MP4/GIF

选区或显示器 → Windows.Graphics.Capture → 物理区域帧 → 有界编码队列 → Mp4Sink 或 GifSink → 临时文件 → 解码回读验证 → Recordings 原子发布 → 完成页/历史。

### OCR

编辑器当前渲染图 → 本机临时 PNG → 现有 OcrService → attempts 与文本 → 可编辑结果面板。临时文件只包含用户当前图片，任务结束清理。

## 7. 异常与恢复

- 所有异步 GUI 操作捕获异常并显示具体阶段，不出现未处理进程崩溃。
- 停止和取消在 preparing、recording、stopping 阶段均有确定行为；重复点击不重复发布文件。
- 无可用帧返回 NO_FRAMES；无可靠重叠返回 OVERLAP_UNRELIABLE；输出已存在继续返回 OUTPUT_EXISTS。
- 捕获流中途失败时，MP4 尝试完成已写入部分；GIF 若无法回读则报告 ENCODING_FAILED。是否保留可解码的部分文件必须在错误 JSON/对话框中明确给出路径。
- 输出先写同目录临时文件，再移动发布；覆盖必须显式指定。
- 应用异常退出后，只清理 SnapFlow 自己超过 24 小时的临时任务目录，不触碰 Captures、Recordings 或用户输出。
- 受保护内容、权限拒绝和硬件加速差异如实报错，不绕过内容保护。

## 8. 隐私与安全

- 截图、录屏、OCR 和拼接全部在本机完成，不上传。
- 不读取浏览器 Cookie、凭据或无关文件。
- 无后台常驻录制；全局快捷键只启动可见选区。
- 自动滚动和滚轮监听仅在用户开始的滚动会话内有效，结束立即注销。
- SetWindowDisplayAffinity 只用于 SnapFlow 自己的控制窗口。
- 设置、历史和诊断不记录屏幕正文或 OCR 文本，除非用户明确保存。

## 9. 后续候选，本轮不实施

- 马赛克、高亮、桌面贴图、水印、标签和界面元素自动吸附。
- 鼠标高亮、点击波纹、摄像头、扬声器与麦克风。
- 录后时间轴剪辑。
- 超过 120 秒的录制、安装器、自动更新、签名、云同步和直接发送飞书。

这些候选在本轮真实使用后再按价值排序，不随本轮代码一并铺开。

## 10. 验收标准

### 构建与回归

- 使用 .NET SDK 8.0.205 构建 GUI 和 CLI，0 警告、0 错误。
- build.ps1 自包含发布成功，旧 preview.2 验收包保留。
- 重跑 doctor、窗口枚举、全屏/窗口/区域截图、覆盖保护、历史和 OCR 基线。
- 中文路径、中文文本、150% DPI、取消和重复输出保持原行为。

### 滚动截图

- 在真实可滚动网页和长文档中分别完成自动与滚轮推进，长图可解码并目验无重复、错位和固定浮层重复。
- 实时预览与实际最终图内容一致。
- 重复帧、底部、低置信度、选区包含视频、取消、60 屏/120 秒和像素上限均有可读结果。
- 历史只增加最终长图。

### MP4/GIF

- 各完成至少一段区域录制和一段全屏录制。
- ffprobe 回读 MP4 的编码、尺寸、时长和帧数；GIF 回读多帧、循环、尺寸和时长。
- 实际播放目验鼠标开关、画面裁剪、中文界面和明显掉帧情况。
- 停止、自动到时、取消、重复停止、无帧、输出冲突和编码失败均安全结束。
- JSON 字段、stdout/stderr 和退出码符合契约。

### 飞书交互借鉴

- 不从主窗口开始也能通过快捷键完成区域截图与区域录屏。
- 快捷键冲突有提示且可修改。
- 图片复制后可粘贴到画图或飞书；媒体 FileDrop 可粘贴到支持的会话或资源管理器。
- 编辑器 OCR 可复制部分与全文，空白图和缺失语言包错误清晰。
- 历史能分别处理图片、MP4 和 GIF。

## 11. 实施顺序与交付

1. 统一选区、快捷键、复制和 GUI OCR，先回归现有截图。
2. ScrollStitcher、滚轮/自动推进、实时预览和 CLI scroll。
3. Windows.Graphics.Capture 与 MP4，验证状态机和真实视频。
4. GIF 编码、媒体历史、完成页和 CLI record 完整契约。
5. 更新 Windows README、CLI help、交接文档、先读我和内测说明。
6. 在独立新目录生成 0.2.0-preview.1 验收包，保留旧版，记录真实命令与未验证项。

最终交付包含源码、同步文档、构建结果、真实 Windows 验收证据和可继续使用的桌面程序。没有实际执行的项目不得标为通过。
