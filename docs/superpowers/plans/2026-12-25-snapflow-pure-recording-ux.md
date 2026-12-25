# SnapFlow 纯截图录屏版交互重构 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 按已批准 spec 完成 SnapFlow 纯本地录屏改版：先修 P0 音频采样丢失与时间戳挖洞 Bug，再做飞书共享式选择面板（单窗口后台录/选屏幕前台录/手动框选并存、智能推荐）、去 MP4 2 分钟限制、深色实体工具条与控制舱、自带 ffmpeg 打包、导出声音与 DeepSeek 官方 ASR 纯文字稿导出。

**Architecture:** 所有跨模块决策（窗口映射、时长常量、尺寸、文件名、智能推荐、工具条/控制舱定位、DeepSeek 错误分类与文本拼接）收敛到无 UI 依赖的纯静态类 `RecordingUxPlanner` / `DeepSeekAsrPolicy`，先写纯内存单测锁定行为，再接 WinForms 界面。音频在 `AudioFrameQueue` 出口统一按样本序号重打连续 PTS、队列改纯 FIFO 不裁剪样本，`Mp4Sink` 音视频写流分锁消除互相阻塞。现有公开类型/属性/构造函数保持向后兼容（新参数只加带默认值的可选参数），保证每个任务结束时主线与 Legacy 都能独立编译通过。

**Tech Stack:** C# 12、.NET 8 (`net8.0-windows10.0.19041.0`) WinForms 主线、.NET Framework 4.8 (`net48`) WinForms Legacy 共用源码、`Media Foundation`（MP4 SinkWriter 编码）、`Windows Graphics Capture`（WGC 真窗口捕获）/ `GDI`（Legacy 抓帧）、`WASAPI`（系统声/麦克风）、`ffmpeg/ffprobe`（抽音频切片、合并分段、导出声音）、Windows `crypt32.dll` DPAPI（Key 加密）。测试沿用仓库 `windows/tests/*Tests/` 自研控制台 `Run(name, Action)` 模式（无 xUnit 新依赖）。

**Spec:** `docs/superpowers/specs/2026-12-24-snapflow-pure-recording-ux-design.md`

## Global Constraints

- **Git 纪律（最高优先）**：本计划所有任务**一律不执行 `git commit`、`git push`**（仓库 `AGENTS.md` 规定 commit/push 必须用户明确点头）。各任务末尾的验证步骤只做 `dotnet build` / `dotnet run` / `git status --short`，严禁自动 commit。
- **屏幕与进程纪律**：实现与自动测试阶段**绝不往用户屏幕弹出任何窗口**、绝不发送 `SendKeys`/鼠标键盘模拟、不修改用户默认播放器/设置；GUI 真机验收另约用户在场时间执行。音频实测只跑无窗口 CLI 后台录制固定小区域（`--rect`），不往扬声器播放测试声音（WASAPI 静音帧同样携带真实样本数，足以验证时长对齐与连续 PTS）。
- **API Key 纪律**：绝不把任何 API Key 写进源码、测试代码、计划、日志、临时脚本或 git；Key 仅通过 DPAPI 加密存 `%LOCALAPPDATA%\SnapFlow\deepseek-asr.key`。DeepSeek 端点硬编码常量 `https://api.deepseek.com/v1/tools/asr`，UI 不提供 URL 修改框。
- **双工程编译约束**：`SnapFlow.Windows.csproj`（net8）与 `SnapFlow.Windows.Legacy.csproj`（net48，仅 Remove `CliProgram.cs`、`AgentCLI.cs`）编译同一目录源码；新增/修改文件必须双工程可编，禁止 net8 专属 API，P/Invoke 签名两框架一致，版本判断走 `OsVersionGate` 或 `#if NETFRAMEWORK`。
- **精确常量值（逐字来自 spec）**：
  - MP4 不限时长内部上限秒数：`86400`；主线分段长度：`300` 秒；Legacy MP4 单段 `ScreenRecorder` 直录。
  - GIF 时长上限：`120` 秒、`AudioMode = None`（不变）；默认声音 `RecordingAudioMode.System`。
  - 尺寸预设：原始传 `0,0`；1080P 传 `1920,1080`；720P 传 `1280,720`（合法范围 `0,0` 或 `160..3840`）。
  - 默认录制保存目录：`Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyVideos), "SnapFlow")`。
  - DeepSeek 切片：`segmentSeconds = 100`（16kHz 单声道 16-bit PCM WAV，单段约 3.2MB，满足 ≤120 秒与 ≤8 MiB）；并发 `SemaphoreSlim(3, 3)`；HTTP 超时 `150` 秒；退避秒数 `{ 2, 5, 10 }`（最多重试 3 次）；文字稿编码 **UTF-8 with BOM**。
  - 配色：选择面板白底、主蓝 `#3370FF`、录制红 `#F54A45`、工具条 `#22252B`、控制舱 `#1F2329`。
- **测试工程唯一入口**：新增纯逻辑测试统一放进新建的一个控制台工程 `windows/tests/RecordingCore.Tests/`（`RecordingCore.Tests.csproj` 引用 `..\..\SnapFlow.Windows\SnapFlow.Windows.csproj`，`Program.cs` 用 `Run(name, Action)` / `Assert` 累加 `passed/failed` 并输出 `RECORDING_CORE_SUMMARY passed=... failed=...`，`failed == 0` 返回 0）。后续各任务往 `Program.cs` 或同目录测试分部类文件添加测试方法，**不另建多个测试 csproj**。测试工程通过 `<Compile Remove>` 或保持测试文件独立放在 `windows/tests/` 下，确保不会被主工程误编译（主工程在 `SnapFlow.Windows/` 目录下，`windows/tests/` 不在其子目录内，天然隔离）。

## Review Focus

1. **音频帧到达时间戳抖动、重叠甚至轻微倒序（CPU 忙/编码占锁时）**：队列绝不能裁掉真实样本或插入多余静音洞；交给编码器的每块 PCM 时间戳必须严格按样本数递增、PCM 字节内容与入队完全一致——在 Task 1 用乱序/重叠/抖动 `Timestamp` 帧测试锁定。
2. **混音两路帧长不一致、一路短暂未到达或提前结束**：`AudioMixer` 输出样本总数不吞字、不无限膨胀，数值等于对齐样本相加截幅——在 Task 1 用不等长/交错帧序列测试锁定。
3. **老 Win7 小分辨率工作区（`1366×728`）或全屏选框（选框贴屏幕边缘）**：工具条、提示胶囊、控制舱必须落在 `WorkingArea` 内且非全屏时不与录制选框重叠、底部「开始录制」按钮不被顶出屏幕——在 Task 3 用 4 组极端 `WorkingArea` 测试纯定位函数。
4. **DeepSeek 接口返回空白文本 `text:""`（纯静音段）、某段先 429 后成功、某段持续 503 失败后只补失败段**：空文本必须视为成功完成（重试时不得因 `File.Exists` 误判未跑），增量重试已成功段请求次数必须仍为 1——在 Task 5 用注入 fake 委托的批处理单测锁定。
5. **Key 文件损坏/被篡改或错误响应体里意外回显敏感串**：Key 文件解密失败静默视为未配置不崩程序；异常提示和日志绝不包含 API Key 子串——在 Task 5 用损坏密文文件与含敏感串的异常路径测试锁定。

---

### Task 1: P0 音频队列与混音器修复（样本序号连续 PTS、纯 FIFO 不裁不塞零）

**Files:**
- Create: `windows/tests/RecordingCore.Tests/RecordingCore.Tests.csproj`、`windows/tests/RecordingCore.Tests/Program.cs`
- Modify: `windows/SnapFlow.Windows/AudioFrameQueue.cs`（全文重写内部实现，公开签名不变）
- Modify: `windows/SnapFlow.Windows/AudioMixer.cs`（全文重写内部实现，公开签名不变）

**Interfaces:**
- Consumes: `PcmAudioFrame`（属性 `byte[] Samples`, `TimeSpan Timestamp`, `TimeSpan Duration`, `int SampleRate`, `int Channels`；构造 `PcmAudioFrame(byte[] samples, TimeSpan timestamp, TimeSpan duration, int sampleRate = 48000, int channels = 2)`）。
- Produces（后续任务与 `ScreenRecorder` 依赖，签名完全不变）:
  - `AudioFrameQueue(Func<PcmAudioFrame, Task> writer)`、`int DroppedFrames { get; }`、`void Enqueue(PcmAudioFrame frame)`、`Task CompleteAsync()`、`Task AbortAsync()`
  - `AudioMixer(Action<PcmAudioFrame> output)`、`void AddSystem(PcmAudioFrame frame)`、`void AddMicrophone(PcmAudioFrame frame)`

- [ ] **Step 1: 新建测试工程并写失败测试**

创建 `RecordingCore.Tests.csproj`（仿照 `windows/tests/OsVersionAndCompat.Tests/OsVersionAndCompat.Tests.csproj`：`OutputType=Exe`、`TargetFramework=net8.0-windows10.0.19041.0`、`UseWindowsForms=true`、`Nullable=enable`、`ImplicitUsings=enable`、`LangVersion=12.0`、`EnableWindowsTargeting=true`，`ProjectReference` 指向 `..\..\SnapFlow.Windows\SnapFlow.Windows.csproj`）。

在 `Program.cs` 写 `Main` + `Run(name, Action)` + `Assert` 框架，并加入测试（用小工具 `Tone(int frames, short value)` 生成指定采样帧数的双声道 16-bit 字节数组）：
- `AudioQueue_ContinuousPtsDespiteArrivalJitter`：创建 `AudioFrameQueue`（收集输出到 `List<PcmAudioFrame>`）；依次入队 5 块各 `480` 采样帧（10ms）的 PCM，但故意给的到达 `Timestamp` 为 `0ms, 5ms, 9ms, 35ms, 36ms`（重叠与跳变）；调 `await queue.CompleteAsync()`。断言：收到 5 帧；每帧输出 `Timestamp` 依次为 `0, 0.01, 0.02, 0.03, 0.04` 秒（Ticks 精确等于 `samplesWritten * 10_000_000 / 48000`），`Duration` 均为 10ms；每帧 `Samples` 字节序列与对应入队字节**完全一致**（`SequenceEqual`，无任何裁剪或额外零块）；`DroppedFrames == 0`。
- `AudioQueue_DrainsAllFramesOnComplete`：入队 200 块小帧不等队列消费立即调 `CompleteAsync()`，断言输出总帧数 = 200、最后一块 `Timestamp + Duration` 等于总采样帧数折算时间、总样本字节数 == 入队总和。
- `AudioMixer_MixesUnequalAndInterleavedChunksWithoutSampleLoss`：实例化 `AudioMixer`（回调收集到 `List<PcmAudioFrame>`）；`AddSystem` 送入值为 100 的 4 帧（双声道，即 4 个 int16 采样对）、`AddMicrophone` 送入值为 50 的 2 帧；第一次混出块立即检查样本值 == 150 且样本帧数为 2；再 `AddMicrophone` 送入值为 50 的 2 帧触发第二次混出（样本值 == 150）；最后 `AddSystem` 单路值为 100 的 2 帧配合 `AddMicrophone` 值 0 的 2 帧混出；断言所有输出采样帧总数 == 两路各自入队采样帧总数较小者配对逻辑的预期（本例 8 帧），无丢帧。
- `AudioMixer_SaturatesClipping`：左 32000 + 右 10000 输出 `short.MaxValue`（32767），左 -32000 + 右 -10000 输出 `short.MinValue`（-32768）。

- [ ] **Step 2: 运行测试确认失败**

Run: `dotnet run --project windows/tests/RecordingCore.Tests/RecordingCore.Tests.csproj -c Release`
Expected: 编译通过但上述 4 个测试 FAIL（现有 `AudioFrameQueue` 会裁剪重叠帧导致字节不等/帧数少，`AudioMixer` 按时间戳重叠计算会丢样本或输出非预期值）。

- [ ] **Step 3: 实现 `AudioFrameQueue` 纯 FIFO 与样本序号 PTS**

重写 `AudioFrameQueue.cs` 内部：保留 `Queue<PcmAudioFrame>`、`SemaphoreSlim signal`、`worker` 任务模式；删除 `timelineEnd` 字段与 `WriteTimeline` 的裁剪/补零逻辑，新增 `long samplesWritten` 字段与容量常量 `const int Capacity = 512`：
- `Enqueue`：锁内 `queue.Count >= Capacity` 时 `queue.Dequeue(); DroppedFrames++;`（仅极端积压兜底），`queue.Enqueue(frame)` 后 `signal.Release()`。
- `Process` 取到 `frame` 后调 `WriteContinuous(frame)`：`int ch = Math.Max(1, frame.Channels); int rate = frame.SampleRate > 0 ? frame.SampleRate : 48000; int sampleFrames = frame.Samples.Length / (ch * 2);` 计算 `startTicks = samplesWritten * TimeSpan.TicksPerSecond / rate`、`durTicks = sampleFrames * TimeSpan.TicksPerSecond / rate`，先 `samplesWritten += sampleFrames` 再 `await writer(new PcmAudioFrame(frame.Samples, TimeSpan.FromTicks(startTicks), TimeSpan.FromTicks(durTicks), rate, ch))`。
- 保留现有 `CompleteAsync`（设 `finishing=true`、释放 `signal`、等待 `worker`、检查 `failure`）与 `AbortAsync`（设 `cancelled=true`、`queue.Clear()` 语义：锁内清空并令循环退出条件兼容，排空 worker 后释放）不卡死逻辑。

- [ ] **Step 4: 实现 `AudioMixer` 按剩余样本配对混音**

重写 `AudioMixer.cs`：两个 `Queue<PcmAudioFrame>` 字段 `system`、`microphone`，各配一个 `int leftOffsetFrames`、`int rightOffsetFrames` 偏移字段；`Add` 入队对应队列后在 `lock (sync)` 内循环：
- 若某队列为空则 break；计算队首帧剩余采样帧数 `availL/availR`（`Samples.Length / (channels*2) - offset`，按各自 `Channels`）；`take = Math.Min(availL, availR)`；`take <= 0` 时出队空帧并 `continue`。
- 按 `take` 帧生成输出双声道（若源 `Channels == 1` 单声道值同时填左右声道）16-bit PCM 字节，逐样本 `left + right` 用 `Compat.Clamp(..., short.MinValue, short.MaxValue)` 截幅；更新两侧偏移，偏移达到帧长则出队归零。
- 输出 `output(new PcmAudioFrame(outBytes, TimeSpan.Zero, TimeSpan.FromSeconds((double)take / 48000.0)))`（时间戳占位，由下游 `AudioFrameQueue` 统一重打连续 PTS）。移除旧 `Read`/`Mix` 按 `Timestamp` 重叠区计算的方法。

