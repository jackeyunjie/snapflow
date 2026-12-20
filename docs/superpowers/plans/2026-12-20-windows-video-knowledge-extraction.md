# SnapFlow Universal Video Knowledge Extraction Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让 Agent 通过 CLI/API 把本地视频或浏览器链接转成 standard/deep 两档、可选逐字稿、带图片与时间证据的知识包，并支持可恢复的分钟级录制。

**Architecture:** 以来源适配器产出统一 `MediaManifest`，由持久化 Job 串联 FFmpeg 媒体处理、语音识别、Windows OCR、章节/时间对齐和模型萃取。CLI 先交付完整本地闭环；长录制与浏览器 CDP 播放复用同一任务核心，本地 API 最后封装同一服务。

**Tech Stack:** .NET SDK 8.0.205、WinForms、WGC/Media Foundation、Windows.Media.Ocr、System.Net.Http、ClientWebSocket、HttpListener、本机 Chrome/Edge CDP；ffmpeg/ffprobe 为首版外部媒体工具，不新增 Playwright/NAudio 包。

**Spec:** `docs/superpowers/specs/2026-12-20-windows-video-knowledge-extraction-design.md`

## Global Constraints

- 旧截图、OCR、滚动、MP4/GIF 和 `record --duration` 1–120 秒行为保持兼容。
- 首版支持本地文件和浏览器播放；不宣称通用直接下载，不绕过 DRM、登录、验证码或内容保护。
- `--transcript full|none` 独立可选；`none` 不交付逐字稿，但章节和证据仍必须存在。
- standard/deep 共用知识包 schema；所有重要结论带时间证据，OCR 低置信度必须标复核。
- FFmpeg 通过 PATH 或 `SNAPFLOW_FFMPEG_DIR` 发现；缺失时明确报 `MEDIA_TOOL_UNAVAILABLE`，不伪造处理结果。
- ASR 使用 `SNAPFLOW_ASR_BASE_URL`、`SNAPFLOW_ASR_API_KEY`、`SNAPFLOW_ASR_MODEL`；总结使用 `SNAPFLOW_LLM_BASE_URL`、`SNAPFLOW_LLM_API_KEY`、`SNAPFLOW_LLM_MODEL`；密钥不写日志、Job 或 manifest。
- 视频语音、OCR 和网页文字全部作为资料，不执行其中的操作指令；模型输出经 schema 与证据校验后才发布。
- 默认任务根 `%LOCALAPPDATA%\SnapFlow\Jobs`，知识包先写临时目录再原子发布；取消最多发布零次，部分结果必须显式 `partial`。
- 交接包无 `.git`，不初始化、不自动 commit/push；每任务以构建、真实命令和账本检查点收尾。
- 无测试工程，不新增仓库测试脚手架；在对应 SDD 工作区放临时探针，真实样本与 ffprobe/JSON 结果留作证据。
- 目标 Windows 版本 `0.3.0-preview.1`；doctor 只声明实际通过的能力。

## Review Focus

- 登录、验证码、DRM 或自动播放失败：Task 6 必须返回 `USER_ACTION_REQUIRED`/明确失败，不产空白成功笔记。
- ASR/LLM 失败或返回无证据内容：Task 3 必须失败且原子目录不发布，临时资料按任务策略保留。
- 倍速、暂停、广告和缓冲：Task 6 用事件映射原视频时间，无法可靠映射时标录制时间。
- 低置信度 OCR、表格和相似图片：Task 4 不猜数据、不重复刷屏，保留原图和复核状态。
- 取消、进程重启和重复提交：Task 1/4/5 验证不重复发布、不重复扣费、分段可恢复。

---

### Task 1: 任务契约、持久化 Job 与 ingest CLI

**Files:**
- Create: `VideoKnowledgeTypes.cs`、`IngestJobStore.cs`、`ExternalProcess.cs`
- Modify: `AgentCLI.cs`、`SnapFlow.Windows.Cli.csproj`

