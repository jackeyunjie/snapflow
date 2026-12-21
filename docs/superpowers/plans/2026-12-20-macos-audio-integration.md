# SnapFlow macOS Audio Integration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 保留现有 macOS/Windows 成果与旧 CLI，在 Mac 上交付经过真实媒体验收的系统声音、麦克风、混音和分钟分段 MP4，并建立后续双平台共享的录制契约。

**Architecture:** 在现有 ScreenRecorder/VideoFrameWriter 状态机内扩展 ScreenCaptureKit 音频与 AVFoundation 麦克风/AAC，不引入跨平台采集抽象或生产环境 FFmpeg。先固定 CLI/坐标/旧媒体基线，再实现系统声、麦克风/混音，最后复用同一录制器完成分段和合流；本计划不提前实现 Speech、Job、知识包或浏览器采集。

**Tech Stack:** Swift 6、AppKit、ScreenCaptureKit、AVFoundation、CoreMedia、AVAudioEngine/AVAudioConverter（仅需要的音频转换）、现有 SwiftPM 诊断；ffmpeg/ffprobe 仅验收。

**Spec:** `docs/superpowers/specs/2026-12-20-cross-platform-integration-design.md`

## Global Constraints

- macOS 14+，现有 `.snapflow`、OCR、滚动、飞书导出、截图和无声 MP4/GIF 保持可用，不另建跨平台 UI。
- CLI 默认 `--audio none`，GUI MP4 默认系统声音，GIF 永远无声；CLI 不弹系统权限框，GUI 才请求权限。
- 旧 Mac `--width`、旧 Windows `--max-width` 的语义保留；旧 Mac capture 的显示器局部逻辑点不改，新 record rect 才是全局物理像素。
- 新共同字段使用 camelCase；不宣称 Windows 已同步或真实麦克风/多显示器已验证，除非实际执行。
- 不引入生产环境 FFmpeg 依赖；只有明确开始录制才开音频设备；取消不发布成品，部分分段不得冒充完整输出。
- 不覆盖本机未提交成果，不 reset/clean，不自动 commit/push/发布。计划中的保存点必须等待用户单独明确授权后执行。

## Review Focus

- 旧 CLI 无音频参数、坐标/显示器 ID 不同：Task 1 用旧 dry-run 和真实无声录制回归，不破坏已有 Agent。
- 系统声音/麦克风时间戳不同源、队列背压：Task 2/3 先记录真实 PTS，再验证 AAC、实际帧数、丢弃和音画方向，不伪造时长。
- 麦克风拒绝、设备缺失、GIF 非 none、重复停止与取消：Task 2/3 验证稳定错误、无输出和旧流不污染新会话。
- 分段边界、进程失败与部分输出：Task 4 验证每段解码、timeline 原子性、取消不发布完整 MP4，失败只留显式 partial。
- 真实播放环境/权限/扬声器限制：Task 4 只声明实际通过的模式；真人和第二显示器缺失不能由系统合成音替代。

---

### Task 1: 保全基线与录制 CLI 契约

**Files:**
- Modify: `Sources/SnapFlow/CLI/AgentCLI.swift`, `CLI/RecordingCommands.swift`, `Media/RecordingTypes.swift`
- Create: `Sources/SnapFlow/Media/RecordingContract.swift`, `Contracts/record-v1.json`
- Modify: `docs/WINDOWS-KIMI-HANDOFF.md`（仅说明新的集成基线与先核查 HEAD，不宣称 Windows 已更新）

**Interfaces:**
- Produces: `RecordingAudioMode: String { none, system, microphone, mix }`；`RecordingContract.validate(format:audioMode:fps:maxWidth:durationSeconds:)`。
- Produces: `doctor.result.displays[] = {id,x,y,width,height,scaleFactor,primary}`，保留旧 doctor 字段。
- Consumes: 现有 `AgentRecordingCommands.record(_:)`、`ScreenRecorder.start(displayID:format:fps:maxWidth:outputURL:overwrite:)`，本任务不改实际录制行为。