- [ ] **Step 5: 运行测试确认全部通过**

Run: `dotnet run --project windows/tests/RecordingCore.Tests/RecordingCore.Tests.csproj -c Release`
Expected: 输出 `RECORDING_CORE_SUMMARY passed=4 failed=0`，退出码 0。

---

### Task 2: `Mp4Sink` 音视频分锁、等比黑边缩放与 `RecordingOptions` 尺寸参数

**Files:**
- Create: `windows/SnapFlow.Windows/VideoFrameMath.cs`
- Modify: `windows/SnapFlow.Windows/RecordingTypes.cs`（`RecordingOptions` 末尾加参、`Validate` 加校验）
- Modify: `windows/SnapFlow.Windows/ScreenRecorder.cs:50-54`（`Mp4Sink` 尺寸取值）
- Modify: `windows/SnapFlow.Windows/Mp4Sink.cs`（分锁与 `Scale`）
- Modify: `windows/tests/RecordingCore.Tests/Program.cs`

**Interfaces:**
- Consumes: `Mp4Sink(string outputPath, int width, int height, int framesPerSecond, RecordingAudioMode recordingAudioMode)`（不变）、`RecordingOptions`。
- Produces:
  - `RecordingOptions(..., long WindowId = 0, int OutputWidth = 0, int OutputHeight = 0)`（仅末尾追加带默认值参数）
  - `public static class VideoFrameMath { public static Rectangle ComputeFitRectangle(int srcW, int srcH, int dstW, int dstH); }`
  - `Mp4Sink` 实现 `IRecordingSink` 所有成员签名不变；线程模型改为 `videoLock`（仅视频写）与 `audioLock`（仅音频写）独立。

- [ ] **Step 1: 写失败测试（追加进 `RecordingCore.Tests`）**
- `FitRectangle_PreservesAspectWithBlackBars`：
  - `ComputeFitRectangle(2000, 1292, 1920, 1080)`：`Height == 1080`（偶数）、`Width` 按比例且为偶数（约 `1670`）、`X > 0`、`Y == 0`、`X + Width < 1920`；
  - `ComputeFitRectangle(1000, 500, 1280, 720)`：`Width == 1280`、`Height == 640`、`Y == 40`、`X == 0`；
  - 宽高非法（0 或负）返回 `Rectangle.Empty`。
- `RecordingOptions_OutputSizeValidationAndDefaults`：用原有 8 参数位置构造 `RecordingOptions`（不传新参）编译通过且 `OutputWidth == 0 && OutputHeight == 0`；`OutputWidth=1920, OutputHeight=1080` 经 `RecordingOptionsValidator.Validate` 通过；`OutputWidth=100, OutputHeight=1080` 与单边 `0, 1080` 抛 `RecordingException`（`Code == "INVALID_INPUT"`）。构造校验用例需使用当前存在的显示器 `DisplayIndex = 0`、`DurationSeconds = 60`、合法 `Region` 或 `DisplayIndex=0`（`Region: null, DisplayIndex: 0` 合法，避开具体像素越界）。

- [ ] **Step 2: 运行测试确认失败**

Run: `dotnet run --project windows/tests/RecordingCore.Tests/RecordingCore.Tests.csproj -c Release`
Expected: 编译失败（`VideoFrameMath` 不存在或 `RecordingOptions` 无 `OutputWidth`），确认未实现即红灯。

- [ ] **Step 3: 实现尺寸参数、`VideoFrameMath` 与 `Mp4Sink.Scale`**

- `RecordingOptions` 签名末尾改为 `..., long WindowId = 0, int OutputWidth = 0, int OutputHeight = 0)`；`Validate` 追加：仅当两参数同时 `== 0` 或同时在 `160..3840` 时合法，否则抛 `new RecordingException("INVALID_INPUT", "输出尺寸超出支持范围（160–3840）。", 2)`。
- 新建 `VideoFrameMath.cs`：`public static Rectangle ComputeFitRectangle(int srcW, int srcH, int dstW, int dstH)`：`srcW<=0||srcH<=0||dstW<=0||dstH<=0` 返回 `Rectangle.Empty`；`scale = Math.Min((double)dstW/srcW, (double)dstH/srcH)`；`w = ((int)Math.Round(srcW*scale)) & ~1`、`h = ((int)Math.Round(srcH*scale)) & ~1`（保证偶数，`Math.Max(2, ...)` 且不超过 `dstW & ~1`、`dstH & ~1`），`x = (dstW - w) / 2`、`y = (dstH - h) / 2`。
- `Mp4Sink.Scale` 改为：总创建 `new Bitmap(Width, Height, PixelFormat.Format32bppArgb)`，`g.Clear(Color.Black)`、`InterpolationMode = InterpolationMode.HighQualityBicubic`、`PixelOffsetMode = PixelOffsetMode.HighQuality`，绘制 `var fit = VideoFrameMath.ComputeFitRectangle(source.Width, source.Height, Width, Height); if (!fit.IsEmpty) g.DrawImage(source, fit);` 后返回。
- `ScreenRecorder.cs:50-54`：`var nativeSize = GdiCaptureSource.ResolveCaptureRect(recordingOptions).Size; var sinkWidth = recordingOptions.OutputWidth > 0 ? recordingOptions.OutputWidth : nativeSize.Width; var sinkHeight = recordingOptions.OutputHeight > 0 ? recordingOptions.OutputHeight : nativeSize.Height;` 用 `sinkWidth/sinkHeight` 构造 `Mp4Sink`（`GifSink` 仍用 `nativeSize`）。

- [ ] **Step 4: 实现 `Mp4Sink` 无死锁音视频分锁**

在 `Mp4Sink.cs` 保留 `sync`（状态/收尾锁）并新增 `videoLock`、`audioLock` 两个 `object`：
- `AppendAsync`（视频）：外层 `lock (videoLock)`，内层 `lock (sync)` 检查 `if (!started || ended) return Task.CompletedTask;` 立即释放 `sync`，再 `Scale` + `Write` + `FrameCount++`。
- `AppendAudioAsync`（音频）：外层 `lock (audioLock)`，内层 `lock (sync)` 检查 `if (!started || ended || audioMode == RecordingAudioMode.None) return Task.CompletedTask;` 立即释放 `sync`，再执行原音频 `MFCreateSample`/拷贝/`SetSampleTime`/`WriteSample` 逻辑。
- `CompleteAsync` / `AbortAsync`（严格顺序，绝不在持有 `sync` 时去拿 `videoLock/audioLock`）：
  1. `lock (sync) { if (ended) return Task.CompletedTask; ended = true; }`（先关门拒新写）；
  2. `lock (videoLock) { }` 然后 `lock (audioLock) { }`（顺序排空两把写锁，排空后无在飞写入）；
  3. `lock (sync)` 内执行原 `if (started && FrameCount > 0) Finalize`（仅 Complete 分支）与 `Release()`、`MFShutdown()` 并返回。

- [ ] **Step 5: 运行测试与双工程编译验证**

Run:
- `dotnet run --project windows/tests/RecordingCore.Tests/RecordingCore.Tests.csproj -c Release` → Expected: 全部 PASS（`failed=0`）
- `dotnet build windows/SnapFlow.Windows/SnapFlow.Windows.csproj -c Release` 与 `dotnet build windows/SnapFlow.Windows/SnapFlow.Windows.Legacy.csproj -c Release` → Expected: 两者均 0 Error（验证新 record 参数与分锁代码双框架可编，不 commit）。

---

### Task 3: 纯逻辑规划器 `RecordingUxPlanner`、ffmpeg 目录优先查找/导出、历史白名单与分段清理

**Files:**
- Create: `windows/SnapFlow.Windows/RecordingUxPlanner.cs`
- Modify: `windows/SnapFlow.Windows/RecordingTypes.cs`（校验不动，仅配合确认）
- Modify: `windows/SnapFlow.Windows/FfmpegMediaService.cs`（`Find`、`SplitAudioAsync`、新增 `ExportAudioAsync`）
- Modify: `windows/SnapFlow.Windows/MediaHistory.cs`（`List()` 与 `ValidatePath`）
- Modify: `windows/SnapFlow.Windows/SegmentedRecordingService.cs`（`Run()` 保存 `timeline` 之后清理 `work`）
- Modify: `windows/tests/RecordingCore.Tests/Program.cs`

**Interfaces:**
- Consumes: `RecordingOptions`（Task 2 已含 `OutputWidth/OutputHeight`）、`WindowInfo(long Id, string Application, string Title, Rectangle Frame, int DisplayIndex)`、`RecordingDescriptor`。
- Produces:
  - `public enum CaptureTargetKind { Region, Window, Display }`
  - `public sealed record RecordingLaunchRequest(CaptureTargetKind Kind, Rectangle? Region, long WindowId, int DisplayIndex, string SourceLabel, RecordingAudioMode AudioMode, bool ShowCursor, int OutputWidth, int OutputHeight);`
  - `public sealed record RecommendedTarget(bool IsWindow, long WindowId, int DisplayIndex);`
  - `public static class RecordingUxPlanner`：
    - `const int ManualStopMp4DurationSeconds = 86400`
    - `string DefaultDirectory()`（返回 `MyVideos\SnapFlow` 并创建目录）
    - `string SanitizeLabel(string? label)`
    - `string CreateDefaultPath(string directory, string sourceLabel, RecordingFormat format, DateTime? now = null)`
    - `RecordingOptions BuildMp4Options(RecordingLaunchRequest req, bool useTrueWindowCapture)`（非窗口或 `!useTrueWindowCapture` 时要求 `req.Region` 非空，否则抛 `RecordingException("INVALID_INPUT", "缺少录制区域。", 2)`；统一 `Fps = 12`、`MaxWidth = 960`、`DurationSeconds = 86400`，调用 `RecordingOptionsValidator.Validate` 后返回）
    - `RecommendedTarget RecommendInitialTarget(IReadOnlyList<WindowInfo> windows, long foregroundHwnd, int cursorDisplayIndex)`
    - `(Rectangle Toolbar, Rectangle Hint, Rectangle ErrorBubble) ComputeSelectionOverlays(Rectangle workingArea, Rectangle? selection, int toolbarWidth, int toolbarHeight)`（Hint 高 36、ErrorBubble 高 32、间距 8–12px，返回三矩形均严格包含在 `workingArea` 内）
    - `Rectangle ComputeControlDockPlacement(Rectangle workingArea, Rectangle? targetRect, int dockWidth, int dockHeight, bool avoidTarget = true)`（返回矩形严格包含在 `workingArea` 内；非全屏且空间允许时与 `targetRect` 不相交）
  - `FfmpegMediaService.ResolveToolPath(string name, string baseDir, string? configuredDir, string? pathEnv)`（`public static string?`，依次候选 `baseDir\tools\ffmpeg\<name>` → `baseDir\<name>` → `configuredDir\<name>`（非空时）→ `pathEnv` 各目录（非空时，忽略非法目录项异常）中首个 `File.Exists` 者，全无时返回 `null`）
  - `FfmpegMediaService.SplitAudioAsync(string audioPath, string directory, CancellationToken cancellationToken, int segmentSeconds = 600)`（默认 600 保持旧行为，DeepSeek 调用传 100）
  - `FfmpegMediaService.ExportAudioAsync(string inputVideo, string outputAudio, string targetFormat, CancellationToken cancellationToken)`（`targetFormat` 仅允许 `"m4a"` / `"mp3"`，其余抛 `IngestException("INVALID_INPUT", ...)`；`m4a` 用 `-vn -c:a copy`、`mp3` 用 `-vn -c:a libmp3lame -q:a 4`；超时 10 分钟；退出码非 0 或输出空抛 `IngestException("ENCODING_FAILED", ...)`）

- [ ] **Step 1: 写失败测试（追加进 `RecordingCore.Tests`）**
- `BuildMp4Options_ManualStopAndWindowMapping`：`Kind=Window, WindowId=12345, Region=null` 在 `useTrueWindowCapture=true` 时返回 `DurationSeconds==86400 && WindowId==12345 && Region==null && AudioMode==req.AudioMode`；在 `useTrueWindowCapture=false` 且补传 `Region=new Rectangle(10,20,800,600)` 的 req 时返回 `WindowId==0 && Region==(10,20,800,600)`；非窗口 `WindowId` 恒为 0。
- `SanitizeAndDefaultPath_ReadbleAndNeverOverwrite`：在 `Path.GetTempPath()` 下新建唯一测试子目录（测试结束 `try/finally` 删除）：`SanitizeLabel("腾讯会议: Q4/评审?*<>|测试标题超长一二三四五六七八九十十一二三四五")` 长度 `<= 24`、不含任何 Windows 非法文件名字符；`SanitizeLabel("///")` 非空；用固定 `now = new DateTime(2026,12,25,9,30,0)` 首次 `CreateDefaultPath` 文件名含 `20261225-093000`，预先在该路径创建空文件后再调用返回路径**不等于**已存在路径且以 `-2` 结尾。
- `RecommendInitialTarget_ForegroundFirst`：窗口列表含 `Id=11` 和 `Id=22`，前台 `22` 返回窗口 `22`；前台 `999` 未命中返回 `IsWindow=false, DisplayIndex=cursorDisplayIndex`。
- `OverlayAndDockPlacement_InsideWorkingAreaAndAvoidOverlap`：四组 `(workingArea, selection)`：`1920×1040` 常规选框、`1366×728` 老本选框贴底（`y=500,h=220`）、选框贴顶（`y=0,h=300`）、全屏选框（等于整个 `workingArea`）——对每组断言 `Toolbar`、`Hint`、`ErrorBubble` 均完全落在 `workingArea` 内（`workingArea.Contains(rect)` 用宽高 `>=1` 且 `Left/Top/Right/Bottom` 边界判断）；非全屏且存在上方或下方空位时 `Toolbar` 与 `selection` 不相交。对同样四组测试 `ComputeControlDockPlacement` 返回矩形落在 `workingArea` 内、非全屏且有空位时不与选框相交。
- `ResolveToolPath_PrefersBundledOverPath`：在临时目录造 `base\tools\ffmpeg\ffmpeg.exe` 与 `other\bin\ffmpeg.exe` 两个空文件（创建临时文件测试后清理）：断言 `ResolveToolPath("ffmpeg.exe", baseDir, null, otherBin)` 返回包内路径；删除包内文件后返回 `otherBin` 路径；都无时返回 `null`（可另传 `configuredDir` 验证它在 `PATH` 之前）。
- `MediaHistory_WhitelistIncludesNewDir`：用 `Assert` 检查通过临时构造？`MediaHistory` 的 `ValidatePath` 是私有静态——改为在测试里对 `RecordingUxPlanner.DefaultDirectory()` 下用 `File.WriteAllText` 创建的一个临时测试文件（测完立即删除）调用 `new MediaHistory().OpenContainingDirectory` **会弹 explorer 违反不弹窗纪律**！改为只调 `new MediaHistory().List()`（不弹窗，纯读目录列表），断言临时放入 `DefaultDirectory()` 的 `.mp4` 测试空文件（内容非合法 mp4 会被 `ReadMedia` try/catch 跳过——`List()` 里 `catch { }` 会跳过坏文件！）→ 故改为测试 `ValidatePath` 逻辑提取：将 `MediaHistory` 的白名单判断提取为 `public static bool IsAllowedHistoryPath(string path, string captureRoot, string legacyRecordingRoot, string userRecordingRoot)` 纯静态函数供测试断言三个根内 `true`、仓库临时目录 `false`；`CopyFile`/`OpenContainingDirectory` 共用该判断（GUI 验收再验真实按钮不弹 explorer 于自动测试阶段）。

