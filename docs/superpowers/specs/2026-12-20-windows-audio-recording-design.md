# SnapFlow Windows 有声录屏设计

日期：2026-12-20
状态：已确认（2026-12-20）
目标版本：0.2.0-preview.2

## 1. 目标

用户已经明确“需要声音”。在现有 WGC + Media Foundation MP4 录制上增加系统声音、麦克风和混音，让普通 GUI 录制默认带系统声音，同时让其他工作台通过 CLI 显式选择音频模式。

GIF 继续无声。截图、滚动截图、OCR 和现有非交互参数语义保持兼容。

## 2. 用户契约

### GUI

MP4 模式下显示音频选择：

- 系统声音（默认）。
- 麦克风。
- 系统声音 + 麦克风。
- 静音。

用户先选择 MP4 和音频模式，再框选；松开鼠标开始录制。停止后 MP4 包含所选音轨，取消不发布成品。

GIF、截图和滚动截图不显示音频选择。GIF 永远无音轨。

### CLI

`record` 新增：

```text
--audio none
--audio system
--audio microphone
--audio mix
```

- 默认 `none`，保持既有工作台脚本行为。
- GIF 只允许 `none`，其他组合返回 `INVALID_INPUT`。
- `--dry-run` 校验音频枚举及格式组合，不打开音频设备。
- 录制成功 JSON 增加 `audioMode`、`hasAudio`、`audioFrameCount` 和 `droppedAudioFrames`；原有字段保持不变。

示例：

```powershell
.\SnapFlow.Windows.Cli.exe record --display 0 --format mp4 --audio system --duration 10 --output system.mp4 --json
.\SnapFlow.Windows.Cli.exe record --rect 100,100,800,600 --format mp4 --audio microphone --duration 10 --output voice.mp4 --json
.\SnapFlow.Windows.Cli.exe record --display 0 --format mp4 --audio mix --duration 10 --output mix.mp4 --json
```

## 3. 方案与边界

采用 Windows 原生 WASAPI 和 Media Foundation：

- 系统声音：默认播放设备的 WASAPI shared-mode loopback。
- 麦克风：默认录音设备的 WASAPI shared-mode capture。
- 混音：统一重采样为 48 kHz、双声道 PCM，再按样本混合并限制峰值。
- 编码：AAC，48 kHz、双声道、192 kbps。
- 容器：现有 MP4，H.264 视频流 + AAC 音频流。

不引入 FFmpeg、NAudio 或其他新运行依赖。本机 ffmpeg/ffprobe 仅用于验收。

当前不包含：单独选择非默认设备、多麦克风、降噪、回声消除、独立多音轨、音量表、音频剪辑和 GIF 声音。

## 4. 组件划分

### RecordingAudioMode

```text
None
System
Microphone
Mix
```

`RecordingOptions` 在末尾增加 `AudioMode`。既有 GUI/CLI 构造点全部显式传值，避免依赖可选参数产生歧义。

### WasapiAudioSource

职责：

- 按模式创建默认播放/录音端点。
- 启动系统 loopback、麦克风或两路采集。
- 转换为统一 PCM 格式。
- 混音时按录制时钟对齐两路样本。
- 输出带时间戳和时长的 `PcmAudioFrame`。
- 在 Stop/Cancel 后释放 capture client、device enumerator、线程和事件句柄。

接口：

```text
StartAsync(RecordingAudioMode mode)
SamplesReady: event Action<PcmAudioFrame>
CaptureFailed: event Action<Exception>
StopAsync()
```

音频源不知道 MP4、GUI 或文件路径。

### Mp4Sink

在现有视频流之外，为非 None 模式添加 AAC 音频流：

- `AppendAsync(CapturedFrame frame)` 保持视频写入。
- 新增 `AppendAudioAsync(PcmAudioFrame frame)` 写 PCM 输入样本。
- 音频和视频共用同一时间基。
- `CompleteAsync` 完成所有排队样本后 Finalize。
- `AbortAsync` 不发布成品。

`ScreenRecorder` 负责音频源、队列和 Mp4Sink 的生命周期；GUI 不直接接触 WASAPI 或 COM。

### 有界音频队列