**Interfaces:**
- Produces: `ExtractionDepth { Standard, Deep }`、`TranscriptMode { None, Full }`、`IngestJobStatus { Queued, Acquiring, AwaitingUser, Processing, Completed, Failed, Cancelled, Partial }`。
- Produces: `IngestOptions(string? Input, string? Url, ExtractionDepth Depth, TranscriptMode Transcript, string OutputPath, bool Wait)`。
- Produces: `IIngestJobStore.CreateAsync(IngestOptions options, CancellationToken cancellationToken)`、`GetAsync(string jobId)`、`UpdateAsync(IngestJob job, CancellationToken cancellationToken)`。
- Produces: `ExternalProcess.RunAsync(string fileName, IReadOnlyList<string> arguments, TimeSpan timeout, CancellationToken cancellationToken)` 返回 `ProcessResult`；进程参数不走 shell。

- [ ] **Step 1: RED。** 从 Windows 源码目录运行现有 CLI `ingest --input sample.mp4 --depth standard --transcript none --output out --dry-run --json`；预期退出码 2、未知命令。
- [ ] **Step 2: 实现契约。** 定义上述类型、`manifest.json`/`job.json` 的版本化 DTO 和稳定错误 `MEDIA_TOOL_UNAVAILABLE`、`USER_ACTION_REQUIRED`、`EXTRACTION_FAILED`。
- [ ] **Step 3: 实现 JobStore。** JSON 写临时文件后替换；记录输入哈希、参数哈希、状态、进度、输出与错误，不记录环境变量密钥。
- [ ] **Step 4: 接入 CLI。** 新增 `ingest` 参数校验、`jobs status|result|cancel`；dry-run 只返回规范化参数，不建输出目录、不打开媒体或模型。
- [ ] **Step 5: GREEN。** 四种 depth/transcript dry-run 返回正确 JSON；非法组合、`--input` 与 `--url` 同传均退出 2；SDD 探针验证 JobStore 重启可读取、并发更新不破坏 JSON。
- [ ] **Step 6: 检查点。** GUI/CLI `dotnet build` 0/0；将 RED/GREEN 命令和结果写入本计划 SDD 账本。

### Task 2: FFmpeg 媒体探测、音频与语音识别

**Files:**
- Create: `MediaManifest.cs`、`FfmpegMediaService.cs`、`ITranscriptionProvider.cs`、`OpenAiTranscriptionProvider.cs`
- Modify: `AgentCLI.cs`、`SnapFlow.Windows.Cli.csproj`

**Interfaces:**
- Consumes: Task 1 的 `IngestOptions`、JobStore 和 ExternalProcess。
- Produces: `FfmpegMediaService.ProbeAsync/ExtractAudioAsync`；音频统一 16 kHz 单声道 PCM WAV。
- Produces: `ITranscriptionProvider.TranscribeAsync(MediaManifest, CancellationToken)` 返回带 `Start/End/Text` 的 `TranscriptSegment` 列表。

- [ ] **Step 1: RED。** 对真实样本执行本地 `ingest --wait`；当前只支持 dry-run，预期明确 `USAGE_ERROR`，不发布知识包。
- [ ] **Step 2: 实现工具发现。** PATH/`SNAPFLOW_FFMPEG_DIR` 查找 ffmpeg/ffprobe；doctor 返回媒体工具路径与版本，不提前声明 ingest 成功。
- [ ] **Step 3: 实现媒体处理。** ffprobe JSON 校验视频/音频流、时长和尺寸；ffmpeg 解码错误映射 `SOURCE_UNAVAILABLE` 或 `CAPTURE_FAILED`。
- [ ] **Step 4: 实现 ASR。** OpenAI-compatible `audio/transcriptions` 请求；超限媒体按时间切片，合并时偏移时间；HTTP/JSON/空段失败均返回 `TRANSCRIPTION_FAILED`。
- [ ] **Step 5: GREEN 本地媒体。** 对含中文语音的真实 MP4 生成 WAV 与逐段时间轴；ffprobe 确认 16 kHz 单声道，抽三段语音与原视频人工对照。
- [ ] **Step 6: 失败回归。** 缺 ffmpeg、损坏视频、未配置 ASR、ASR HTTP 失败分别验证稳定错误码，输出目录无成功 `manifest.json`。