- [ ] **Step 2: 运行测试确认失败**

Run: `dotnet run --project windows/tests/RecordingCore.Tests/RecordingCore.Tests.csproj -c Release`
Expected: 编译失败或断言失败（新类型/方法未实现）。

- [ ] **Step 3: 实现 `RecordingUxPlanner` 全部纯静态方法**

按 `Interfaces` 块中的签名实现；要点：
- `SanitizeLabel`：先用 `Regex.Replace(label ?? "", @"[\\/:*?""<>|\x00-\x1F]+", " ")` 去非法字符，再 `Regex.Replace(s, @"\s+", " ").Trim().Trim('.')`，长度超 24 用 `Substring(0, 24)`，空则返回 `"录屏"`。
- `CreateDefaultPath`：扩展名取 `RecordingOptionsValidator.Extension(format)`，基础名 `{SanitizeLabel(sourceLabel)}-{(now ?? DateTime.Now):yyyyMMdd-HHmmss}`，循环 `candidate`（第 2 次起加 `-2`、`-3`…）直到 `!File.Exists(candidate)`；不创建文件只返回路径（先 `Directory.CreateDirectory(directory)` 保证目录存在）。
- `ComputeSelectionOverlays`：先算 `Toolbar`（`th = toolbarHeight`，优先 `sel.Bottom + 12` 若 `+th <= workingArea.Bottom - 8`；否则 `sel.Top - th - 12` 若 `>= workingArea.Top + 8`；否则 `workingArea.Bottom - th - 70` 并夹在 `[workingArea.Top+8, workingArea.Bottom-th-8]`；无选框时用 `workingArea.Bottom - th - 64`）。水平以选框中心（无选框用 `workingArea` 中心）居中并夹在 `[workingArea.Left+8, workingArea.Right-w-8]`（若 `w > workingArea.Width-16` 则宽压为 `workingArea.Width-16` 并在任务实现时同步压缩或保持测试传合理宽度——测试统一传 `toolbarWidth = 860` 适配 `1366` 宽工作区，生产计算 `toolPanel.Width` 实测不超 900）。`Hint`（高 36）优先放 `sel.Top - 36 - 10`（若 `>= workingArea.Top` 且与 `Toolbar` 不相交），否则放 `Toolbar.Top - 36 - 6` 并夹在顶部；`ErrorBubble`（高 32）放 `Toolbar.Top - 32 - 6` 夹边界（与 `Hint` 重叠时优先保证在 `WorkingArea` 内且紧邻 `Toolbar` 上方，`Hint` 在 `ErrorBubble` 之上或上方空间不足放 `Toolbar` 下方——确保三者都不出 `workingArea` 边界即可，并加一条断言 `Toolbar` 与 `ErrorBubble` 不相交、若选框非全屏时 `Toolbar` 与选框不相交）。
- `ComputeControlDockPlacement`：`avoidTarget=false` 或 `targetRect` 为空时放 `workingArea.Bottom - dockHeight - 12` 居中；否则优先下方外侧（`target.Bottom + 12 + dockHeight <= workingArea.Bottom - 8`），否则上方外侧（`target.Top - dockHeight - 12 >= workingArea.Top + 8`），否则 `workingArea.Bottom - dockHeight - 12`；所有结果水平垂直夹紧在 `workingArea` 内（保证 `Left >= workingArea.Left`、`Right <= workingArea.Right`、`Top >= workingArea.Top`、`Bottom <= workingArea.Bottom`）。

- [ ] **Step 4: 改 `FfmpegMediaService`、`MediaHistory` 与 `SegmentedRecordingService`**

- `FfmpegMediaService.cs`：抽出 `public static string? ResolveToolPath(string name, string baseDir, string? configuredDir, string? pathEnv)` 实现顺序查找；`private static string? Find(string name)` 改为调用 `ResolveToolPath(name, AppDomain.CurrentDomain.BaseDirectory, Environment.GetEnvironmentVariable("SNAPFLOW_FFMPEG_DIR"), Environment.GetEnvironmentVariable("PATH"))`。`SplitAudioAsync` 末尾加 `int segmentSeconds = 600`（校验 1..3600 否则抛 `IngestException("INVALID_INPUT", ...)`），`-segment_time` 值改为 `segmentSeconds.ToString(System.Globalization.CultureInfo.InvariantCulture)`。新增 `ExportAudioAsync`（命令参数与异常要求见 `Interfaces`）。
- `MediaHistory.cs`：`List()` 对 `RecordingOptionsValidator.RecordingsDirectory()` 与 `RecordingUxPlanner.DefaultDirectory()` 两个目录（存在的）分别 `Directory.EnumerateFiles(...)` 收集后合并、按 `CreatedAt` 降序 `.Take(200)`；`ValidatePath` 白名单检查拆成纯静态 `public static bool IsAllowedHistoryPath(string fullPath, string captureRoot, string legacyRecordingRoot, string userRecordingRoot)`（三任一 `IsWithin`），`ValidatePath` 传三个真实根调用它并保留 `File.Exists` 检查。
- `SegmentedRecordingService.cs`：在 `Run()` 的 `RecordingTimelineStore.Save(timelinePath, timeline);`（`timeline.Partial = false` 之后那一行，约 `:102`）之后、`State = RecordingState.Finished;` 之前插入：
  `try { if (Directory.Exists(work)) Directory.Delete(work, true); } catch (Exception cleanupError) { System.Diagnostics.Debug.WriteLine(cleanupError.Message); }`（**严禁删早**导致 `:102` 的 `Save` 重建目录或 `Merge` 读不到分段）。失败/异常分支不动，保留现场分段供找回。

- [ ] **Step 5: 运行单测与双工程编译确认通过**

Run:
- `dotnet run --project windows/tests/RecordingCore.Tests/RecordingCore.Tests.csproj -c Release` → Expected: `failed=0`，退出码 0
- `dotnet build windows/SnapFlow.Windows/SnapFlow.Windows.csproj -c Release` 与 `dotnet build windows/SnapFlow.Windows/SnapFlow.Windows.Legacy.csproj -c Release` → Expected: 均 0 Error（不 commit）。

---

### Task 4: P0 修复实证——无窗口后台录制 60 秒验证音画时长 1:1 对齐与无丢帧

**Files:**
- Create（临时验证产物，验证后保留文本报告、清理测试大视频）: `Artifacts/audio-fix-verify/` 下的验证脚本与报告

**Interfaces:**
- Consumes: 已改好的 `ScreenRecorder` / `AudioFrameQueue` / `Mp4Sink` 与现有 CLI `record`（`AgentCLI.cs:213-269`：`--rect x,y,width,height`、`--format mp4`、`--audio system`、`--duration 60`、`--output <path>`、`--json`）。
- Produces: 验证证据文本 `D:\work\snapflow\Artifacts\audio-fix-verify\verify-report.txt`（时长、PTS、丢帧指标实测数值）。

- [ ] **Step 1: 发布主线 CLI 到临时验证目录**

Run: `dotnet publish windows/SnapFlow.Windows/SnapFlow.Windows.Cli.csproj -c Release -r win-x64 --self-contained true -o D:\work\snapflow\Artifacts\audio-fix-verify\cli`
Expected: 发布成功（退出码 0），目录下存在 `SnapFlow.Windows.Cli.exe`（此发布目录在 `Artifacts/` 下，不污染仓库 `bin/Release` 正式打包目录，也不弹任何窗口）。

- [ ] **Step 2: 后台无窗口录制 60 秒并自动化验音**

写一个 Python 脚本 `D:\work\snapflow\Artifacts\audio-fix-verify\verify.py` 执行：
1. 运行 `SnapFlow.Windows.Cli.exe record --rect 0,0,640,360 --format mp4 --audio system --duration 60 --output D:\work\snapflow\Artifacts\audio-fix-verify\sample-60s.mp4 --json`（`subprocess.run` `timeout=180`，不弹窗、不放测试声音、系统默认 WASAPI loopback 会自动推静音/有声帧）；解析 stdout JSON，记录 `result.duration`、`result.droppedAudioFrames`、`result.hasAudio`。
2. 用 WinGet `ffmpeg` 把 `sample-60s.mp4` 音轨纯解码为 16kHz 单声道 PCM 原始流（`-vn -ac 1 -ar 16000 -f s16le -`），计算 PCM 秒数 `len(raw)/2/16000`；用 `ffprobe -select_streams a:0 -show_entries packet=pts_time -of csv=p=0` 统计相邻音频包 PTS 间隔，`> 0.05s`（超过 2.3 个 AAC 帧长度）判为空洞计数、`< 0` 判为负间隔计数。
3. 判定标准（写进报告并决定退出码）：`hasAudio == true`、`pcmSeconds` 与 `60.0` 的绝对误差 `<= 0.5` 秒、且与 `result.duration` 误差 `<= 1.0` 秒、`droppedAudioFrames == 0`、音频 PTS `空洞数 == 0 且 负间隔数 == 0`。
4. 测完后删除 `sample-60s.mp4`（释放约几十 MB 空间）和临时自包含 CLI 目录（保留 `verify.py` 与 `verify-report.txt` 证据文本）。

- [ ] **Step 3: 运行验证并检查结果**

Run: `python D:\work\snapflow\Artifacts\audio-fix-verify\verify.py`
Expected: 退出码 0，`verify-report.txt` 中 `PASS: pcmSeconds` 在 `59.5..60.5` 之间、`droppedAudioFrames=0`、空洞与负间隔均为 0。若未达标，使用 `superpowers:systematic-debugging` 定位原因修复后重跑，**严禁在音频时长仍短缺时进入 UI 任务**。

---

### Task 5: DeepSeek 官方 ASR 客户端、批处理重试与补传、DPAPI Key 存储（纯逻辑可测）

**Files:**
- Create: `windows/SnapFlow.Windows/DeepSeekAsrClient.cs`（含 `DeepSeekAsrException`、`DeepSeekErrorDecision`、`AsrChunkResult`、`AsrBatchProgress`、`AsrBatchResult`、`DeepSeekTranscriptBuilder`）
- Create: `windows/SnapFlow.Windows/DeepSeekKeyStore.cs`
- Modify: `windows/tests/RecordingCore.Tests/Program.cs`

**Interfaces:**
- Consumes: `FfmpegMediaService`（Task 3 已含参数化 `SplitAudioAsync` 与 `ExportAudioAsync`）。
- Produces:
  - `DeepSeekAsrClient`：
    - 常量：`Endpoint = "https://api.deepseek.com/v1/tools/asr"`、`SegmentSeconds = 100`、`MaxConcurrency = 3`、`HttpTimeoutSeconds = 150`、`static readonly int[] RetryDelaysSeconds = { 2, 5, 10 }`
    - 构造：`public DeepSeekAsrClient(Func<string, string, CancellationToken, Task<string>>? transport = null, Func<int, CancellationToken, Task>? delayAsync = null)`（`transport` 参数依次为 `wavPath, apiKey, ct`；默认 null 走内部真实 HTTP；`delayAsync` 默认 null 用 `Task.Delay(TimeSpan.FromSeconds(sec), ct)`）
    - `public Task<string> TranscribeChunkAsync(string wavPath, string apiKey, CancellationToken cancellationToken)`：真实 HTTP 为 `multipart/form-data` 只加 `file` 字段（`Content-Type: audio/wav`），`Bearer` 鉴权；非 2xx 时调 `ClassifyHttpError((int)status, body)` 抛 `DeepSeekAsrException(status, decision.FriendlyMessage)`；成功调 `ParseTranscriptionText`；网络 `HttpRequestException` 包装为 `DeepSeekAsrException(null, ClassifyHttpError(null, null).FriendlyMessage)`（异常消息**绝不包含 `apiKey` 或原始响应体**）。
    - `public static DeepSeekErrorDecision ClassifyHttpError(int? statusCode, string? responseBodyOrError)`（规则见 Step 3）
    - `public static string ParseTranscriptionText(string responseJson)`（缺 `text` 属性抛 `DeepSeekAsrException(null, "DeepSeek 返回格式无效（缺少 text 字段）")`；`text` 为 null/空返回 `""`）
    - `public Task<AsrBatchResult> TranscribeFilesAsync(IReadOnlyList<string> wavFiles, string apiKey, string workDirectory, IProgress<AsrBatchProgress>? progress, CancellationToken cancellationToken)`（并发 3、按 `result-00000.txt` 落盘标记已完成段、重试时跳过已存在结果文件的段）
  - 相关类型：
    - `public sealed class DeepSeekAsrException : Exception { public int? StatusCode { get; } public DeepSeekAsrException(int? statusCode, string message); }`
    - `public sealed record DeepSeekErrorDecision(bool Retryable, string FriendlyMessage);`
    - `public sealed record AsrChunkResult(int Index, string Text, string? Error, bool Completed);`
    - `public sealed record AsrBatchProgress(int Total, int Completed, int Succeeded);`
    - `public sealed record AsrBatchResult(int Total, int CompletedCount, int FailedCount, IReadOnlyList<AsrChunkResult> Chunks);`
    - `public static class DeepSeekTranscriptBuilder`：`string BuildText(IReadOnlyList<AsrChunkResult> results)`（按 `Index` 升序：成功段取 `Text.Trim()` 非空者；失败段写 `【第 {Index+1} 段（约 {mm:ss} 起）转写失败：{Error}】`（`mm:ss` 由 `Index * SegmentSeconds` 秒换算，超 1 小时用 `h:mm:ss`），段间 `\r\n\r\n`）、`void WriteUtf8Bom(string path, string content)`（`new UTF8Encoding(true)` 写文件，父目录不存在先创建）
  - `DeepSeekKeyStore`（`public static class`）：
    - `bool Save(string apiKey, string? filePath = null)`（默认路径 `LocalApplicationData\SnapFlow\deepseek-asr.key`；`apiKey` 空白返回 false 不写）
    - `string? Load(string? filePath = null)`（无文件/解密失败/非 Base64 均返回 `null` 不抛异常）
    - `void Clear(string? filePath = null)`
    - DPAPI P/Invoke：`crypt32.dll` `CryptProtectData`/`CryptUnprotectData` 的 `dwFlags` 传 `0x1`（`CRYPTPROTECT_UI_FORBIDDEN`），`kernel32.dll` `LocalFree` 释放返回缓冲。