- 音频回调只负责入队，不执行 AAC 编码。
- 队列容量 32 帧；拥塞时丢弃最旧待编码帧并计数。
- 丢帧形成的时间空洞用等长静音补齐，避免音画逐渐错位。
- 描述 JSON 增加 `droppedAudioFrames`。
- 停止时排空已接受样本；取消时清空并释放所有缓冲。

## 5. 时间同步

- 视频与音频使用 `ScreenRecorder` 的同一录制时钟。
- 第一帧时间戳允许大于零，用于表达设备启动延迟。
- 样本时长由实际 PCM 帧数和采样率计算，不以目标时长伪造。
- 相邻样本出现空洞时写静音；重叠样本按时间戳截断重复部分。
- 最终时长取已完成视频和音频时间轴的有效范围，保持在 120 秒限制附近。
- 描述文件报告实际音频帧数和 `droppedAudioFrames`，不宣称无损或固定延迟。

## 6. 状态与错误

沿用 preparing/recording/stopping/cancelled/failed/finished 状态机。

- 音频设备在 preparing 阶段初始化；失败则整个录制失败并清理临时文件。
- 录制中设备被拔出、独占占用或访问拒绝时进入可读失败流程。
- 已写入 MP4 若可安全 Finalize，可按现有 PARTIAL_OUTPUT 规则保留并返回路径。
- Mix 模式下任一端点不可用都返回错误，不静默降级成单一音频来源。
- 系统 loopback 收到静音仍是有效输入，不因“没有正在播放的声音”报错。
- `audioMode=none` 不初始化任何音频设备。

新增稳定错误码：

| 错误码 | 含义 | 用户下一步 |
|---|---|---|
| `AUDIO_DEVICE_UNAVAILABLE` | 默认播放或录音端点不存在/不可用 | 检查 Windows 声音输入输出设备 |
| `AUDIO_ACCESS_DENIED` | 麦克风权限或设备访问被拒绝 | 允许桌面应用访问麦克风或改用系统声音 |
| `AUDIO_CAPTURE_FAILED` | WASAPI 采集线程失败 | 检查设备占用、重新插拔后重试 |
| `AUDIO_ENCODING_FAILED` | AAC 初始化或写入失败 | 缩短录制并保留错误信息 |

## 7. 隐私与安全

- 只有用户明确开始录制后才打开音频设备。
- 麦克风只有选择 microphone 或 mix 时才访问。
- 不提供后台监听、常驻音频采集或无限时长模式。
- 取消立即释放设备并删除本任务临时输出。
- 不读取或上传音频以外的数据，不修改系统默认设备或音量。
- 不绕过 DRM、内容保护或系统隐私提示。

## 8. 验收

### 构建与回归

- 使用 .NET SDK 8.0.205 构建 GUI/CLI，0 警告、0 错误。
- 现有无声 MP4、GIF、截图、滚动、OCR、历史和覆盖保护回归通过。
- `--audio none` 的 MP4 无音轨；旧命令不传 `--audio` 时仍无音轨。

### 系统声音

- 播放可识别的本机测试音，GUI 默认 MP4 录制 5 秒。
- ffprobe 确认 AAC、48 kHz、双声道和音轨时长。
- 实际播放确认测试音可听，且音画方向/时长正常。

### 麦克风

- 使用默认录音设备讲话并录制 5 秒。
- ffprobe 确认 AAC 音轨，实际播放确认语音可听。
- 若机器没有可用默认录音端点，记录为未验证，不用系统声音结果代替。

### 混音与错误

- 同时播放测试音和讲话，确认两者均可听且没有明显持续漂移。
- 覆盖无录音设备、权限拒绝、设备中断、GIF 非 none、非法枚举、停止、自动到时和取消。
- 取消不发布文件；重复停止不重复发布。
- 更新 doctor.capabilities、CLI help、README、内测说明和使用说明书，仅声明实际通过的模式。

## 9. 实施顺序

1. 扩展 RecordingOptions/CLI 枚举和 GUI 音频选择，保持 none 回归。
2. 实现 WASAPI 系统 loopback 与 AAC 单音轨。
3. 实现麦克风、混音、有界队列和同步。
4. 完成状态机、错误恢复、真实有声播放验收。
5. 更新文档与独立验收包。

本交接包没有 `.git`，规格文件只保存到磁盘；提交和推送需要用户另行明确授权。