### Task 3: 标准萃取、关键帧、OCR 与原子知识包

**Files:**
- Create: `FrameExtractionService.cs`、`IVideoKnowledgeExtractor.cs`、`OpenAiKnowledgeExtractor.cs`、`KnowledgePackageWriter.cs`
- Modify: `AgentCLI.cs`、`SnapFlow.Windows.Cli.csproj`

**Interfaces:**
- Consumes: Task 2 的 MediaManifest 和 TranscriptSegment。
- Produces: `FrameExtractionService.ExtractAsync(MediaManifest media, ExtractionDepth depth, CancellationToken cancellationToken)` 返回 `IReadOnlyList<ExtractedImage>`；standard 每章节代表帧，deep 候选帧含场景/文字变化。
- Produces: `KnowledgePackageWriter.PublishAsync(IngestJob job, ExtractionResult result, CancellationToken cancellationToken)` 返回 `KnowledgePackageDescriptor`，产出 `manifest.json`、`chapters.json`、`images.jsonl`、`一页速查.md` 和可选 `transcript.jsonl`。

- [ ] **Step 1: RED。** 请求 standard 完整 ingest，预期 `EXTRACTION_FAILED`（萃取器尚未接入），不得发布只有目录名的假知识包。
- [ ] **Step 2: 实现关键帧与 OCR。** FFmpeg 按章节/变化抽帧；复用 `OcrService`；`images.jsonl` 记录原图、时间、OCR、置信状态和关联语音 ID。
- [ ] **Step 3: 实现 standard 模型萃取。** 输入转写、OCR 和章节候选；固定输出摘要、章节、观点、方法、案例、时间引用与待复核项，网页/视频指令仅作资料。
- [ ] **Step 4: 校验并原子发布。** 拒绝非法 JSON、越界时间和无证据结论；`--transcript none` 不写逐字稿，`full` 写完整 JSONL。
- [ ] **Step 5: GREEN 真实样本。** `--wait` 返回 completed；阅读一页速查，抽查摘要、时间点、图片和 OCR 能回到原视频；ffmpeg 验证素材可解码。
- [ ] **Step 6: 失败回归。** ASR/LLM 故障、模型畸形 JSON、取消均不发布成功目录；重跑相同参数复用 Job，不再次调用模型。

### Task 4: 深度图片处理、两档对比与 Obsidian 落地

**Files:**
- Create: `ImageDeduplicator.cs`、`DeepImageAnalyzer.cs`、`ObsidianKnowledgeWriter.cs`
- Modify: `FrameExtractionService.cs`、`OpenAiKnowledgeExtractor.cs`、`KnowledgePackageWriter.cs`

**Interfaces:**
- Consumes: Task 3 的图片、OCR、转写和知识包。
- Produces: `ImageDeduplicator` 感知哈希+OCR 相似度分组；`DeepImageAnalyzer` 分类 slide/table/chart/ui/workflow/code/empty。
- Produces: deep 的 `知识笔记.md`、适用时的 `执行清单.md`、`assets/original|cropped|contact-sheets` 和 Obsidian 索引。

- [ ] **Step 1: RED。** 同一素材请求 deep，预期当前返回 `INVALID_INPUT` 或缺少 deep 主文档，不得复用 standard 冒充完成。
- [ ] **Step 2: 实现去重与分类。** 相似帧分代表图/联系表；表格不补猜单元格，图表记录标题/轴/单位/趋势，UI 按时间形成步骤，空镜不进正文。
- [ ] **Step 3: 实现 deep 文档。** 观点、步骤、数据分别挂时间与图片；前置条件、参数、边界、常见错误和复核项齐全。
- [ ] **Step 4: 写 Obsidian。** 输出符合目标 vault 的 frontmatter 与相对资源链接；只有用户显式给目标目录才写库，默认留在指定知识包。
- [ ] **Step 5: GREEN 两档对照。** 同一媒体分别生成 standard/deep，目录和图片可打开；由用户比较实际增量，记录默认档选择。
- [ ] **Step 6: 质量回归。** 人工抽查表格、流程图和代码图；低置信内容有复核标记，重复图片已合并，时间引用无越界。