- [ ] **Step 1: 写失败测试（追加进 `RecordingCore.Tests`）**
- `DeepSeekConstants_AndSplitDefault_MatchSpec`：`SegmentSeconds == 100`、`SegmentSeconds <= 120`、100 秒 16k 单声道 16-bit WAV 估算字节数 `< 7.5 * 1024 * 1024`；反射检查 `typeof(FfmpegMediaService).GetMethod("SplitAudioAsync")` 最后一个参数 `DefaultValue` 等于 `600`；`Endpoint` 以 `"https://api.deepseek.com/v1/tools/asr"` 精确相等。
- `DeepSeekErrorPolicy_ClassifiesAndNeverLeaksSecret`：
  - `ClassifyHttpError(429, "sk-secret-should-hide")`：`Retryable == true` 且 `FriendlyMessage` 不含 `"sk-secret"`；
  - `503/504/408/null`（null 模拟网络）均 `Retryable == true`；
  - `401/403`：`Retryable == false` 且 `FriendlyMessage` 含 `"Key"`；
  - `402`：`Retryable == false` 且含 `"余额"`；
  - `413` 与 `400`：`Retryable == false`。
- `DeepSeekParseText_HandlesSegmentsAndEmpty`：`ParseTranscriptionText("{\"text\":\"你好\",\"duration_ms\":100}") == "你好"`；`ParseTranscriptionText("{\"text\":\"\"}") == ""`；缺 `text` 的 JSON 抛 `DeepSeekAsrException`。
- `DeepSeekBatch_RetryConcurrencyAndEmptyChunkSuccess`：
  - 在临时 `workDir` 造 5 个空的 `wav-0..4` 测试文件（fake 不读内容）；fake `transport` 用 `Interlocked` 统计当前并发与最大并发，每个请求 `await Task.Delay(30)`；文件 `0` 第 1 次抛 `new DeepSeekAsrException(429, "too many")`、第 2 次返回 `"首段文字"`；文件 `1` 返回 `""`（模拟纯静音段）；其余返回 `"段落" + index`；`delayAsync` 注入立即完成的函数。
  - 断言：`FailedCount == 0`、`CompletedCount == 5`、`maxConcurrent <= 3` 且 `>= 2`、`Chunks` 按 0..4 顺序；`result-*.txt` 存在 5 个；随后**新起一个** `DeepSeekAsrClient`（证明不依赖内存缓存）再次对同一 `workDir` 调 `TranscribeFilesAsync`，断言 fake 调用次数**不再增加**（全由磁盘标记跳过，包括空文本的 `1.wav`）。测试结束清理 `workDir`。
- `DeepSeekBatch_IncrementalRetryOnlyFailed`：3 个 wav 文件；第一次 fake 对文件 `0` 永远抛 `DeepSeekAsrException(503, "busy")`（断言其调用次数 = 1 + 3 次重试 = 4 次），文件 `1/2` 返回 `"OK"`；第一次结果 `FailedCount == 1`；切换开关让文件 `0` 成功返回 `"补传"` 后调同一 `workDir` 再跑一次：断言 `FailedCount == 0`，且文件 `1/2` 的 fake 调用计数**仍各为 1**（未重复上传）。清理临时目录。
- `DeepSeekTranscript_OrderFailurePlaceholderAndBom`：构造 `[Completed(0,"甲"), Failed(1,"网络原因"), Completed(2,"  乙  ")]`：断言 `BuildText` 顺序含 `"甲"`、`"【第 2 段"`、`"网络原因"`、`"乙"` 且不含两端多余空格；`WriteUtf8Bom` 写临时文件后读字节前 3 位为 `0xEF, 0xBB, 0xBF`；清理。
- `DeepSeekKeyStore_DpapiRoundTripAndCorruptFallback`：在临时路径用 `Save("sk-fake-test-1234567890abcdef", tmp)` → `Load(tmp)` 相等；直接 `File.ReadAllText(tmp)` **不包含** `"sk-fake-test"`；覆盖写入 `"not-valid-base64!!"` 后 `Load(tmp)` 返回 `null` 不抛异常；`Clear(tmp)` 后文件不存在。清理临时文件。

- [ ] **Step 2: 运行测试确认失败**

Run: `dotnet run --project windows/tests/RecordingCore.Tests/RecordingCore.Tests.csproj -c Release`
Expected: 编译失败（新类型未实现）。

- [ ] **Step 3: 实现 `DeepSeekAsrClient` 与 `DeepSeekTranscriptBuilder`**

- 常量与类型按 `Interfaces` 声明（放在同一文件 `DeepSeekAsrClient.cs` 便于内聚）。`DeepSeekErrorDecision` 固定文案（不含响应体原文，防回显敏感信息）：
  - `statusCode is 429 or 503 or 504 or 408 || statusCode is null` → `(true, statusCode is null ? "网络连接异常，将自动重试" : $"服务繁忙或限流（HTTP {statusCode}），将自动重试")`；
  - `401 or 403` → `(false, "DeepSeek API Key 无效或无权限，请在「语音转写设置」中检查更新")`；
  - `402` 或 `(responseBodyOrError?.IndexOf("Insufficient Balance", StringComparison.OrdinalIgnoreCase) ?? -1) >= 0` → `(false, "DeepSeek 账户余额不足，请前往 DeepSeek 开放平台充值后重试")`；
  - `413` → `(false, "音频切片超过 8 MiB 大小限制")`；
  - `400` → `(false, "音频格式不符合要求（需 16 位 PCM WAV，单段不超过 120 秒）")`；
  - 其余 → `(false, $"DeepSeek 语音识别请求失败（HTTP {statusCode}）")`。
- `TranscribeChunkAsync` 真实 HTTP：每次请求用 `using var client = new HttpClient { Timeout = TimeSpan.FromSeconds(HttpTimeoutSeconds) };`，`client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", apiKey)`；`using var form = new MultipartFormDataContent();` 读文件 `StreamContent` 设 `Content-Type: audio/wav` 加入 `"file"`；`PostAsync` 后检查 `IsSuccessStatusCode`（用 `Compat.ReadContentStringAsync` 读内容）。若构造函数注入了 `transport`，`TranscribeChunkAsync` 直接委托给 `transport(wavPath, apiKey, ct)` 保证批处理单测与真实调用共用同一条批处理路径。
- `TranscribeFilesAsync` 批处理：
  - 结果标记路径：`Path.Combine(workDirectory, $"result-{i:D5}.txt")`（写入编码 `new UTF8Encoding(false)`，UTF8 无 BOM 避免拼文本时混入 BOM）；已存在标记文件的段直接 `File.ReadAllText` 读回作为已完成 `AsrChunkResult`。
  - 未完成段列表 `pending`（`List<int>` 存下标）：启动 `Math.Min(MaxConcurrency, pending.Count)` 个 worker `Task`（`Task.Run` 内循环 `int k = Interlocked.Increment(ref cursor); if (k >= pending.Count) break; int idx = pending[k];`）；每段 `attempt` 从 0 起循环：`try` 调 `TranscribeChunkAsync` 成功 → 写标记文件、更新结果数组槽位、break；`catch (DeepSeekAsrException ex)` → 取 `decision = ClassifyHttpError(ex.StatusCode, null)`，`decision.Retryable && attempt < RetryDelaysSeconds.Length` 时 `await delayAsync(RetryDelaysSeconds[attempt], ct)` 后 `attempt++` 继续，否则记录失败结果 `AsrChunkResult(idx, "", decision.FriendlyMessage, false)` 并写失败标记（**失败标记不写 `result-XXXX.txt`**，改存内存失败状态或在 `result-XXXX.txt` 只存成功——失败段不生成 `result-` 文件，因此重跑时自然只重跑失败段！失败文本存于 `failure-XXXX.txt` 供本次汇总读取，重试开始时删除对应 `failure-XXXX.txt`）。`catch (OperationCanceledException) { throw; }`。每完成一段 `Interlocked.Increment` 完成计数并 `progress?.Report(new AsrBatchProgress(wavFiles.Count, done, succeeded))`。
  - 汇总：遍历 `0..wavFiles.Count-1`：有 `result-` 文件读入 `Completed=true`，否则读 `failure-` 内容（无则兜底「未完成」）构造 `Completed=false`；返回 `AsrBatchResult(total, completedCount, failedCount, orderedChunks)`。取消时向上抛 `OperationCanceledException` 由调用方处理。

- [ ] **Step 4: 实现 `DeepSeekKeyStore` DPAPI 加解密**

用 `IntPtr` 管理非托管内存（`Marshal.AllocHGlobal` + `Marshal.Copy` 输入、`CryptProtectData`/`CryptUnprotectData` 输出 `DATA_BLOB` 用 `Marshal.FreeHGlobal` 或文档要求的 `LocalFree` 对应输出缓冲——`CryptProtectData` 文档明确输出缓冲用 `LocalFree` 释放，用 `try/finally` 确保释放我们自己的输入缓冲和 API 输出缓冲）；P/Invoke `pPromptStruct` 传 `IntPtr.Zero`、`pOptionalEntropy` 传 `IntPtr.Zero`，`dwFlags = 0x1`；`Load` 整个方法体包 `try/catch` 返回 `null`（`FormatException`、`ArgumentException`、`IOException`、`UnauthorizedAccessException`、`Win32Exception` 全部吞为 `null`）。保存目录 `Directory.CreateDirectory` 先建好。

- [ ] **Step 5: 运行测试确认通过并双工程编译**

Run:
- `dotnet run --project windows/tests/RecordingCore.Tests/RecordingCore.Tests.csproj -c Release` → Expected: 全部 PASS，`failed=0`
- `dotnet build windows/SnapFlow.Windows/SnapFlow.Windows.csproj -c Release` 与 `dotnet build windows/SnapFlow.Windows/SnapFlow.Windows.Legacy.csproj -c Release` → Expected: 均 0 Error（不 commit）。

---

### Task 6: 飞书式选择面板 `RecordingPickerForm` 与 `MainForm` 改版、快捷键停录与窗口最小化守护

**Files:**
- Create: `windows/SnapFlow.Windows/RecordingPickerForm.cs`
- Modify: `windows/SnapFlow.Windows/Program.cs`（`MainForm` 区域 `:18-275` 中的构造、快捷键、`StartAreaCapture`、`StartRecording`、`ObserveRecording`，以及 `RecordingCompletionForm` 调用兼容；不动 `WindowPickerForm`、`HistoryForm` 等其余类）
- Modify: `windows/tests/RecordingCore.Tests/Program.cs`（追加 1–2 个可在无窗口下实例化验证的简单窗体属性测试，若会触发句柄创建/截图则改为仅编译验证不实例化弹窗）

**Interfaces:**
- Consumes: `CaptureService`（`ListWindows()`, `CaptureFullscreen(int)`, `CaptureWindow(long)`）、`RegionSelectionForm`（现有公开属性 `SelectedRegion`, `SelectedMode`, `SelectedDurationSeconds`, `SelectedAudioMode` 保持向后兼容，Task 7 重写内部但保留这些属性）、`RecordingUxPlanner`（Task 3）、`RecordingLaunchRequest`、`CaptureTargetKind`。
- Produces:
  - `public sealed class RecordingPickerForm : Form`：
    - 构造 `public RecordingPickerForm()`
    - 公开只读属性（`DialogResult.OK` 后由 `MainForm` 读取）：`CaptureMode SelectedMode { get; }`（默认 `Mp4`）、`Rectangle? Region { get; }`、`long WindowId { get; }`、`int DisplayIndex { get; }`、`string SourceLabel { get; }`、`RecordingAudioMode AudioMode { get; }`（默认 `System`）、`bool ShowCursor { get; }`（默认 `true`）、`int OutputWidth { get; }`、`int OutputHeight { get; }`（默认 `0,0`）
  - `MainForm` 内部行为契约（Task 7 的窗体调用遵循）：
    - `activeRecorder`、`recordingControl`、`activeRecordingHwnd`（真窗口捕获 `WindowId` 否则 0）字段由 `MainForm` 持有；
    - `recordingControl` 新构造函数（Task 7 实现，为保 Task 6 独立编译，本任务先在 `RecordingControlForm.cs` 加同名带默认值参数的新重载骨架或直接把 Task 7 的 `RecordingControlForm` 构造函数签名定为 `public RecordingControlForm(IRecordingSession recorder, TimeSpan durationCap, string targetLabel = "屏幕", Rectangle? targetRect = null)` 并保留旧两参调用兼容）——**为避免跨任务编译断点，本任务调用 `new RecordingControlForm(recorder, TimeSpan.FromSeconds(options.DurationSeconds), targetLabel, targetRect)` 前，先在 `RecordingControlForm.cs` 增加该带默认参数的可选参数扩展并暂保留原显示逻辑（Task 7 再替换内部视觉与计时）**；同时 `RecordingControlForm` 新增 `public void ShowNotice(string message)`（本任务先加空实现或简单设 `elapsed` 临时提示，Task 7 完整实现）。

- [ ] **Step 1: 准备编译兼容点**

