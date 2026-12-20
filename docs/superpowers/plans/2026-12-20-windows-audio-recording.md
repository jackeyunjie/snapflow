# SnapFlow Windows Audio Recording Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 为 SnapFlow MP4 增加系统声音、麦克风和混音 AAC 音轨，GIF 保持无声，并完成真实有声播放验收。

**Architecture:** WASAPI 负责默认播放 loopback 与默认录音端点，统一转换为 48 kHz 双声道 PCM。ScreenRecorder 用有界队列把带时间戳的 PCM 帧送入 Mp4Sink，后者在现有 H.264 流旁写 AAC 流，沿用同一状态机和原子发布。

**Tech Stack:** .NET SDK 8.0.205、WinForms、WASAPI、Media Foundation、Windows.Graphics.Capture、PowerShell 5.1+；ffprobe 仅用于验收。

**Spec:** `docs/superpowers/specs/2026-12-20-windows-audio-recording-design.md`

## Global Constraints

- GUI 默认系统声音；CLI 默认 `--audio none`，旧命令行为不变。
- AAC 48 kHz、双声道、192 kbps；GIF 只允许 `none`。
- 只有明确开始录制才打开音频设备；取消不发布成品，最长 120 秒。
- 不引入 FFmpeg、NAudio 或其他运行依赖；不修改 macOS Swift。
- 无测试工程，不新增测试脚手架；使用真实命令做 RED→GREEN，并保存必要 ffprobe/CLI 证据。
- 交接包无 `.git`，不初始化、不自动提交或推送；任务以构建与验收检查点收尾。
- 只有实际通过的模式才写入 doctor、README 和内测说明。

## Review Focus

- 无默认录音端点或权限拒绝：不得静默退回无声；Task 3/4 验证错误与清理。
- 系统 loopback 静音：仍是有效音轨；Task 2 验证无声输入也可完成 AAC 文件。
- 混音端点启动先后不同：不得持续漂移；Task 3 验证时间戳、空洞静音与实际播放。
- 队列拥塞和设备中断：最多发布一次或零次；Task 3/4 验证计数、Partial/Cancel 路径。
- 既有 Agent 命令未传 audio：保持无音轨；Task 1/4 用旧命令回归。

---

### Task 1: 音频契约、GUI 选择与 CLI 参数

**Files:**
- Modify: `RecordingTypes.cs`、`RegionSelectionForm.cs`、`Program.cs`、`AgentCLI.cs`
- Modify: `ScreenRecorder.cs`、`SnapFlow.Windows.Cli.csproj`（仅契约需要时）

**Interfaces:**
- Produces: `RecordingAudioMode { None, System, Microphone, Mix }`。
- Produces: `RecordingOptions` 末尾新增 `RecordingAudioMode AudioMode`。
- Produces: `RegionSelectionForm.SelectedAudioMode`，MP4 默认 System，其余模式为 None。
- Produces: RecordingDescriptor 的 `AudioMode`、`HasAudio`、`AudioFrameCount`、`DroppedAudioFrames`。

- [ ] **Step 1: RED。** 运行 `record --display 0 --format mp4 --audio system --duration 1 --output audio-red.mp4 --json`，预期退出码 2、未知选项，且不写文件。
- [ ] **Step 2: 扩展契约。** 增加枚举和 JSON 字段；所有 RecordingOptions 构造点显式传音频模式，CLI 缺省 None，GUI MP4 缺省 System。
- [ ] **Step 3: 接入选区。** 使用 ComboBox 显示系统声音/麦克风/系统声音+麦克风/静音，只在 MP4 模式可见；GIF 固定 None。
- [ ] **Step 4: 接入 CLI。** 添加 `--audio` 值选项，非法枚举和 GIF 非 none 返回 INVALID_INPUT；dry-run 不初始化设备。
- [ ] **Step 5: GREEN 兼容。** dry-run 四种模式返回正确 JSON；旧命令不传 audio 仍为 none；GUI 切换 MP4/GIF 时选择器显示正确。
- [ ] **Step 6: 检查点。** 构建 GUI/CLI 0 警告、0 错误；无声 MP4/GIF 冒烟通过。

### Task 2: WASAPI 系统声音与 AAC 音轨

**Files:**
- Create: `AudioTypes.cs`、`WasapiNative.cs`、`WasapiAudioSource.cs`、`AudioPcmConverter.cs`
- Modify: `MediaFoundationNative.cs`、`Mp4Sink.cs`、`ScreenRecorder.cs`、`SnapFlow.Windows.Cli.csproj`

**Interfaces:**
- Produces: `PcmAudioFrame(byte[] Samples, TimeSpan Timestamp, TimeSpan Duration, int SampleRate, int Channels)`。
- Produces: `WasapiAudioSource(Func<TimeSpan> recordingClock)`、`StartAsync(mode)`、`SamplesReady`、`CaptureFailed`、`StopAsync()`；构造时注入 ScreenRecorder 时钟。
- Produces: `Mp4Sink.AppendAudioAsync(PcmAudioFrame frame)`；非 None 模式创建 AAC 流。
- Consumes: Task 1 的 System/None 和现有录制时钟。