- [ ] **RED：运行旧行为与未支持参数探针。** 运行旧 `record --mode fullscreen --display <真实ID> --duration 1 --output Artifacts/baseline/legacy.mp4 --dry-run --json` 并保存输出；运行新增 `--audio system`、`--format mp4`、`--max-width` 和 `--duration-minutes 1` 的 dry-run，确认当前 `USAGE_ERROR`。构建 debug/release 并重跑一段无声 MP4/GIF、OCR/项目/文字/滚动诊断，记录真实基线而非假设通过。
- [ ] **定义录制契约。** 增加四态音频枚举和参数规范化；`--width` 为 `--max-width` 别名，冲突时报 `INVALID_INPUT`；format 缺省仅从 `.mp4/.gif` 推断，mode 缺省为 fullscreen，output 始终必填。GIF 非 none 拒绝；秒级范围仍为 1–120；分钟参数本任务只校验并返回 `NOT_IMPLEMENTED`，不生成媒体。
- [ ] **实现显示器发现。** `doctor` 增加 displays 的 CGDisplayID、NSScreen 全局点坐标与 backingScaleFactor 的物理几何换算，保留旧 capture 逻辑点。`Contracts/record-v1.json` 固定旧/新 dry-run 的预期字段、错误和坐标规则，不包含本机写死的 display ID。
- [ ] **GREEN：真实 CLI 契约回归。** 旧 dry-run 的原有字段保持，旧真实无声 MP4 不含音轨；新音频 dry-run 输出 audioMode 等字段且不打开设备。`swift build`、`swift build -c release`、全部上述诊断通过。commit 仅在用户另行明确授权后创建本地保存点，push 另等明确授权。

### Task 2: 系统声音与 AAC 写入

**Files:**
- Modify: `Sources/SnapFlow/Media/ScreenRecorder.swift`, `VideoFrameWriter.swift`, `RecordingTypes.swift`, `CLI/RecordingCommands.swift`, `CLI/CLIError.swift`, `Media/RecordingWindowController.swift`
- Create: `Sources/SnapFlow/Media/AudioTypes.swift`, `RecordingAudioController.swift`, `Media/RecordingDiagnostics.swift`
- Modify: `Sources/SnapFlow/main.swift`, `Resources/Info.plist`

**Interfaces:**
- Produces: `RecordingDescriptor` 追加 `droppedFrames`、`audioMode`、`hasAudio`、`audioFrameCount`、`droppedAudioFrames`；旧字段不变。
- Produces: `RecordingAudioController.start(mode:allowsPermissionPrompt:) async throws`、`stop() async`、`cancel() async` 与串行音频样本输出；系统声来自 SCStream `.audio`，不访问麦克风。
- Consumes: Task 1 的 `RecordingAudioMode`、CLI 规范化与 writer 的原始 PTS。

- [ ] **RED：音频参数和 writer 探针。** 新增 `--audio-writer-smoke`：生成 1 秒已知 PCM/屏幕帧，要求 MP4 同时含 H.264/AAC 48 kHz 双声道，先确认缺实现而失败。CLI `record --audio system` 的真实短录制先记录无音轨/失败基线。
- [ ] **实现系统声音采集与权限。** 仅 MP4 非 none 时设置 `configuration.capturesAudio=true`，注册 `.audio` output；ScreenRecorder 对 stream/音频控制器使用代次隔离，先停止样本源再 finish/cancel writer。`NSScreenCaptureUsageDescription` 覆盖系统音频；none 不创建音频输入。
- [ ] **实现单 AAC 轨。** VideoFrameWriter 在保留原初始化/append 的同时接受音频样本和输出设置，首个有效视频或音频样本只 startSession 一次，记录真实 PTS 和背压丢弃；stop 排空并 finalize，cancel 不发布。错误映射 `AUDIO_ACCESS_DENIED`、`AUDIO_CAPTURE_FAILED`、`AUDIO_ENCODING_FAILED`。
- [ ] **GREEN：诊断与真实系统声。** `--audio-writer-smoke` 回读 AAC/时长/帧数通过；旧 `--recording-writer-smoke` 通过。用本机 `say` 生成并播放测试句，录制 5 秒系统声音，ffprobe 验证 H.264+AAC 48 kHz 双声道，ffmpeg 完整解码，实际播放核对语句。静音输入也能完成 AAC；取消/重复停止/无权限不重复发布。
- [ ] **接入 GUI。** MP4 增加系统声音/麦克风/混音/静音选择，默认系统声音；GIF 禁用音频。状态提示不再写“不含音频”。构建并验证 GUI 停止、取消和再次录制。

### Task 3: 麦克风、统一时钟与混音

**Files:**
- Create: `Sources/SnapFlow/Media/MicrophoneCapture.swift`, `AudioSampleConverter.swift`, `AudioSampleMixer.swift`
- Modify: `RecordingAudioController.swift`, `VideoFrameWriter.swift`, `RecordingWindowController.swift`, `Media/RecordingDiagnostics.swift`, `Resources/Info.plist`

**Interfaces:**
- Produces: `MicrophoneCapture.start() async throws`、`stop()`，AVCaptureSession 只在 microphone/mix 时创建；无权限抛 `AUDIO_ACCESS_DENIED`。
- Produces: `AudioSampleConverter` 将实际输入转换为 48 kHz 双声道 PCM；`AudioSampleMixer` 按共享录制时钟对齐系统声与麦克风并限幅，输出单路样本。