先改 `RecordingControlForm.cs:15` 构造函数签名为 `public RecordingControlForm(IRecordingSession recorder, TimeSpan recordingDuration, string targetLabel = "屏幕", Rectangle? targetRect = null)`（原方法体内忽略新参仍可编译）并加 `public void ShowNotice(string message) { }` 占位方法。运行 `dotnet build windows/SnapFlow.Windows/SnapFlow.Windows.csproj -c Debug` 确认 0 Error（编译不弹窗）。

- [ ] **Step 2: 新建 `RecordingPickerForm.cs`（按 spec 4.2 实现全部行为）**

实现要点（必须逐条落实）：
- 窗体属性：`Text = "选择录制内容"`、`StartPosition = FormStartPosition.CenterScreen`、白底 `BackColor = Color.White`、`AutoScaleMode = AutoScaleMode.Dpi`；尺寸计算：目标宽 `1080`、高 `700`，分别取 `Math.Min(目标, Screen.FromPoint(Cursor.Position).WorkingArea.Width - 32)` / `WorkingArea.Height - 24`；`MinimumSize` 取 `new Size(Math.Min(920, width), Math.Min(580, height))`（保证不超当前工作区）；`FormBorderStyle.Sizable`（普通实体窗口、不强制 TopMost，弹自 `MainForm` `ShowDialog(this)` 或 `ShowDialog()`）。
- 布局用根 `TableLayoutPanel`（`Dock = Fill`、3 行：Header 绝对行高 `56`、内容 `Percent 100` 且放 `Panel { AutoScroll = true, Dock = Fill }`、底部参数栏固定行高 `118`）。**保证底部参数栏固定不滚出屏幕**。
- Header：`Label` 标题 `选择录制内容`（14pt 粗体）+ 右侧 `TextBox` 搜索框（宽度 220，锚定右上，`TextChanged` 实时过滤窗口卡容器：只 `Visible` 切换已构建的卡片控件或按过滤结果重排 `FlowLayoutPanel` 子控件位置——推荐用 `FlowLayoutPanel` 装窗口卡 `Panel`，搜索时按匹配列表重新设置 `card.Visible` 即可，不重建输入框自身焦点）。
- 推荐条（浅蓝 `BackColor = Color.FromArgb(0xEE,0xF4,0xFF)` 固定行高 `42`）：显示智能推荐文案；右侧按钮 `恢复智能推荐`（仅当用户手选偏离推荐时可见），点击后重新选中推荐项。
- 内容区自上而下：
  - 屏幕分组标题 `▣ 前台录屏幕（录整个显示器，上面显示什么就录什么）`（粗体）；
  - 屏幕卡行（`FlowLayoutPanel` 横向不折行或折行自适应）：为 `Screen.AllScreens` 每台屏建一张 `Panel` 卡片（宽 250、高 150、边框 2px 自绘或外层 Padding 色边框：未选中边框 `#E5E6EB`、选中 `#3370FF`）：内部 `PictureBox`（尺寸模式 `Zoom`，缩略图用 `capture.CaptureFullscreen(i)` 在 `using` 原图中 `new Bitmap(bmp, 240, 100)` 生成，生成后原 `Bitmap` 立即 `Dispose`，窗体 `FormClosing` 统一释放所有缓存缩略图）+ 名称 `屏幕 {i+1}（主屏）` + 分辨率 `{Bounds.Width}×{Bounds.Height} 像素`；右侧放 `✂️ 手动框选区域` 虚线提示卡（宽 190 高 150）。
  - 窗口分组标题 `▤ 单窗口后台录（只录选中的窗口，前台可继续办公）` + 右侧能力提示 Label（真窗口捕获可用条件：编译时 `#if NETFRAMEWORK` 为 false 且运行时 `!OsVersionGate.UseGdiCaptureSource` → 文案「被其他窗口盖住也不影响录制，但别点最小化（最小化会停画面）」；否则「兼容抓屏模式：录制窗口所在屏幕区域，录制中请勿遮挡或移动窗口」）。
  - 窗口卡容器 `FlowLayoutPanel`（自动换行，每行约 3–4 张卡按面板宽自适应，卡宽 310、高 108）：数据取 `capture.ListWindows().Where(w => !IsIconic(new IntPtr(w.Id)))`（`IsIconic` P/Invoke），内部排序副本把 `Id == GetForegroundWindow().ToInt64()` 置顶，其余保持原顺序，最多前 24 个；每张卡左侧 `PictureBox`（初始放 null/灰色占位 Label，文字显示应用名、短标题、尺寸；缩略图通过后台 `Task.Run` 调 `capture.CaptureWindow(w.Id)` 抓原图 → 缩成 `244×160` 缩略图并释放原图 → 检查 `_closed` 标志与控件 `IsDisposed` 后用 `BeginInvoke` 设置给对应 `PictureBox`，单张异常吞掉保留占位）+ 应用图标文字/名称/尺寸标签 + 右上角选中勾 Label。卡片点击（含卡内子 Label/PictureBox 的 `Click` 事件转发到卡片选中方法——给子控件统一订阅或设 `Tag` 向上找父 `Panel`）调用 `SelectWindow(w)`（单选：清其他卡选中样式，设当前选中并更新底部摘要）。
  - 智能推荐初始化：用 `RecordingUxPlanner.RecommendInitialTarget`（传入 `windows`、`GetForegroundWindow().ToInt64()`、`Screen.FromPoint(Cursor.Position)` 对应的 `Screen.AllScreens` 下标）默认选中推荐卡并设 `recommendedTarget` 字段；用户点其他卡后显示 `恢复智能推荐` 按钮。
  - 卡片点击副作用：选屏幕卡时 `SelectedMode` 固定 `Mp4`、同时记 `currentKind = CaptureTargetKind.Display`；选窗口卡记 `currentKind = CaptureTargetKind.Window`；清空 `pickerErrorLabel`（底部错误提示）。
  - 底部参数栏（固定 3 行 Label/控件 + 右侧 `取消`、`● 开始录制` 按钮）：
    - 第 1 行：`声音` `ComboBox`（`DropDownList` 宽 170，四项 `系统声音`默认、`麦克风`、`系统声音 + 麦克风`、`静音`）+ `录制大小` 三个 `Button`（`原始 {W}×{H}`、`1080P`、`720P`，点击设置 `sizePreset` 并刷新三按钮选中底色与摘要）+ `鼠标指针` `CheckBox`（默认勾选，文本「显示鼠标指针」）。
    - 第 2 行：摘要 `Label`（按当前选中项实时拼：如 `已选：腾讯会议（窗口 2000×1292）→ 输出 2000×1292（原始尺寸） · 单窗口后台录 · ⏱ 不限时长`；未选或报错时红字）。`原始 {W}×{H}` 按钮文字随当前选中项原始尺寸更新（未选中显示 `原始大小`）。
    - 第 3 行小灰字：`📁 保存位置：此电脑 → 视频 (Videos) → SnapFlow 文件夹`。
    - 右侧按钮固定放右下（锚定右下或直接 `Location` 放在固定右列容器内）：`取消`（`DialogResult.Cancel`）与蓝色 `● 开始录制`。
  - `● 开始录制` 点击逻辑：
    - 若 `!hasSelection`：底部摘要 Label 变红字 `⚠️ 请先点选一个屏幕或窗口卡片，或点「手动框选区域」`，不关闭。
    - 若当前为窗口卡且 `!IsWindow(hwnd)`：刷新窗口卡列表并把摘要变红字 `该窗口已关闭，请重新选择`。
    - 否则填充所有公开属性：`SelectedMode = CaptureMode.Mp4`、`AudioMode` 由下拉索引映射（0 System, 1 Microphone, 2 Mix, 3 None）、`ShowCursor = 复选框`、尺寸映射（原始 `0,0`；1080P `1920,1080`；720P `1280,720`）；`Kind` 为 Window 时 `WindowId=hwnd, Region=null, DisplayIndex=w.DisplayIndex, SourceLabel=w.ShortName`；`Kind` 为 Display 时 `WindowId=0, Region=screen.Bounds, DisplayIndex=i, SourceLabel="屏幕录制"`。`DialogResult = DialogResult.OK; Close();`。
  - 「手动框选区域」卡点击：`Hide()` 本面板，`using (var rp = new RegionSelectionForm(CaptureMode.Mp4)) { var dr = rp.ShowDialog(this); if (dr == DialogResult.OK) { SelectedMode = rp.SelectedMode; Region = rp.SelectedRegion; WindowId = 0; DisplayIndex = Screen.FromRectangle(rp.SelectedRegion) 的序号; SourceLabel = SelectedMode == CaptureMode.Mp4 ? "区域录制" : ...; AudioMode = rp.SelectedAudioMode; OutputWidth=0; OutputHeight=0; DialogResult = DialogResult.OK; Close(); return; } }` 若 `dr != OK` 则 `Show()` 回本选择面板（不退出）。注意 `rp.ShowDialog(this)` 当 `this` 处于 `Hide()` 时 WinForms 允许对隐藏 owner 弹模态，若真机实测有 owner 焦点问题改为 `rp.ShowDialog()` 并在关闭后 `Show()`。
  - 资源清理：`FormClosing` 设 `_closed = true`、取消缩略图 `CancellationTokenSource` 并释放全部卡片 `PictureBox.Image`（避免 GDI 句柄与内存泄漏）。
  - P/Invoke 集中文件内私有声明：`GetForegroundWindow()`、`IsWindow(IntPtr)`、`IsIconic(IntPtr)`（`user32.dll`，`SetLastError=false`，双框架一致签名）。

- [ ] **Step 3: 重写 `MainForm` 界面与启动流程（`Program.cs`）**

保留 `MainForm` 类名与既有公开方法职责（`CaptureImage`、`CaptureWindow`、`CaptureArea`、`StartAreaCapture`、`CaptureScroll`、`RunTableShot`、`OpenHistory` 等私有辅助保留可用），改动：
- 构造函数 UI（按 spec 4.1）：
  - `Text = "SnapFlow 截图与录屏"`、`MinimumSize = new Size(680, 440)`、`Size = new Size(820, 560)`、`AutoScroll = true`、`Font = new Font("Microsoft YaHei UI", 9.5f)`。
  - 用 `TableLayoutPanel`（2 列等宽放两张大卡片 `Panel`：`截图` 蓝系浅色背景点击调 `StartAreaCapture(CaptureMode.Screenshot)`，`录制视频 MP4` 红系浅色背景点击调 `StartVideoPicker()`；卡片上 `Ctrl + Alt + S` / `Ctrl + Alt + R` 用明显徽标 Label 印出）+ 次级 `FlowLayoutPanel` 按钮行（`长截图` → `StartAreaCapture(Scroll)`、`窗口截图` → `CaptureWindow`、`全屏截图` → `CaptureFullscreen`、`GIF 动图` → `StartAreaCapture(Gif)`、`剪贴板表格出分带图 Ctrl+Alt+T` → `RunTableShot(false)`）+ 保存位置行（`Label` 显示 `此电脑 → 视频 (Videos) → SnapFlow` + `打开文件夹` 按钮用 `Process.Start(new ProcessStartInfo("explorer.exe", "\"" + RecordingUxPlanner.DefaultDirectory() + "\"") { UseShellExecute = true })`）+ 底部工具行（`截图与录制历史`（唯一历史入口，调原 `OpenHistory`，内部 `mediaHistory.List()` 已含新目录）`快捷键设置` `语音转写设置`（调用 Task 7 实现的 `DeepSeekAsrSettingsForm`——**为保持本任务可编译，在 Task 6 先只接按钮调一个私有方法 `OpenAsrSettings()`，方法体内先写 `MessageBox.Show("语音转写设置将在保存卡片首次导出时配置");` 临时占位，Task 7 替换为真实 `DeepSeekAsrSettingsForm`**）+ 底部说明 Label（含「录腾讯会议 3 步」与 `Ctrl+Alt+T` 说明）。卡片子控件点击转发到卡片点击处理函数（用一个小方法 `AttachClickRecursive(Control c, EventHandler h)` 给子控件统一挂 `Click`）。
- 热键事件（`Program.cs:50` 附近）：`hotkeys.CaptureRequested` 改调新方法 `OnCaptureHotkey(mode)`：
  - 若 `mode == CaptureMode.Mp4 && activeRecorder is not null && (activeRecorder.State == RecordingState.Recording || activeRecorder.State == RecordingState.Preparing)`：`if (recordingControl is not null) _ = recordingControl.Finish(false); else await StopActiveRecorderAsync()`，直接停止并保存（不弹错误框）。
  - 否则 `StartAreaCapture(mode)`（其中 `mode == CaptureMode.Mp4` 改为调用 `StartVideoPicker()` 走选择面板；`Screenshot/Scroll/Gif` 保持进 `RegionSelectionForm` 框选）。
- 新增 `StartVideoPicker()`：
  - 若 `activeRecorder is not null && State is Recording or Preparing`：提示「当前正在录制中，按 Ctrl+Alt+R 或点控制舱停止并保存」（只提示不阻塞）并返回。
  - `Hide()` 主窗 → `using (var picker = new RecordingPickerForm())` `picker.ShowDialog()`：
    - `DialogResult != OK` → `Show()` 返回。
    - `OK` 后按 `picker.SelectedMode` 分发：
      - `Screenshot` → `await CaptureImage(() => capture.CaptureRegion(picker.Region!.Value), hideWindow: false)`（完成后 `Show()` 主窗，沿用现有 `CaptureImage` 行为核对 `Program.cs` 里 `CaptureImage` 是否负责 `Show()`：查看原代码 `:94` `CaptureImage(..., hideWindow: false)` 与 `finally` 行为，确保截图后窗口状态与原一致）；
      - `Scroll` → `await CaptureScroll(picker.Region!.Value)`（原方法 `finally` 会 `Show()`）；
      - `Gif` → 调用 `StartRecordingFromPicker`（GIF 分支，`DurationSeconds=120`、`AudioMode=None`）；
      - `Mp4` → 构造 `RecordingLaunchRequest`（由 picker 属性映射：有 `WindowId != 0` 为 `Window`、`Region` 来自手动框选 `IsManualRegion` 或窗口矩形、屏幕卡为 `Display`——用内部枚举字段或根据 `WindowId/Region` 明确构造 `Kind`，避免把窗口在 GDI 下的 `Region` 误当 `Region` 类型——`RecordingPickerForm` 增加公开属性 `CaptureTargetKind TargetKind { get; }` 更明确，手动框选返回 `Region`、窗口卡 `Window`、屏幕卡 `Display`，把它加进 `RecordingPickerForm` 公开属性）调 `await StartMp4Recording(request)`。