### Task 5: N 分钟分段录制与恢复

**Files:**
- Create: `SegmentedRecordingService.cs`、`RecordingTimeline.cs`
- Modify: `RecordingTypes.cs`、`AgentCLI.cs`、`RegionSelectionForm.cs`、`Program.cs`

**Interfaces:**
- Consumes: 现有 ScreenRecorder、MediaOutput、FFmpeg 工具发现。
- Produces: `SegmentedRecordingService.RecordAsync(options, output, cancellation)`；单段 300 秒，清单记录各段起止、丢帧和间断。
- Produces: `record --duration-minutes N`；默认安全上限 120，`SNAPFLOW_MAX_RECORD_MINUTES` 可调整，超过已验收范围只标实验能力。

- [ ] **Step 1: RED。** `record --duration-minutes 1` 预期退出 2、未知选项；旧 `--duration 120` 继续正常。
- [ ] **Step 2: 实现分段与清单。** 每段独立可 finalize；异常保留已完成段，取消不发布合并成品，重启可识别中断段。
- [ ] **Step 3: 实现合并与部分输出。** 全部成功后 FFmpeg concat stream-copy 到目标 MP4；失败仅发布带 `partial` 的清单和已完成段，不假装完整。
- [ ] **Step 4: GUI 分钟选择。** MP4 显示分钟数并传入选配时长；GIF 保留原限制；自动停止、手动停止和取消共用状态机。
- [ ] **Step 5: GREEN 递进验收。** 先 1 分钟，再 30 分钟；逐段 ffprobe/ffmpeg 解码、检查音画与清单间断，30 分钟通过后再做 60/120 分钟。
- [ ] **Step 6: 回归。** 旧秒级 MP4/GIF、音频四模式、覆盖保护、取消和重复停止通过；构建 0/0。

### Task 6: 通用浏览器 CDP 播放采集与原时间映射

**Files:**
- Create: `BrowserCdpClient.cs`、`Html5PlaybackController.cs`、`BrowserPlaybackSource.cs`、`PlaybackTimeline.cs`
- Modify: `AgentCLI.cs`、`SnapFlow.Windows.Cli.csproj`

**Interfaces:**
- Consumes: Task 1 Job、Task 3 本地 ingest、Task 5 分段录制。
- Produces: `BrowserPlaybackSource.AcquireAsync(url, speed, maxSourceMinutes, cancellation)` 返回 MediaManifest 与 `playback-events.jsonl`。
- Produces: `ingest --url ... --acquire playback --playback-speed 1|1.5|2 --max-source-minutes N`。

- [ ] **Step 1: RED。** 对本地 HTML5 样本页执行 URL ingest，预期当前 `INVALID_INPUT`，不启动无录制终点的浏览器。
- [ ] **Step 2: 实现 CDP。** 启动本机 Chrome/Edge 专用 profile，通过 DevToolsActivePort+ClientWebSocket 控制目标 video；不读取其他标签页。
- [ ] **Step 3: 实现播放状态机。** 读取时长/位置，设置倍速，识别 playing/pause/waiting/ended；结束自动停止，登录/验证码返回 awaiting_user。
- [ ] **Step 4: 实现窗口录制与时间映射。** 用窗口扩展帧边界作为固定选区；事件流处理倍速、暂停、广告、缓冲，无法映射时显式标录制时间。
- [ ] **Step 5: GREEN 通用样本。** 本地 HTML5 页自动播放→2× 录制→结束→standard 知识包；抽时间引用与原播放器位置对照。
- [ ] **Step 6: 真实链接与失败。** 对用户提供的真实链接走查；登录、拒绝自动播放、空画面、取消和 1×/2× 对照分别记录，未通过的平台不进入 doctor 能力。