- [ ] **Step 1: RED。** 用新参数录制 2 秒 MP4，预期当前没有音轨或功能尚未实现；保留输出供 ffprobe 对照。
- [ ] **Step 2: 核对本机 SDK。** 从 audioclient.h、mmdeviceapi.h、mfapi.h 核对 IID/GUID 和接口顺序，定义默认渲染端点 loopback、IAudioClient/IAudioCaptureClient 与重采样输入。
- [ ] **Step 3: 实现系统采集。** shared-mode loopback 转 48 kHz 双声道 PCM；时间戳来自录制时钟，停止释放所有句柄和线程。
- [ ] **Step 4: 实现 AAC 流。** Mp4Sink 添加 MFMediaType_Audio/AAC 输出及 PCM 输入，码率 192 kbps；Complete 先排空音频再 Finalize。
- [ ] **Step 5: 接入生命周期。** preparing 初始化 System 源，取消/失败清理；None 不触碰设备，静音 loopback 仍写有效 AAC。
- [ ] **Step 6: GREEN 有声。** 录制 5 秒，同时用 System.Speech 播放可识别语句；ffprobe 验证 h264+aac、48 kHz、双声道，ffmpeg 全解码，实际播放确认语句可听。
- [ ] **Step 7: 回归。** 无播放声音时 loopback 也能完成；none 无音轨；GIF 不受影响；构建 0/0。

### Task 3: 麦克风、混音与有界同步队列

**Files:**
- Create: `AudioMixer.cs`、`AudioFrameQueue.cs`
- Modify: `WasapiAudioSource.cs`、`AudioPcmConverter.cs`、`ScreenRecorder.cs`、`Mp4Sink.cs`

**Interfaces:**
- Consumes: Task 2 的 PcmAudioFrame/WasapiAudioSource/Mp4Sink.AppendAudioAsync。
- Produces: 32 帧有界队列、最旧帧丢弃计数、空洞静音补偿和实际 `droppedAudioFrames`。

- [ ] **Step 1: RED。** 请求 microphone/mix，确认此前不可用或失败，不生成声称支持模式的文件。
- [ ] **Step 2: 实现麦克风。** 默认录音端点 shared capture，统一 PCM；权限/端点错误映射 AUDIO_DEVICE_UNAVAILABLE/AUDIO_ACCESS_DENIED。
- [ ] **Step 3: 实现混音。** 对齐系统与麦克样本、混合并限幅；任一端点失败不静默降级。
- [ ] **Step 4: 实现队列。** 回调只入队；后台编码；丢旧帧计数，时间空洞写等长静音，重叠样本截断重复部分。
- [ ] **Step 5: 状态与释放。** Stop 排空，Cancel 清空，设备中断进入 CaptureFailed/PARTIAL_OUTPUT；无重复发布。
- [ ] **Step 6: GREEN 麦克风。** 默认录音端点讲话 5 秒，ffprobe/AAC 与实际播放确认语音可听；无设备则明确标未验证。
- [ ] **Step 7: GREEN 混音。** 同时播放测试音和讲话，确认两者可听且无明显持续漂移；验证取消、到时和重复停止。

### Task 4: 错误、文档、能力声明与有声验收包

**Files:**
- Modify: `AgentCLI.cs`、`README.md`、`使用说明书与关系图.md`、`Program.cs`（仅需错误呈现时）
- Modify: `../../README.md`、`../../docs/WINDOWS-KIMI-HANDOFF.md`
- Create: `artifacts/package-acceptance/SnapFlow-Windows-0.2.0-preview.2/` 独立交付副本与内测说明

- [ ] **Step 1: 错误矩阵。** 覆盖非法 audio、GIF 非 none、默认端点不可用、权限拒绝、设备中断、无帧、输出冲突和取消；错误码符合规格。
- [ ] **Step 2: 全量回归。** 重跑 doctor、截图、OCR、滚动、无声/系统/麦克/混音 MP4、GIF、覆盖和 GUI 停止/取消。
- [ ] **Step 3: 文档同步。** 写明 GUI 默认系统声音、CLI 默认 none、四模式、设备边界、错误码和隐私；GIF 继续标无声。
- [ ] **Step 4: 能力声明。** 只为通过模式加入 system-audio、microphone-audio、audio-mix、aac；更新版本/help。
- [ ] **Step 5: 构建打包。** 标准 `dotnet build` 与 `build.ps1` 0/0，自包含发布到独立 preview.2 目录，保留 preview.1。
- [ ] **Step 6: 新目录验收。** 从新包运行 doctor、旧无声命令和 2 秒有声 MP4；ffprobe 确认 AAC，GUI 启动正常，文档与实测一致。

## Completion Criteria

完成声明必须对应实际播放和 ffprobe 证据。无法实测的麦克风或混音模式保持“未验证”，不得以系统声音成功代替；最终交付列出有声文件、音轨参数、已验证设备与剩余边界。