- 新增/改造 `StartMp4Recording(RecordingLaunchRequest req)` 与 `StartGifRecording(Rectangle region)`：
  - 组装 `RecordingOptions`：
    - GIF：`new RecordingOptions(RecordingFormat.Gif, region, DisplayIndex, 12, 960, true, 120, RecordingAudioMode.None)`，`recorder = new ScreenRecorder()`（GIF 原行为不动）。
    - MP4：`bool useTrueWindow = false; #if !NETFRAMEWORK` 下 `useTrueWindow = req.Kind == CaptureTargetKind.Window && !OsVersionGate.UseGdiCaptureSource;`（`#if NETFRAMEWORK` 下 `useTrueWindow = false`）；若 `req.Kind == Window && !useTrueWindow`（兼容 GDI 路径）：启动前用 `GetWindowRect(new IntPtr(req.WindowId), out r)` 实时取窗口当前矩形填进 `Region`（`req` 是 record 用 `with { Region = rect }`），若窗口已不存在则 `Show()` 主窗并 `MessageBox.Show` 提示窗口已关闭后 return；调用 `RecordingUxPlanner.BuildMp4Options(reqWithRegion, useTrueWindow)`。
    - 录制器选择：`#if NETFRAMEWORK` 下 `IRecordingSession recorder = new ScreenRecorder();`；`#else` 下 MP4 恒 `new SegmentedRecordingService()`（GIF 用 `ScreenRecorder`）。
    - 输出路径：`RecordingUxPlanner.CreateDefaultPath(RecordingUxPlanner.DefaultDirectory(), req.SourceLabel, format)`，`overwrite: false`。
  - 创建 `RecordingControlForm(recorder, TimeSpan.FromSeconds(options.DurationSeconds), req.SourceLabel, options.Region)` 并 `control.Show()`；`await recorder.StartAsync(options, outputPath, false)`；启动最小化守护（若 `useTrueWindow && req.WindowId != 0`）与 `_ = ObserveRecording(recorder)`。
  - 启动失败 catch：关闭并释放控制舱、清理字段、`Show()` 主窗、弹窗显示原始错误 `error.Message`（不静默降级静音），文案末尾附「可重新选择声音模式后重试（如改选静音）」。
- `ObserveRecording(IRecordingSession recorder)`：沿用等待 `recorder.Completion` 后 `Show(); new RecordingCompletionForm(descriptor).Show();`（保持 Task 7 里 `RecordingCompletionForm` 构造签名不变），`catch (TaskCanceledException)` 时 `Show()` 主窗不弹保存卡；finally 清空 `activeRecorder = null; activeRecordingHwnd = 0; recordingControl = null;`（核对原 `Program.cs` finally 是否已清理字段，保持一致并防重入）。
- 窗口最小化守护（仅 `activeRecordingHwnd != 0` 的真窗口捕获时启用，`System.Windows.Forms.Timer` 2000ms 在 `MainForm` 字段中持有）：
  - 每 tick 检查 `activeRecorder?.State == RecordingState.Recording`：若 `!IsWindow(hwnd)` → 停 timer，调一次保护保存（防重入 `windowCloseHandled` 标志：直接 `_ = StopActiveForClosedWindowAsync()` 调 `recorder.StopAsync()`，`ObserveRecording` 自然弹保存卡并附「窗口已关闭」说明可后续在卡片标题/状态体现）。
  - 若 `IsIconic(hwnd)`：先记 `prevFg = GetForegroundWindow()`，调 `ShowWindow(hwnd, 4)`（`SW_SHOWNOACTIVATE`）；起一个一次性 `System.Windows.Forms.Timer`（600ms 单次触发）复查：若仍 `IsIconic` 则 `ShowWindow(hwnd, 9)`（`SW_RESTORE`）并 `SetForegroundWindow(prevFg)`（若 `prevFg != IntPtr.Zero`）归还前台焦点；同时 `recordingControl?.ShowNotice("已恢复被最小化的窗口（窗口最小化会停画面）")`（整个录制过程仅首次触发时 `ShowNotice` 一次防刷屏，用 bool 字段 `minimizeNoticeShown` 记录）。
  - 所有 P/Invoke（`IsWindow`、`IsIconic`、`ShowWindow`、`GetForegroundWindow`、`SetForegroundWindow`、`GetWindowRect`）在 `MainForm` 私有声明，双框架兼容签名（`GetWindowRect` 用 `out RECT` 结构体或 `[StructLayout(LayoutKind.Sequential)] struct RECT { public int Left, Top, Right, Bottom; }`，与 `CaptureService` 内一致，若 `CaptureService` 内已有 internal `NativeRect` 可复用则复用不重复定义冲突名）。

- [ ] **Step 4: 双工程编译验证**

Run:
- `dotnet build windows/SnapFlow.Windows/SnapFlow.Windows.csproj -c Release` → Expected: 0 Error
- `dotnet build windows/SnapFlow.Windows/SnapFlow.Windows.Legacy.csproj -c Release` → Expected: 0 Error（确认 net48 兼容、无 net8 专属 API；不 commit，不启动任何 GUI）。

---

### Task 7: 改版框选界面、深色录制控制舱、干净保存卡片与声音/文字稿导出接线

**Files:**
- Modify: `windows/SnapFlow.Windows/RegionSelectionForm.cs`（全文重写，公开属性与构造签名保持兼容）
- Modify: `windows/SnapFlow.Windows/RecordingControlForm.cs`（替换为深色实体控制舱，落实 Task 6 预留的构造函数与 `ShowNotice`）
- Modify: `windows/SnapFlow.Windows/RecordingCompletionForm.cs`（改版干净卡片 + 导出声音 + DeepSeek 文字稿流程）
- Create: `windows/SnapFlow.Windows/DeepSeekAsrSettingsForm.cs`
- Modify: `windows/SnapFlow.Windows/Program.cs`（将 Task 6 的 `OpenAsrSettings()` 占位替换为打开 `new DeepSeekAsrSettingsForm(this).ShowDialog(this)`；`StartAreaCapture` 里 GIF/MP4 路径对接新录制方法，消除重复旧 `StartRecording` 冲突——统一由 `StartAreaCapture` 把框选结果组装成 `RecordingLaunchRequest`（`Kind = Region`、`Region = picker.SelectedRegion`、`DisplayIndex` 取框中心点屏幕序号、`SourceLabel` 按模式为 `区域录制`/`动图`）复用同一启动入口）

**Interfaces:**
- Consumes: `RecordingUxPlanner`（`ComputeSelectionOverlays`, `ComputeControlDockPlacement`）、`RecordingControlForm(recorder, durationCap, targetLabel, targetRect)`、`DeepSeekAsrClient`、`DeepSeekKeyStore`、`DeepSeekTranscriptBuilder`、`FfmpegMediaService`（`ProbeAsync`, `ExtractAudioAsync`, `SplitAudioAsync`, `ExportAudioAsync`）、`MediaHistory`（`CopyFile`, `OpenContainingDirectory`）。
- Produces（公开签名保持向后兼容）:
  - `RegionSelectionForm(CaptureMode initialMode = CaptureMode.Screenshot)`、`Rectangle SelectedRegion { get; }`、`CaptureMode SelectedMode { get; }`、`int SelectedDurationSeconds { get; }`、`RecordingAudioMode SelectedAudioMode { get; }`
  - `RecordingControlForm(IRecordingSession recorder, TimeSpan durationCap, string targetLabel = "屏幕", Rectangle? targetRect = null)`、`Task Finish(bool cancelling)`、`void CloseFromRecorder()`、`void ShowNotice(string message)`
  - `RecordingCompletionForm(RecordingDescriptor descriptor)`
  - `DeepSeekAsrSettingsForm(IWin32Window? owner = null)`（无参可实例化 `public DeepSeekAsrSettingsForm()`，另一带 owner 构造或不带参均可）

- [ ] **Step 1: 重写 `RegionSelectionForm.cs`（三层分离、实体深色工具条、松手不偷跑）**

按 spec 4.3 逐条实现：
- 字段与构造：
  - 保留公开只读属性 `SelectedRegion`（返回 `selected`）、`SelectedMode`、`SelectedDurationSeconds => SelectedMode == CaptureMode.Mp4 ? 86400 : 120`、`SelectedAudioMode`（MP4 时取下拉所选模式，其他 `None`）。`DurationSeconds` 不再读取任何数字输入框。
  - 构造内：`Bounds = SystemInformation.VirtualScreen`（若当前窗在非主屏用 `FormStartPosition.Manual` 设置 `Bounds = SystemInformation.VirtualScreen` 与原一致）、`FormBorderStyle.None`、`Opacity = 1.0`（严禁再设 0.72）、`TopMost = true`、`ShowInTaskbar = false`、`DoubleBuffered = true`、`KeyPreview = true`、`Cursor = Cursors.Cross`、`BackColor = Color.Black`。
  - 抓静态背景：用 `new CaptureService().CaptureRegion(SystemInformation.VirtualScreen)` 存字段 `Bitmap? backgroundImage`（注意 `CaptureRegion` 内部要求区域在 `VirtualScreen` 内，边界刚好相等合法）。若抓图异常 fallback 到黑色底仍不崩溃。
  - 工具条 `Panel toolPanel`（固定高 `58`、`BackColor = Color.FromArgb(0x22,0x25,0x2B)`、`ForeColor = Color.White`、**`Dock = None`、不使用 `FlowLayoutPanel`**）：内部控件全部精确 `Location` 手动排列：
    - 4 个模式按钮（宽 62 高 34、间距 4、起始 x=10）：`截图`/`长截图`/`录屏`/`GIF`（`FlatStyle.Flat`、无边框或 1px 灰边框，当前模式 `BackColor = #3370FF, ForeColor = White`，其余 `BackColor = #16181D`）；
    - 声音 `ComboBox audioSelector`（宽 168 高 30、`DropDownList`，放 `x = 4*66 + 22`，仅 MP4 可见；4 项与原一致默认索引 0）；
    - 时长徽标 `Label noLimitLabel`（AutoSize=false 宽 118 居中，仅 MP4 显示绿字「不限时长 · 手动停」，背景 `#1E3B2C`；GIF 时显示 `GIF 最长 2 分钟` 橙字背景 `#3B2E1A` 宽 128）；
    - `全屏` 按钮（宽 62）、主按钮 `confirm`（宽 128 高 38：MP4 红 `#F54A45` 文本 `● 开始录制`，截图 `✓ 完成截图`、长截图 `✓ 开始长截图`、GIF `✓ 开始 GIF`，均蓝 `#3370FF` 除 MP4 红外）、`取消` 按钮（宽 56）；
    - 计算 `toolPanel.Width` = 各控件右边界 + 12（约 790–880px，确保在 1366px 宽屏放得下）。`toolPanel.MouseDown` 订阅 `(_, e) => { }` 并设 `toolPanel` 背景 `Click` 不冒泡（WinForms 子控件 `MouseDown` 不会触发父 Form `OnMouseDown`，天然隔离，故只需确保子控件尺寸完整覆盖无穿透缝隙——各按钮间距空隙落在 `toolPanel` 面板上，`Panel` 自身接收 `MouseDown` 不会传给 Form，天然安全）。
  - 提示条 `Panel hintPanel`（白底 `Color.White`、固定高 `36`、不放按钮；内部一个 `Label hintLabel` `Dock=Fill` 居中左对齐带 padding，字体 9pt 黑字 `#1F2329`，前面文本含 `提示：...`）。`errorLabel`（`Label` 红底 `#E5484D` 白字、高 32、`AutoSize=false`、文字居中、初始 `Visible = false`、文本 `请先拖出一块区域，或点工具条上的「全屏」`）独立 `Label` 直接放 Form 上（不放进 `toolPanel`）。