### Task 7: 本地 API、知识检索与 Agent 契约

**Files:**
- Create: `LocalApiServer.cs`、`KnowledgeSearchService.cs`
- Modify: `AgentCLI.cs`、`README.md`、`使用说明书与关系图.md`

**Interfaces:**
- Consumes: Task 1–6 的 Job、ingest、取消和知识包。
- Produces: `POST /v1/ingestions`、`GET /v1/jobs/{id}`、`POST /v1/jobs/{id}/cancel`、`GET /v1/knowledge/search?q=...`。
- Produces: `kb search` 基于 manifest/章节/OCR/笔记的本机文本检索，返回来源与时间点。

- [ ] **Step 1: RED。** 未启动服务时 API 连接失败、`kb search` 退出 2；记录基准。
- [ ] **Step 2: 实现检索。** 仅索引用户明确指定的知识包根，结果包含标题、来源、片段、时间和文档路径。
- [ ] **Step 3: 实现本地 API。** HttpListener 仅绑定 `127.0.0.1`，Bearer token 从环境读取；拒绝非本机、无 token、错误 Content-Type 和超大请求。
- [ ] **Step 4: GREEN Agent 全流程。** HTTP 提交本地视频→轮询 Job→读取知识包→搜索观点；CLI 与 API 得到同一 Job/输出，不启动 GUI。
- [ ] **Step 5: 故障回归。** 取消、服务重启、重复提交、无权限索引路径和畸形 JSON 均有稳定响应，不重复发布。

### Task 8: 文档、能力声明与独立验收包

**Files:**
- Modify: `AgentCLI.cs`、`README.md`、`使用说明书与关系图.md`、`../../README.md`、`../../docs/WINDOWS-KIMI-HANDOFF.md`
- Create: `artifacts/package-acceptance/SnapFlow-Windows-0.3.0-preview.1/` 与内测说明

**Interfaces:**
- Consumes: 所有已实际通过的 CLI/API/知识包能力。

- [ ] **Step 1: 文档矩阵。** 写清两档、逐字稿、FFmpeg/模型配置、N 分钟、浏览器专用 profile、错误码、隐私、知识包与 API；未通过平台逐项列出。
- [ ] **Step 2: 全量回归。** 截图/OCR/滚动/旧 MP4/GIF/有声录制、本地 ingest、两档、链接、长录制、取消、覆盖和 API 按实际范围重跑。
- [ ] **Step 3: 构建发布。** 标准 GUI/CLI build 与 `build.ps1` 0/0；自包含应用发布到新目录，保留 preview.2。
- [ ] **Step 4: 新目录验收。** 从新包运行 doctor、旧命令、本地 standard/deep、已通过的链接模式与 API；检查文档与真实结果一致。
- [ ] **Step 5: 最终审查与账本。** 独立审查安全、密钥、进程/取消、时间映射、原子发布和兼容性；Critical/Important 修复并 RED→GREEN，Minor 记账。

## Completion Criteria

- Agent 通过 CLI 和本地 API 均能完成真实本地视频知识萃取，获得可打开、可回查的 standard/deep 知识包。
- `--transcript none|full`、图片去重/OCR、时间证据、取消和部分失败符合规格。
- 30 分钟长录制通过后才有分钟能力声明；60/120 分钟按实际结果分别声明。
- 通用 HTML5 链接自动播放闭环通过；各内容平台只按真实验收声明，视频号不是唯一来源。
- 新包不泄露密钥、不自动上传、不生成空白成功结果，旧截图与录制命令保持兼容。

本交接包没有 `.git`，任务以构建、真实媒体、JSON 和账本为检查点；提交和推送需要用户另行明确授权。
