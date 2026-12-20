# SnapFlow Windows 0.3.0-preview.1

> [使用说明书与关系图](使用说明书与关系图.md)

> Windows 原生内测预览版。目标为 Windows 10 19041+ x64，使用 .NET 8 WinForms；截图、滚动拼接、录屏、GIF 和 OCR 均在本机处理，不上传。
> 当前真机验收覆盖 Windows 10.0.22631、单显示器和 150% DPI。多显示器、更多硬件、代码签名和公开安装包仍待完成。

## 功能

- 全屏、窗口和区域截图；区域选区支持拖拽、边角调整、物理像素尺寸和 Esc 取消。
- 多行文字、箭头、撤销、PNG/JPEG 导出。
- 完成并复制图片、复制文件；带未保存标注时先保存新的历史副本，保留原图。
- 编辑器本机 OCR：识别结果可编辑，可复制部分或全文。
- 滚动截图：固定选区、下一屏、选区滚轮、显式自动滚动、实时长图预览、完成和取消。
- 区域或当前屏幕录制 MP4/GIF；旧秒级命令兼容，MP4 支持分钟级分段，已实测 30 分钟。MP4 支持系统声音、麦克风、混音或静音，GUI 默认系统声音；GIF 无声。
- 统一图片/MP4/GIF 历史；媒体可复制文件或打开所在目录。
- GUI 与独立控制台 JSON CLI；默认拒绝覆盖，支持 dry-run。
- 默认快捷键 `Ctrl+Alt+S` 区域截图、`Ctrl+Alt+R` 区域录屏，可在主窗口“快捷键设置”中修改。

## 快速使用

1. 双击 `SnapFlow.Windows.exe`。
2. 点击全屏/窗口截图，或按 `Ctrl+Alt+S` 打开统一选区。
3. 在选区工具条选择“截图 / 滚动截图 / MP4 / GIF”；“当前屏幕”可选中整个显示器。MP4/GIF 拖拽框选后松开鼠标即开始录制。
4. 截图后可直接标注、复制、提取文字或保存。
5. 滚动截图时避开滚动条、固定浮层、动画和视频。可手动滚轮、点击下一屏或主动勾选自动滚动，最后点击“完成长图”。
6. MP4/GIF 录制前确认选区，录制中点击停止；取消不发布成品。录制完成页支持复制文件、另存为和打开所在目录。

本机数据位置：

- 图片历史：`%LOCALAPPDATA%\SnapFlow\Captures`
- MP4/GIF：`%LOCALAPPDATA%\SnapFlow\Recordings`
- 快捷键：`%LOCALAPPDATA%\SnapFlow\settings.json`
- CLI 截图和录制只写显式 `--output`，不额外写 GUI 历史。

## 滚动截图边界

- 最多 60 屏或 120 秒；最终图片最高 32768 像素且不超过 5000 万像素。
- 重复画面会提示可能到底；连续重复后停止自动滚动。
- 宽度变化、低置信度或无关画面会停止推进并保留当前会话里的已有帧。
- GUI 可完成已有长图；非交互 CLI 遇到无可靠重叠时返回 `OVERLAP_UNRELIABLE`，不发布可疑长图。
- 历史只保存最终长图，不保存中间屏。

## 录制边界

- `Windows.Graphics.Capture` 采集，Media Foundation H.264 输出 MP4；GIF 使用应用内 GIF89a/LZW 编码。
- 默认 12 fps，可选 1–30 fps；GIF 默认最大宽度 960，可选 160–1920。
- WGC 按画面变化提供帧，静态屏幕的帧数可能明显少于“秒数 × fps”；描述文件和验收以实际帧数为准。
- GIF 使用 4 帧有界后台队列，拥塞时丢弃待编码旧帧并计入 `droppedFrames`。
- 取消不发布成品；输出先写临时文件，再原子发布。
- MP4 音频使用 WASAPI 采集与 AAC 48 kHz 双声道编码；CLI 默认 `--audio none`，可选 system、microphone、mix。
- 不包含摄像头、鼠标点击特效、录后剪辑或超过 120 秒的录制。

## 构建

需要 .NET 8 SDK。本目录 `global.json` 使用 .NET 8 功能带；真机验收版本为 8.0.205。

```powershell
dotnet build .\SnapFlow.Windows.csproj
dotnet build .\SnapFlow.Windows.Cli.csproj
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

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
- `scroll --non-interactive` 必须同时传 `--automatic`；不传非交互时打开可见控制器。
- `record` 必须传 `--duration 1–120`；`--rect` 与 `--display` 二选一。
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
- 先调用 `doctor --json` 读取能力，再调用 `windows list --json` 获取真实 `windowID`，不要硬编码窗口句柄。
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

首版 FFmpeg/ffprobe 是外部工具，需放入 PATH 或设置 `SNAPFLOW_FFMPEG_DIR`。缺失返回 `MEDIA_TOOL_UNAVAILABLE`。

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