- [ ] **RED：权限与时间戳探针。** 增加 `--audio-timestamp-smoke`，分别记录屏幕、系统声和麦克风前几个真实 PTS/格式，不能先假定同一起点。 microphone/mix 的 dry-run 通过但不得开设备；真实调用在无授权时返回 AUDIO_ACCESS_DENIED 且不写文件。
- [ ] **实现麦克风生命周期。** 增加 `NSMicrophoneUsageDescription`；GUI 在选择 microphone/mix 后请求权限，CLI 只检查不请求。start/stop/cancel 幂等，设备错误进入录制状态机，不静默降为系统声。
- [ ] **实现转换、对齐与混音。** 根据探针结果把两路映射到同一 PTS 基准；队列有界并计丢弃，空洞补静音、重叠去重，混合 Float PCM 后限幅。不得按目标 fps 补造音频帧或声称无漂移。
- [ ] **GREEN：真实麦克风和混音。** 先录麦克风讲话 5 秒，再同时播放系统测试音与讲话录制混音；ffprobe/ffmpeg 验证 AAC/时长/完整解码，实际播放核对可听内容、方向和明显漂移。若机器无可用麦克风，明确保留未验证，不以 loopback 替代。
- [ ] **错误与回归。** 覆盖权限拒绝、无设备、设备异常、GIF 非 none、取消、再次录制和旧 none；调试/发布构建和既有 writer/GIF/OCR/滚动诊断通过。

### Task 4: 分钟分段、原生合流与交付验收

**Files:**
- Create: `Sources/SnapFlow/Media/SegmentedRecordingController.swift`, `RecordingTimeline.swift`
- Modify: `CLI/RecordingCommands.swift`, `Media/RecordingWindowController.swift`, `Media/RecordingDiagnostics.swift`
- Modify: `README.md`, `Resources/BETA-README.txt`, `skills/snapflow/SKILL.md`

**Interfaces:**
- Produces: `SegmentedRecordingController.record(options:) async throws -> RecordingDescriptor`，复用 ScreenRecorder，单段目标 300 秒，timeline 原子写入。
- Produces: `RecordingTimeline { schemaVersion, outputPath, requestedDurationSeconds, segmentDurationLimitSeconds, partial, segments[] }`；每段含实际时长、尺寸、帧数、音频帧/丢弃、完成状态与哈希。
- Consumes: Task 2/3 的四种音频模式、停止/取消与错误映射。

- [ ] **RED：分段生命周期诊断。** `--segmented-recording-smoke` 用可配置短段验证至少两段、时间轴和取消，当前无实现应失败；`record --duration-minutes 1` 的 dry-run 不再宣称完成，旧秒级 dry-run 保持。
- [ ] **实现分段与恢复。** 每段独立 finalize、原子 timeline；处理段边界间断并记录真实时间。手动停止合并已录内容，取消不发布合并文件；失败仅保留所属任务的 partial 分段/timeline，不把它放到请求的完整输出。
- [ ] **实现原生合流。** 用 AVMutableComposition 对齐各段 H.264/AAC；优先验证 passthrough MP4，无法支持时明确选择原生导出并记录编码结果。输出先临时文件，完整解码后原子发布。60/120 分钟不自动开放声明。
- [ ] **GREEN：递进真实验收。** 先 1 分钟再 30 分钟；逐段 ffprobe/ffmpeg 解码、核对音视频流、实际帧数、分段间断与明显漂移。记录 DTS/时间戳警告；若存在，单列缺陷并修复后复跑，不以能解码掩盖。
- [ ] **完整回归与文档。** 重跑全部旧/新诊断、debug/release、ad-hoc codesign、真实截图/OCR/滚动/飞书导出和 GUI；README/Skill 只写实际通过功能、权限与剩余边界。检查 git 状态和临时产物，不修改公开 Release，不提交或推送，等待单独授权。

## Completion Criteria

- 旧 Mac CLI/截图/GIF/项目/飞书导出无回归，新增 CLI dry-run 与真实结果符合契约。
- 实际通过的系统声/麦克风/混音有 H.264+AAC 文件、ffprobe/ffmpeg 与播放证据；未验证模式明确保留。
- 分钟录制至少完成 1 分钟；只有实际完成 30 分钟才声明 30 分钟能力，超过范围不声明。
- 取消不发布，partial 不冒充完整，未发生密钥写入或上传。
- 本阶段不是知识包/Job/API 完成；后续沿用已批准设计另写对应实施计划。