- `UpdateMode()`：更新 `SelectedMode` 按钮高亮、`audioSelector.Visible`（MP4 才显示）、`noLimitLabel`（MP4 显示 `不限时长 · 手动停`；GIF 显示 `GIF 最长 2 分钟` 样式切换；其他隐藏）、`confirm` 文字与颜色、`hintLabel.Text`（MP4：`提示：松手不会开录 · 拖边角可微调 · 点下方「开始录制」或按 Enter`；GIF：`提示：松手不会自动开始 · 调好选框后点开始（GIF 最长 2 分钟）`；截图/长截图：`提示：拖拽框选 · 拖动边角或框内移动调整 · Enter 确认 · Esc 取消`）；计算 `toolPanel` 宽度（按可见控件重新排 `Location` 后取最右控件 Right + 12 赋给 `toolPanel.Width`）并调用 `LayoutOverlays()`。
- `LayoutOverlays()`：调用 `RecordingUxPlanner.ComputeSelectionOverlays(new Rectangle(PointToClient? 注意 workingArea 为屏幕坐标而 Form 内子控件 Location 为相对 Form 客户区坐标——全屏无边框 Form `Bounds == VirtualScreen`，客户区左上角对应屏幕 `VirtualScreen.Left, Top`，需转换！`PointToClient(new Point(workingAreaScreen.X, workingAreaScreen.Y))` 得到本地原点偏移，把屏幕坐标计算出的三个矩形全部转换为客户区本地坐标（`RectangleToClient` 或平移 `-PointToScreen(Point.Empty)` 偏移）后再赋给 `toolPanel.Location`、`hintPanel.Location`、`errorLabel.Location`——**在计划与实现中务必做屏幕→客户区坐标转换，避免多屏或任务栏偏移时工具条错位**）；同时更新 `errorLabel.Visible`（仅出错时显示）与 `hintPanel.Width`（按 `hintLabel` 文本宽度 `TextRenderer.MeasureText` + 28，上限 `workingArea.Width - 40`）。
- 鼠标状态机（`OnMouseDown/Move/Up`）：
  - 8 手柄枚举计算（左上、上中、右上、右中、右下、下中、左下、左中），热区半径 8px；鼠标移动（非拖拽态）按命中手柄更新光标 `Cursors.SizeNWSE / SizeNS / SizeNESW / SizeWE / SizeAll`，框内 `Cursors.SizeAll`，框外 `Cursors.Cross`。
  - `OnMouseDown`（仅左键）：命中手柄 → 记录缩放方向枚举 `resizeMode`（位标志 Left/Right/Top/Bottom）与固定对角锚点；否则 `selected.Contains(e 屏幕坐标)` 且 `selected.Width >= 4` → 进入 `moving`（记录 `moveOffset = current - selected.Location`）；否则开始新画框 `start = current; selected = Rectangle.Empty; dragging = true`；清除 `errorLabel.Visible = false`。
  - `OnMouseMove`：`dragging` → `selected = Normalize(start, current)`；`moving` → 移动 `selected.Location` 保持尺寸（可夹在 `VirtualScreen` 内防拖出屏幕外）；`resizing` → 按方向位标志固定对边计算新 `Rectangle.FromLTRB` 归一化（支持拖过对边翻转归一化）；然后 `Invalidate(); LayoutOverlays();`。
  - `OnMouseUp`：**只做 `dragging = moving = resizing = false` 和 `Invalidate()`，绝不调用 `Confirm()`**。删掉原 `:68` 与 `:160` 两处自动 `Confirm()`。
  - 点 `全屏` 按钮：设 `selected = Screen.FromPoint(Cursor.Position).Bounds` 并 `Invalidate(); LayoutOverlays();`，**不调 `Confirm()`**。
  - `Confirm()`：`selected.Width < 4 || selected.Height < 4` 时 `errorLabel.Visible = true; Invalidate(); return;`；否则 `DialogResult = DialogResult.OK; Close();`。
  - `OnKeyDown`：`Esc` → `DialogResult = Cancel; Close()`；`Enter` → `Confirm()`；方向键（`selected.Width >= 4` 时）移动选框 `1px`（`e.Control` 按下时 `10px`），夹在当前 `VirtualScreen` 内，`e.Handled = true` 并刷新。
  - `OnPaint`：先画 `backgroundImage`（用 `e.Graphics.DrawImage(backgroundImage, new Rectangle(PointToClient(virtualScreen.Location)...` 确保背景与屏幕坐标对齐：直接把 `e.Graphics.TranslateTransform` 或 `DrawImage` 目标矩形设为 `RectangleToClient(virtualScreen)` 尺寸的对应偏移，推荐绘制源区域换算：`Point origin = PointToClient(virtualScreen.Location); g.DrawImage(backgroundImage, new Rectangle(origin.X, origin.Y, virtualScreen.Width, virtualScreen.Height));`）。有选框时：画 4 块 `Color.FromArgb(122,0,0,0)` 遮罩矩形覆盖选框四周，再 `g.SetClip(localSel); g.DrawImage(backgroundImage, destRectForBg, srcRectForLocalSel, GraphicsUnit.Pixel); g.ResetClip();` 然后 3px `#3370FF` `Pen` 画边框、8 个 `12×12` 白底蓝框手柄，左上角画深色圆角/实心尺寸块白字 `{W} × {H} 像素`（不画在屏幕外，贴选框内左上角 `(Left+10, Top+10)`）。
  - `OnFormClosing`：释放 `backgroundImage?.Dispose()`（防 GDI 句柄泄漏）。

- [ ] **Step 2: 重写 `RecordingControlForm.cs`（深色实体控制舱）**

- 构造签名 `public RecordingControlForm(IRecordingSession recorder, TimeSpan durationCap, string targetLabel = "屏幕", Rectangle? targetRect = null)`（`durationCap` 保留兼容参数但不用来显示分母；存 `_targetRect`、`_targetLabel`）。
- 外观：`FormBorderStyle.None`、`BackColor = Color.FromArgb(0x1F,0x23,0x29)`、`TopMost = true`、`ShowInTaskbar = false`、`StartPosition = Manual`、`DoubleBuffered = true`、`Size = new Size(700, 74)`；重写 `protected override bool ShowWithoutActivation => true;`；`OnPaint` 画 1px 边框 `#3D424D` 与背景填充，左侧画 1px 分隔竖线在 `x = Width - 310`。
- 子控件：`Label lblStatus`（位置 `(34,12)` 宽 250 高 22，文本 `正在录制`，白粗体 11pt，`BackColor = Color.Transparent`）、`Label lblSub`（`(34,38)` 宽 250 高 20，文本 `{targetLabel} · 不限时长`，灰字 8pt）、`Label lblTime`（`(292,16)` 宽 122 高 40 等宽字体 `Consolas` 16pt 粗体白字，文本初始 `00:00:00`）、`Button btnStop`（`(Width-300, 16)` 宽 150 高 42 红底 `#F54A45` 白字粗体 `■ 停止并保存`，`FlatStyle.Flat`）、`Button btnCancel`（`(Width-138, 24)` 宽 70 高 30 灰字透明底 `放弃`）；自绘红点（`OnPaint` 在 `(14, 20)` 画直径 12 圆，奇偶 tick 在 `#F54A45` 与 `#7A2422` 切换）。
- 位置：构造末尾或 `OnShown` 里用 `RecordingUxPlanner.ComputeControlDockPlacement(workingArea, _targetRect, Width, Height, avoidTarget: !OsVersionGate.SupportsExcludeFromCapture || true)`（主显示区 `Screen.FromPoint(Cursor.Position).WorkingArea` 或 `targetRect` 所在 `Screen` 的 `WorkingArea`；转换为屏幕坐标赋值 `Location`）。若不支持排除捕获（`!OsVersionGate.SupportsExcludeFromCapture`）且控制舱与 `_targetRect` 相交：`lblSub.Text` 末尾加 ` · 按 Ctrl+Alt+R 停`。
- 定时器（200ms 间隔）：更新 `lblTime.Text = recorder.Elapsed.ToString(@"hh\:mm\:ss")`（注意超 99 小时不担心，86400 秒内 `hh` 0..24 正常）；`ShowNotice` 设置提示时记 `noticeUntil = DateTime.Now.AddSeconds(5)`，tick 里若超过 `noticeUntil` 恢复 `lblSub` 默认文本；若 `recorder.State is Finished or Failed or Cancelled` 调 `CloseFromRecorder()`。
- `Finish(bool cancelling)`（保留 `public async Task Finish(bool cancelling)`）：`closing` 防重入，按钮禁用；`try { if (cancelling) await recorder.CancelAsync(); else await recorder.StopAsync(); } catch { } CloseFromRecorder();`。
- 「放弃」按钮点击：弹 `MessageBox.Show(this, $"确定要丢弃已录的 {recorder.Elapsed:hh\\:mm\\:ss} 吗？丢弃后无法恢复。", "放弃录屏", MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2)`，结果 `== DialogResult.Yes` 才 `await Finish(true)`。
- `OnHandleCreated` 保留 `SetWindowDisplayAffinity(Handle, 0x00000011)`（条件 `OsVersionGate.SupportsExcludeFromCapture`）。
- `OnFormClosing`（修正误关丢录音）：若非主动 `closing` 且 `recorder.State` 为 `Preparing` 或 `Recording`（例如用户按 `Alt+F4` 或点关闭）：设 `closing = true` 并 `_ = recorder.StopAsync()`（**保存已录内容，绝不调用 `CancelAsync`**），允许窗体关闭（保存卡片由 `MainForm.ObserveRecording` 等 `Completion` 后统一弹出）。
- 状态区拖动换位：给 `lblStatus`、`lblSub` 和背景 `MouseDown/MouseMove` 实现按住左键拖动窗体 `Location`（记录鼠标按下屏幕坐标与窗体初始 `Location` 差值），方便用户觉得挡视线时自己挪开。

- [ ] **Step 3: 新建 `DeepSeekAsrSettingsForm.cs` 并改 `Program.cs` 占位**

- 简单实体对话框（宽 520、高 240、`FormBorderStyle.FixedDialog`、`MaximizeBox = false`）：说明 Label（自动换行、清楚写明 Key 仅加密存本机、音频上传至 `https://api.deepseek.com` 官方接口、按小时计费以官网为准）、`TextBox txtKey`（`PasswordChar = '●'`、`Width = 330`）、`CheckBox chkShow`（`显示`，勾选切换 `PasswordChar = '\0'` 或 `'●'`）、已存在 Key 时 `txtKey` 占位提示「已保存（如需更换请重新输入完整 Key，留空点保存则保留原 Key）」（若 `Load()` 非 null 且用户留空点保存则直接视为成功关闭，不覆盖原 Key）、按钮 `保存`（非空或已有 Key 时 `DeepSeekKeyStore.Save` 后 `DialogResult.OK`）、`清除 Key`（`DeepSeekKeyStore.Clear` 后清空输入框）、`取消`（`DialogResult.Cancel`）。
- `Program.cs` 中 `OpenAsrSettings()` 方法体替换为 `using (var f = new DeepSeekAsrSettingsForm()) f.ShowDialog(this);`。

- [ ] **Step 4: 改版 `RecordingCompletionForm.cs`（干净卡片 + 导出声音 + DeepSeek 文字稿）**

保持构造 `public RecordingCompletionForm(RecordingDescriptor descriptor)` 不变：
- 外观：普通白底实体窗（`FormBorderStyle.FixedDialog`、`MaximizeBox = false`、`MinimizeBox = true`、`StartPosition = CenterScreen`），宽 `660`、高 `420`（不超出工作区），`Font = Microsoft YaHei UI 9.5pt`。
- 内容自上而下（用固定 `Location` 或 `TableLayoutPanel`，确保窗口缩放不遮按钮）：
  - 标题区（浅绿底 Panel 高 78）：绿色勾字符 `✓`（或绿色圆 Label）+ 标题 `Label`（`录屏已保存！时长 {FormatDuration(descriptor.Duration)}` 14pt 粗体）+ 副标题 `Label`（`{MP4/GIF 大写} · {PixelWidth}×{PixelHeight} 像素 · {Bytes / 1048576.0:F1} MB · {音频中文}`）。
  - 音频健康 Label（高 22）：`descriptor.DroppedAudioFrames == 0` 时绿字 `✓ 音轨完整无丢帧`（若 `!HasAudio` 显示灰字 `静音录制（无音轨）`），否则黄橙字 `⚠ 本次录音有少量音频丢帧，回放可能出现短暂卡顿`。
  - 路径 Panel（浅灰底 `#F5F6F8` 高 92）：第一行加粗 `位置：此电脑 → 视频 (Videos) → SnapFlow 文件夹`（若 `descriptor.Path` 不在该目录如 CLI/旧逻辑保存则显示实际目录 `Path.GetDirectoryName(descriptor.Path)`），第二行文件名加粗 `Path.GetFileName(descriptor.Path)`（12pt），第三行小字完整路径（只读 `TextBox` 灰字或 Label）。
  - 第一行 3 个主按钮（各宽约 190、高 42）：
    - `▶ 播放视频`（蓝色 `#3370FF` 白字）：`Process.Start(new ProcessStartInfo(descriptor.Path) { UseShellExecute = true })`（包 `try/catch` 写状态行，不崩）。
    - `🎵 导出声音`：`HasAudio` false 或无法找到 ffmpeg 时禁用并设 `ToolTip`/状态行说明；点击后 `async void` 处理（禁按钮防重复）：先用 `SaveFileDialog`（`Filter = "M4A 无损音频（快，推荐）|*.m4a|MP3 通用音频|*.mp3"`、初始目录 `Path.GetDirectoryName(descriptor.Path)`、`FileName = 去扩展名 + ".m4a"`、`OverwritePrompt = true` 由系统原生弹窗问覆盖）→ 用户选确定后后台 `await new FfmpegMediaService().ExportAudioAsync(descriptor.Path, dlg.FileName, Path.GetExtension(dlg.FileName).TrimStart('.'), CancellationToken.None)`，成功状态行显示 `✅ 声音已导出：<完整路径>`，失败显示 `导出声音失败：{error.Message}`（注意 `ExternalProcess` 失败消息不含敏感 Key，安全）。
    - `📝 导出文字稿`（蓝边框白底或浅蓝底突出）：`HasAudio` false 时禁用提示未录音频；点击走下方流程。
  - 第二行 2 个普通按钮：`📋 复制视频文件`（调 `new MediaHistory().CopyFile(descriptor.Path)` 包 `try/catch`，成功状态行显示 `已复制视频文件，去微信/飞书按 Ctrl+V 粘贴即可发送`）与 `打开文件夹`（`new MediaHistory().OpenContainingDirectory(descriptor.Path)`）。
  - 状态提示 `Label statusLabel`（高度约 44 多行自适应/两行 Label，深灰或绿/红字）+ 右侧一组初始隐藏的小按钮 `btnOpenTranscript`（`打开文字稿`）、`btnCopyTranscript`（`复制文字`）、`btnRetryFailed`（`重试未完成段`）和进行中的 `btnCancelAsr`（`取消转写`）。**不弹任何多余模态成功窗**，全部反馈显示在卡片内。
- `导出文字稿` 流程（在 `RecordingCompletionForm` 内完成，不开多余进度弹窗）：
  1. `using var ffmpegCheck` 尝试 `new FfmpegMediaService().Discover()`：失败则状态行红字显示 `未找到 ffmpeg/ffprobe，无法抽取音频。` 并返回。
  2. Key：`var key = DeepSeekKeyStore.Load(); if (string.IsNullOrWhiteSpace(key)) { using var sf = new DeepSeekAsrSettingsForm(); if (sf.ShowDialog(this) != DialogResult.OK) return; key = DeepSeekKeyStore.Load(); if (string.IsNullOrWhiteSpace(key)) return; }`（重试未完成段时沿用字段里已确认的本轮 `apiKey` 内存缓存，避免重读打扰但内存变量在窗体关闭时清掉）。
  3. 每次导出（非增量重试）先弹确认：`MessageBox.Show(this, $"本次音频约 {时长文本}，将切成 {预估段数} 段上传到 DeepSeek 官方语音识别（api.deepseek.com）转文字。\n参考费用按官方刊例价 0.78 元/小时估算约 ¥{估费:F2} 元（官方限时折扣等以官网实时价格与账单为准）。\n\n提示：音频将上传至 DeepSeek 云端服务器识别，请确认会议其他参会人同意上传。", "确认上传转写", MessageBoxButtons.YesNo, MessageBoxIcon.Information, MessageBoxDefaultButton.Button2)`，非 `Yes` 直接返回。
  4. 后台执行（用字段 `CancellationTokenSource? asrCts` 支持取消，所有 UI 更新用 `BeginInvoke` 且判 `IsDisposed`）：
     - 临时目录 `workDir = Path.Combine(Path.GetTempPath(), "SnapFlowAsr", Guid.NewGuid().ToString("N"))` 存字段 `asrWorkDir`；`Directory.CreateDirectory(workDir)`。
     - `ProbeAsync(descriptor.Path, ct)` 得 `media`，`ExtractAudioAsync(media, Path.Combine(workDir, "source.wav"), ct)` 抽 16k 单声道 WAV，`SplitAudioAsync(wav, workDir, ct, DeepSeekAsrClient.SegmentSeconds)` 得 `chunkPaths`（`Directory.GetFiles(workDir, "chunk-*.wav").OrderBy(p => p, StringComparer.Ordinal).ToList()`；注意 `ExtractAudioAsync` 生成的 `source.wav` 不是 `chunk-` 前缀所以不会被误当切片）。记录本轮 `chunks` 列表到字段供重试使用。
     - `new DeepSeekAsrClient()` 调 `TranscribeFilesAsync(chunks, key, workDir, new Progress<AsrBatchProgress>(p => BeginInvoke 更新状态行 $"正在转写（已完成 {p.Completed} / {p.Total} 段）…"), ct)`；进度回调 `Progress<T>` 默认捕获创建时的 UI SynchronizationContext（在 UI 线程 new 的 `Progress<T>` 回调自动在 UI 线程执行，仍加 `IsDisposed` 判空）。
     - 生成目标路径：`Path.Combine(Path.GetDirectoryName(descriptor.Path)!, Path.GetFileNameWithoutExtension(descriptor.Path) + "-文字稿.txt")`，若已存在且非本轮输出则加 `-2`、`-3` 递增。
     - `var text = DeepSeekTranscriptBuilder.BuildText(result.Chunks); DeepSeekTranscriptBuilder.WriteUtf8Bom(outTxt, text);` 保存字段 `lastTranscriptPath = outTxt`。
     - 若 `result.FailedCount == 0`：清理 `asrWorkDir`（`try { Directory.Delete(workDir, true); } catch { }`），状态行绿字 `✅ 文字稿已生成：<文件名>（时长约 xx 分，纯文字可直接复制）`，显示 `打开文字稿`（`Process.Start(new ProcessStartInfo(outTxt) { UseShellExecute = true })`）与 `复制文字`（`Clipboard.SetText(File.ReadAllText(outTxt))` 在 UI 线程执行或复用 `ClipboardService`，成功后状态行提示已复制）两按钮，隐藏重试按钮。
     - 若 `result.FailedCount > 0`：保留 `asrWorkDir` 与 `result` 字段供增量补传，状态行黄字 `⚠ 有 {FailedCount} 段未完成（其余已写入文字稿），点「重试未完成段」只补失败段`，显示 `btnRetryFailed`（点击直接复用 `workDir/chunks` 调 `TranscribeFilesAsync` 并**写回同一个 `lastTranscriptPath` 覆盖更新该文件**，不另生成新序号文件，直到 `FailedCount == 0` 再清理 `asrWorkDir`）。
  5. `OnFormClosing`：取消 `asrCts?.Cancel()` 并安全清理 `asrWorkDir`（若存在失败重试标记且窗口关闭也按 spec 清理临时目录，最终 `.txt` 已在目标位置不受影响；捕获所有删除异常静默忽略）。

- [ ] **Step 5: 检查 `Program.cs` 中 `StartAreaCapture` 与新入口一致**

核对 `Program.cs` 中从 `RegionSelectionForm` 手动框选返回后的 `Screenshot` / `Scroll` / `Mp4` / `Gif` 分发与 `StartVideoPicker` 一致（共用私有方法避免两套 MP4 启动逻辑）：
- 框选确认后读取 `rp.SelectedRegion`、`rp.SelectedMode`、`rp.SelectedAudioMode`；`Mp4` 组装 `Kind = Region`、`SourceLabel = "区域录制"` 走 `StartMp4Recording`；`Gif` 走 `StartGifRecording`（`DurationSeconds = 120`、`AudioMode.None`、`ScreenRecorder`）；`Screenshot`/`Scroll` 走原逻辑；取消返回时按原行为 `Show()` 主窗（注意从选择面板进入手动框选时取消由面板内部处理回面板，不经过 `MainForm.StartAreaCapture`）。

- [ ] **Step 6: 双工程编译与纯逻辑回归测试**

Run:
- `dotnet build windows/SnapFlow.Windows/SnapFlow.Windows.csproj -c Release` → Expected: 0 Error
- `dotnet build windows/SnapFlow.Windows/SnapFlow.Windows.Legacy.csproj -c Release` → Expected: 0 Error
- `dotnet run --project windows/tests/RecordingCore.Tests/RecordingCore.Tests.csproj -c Release` → Expected: 全部 PASS（确认 UI 改动未破坏底层纯逻辑；**全程不启动 GUI、不弹窗**）。

---

### Task 8: 自带 ffmpeg 打包加固、版本号、全量回归与离线终验

**Files:**
- Modify: `windows/SnapFlow.Windows/build.ps1`（加 `-FfmpegDir`、`-AllowMissingFfmpeg`、健康自检、打包 `tools/ffmpeg` 与许可说明）
- Modify: `windows/SnapFlow.Windows/SnapFlow.Windows.csproj`（`<Version>` 改 `0.3.2-preview.1`）
- Modify: `windows/SnapFlow.Windows/SnapFlow.Windows.Legacy.csproj`（`<Version>` 改 `0.3.3-legacy.1`）
- Create（验证输出目录，不提交进 git  tracked 区）: `windows/SnapFlow.Windows/artifacts/win-x64/`（构建产物目录，已被项目排除在编译外）

**Interfaces:**
- Consumes: `FfmpegMediaService.ResolveToolPath`（已优先查 `baseDir\tools\ffmpeg\`）、`FfmpegMediaService.ExportAudioAsync`（`.m4a`/`.mp3`）。
- Produces: `build.ps1` 产物 `windows/SnapFlow.Windows/artifacts/win-x64/tools/ffmpeg/{ffmpeg.exe, ffprobe.exe, ffmpeg-NOTICE.txt}`（及存在时的许可证原文文件）。

- [ ] **Step 1: 修改 `build.ps1` 实现自带 ffmpeg 与许可证打包**

在 `param(...)` 中追加 `[string]$FfmpegDir = ""` 和 `[switch]$AllowMissingFfmpeg`（保留原 `$Configuration` 参数与类型）。在 `dotnet publish` 完成后、`Copy-Item README.md` 之前插入：
- 候选目录收集：`$FfmpegDir` 非空放第一；`Get-Command ffmpeg.exe -All -ErrorAction SilentlyContinue | ForEach-Object { Split-Path $_.Source -Parent } | Select-Object -Unique` 依次追加。
- 遍历候选目录找同时含 `ffmpeg.exe` 和 `ffprobe.exe` 的目录，并实际执行 `& (Join-Path $dir "ffmpeg.exe") -version` 与 `& (Join-Path $dir "ffprobe.exe") -version`（`2>&1 | Out-Null`，检查 `$LASTEXITCODE -eq 0` 且本机无崩溃异常）——跳过坏二进制；若第一个通过目录不含 `libmp3lame`（跑 `-encoders` 输出匹配）则打印 `Write-Warning` 提醒 MP3 导出不可用（M4A 仍可用），继续采用该目录（若有多个健康目录优先选含 `libmp3lame` 的）。
- 找到后：`New-Item -ItemType Directory -Force (Join-Path $output "tools\ffmpeg")`，复制 `ffmpeg.exe`、`ffprobe.exe` 到目标；若源目录或上级目录存在 `LICENSE` 文件则一并复制为 `LICENSE-ffmpeg.txt`；始终生成 `ffmpeg-NOTICE.txt`（UTF-8 文本写明：本目录包含未修改的 FFmpeg 可执行文件、来源构建说明（本机 Gyan/官方构建路径）、FFmpeg 许可证为 GPL-3.0-or-later（含 libx264/libmp3lame 等 GPL 组件时）及源码获取官方地址 `https://ffmpeg.org/download.html` 与构建方仓库链接）。
- 若全部候选均找不到健康 ffmpeg/ffprobe：若 `$AllowMissingFfmpeg` 则打印 `Write-Warning` 继续；否则 `throw "未找到可用的 ffmpeg/ffprobe，已阻止打出缺 ffmpeg 的安装目录。请安装 FFmpeg 或传入 -FfmpegDir，调试时可显式加 -AllowMissingFfmpeg。"` 非零退出。

- [ ] **Step 2: 更新版本号（仅本地构建版本，不发布）**

把 `SnapFlow.Windows.csproj` 的 `<Version>` 改为 `0.3.2-preview.1`，`SnapFlow.Windows.Legacy.csproj` 的 `<Version>` 改为 `0.3.3-legacy.1`。**不修改** 用户之前未提交的 `使用说明书与关系图.md`，不执行任何 `git add` / `git commit` / `git checkout`。

- [ ] **Step 3: 跑全量单元测试与双工程 Release 构建**

依次执行（每条记录退出码与 SUMMARY 行）：
1. `dotnet run --project windows/tests/RecordingCore.Tests/RecordingCore.Tests.csproj -c Release` → 退出码 0，`failed=0`。
2. `dotnet run --project windows/tests/OsVersionAndCompat.Tests/OsVersionAndCompat.Tests.csproj -c Release` → 退出码 0，`failed=0`。
3. `dotnet run --project windows/tests/ScrollStepPlanner.Tests/ScrollStepPlanner.Tests.csproj -c Release` → 退出码 0，`failed=0`。
4. `dotnet build windows/tests/OsVersionAndCompat.Legacy.Tests/OsVersionAndCompat.Legacy.Tests.csproj -c Release` 后直接运行产出的测试 exe（或 `dotnet run --project ... -f net48`）→ 退出码 0（Legacy 测试若需特定运行方式，记录实际执行命令与退出码）。
5. `powershell -ExecutionPolicy Bypass -File windows/SnapFlow.Windows/build-legacy.ps1 -Configuration Release`（若 `build-legacy.ps1` 因本机 Tesseract `chi_sim.traineddata` 路径缺失失败，先运行 `dotnet build windows/SnapFlow.Windows/SnapFlow.Windows.Legacy.csproj -c Release` 确认代码编译 0 Error，并在报告如实写明打包脚本卡在外部 Tesseract 资源而非代码编译）。
6. 用本机 WinGet 完整版 FFmpeg 目录作为 `-FfmpegDir` 执行：
   `powershell -ExecutionPolicy Bypass -File windows/SnapFlow.Windows/build.ps1 -Configuration Release -FfmpegDir "C:\Users\55473\AppData\Local\Microsoft\WinGet\Packages\Gyan.FFmpeg_Microsoft.Winget.Source_8wekyb3d8bbwe\ffmpeg-9.0.2-full_build\bin"` → 退出码 0，且 `artifacts\win-x64\tools\ffmpeg\` 下存在 `ffmpeg.exe`、`ffprobe.exe`、`ffmpeg-NOTICE.txt`。

- [ ] **Step 4: 模拟「无系统 ffmpeg PATH」环境验证自带 ffmpeg 被使用**

写一个临时 Python 验证脚本（放 `Artifacts/build-verify/verify_bundled_ffmpeg.py`，运行完保留文本报告）：
1. 在打包产物目录 `windows/SnapFlow.Windows/artifacts/win-x64/` 下运行一个**不弹窗的控制台探针**（例如复用该目录的 `SnapFlow.Windows.Cli.exe doctor --json` 或直接编译一个引用该目录 DLL 的一次性小程序到临时目录执行）——最稳方式：用 `dotnet` 在临时目录建一个一次性控制台项目引用产物目录的 `SnapFlow.Windows.dll`（不重新 publish 覆盖），在 `PATH` 设为仅 `C:\Windows\System32` 且**删除环境变量 `SNAPFLOW_FFMPEG_DIR`** 的子进程环境中运行，调用 `new FfmpegMediaService().Discover()` 打印 `Ffmpeg` 与 `Ffprobe` 完整路径。
2. 断言打印出的两个路径**等于**（不区分大小写）`artifacts\win-x64\tools\ffmpeg\ffmpeg.exe` 和 `ffprobe.exe`（证明优先命中了软件自带目录而非 PATH）。
3. 实际调用 `new FfmpegMediaService().ExportAudioAsync` 对一段用自带 ffmpeg 合成的 5 秒带音测试 MP4 导出 `.m4a` 与 `.mp3`，断言两个导出文件存在且大小 > 0、用 ffprobe 检查均为有效音频流（纯本地离线，不弹播放器窗口、不往扬声器放声音）。
4. 清理探针临时编译目录，保留 `verify-bundled-ffmpeg-report.txt` 报告。

- [ ] **Step 5: 终验——用最终打包 CLI 后台录 60 秒复验 P0 音轨完整**

对 `windows/SnapFlow.Windows/artifacts/win-x64/SnapFlow.Windows.Cli.exe` 用与 Task 4 相同的方法后台无窗口录 60 秒（`record --rect 0,0,640,360 --format mp4 --audio system --duration 60 --output ... --json`），验证纯解码 PCM 时长在 `59.5..60.5s` 内、与视频时长误差 ≤ 1.0s、`droppedAudioFrames == 0`、音频包 PTS 无 `> 0.05s` 空洞且无负间隔，并额外测一次 `--audio mix`（系统+麦克风混音）同样时长误差 ≤ 0.5s（若本机无麦克风默认设备导致 `mix` 报 `AUDIO_DEVICE_UNAVAILABLE`，如实记录该环境限制，不算代码失败——`system` 用例必须全过）。验证完删除测试大视频保留报告文本。

- [ ] **Step 6: 全仓清理核查与变更清单汇总**

- `git status --short` 列出全部改动与新增文件；确认：
  - 没有执行任何 `git commit` / `git push`；
  - 用户原有未提交的 `windows/SnapFlow.Windows/使用说明书与关系图.md` 改动未被覆盖丢失（可用 `git diff --stat -- windows/SnapFlow.Windows/使用说明书与关系图.md` 核对非空）；
  - 没有把 `.key` 文件、API Key、测试大 MP4/WAV 留在仓库目录或桌面上；
  - 系统当前无本任务遗留的测试窗口或后台录制进程（检查无本任务启动的 `SnapFlow` 进程残留）。
- 输出最终交付报告（改动了哪些文件、新增哪些类、跑了哪些测试/命令及真实通过数字、哪些项已在后台验证、哪些项仍需用户在场做 GUI 点击验收与 DeepSeek 真实 Key 联调）。
