# SnapFlow 跨平台统一集成设计

日期：2026-12-20
状态：用户已按此实施；macOS 有声与分钟录制候选实现及递进验收中

## 1. 目标与原则

以 GitHub 为代码事实源，Mac 主导跨平台契约与 macOS 原生集成，Windows 保留原生实现和真机回归。目标是两端能力合集，不是共享一套无法移植的系统代码，也不是牺牲一端已有能力换取表面一致。

- **C 长期主义：做。** 版本化契约、样本和真实验收形成可积累资产。
- **Y 用户思维：做。** 普通用户获得有声录制和可回查笔记，Agent 获得稳定 CLI/Job/知识包。
- **A AI 原生：做。** 确定性采集、对齐和发布由程序执行，语义整理由可插拔模型承担，人复核证据。
- **D 大道至简：做。** 保留原生框架与现有接口，先打通最小闭环，不新建跨平台 UI 或运行时。

不静默录制、不绕过权限或内容保护、不默认上传、不自动发布、不自动 commit/push。未经实际验收的能力不得写入 `doctor.capabilities` 或宣传为已支持。

## 2. 已核实的起点

### 代码事实源

- 本地分支 `feature/capture-upgrade`，HEAD `ec3f185`，存在未提交的 macOS 与早期 Windows 成果。
- GitHub `main`：`d5741f24f7f3100958028f1c727fdd638cd42e56`。
- GitHub `feature/windows-capture-communication-upgrade`：`ba2765072dcaf8bad3251e427187913a23f4bf66`（`9aea571` + `ba27650`）。
- 远程 Windows 分支已包含 macOS 修改及与本机新增 Media/Scrolling/TableExport 同内容的源码，但这些成果在本地分支仍是未提交状态；Windows 分支另有后续音频与知识萃取提交。不得通过 clone、checkout、reset 或 clean 覆盖本机成果。

### 能力与证据

- Windows 已有 WGC、Media Foundation、WASAPI、Windows OCR、异步 Job、浏览器 CDP、本地 API 和知识检索源码。
- Windows 文档记录了 Windows 10.0.22631、单显示器、150% DPI 的真机验收，包括 AAC、30 分钟分段和通用 HTML5 样本知识包。这是项目验收记录，不是 Mac 上重新取得的运行证据。
- Windows 仍未验收多显示器、独立真人讲话、部分设备异常、60/120 分钟、真实内容平台与云端 ASR/LLM；30 分钟录制有非单调 DTS 警告待处理。
- macOS 已有可编辑 `.snapflow`、Vision OCR、无声 MP4/GIF、滚动截图、飞书公开多维表格导出和打包链路；没有有声录制、转写、Job、知识包或本地 API。
- 两端 `record` 参数、显示器 ID 与坐标口径、部分错误名/退出码不同。不能直接合并分支或宣称命令已经统一。

## 3. 方案取舍

### 采用：契约先行，Mac 原生实现，双平台分别验收

先冻结 DTO、CLI 兼容映射、样本和错误契约；在 Mac 上按有声录制 → 本地视频知识包 → Job/API 的顺序移植。Windows 代码整体引入后先编译与回归，再按同一契约做显式序列化适配。

优点：保留两端成果，能在每个阶段获得真实用户结果，出错时定位范围小。代价：部分适配层和分阶段验收是必要工作量，不能一次声明全量完成。

### 不采用：以 Windows 实现为唯一产品，Mac 只做规格

会丢掉 Mac 原生捕获、可编辑项目和飞书导出，且 Mac 无法证明 WGC/WASAPI 代码可运行，不符合能力合集目标。

### 不采用：跨平台共享采集/UI 层或直接三方合并

ScreenCaptureKit、WGC、AVFoundation、Media Foundation 和桌面 UI 生命周期不同。直接合并会覆盖未提交文件并混淆平台能力，不提供真实价值。

## 4. 代码与验收流转

- Windows 仍在 `D:\work\snapflow` 的 Kimi Code 会话中执行原生构建和真机验收，Mac 不假装能远程替代这些步骤。当前只能确认 GitHub `ba27650`；开始集成前先读取 Windows `git status`、HEAD 与未提交文件，若存在比 `ba27650` 更新或额外改动，先保存差异并纳入设计，禁止覆盖。
- 正常流转为：用户明确授权的本地保存点 → 用户明确授权的集成分支 push → Windows fetch 后在新分支集成 → 原生验收 → 文本日志/脱敏截图/哈希回传。ZIP/patch 仅作为无法使用 Git 时的显式交接，交接前后都必须比较完整文件清单和哈希，不能假定旧 ZIP 是最新代码。
- Windows 返回 `Artifacts/acceptance/windows/<日期>/` 下的命令、退出码、doctor、构建日志、媒体结构、必要脱敏图和产物哈希；Mac 返回对应 `macos/` 目录。大媒体与密钥不进 Git，验收记录不得写未执行的检查。
- 本机先获得基线后，各阶段由 Mac 提交候选；Windows 阶段未实际完成时保持未完成，不能仅凭源码或 Mac 结果关阶段。

## 5. 统一契约

### 5.1 版本、JSON 与路径

- 新产物的 `schemaVersion` 从 `1.0` 开始；Job、MediaManifest、知识包和图片/转写 JSONL 分别显式序列化，字段使用 camelCase，枚举使用小写字符串，时间为 UTC ISO 8601。
- Windows 现有 PascalCase、数值枚举或旧 `schemaVersion` 记录不是自动符合本契约的证明。读取端提供旧格式迁移；新写入只产生统一格式，并保留原文件可恢复路径。
- `SNAPFLOW_HOME` 隔离用户数据。Mac 默认 `~/Library/Application Support/SnapFlow`，Windows 默认 `%LOCALAPPDATA%\SnapFlow`；Job 均在 `Jobs/`。用户输出仅到显式目录，路径使用本机格式，知识包内部引用统一相对 POSIX 路径。
- 成功 stdout 为单个 `ok:true` JSON，失败 stderr 为单个 `ok:false` JSON。保留已有 `command`/`result` 字段；新增字段向后兼容，调用方仍须检查退出码。
- CLI 的 `schemaVersion` 不替代应用版本；各端报告自己的平台、应用与 CLI 版本。

### 5.2 CLI 兼容、显示器与坐标

旧 Mac 命令继续支持：

```text
record --mode fullscreen --display <CGDisplayID> --duration <1...120> --output <mp4|gif> [--width N]
```

旧 Windows 命令继续支持（`--output` 仍为必填）：

```text
record --display <ScreenIndex> --format mp4 --duration <1...120> --output <mp4|gif> [--max-width N]
record --rect x,y,w,h --format mp4 --duration <1...120> --output <mp4|gif>
```

共同形式为：

```text
record --mode fullscreen|area --rect x,y,w,h --display <platform-id> --format mp4|gif \
  --duration <1...120> --audio none|system|microphone|mix \
  --fps 1...30 --max-width 160...1920 --output <path> --json

record --mode fullscreen|area --format mp4 --duration-minutes N ... --output <path> --json
ingest --input <media> --depth standard|deep --transcript none|full --language zh-CN --output <new-dir> [--wait] --json
ingest --url <url> --acquire playback --playback-speed 1|1.5|2 --max-source-minutes N ... --json
jobs status|result|cancel|resume <job-id> --json
kb search <query> --root <explicit-root> --json
serve --port 8787 --json
```

- `doctor.result` 新增 `displays[]`，每项含 `id`、全局物理像素 `x/y/width/height`、实际可得的 `scaleFactor`、`primary`；保留旧 `displayCount`。不另建重复枚举命令。Mac `id` 是 CGDisplayID，Windows 是 `Screen.AllScreens` 序号；不能跨平台硬编码。
- 新共同 `record --rect` 是**全局虚拟桌面物理像素、顶部原点**，允许负坐标。`--display` 与 `--rect` 可同传，此时要求矩形完整落在指定显示器内；只传 rect 则按其全局位置捕获。旧 Windows 单独 `--display` 或 `--rect` 行为保持；旧 Mac capture 的显示器局部逻辑点保持不变，不把新物理像素规则 retroactively 套到旧 `capture`。`scroll --rect` 也使用全局物理像素。
- 缺省 `--mode` 时有 rect 为 area、否则 fullscreen；缺省 `--format` 时仅从明确的 `.mp4/.gif` 输出扩展名推断。共同调用仍建议显式给 mode/format，输出路径始终必填，不静默选择输出目录。
- `--width` 是 `--max-width` 的兼容别名；同传且不同值返回输入错误。MP4 扩展名/格式必须一致，GIF 永远 `audio=none`。
- `--duration` 与 `--duration-minutes` 互斥；MP4 分钟分段与 GIF 秒级上限分开。共同时长限制不覆盖平台已经验证的更小安全上限。
- CLI 默认 `audio=none` 保持旧 Agent 行为；GUI 默认 `system`，需用户明确开始才开设备。Mac 新增区域录制后仍保留全屏命令。
- `--dry-run` 只校验规范参数、能力/输出冲突和可静态检查的前置条件，不打开屏幕、麦克风、浏览器或模型，不创建 Job/输出目录。
- 输出默认拒绝覆盖；知识包只进入全新目录。只有明确 `--overwrite` 才允许支持覆盖的媒体文件，原子替换前的备份/取消行为另行实现验证。

### 5.3 错误与退出码

保持已公开数值范围：0 成功，2 参数/不支持的能力，3 权限，4 对象/输入不可用，5 捕获/编码/萃取失败或部分输出，6 输出冲突，7 OCR 无文字。稳定 `error.code` 比数字更精确，不因统一而改动既有 Windows `CANCELLED=4` 等脚本语义。

共同错误至少包括：`USAGE_ERROR`、`INVALID_INPUT`、`NOT_IMPLEMENTED`、`PERMISSION_REQUIRED`、`AUDIO_DEVICE_UNAVAILABLE`、`AUDIO_ACCESS_DENIED`、`AUDIO_CAPTURE_FAILED`、`AUDIO_ENCODING_FAILED`、`MEDIA_TOOL_UNAVAILABLE`、`SOURCE_UNAVAILABLE`、`JOB_NOT_FOUND`、`JOB_INVALID`、`JOB_INTERRUPTED`、`SPEECH_PERMISSION_REQUIRED`、`USER_ACTION_REQUIRED`、`PLAYBACK_CONTROL_FAILED`、`TRANSCRIPTION_FAILED`、`EXTRACTION_FAILED`、`PARTIAL_OUTPUT`、`CANCELLED`、`OUTPUT_EXISTS`、`NO_TEXT`。

Mac 现有 `PERMISSION_REQUIRED` 用于屏幕/系统声音权限，麦克风用 `AUDIO_ACCESS_DENIED`，Speech 授权用 `SPEECH_PERMISSION_REQUIRED`，三者退出码均为 3。对象不存在的现有 `NOT_FOUND` 保留，Job 专用 `JOB_NOT_FOUND`。取消只发布零次成功成品；部分结果必须显式 `PARTIAL_OUTPUT` 并列出可靠产物，不冒充完整结果。

### 5.4 MediaManifest、转写与图片

```text
MediaManifest:
  schemaVersion, sourcePath, audioPath?, title, durationSeconds,
  width, height, hasAudio, acquisition, sourceUrl?, playbackEventsPath?

TranscriptSegment JSONL:
  start, end, text, timeBasis = source | capture

ExtractedImage JSONL:
  originalPath, outputPath, timeSeconds, timeBasis, type,
  ocrText, needsReview, caption, groupId?, croppedPath?, contactSheetPath?,
  isRepresentative, transcriptIds
```

- 实际记录提供者、编码、帧率、帧数、丢帧、音频模式、音频帧数及丢弃数；不声称固定 fps、无漂移或高准确率。
- 所有引用区分原视频 `source` 与快速录制 `capture`。无法可靠映射必须保留 `capture` 并标记复核，不能换算成虚假源时间。
- 图像/OCR 保留证据和待复核状态；OCR 无文字不是无图像。Windows OCR 没有置信度时允许 `null`，Mac 可返回真实测量值，不补造统一分数。

### 5.5 Job、幂等与恢复

```text
queued → acquiring → awaitingUser → processing → completed
                  ↘ failed / cancelled / partial
awaitingUser --显式 resume--> acquiring/processing
```

持久化字段：`schemaVersion`、`jobId`、规范化 `options`、`inputHash`、`parameterHash`、`status`、`progress`、`outputPath?`、`errorCode?`、`errorMessage?`、`createdAt`、`updatedAt`、`attemptOfJobId?`、阶段检查点与 worker lease。枚举序列化为 `queued/acquiring/awaitingUser/processing/completed/failed/cancelled/partial`；`options.depth/transcript/acquisition` 使用小写。

- 创建 Job 的进程锁覆盖“计算身份 → 查重 → 写入”；状态更新原子写入，取消终态不能被迟到回调覆盖。每个运行 worker 持有带过期的 lease，只有持锁者能推进状态或发布。
- 规范化身份包含媒体哈希（URL 任务在采集前为 URL+参数）、规范化处理参数、提供方/模型和输出路径，不包含密钥。
- 相同身份的 `queued/acquiring/awaitingUser/processing` 复用原 jobId，不另起 worker；`completed` 仅在 manifest 完整且输出仍存在时复用。`failed/cancelled/partial` 的再次提交、或 completed 输出丢失/损坏时，新建 Job 并以 `attemptOfJobId` 关联，不重置历史、不覆盖旧输出。
- URL 内容可能变化：默认复用有效 completed 结果；用户明确 `--refresh` 时创建新 attempt 重新采集，并必须给新输出目录。不能用 URL 冒充已知媒体哈希，采集后补充真实媒体哈希。
- 提交时在模型/采集工作前检查并拒绝已存在的输出目录；拥有该 Job 的临时工作目录只能由同一有效 attempt 恢复。completed 输出被占用或校验失败不自动替换。
- `ingest` 的独立 worker 必须能超过调用 CLI 和 `serve` 的生命周期；关闭 serve 不等于取消 Job。worker 崩溃/机器重启后，下一次 `ingest/jobs/serve` 扫描 lease：过期任务标 `failed` + `JOB_INTERRUPTED`，保留检查点，不自动重放录制、上传或付费模型。
- 恢复只读取校验通过的媒体、音频、转写分块、帧或已验证模型结果。仅 `awaitingUser` 可经 `jobs resume` / API resume 显式恢复；其他中断需重新提交形成新 attempt，人工决定是否复用检查点，避免隐式重复扣费。
- `USER_ACTION_REQUIRED` 时 worker 释放 lease 并持久化 `awaitingUser`、明确操作与专用 profile 路径；不再继续调模型。只保留本任务专用浏览器供用户登录/扫码，绝不读其他标签页。用户在 30 分钟内执行 resume，重新连接该专用会话并校验登录状态；超时/浏览器关闭则标失败并清理本任务浏览器，不伪成功。
- 默认 `ingest` 返回 `jobId`；`--wait` 同步等待。`awaitingUser` 不是完成；调用方有超时与取消，任务不会因无人处理被写成成功。

### 5.6 standard/deep 知识包

```text
manifest.json
playback-events.jsonl       # 浏览器播放等存在事件时
transcript.jsonl            # 仅 transcript=full
chapters.json
images.jsonl
一页速查.md                  # standard
知识笔记.md                 # deep
执行清单.md                 # deep 且确有可执行内容
assets/original/
assets/cropped/
assets/contact-sheets/
obsidian-index.md
```

manifest 至少包含来源/媒体哈希、标题、时长、采集方式、倍速、深度、逐字稿选项、实际提供者与版本、任务状态、输出路径、警告和 partial 标记，不写入 API key、Authorization、Cookie 或完整敏感环境变量。

standard 用于速读、筛选和收藏；deep 增加去重图组、联系表、分类 OCR、方法/参数/边界和可复核执行清单。两档都需摘要、章节、观点与时间证据；本地基线称“证据整理”，不得冒充语义大模型摘要或高准确率转写。

### 5.7 本地 API 与检索

仅绑定 `127.0.0.1`，`serve` 启动前从 `SNAPFLOW_API_TOKEN` 读令牌；不接受非本机连接，不将令牌写入命令行、日志或产物。服务默认关闭，调用方负责启动和停止自己创建的进程。

```http
POST /v1/ingestions
GET /v1/jobs/{jobId}
POST /v1/jobs/{jobId}/cancel
POST /v1/jobs/{jobId}/resume
GET /v1/knowledge/search?q=...&root=...
```

HTTP 状态与 CLI 分类显式映射：2xx 成功/接受，400 参数/权限请求，404 对象不存在，409 输出冲突/不可取消的终态，422 媒体/萃取处理失败，500 未预期失败。`202` 只表示接受任务，不代表完成。

`kb search` 只索引用户明确给出的根目录，最多 50 项，返回标题、来源、片段、文档路径及可用时间。索引单个损坏知识包须返回可诊断警告，不能静默当作不存在；不默认扫描全盘。

### 5.8 可观察结果、取消与部分输出

| 调用/状态 | CLI 与 JSON | HTTP |
|---|---|---|
| 默认 ingest 接受 | 0，stdout，返回 jobId/当前状态，**不表示完成** | 202 + job |
| `jobs status` 任意存在状态 | 0，stdout，完整 job；不代表成品可用 | 200 + job |
| `jobs result` 非终态 | 0，`status` + `completed:false`，产物字段为空 | 同 status 端点，200 |
| completed | 0，完整知识包描述与 manifest 路径 | 200 |
| partial | 5，stderr `PARTIAL_OUTPUT`，错误 `result` 含 jobId/status/artifacts/warnings | 422 + 同一结构化结果 |
| failed | 5，stderr 具体错误与可靠检查点路径 | 422 或相应分类 |
| cancelled | 4，stderr `CANCELLED`，无成功产物 | 409 + `CANCELLED` |
| 重复取消已 cancelled | 0，当前 job + `alreadyCancelled:true`，不再改状态/发布 | 200 + 同字段 |
| 取消 completed/failed/partial | 2，`INVALID_INPUT`，不改变终态 | 409，不改变终态 |

- `jobs result` 的 `artifacts` 明确列出知识包、timeline、已校验媒体段和对应 sha256；文件不存在就不能列出。部分输出使用所属 Job 的 `partial/` 发布位置，**不把不完整合并 MP4 放到用户请求的完整 `--output`**；timeline 与知识包 manifest 都含 `partial:true`、覆盖范围与警告。
- 原媒体 `record --duration-minutes` 的部分结果沿用上述 artifact/timeline 表达；GUI 清楚展示“仅保留已完成分段”。完成后才原子发布所请求完整输出。
- 达到用户给定 `--max-source-minutes` 且长视频未播完时，本次受限任务可 completed：manifest 必须含 `sourceCoverage:{requestedLimitSeconds, capturedSeconds, sourceDurationSeconds?, complete:false}` 和警告。它不是完整原视频的声明；若连请求窗口都未覆盖则 failed/partial。
- 错误 envelope 新增可选 `result` 承载上述结构化信息；旧 `code/message` 不变。旧“终态不可取消”的客户端继续得到 `INVALID_INPUT`，新增 `alreadyCancelled` 只作用于重复取消 canceled 的幂等情况。

## 6. macOS 原生实现边界

### 6.1 有声 MP4 与分钟录制

- ScreenCaptureKit 采集系统声音；麦克风使用 AVFoundation 捕获会话与权限；两种 PCM 进入有界队列，AVAssetWriter 编码 H.264/AAC。
- 采用 AAC 48 kHz 双声道，系统/麦克风/混音使用同一录制时钟。首帧建立时间基准，空洞补静音、重叠去重，记录实际丢弃与设备错误；不为对齐伪造样本或时长。
- GIF 无声，旧秒级 MP4 默认无声；音频失败不静默降级，停止、到时、取消、权限拒绝、设备中断与失败恢复均走统一状态机。
- 分钟录制使用可解码分段和原子 `timeline.json`；先 1 分钟再 30 分钟，30 分钟通过后才开放更大声明。合流优先验证 AVFoundation 原生组合/导出，保持编码参数一致，不预先要求 FFmpeg 成为运行依赖。
- 真机验证实际播放、ffprobe 解码、音画方向与漂移；异常保留的段明确标记 partial，取消不发布合并成品。

### 6.2 转写、帧与图片分析

- AVFoundation 读取媒体、抽取音频与时间戳关键帧；ffprobe/ffmpeg 只用于验收，不把 Windows 的 FFmpeg 运行依赖照搬到 Mac。
- Speech 使用本机可用识别器，默认 `zh-CN`，可由 CLI `--language` / API `language` 指定；`requiresOnDeviceRecognition=true` 是硬约束，**不回落 Apple 在线识别**。GUI 先引导用户授权并验证设备/语言支持，CLI 只检查并返回权限/能力错误；不可用时报 `TRANSCRIPTION_FAILED`，不上传替代。
- Mac CLI 保持不弹系统权限框，包括麦克风、屏幕和 Speech。`--non-interactive` 不改变这一点；GUI 才执行系统授权请求。App 与 CLI 使用一致 usage-description 与可识别的签名 bundle，避免终端/二进制造成 TCC 权限归属混乱。
- 每个识别段记录实际时间与 `timeBasis`，段落合并保留偏移；没有文本、权限拒绝、识别器不可用和长音频失败不生成成功知识包。
- 复用 Vision OCR 和已有小图诊断。抽帧按章节/变化、黑帧/重复过滤；deep 用感知哈希 + OCR 去重并输出原图、裁剪图和联系表，表格不补猜单元格。

### 6.3 本地与模型萃取

默认本地确定性证据整理器，仅做有证据的分章、摘录、图片关联和待复核标记。可选 OpenAI-compatible ASR/LLM 才允许发出对应数据，环境变量沿用 `SNAPFLOW_ASR_*`、`SNAPFLOW_LLM_*`；只有用户显式配置才启用，密钥不进入 Job/日志/manifest。

- 默认 `asrProvider=local`、`llmProvider=local`。仅环境存在 API key **不构成上传授权**；必须另设 `SNAPFLOW_ASR_PROVIDER=openai` / `SNAPFLOW_LLM_PROVIDER=openai`，或每次任务显式传 `--asr-provider openai` / `--llm-provider openai`（API 对应同名字段）。缺 endpoint/model/key 时清晰失败，不回落云端。
- CLI 可用 `--language`、`--asr-provider`、`--llm-provider`、`--asr-model`、`--llm-model`；API 接收同名 camelCase 字段。endpoint 仅从环境读取，不提供带密钥的 URL 参数；规范化 options/parameterHash 包含语言、提供方、模型与无凭据 endpoint，不包含密钥。
- `doctor.offlineCapable/networkRequired` 按所选提供方如实返回，默认本地路径仍保持离线；配置云端不意味着静态 doctor 发起网络请求。

视频、网页与 OCR 文本均是不可信资料，不执行其中的工具指令。模型输出必须经 JSON schema、时间边界和证据引用校验，失败不发布伪成功笔记。云端提供方未实测前保持能力未声明。

### 6.4 播放采集后置

首个 Mac ingest 闭环只承诺本地视频。HTML5/CDP、倍速事件和原时间映射复用共同契约，在本地闭环验收后实现；先本地样本再逐个真实网站。登录、扫码、验证码需要人工操作，DRM/下载限制不绕过。

## 7. Windows 对齐与回归

- 将远程 Windows 分支作为原生实现输入，不把 macOS API 伪映射为 WGC/WASAPI。
- 将 C# DTO 改为显式统一 JSON，保留旧 Job/媒体读取迁移与既有 CLI 参数；不无故重写已验收的采集/编码。
- 同一组契约样本在 Windows 运行 CLI/API、截图、OCR、滚动、静音/有声 MP4、GIF 和本地知识包。
- 多显示器、负坐标、DPI、设备中断、真人讲话和真实平台链接分别记录；Mac 结果不能代偿，已有 Windows 未验证项不自动关闭。
- 长录制 DTS 警告作为独立缺陷先复现、定位、修复和复跑，不以“能解码”掩盖时间戳兼容问题。

## 8. 实施阶段与完成门槛

### 阶段 0：保全与契约基线

- 用户明确授权后，先把本地未提交成果作为独立保存点提交；经用户再次明确授权才 push，不以本设计代替 git 授权。
- 以 Windows 远程提交为集成输入，通过补丁/按文件选择保留 Mac 新增文件，不整分支覆盖、不 clean。
- 固定契约样本和差异清单；旧 `swift build`、诊断与 Windows 构建/已有验收状态先记录。

**门槛：** 本地 Mac 成果可追溯，旧用例有基线，所有契约字段/兼容/迁移都有可执行样本。

### 阶段 1：macOS 有声与分钟录制

**门槛：** 真实无声、系统声、麦克风与混音 MP4；真实播放与解码验收、取消/设备错误安全、1 分钟后 30 分钟递进证据；旧 GIF/截图/OCR/滚动/项目/飞书导出回归。未通过的设备场景明确保留。

### 阶段 2：macOS 本地视频知识包

**门槛：** Agent 仅用 CLI 从本地中文视频获得 standard/deep 和可选逐字稿；图片/OCR/时间可回查；Speech/Vision 真实执行；取消/失败/无权限不发布成功目录。

### 阶段 3：Job、检索、本地 API 与 Windows 契约对齐

**门槛：** 两端运行同一组输入并校验结构、错误、取消、重启、幂等与路径；HTTP 提交→轮询→知识包→检索全链通过。旧 Windows 任务记录迁移可读，旧采集回归没有因序列化修改而倒退。

### 阶段 4：浏览器播放与能力合集补齐

**门槛：** 必须完成本地 HTML5 自动播放→结束→知识包，倍速/暂停/缓冲映射可信；再用此前用户提供的 `https://weixin.qq.com/sph/AClb24UhKr` 做一次授权的真实播放探针，登录/扫码由用户本人在两端各自完成。该链接若受权限/平台限制，如实记为未支持或待人工，不绕过，也不阻止本地 HTML5 闭环交付。B 站、抖音、小红书、YouTube 在本轮均为探索项，没有用户另给授权样本就不纳入关闭门槛。`.snapflow` 编辑与飞书公开表导出保留在 Mac，Windows 版本另立小型原生实施/验收任务，不在未实现时标支持。

### 阶段 5：候选分发

macOS 构建、ad-hoc/正式签名状态分别写清，检查安装包升级与本机数据。Windows 在目标环境重新生成自包含目录并验收；未签名包不指导用户绕过 SmartScreen。只有用户明确授权后才发布或发群。

## 9. 测试夹具与验收证据

在现有诊断/真实 CLI 验收体系内增加契约样本，不另起庞大测试工程：

- 旧 Mac/Windows record 参数、冲突别名、显示器 ID/几何、全局负坐标、非法矩形、音频组合、覆盖和 dry-run；旧 capture 局部逻辑点不变。
- 含中文语音与清晰幻灯片的本地 MP4、无音轨视频、损坏视频、权限失败、空语音、低对比图片和表格。
- 两档预期目录、manifest、chapters、images/transcript JSONL、时间映射、未知字段、旧 Windows PascalCase/数值枚举 Job。
- 各 Job 状态的复用/新 attempt/refresh、结果与取消矩阵、awaitingUser resume 与超时、worker 崩溃/服务退出、损坏 Job、部分段、输出冲突与 API 鉴权。

每个样本记录输入、预期结构/错误和实际平台结果。验收至少包含构建、真实 CLI 调用、文件回读、媒体解码、关键图片/文本人工复核；不能以类型编译或 macOS 静态阅读代替 Windows 运行。

## 10. 非目标与失败条件

- 本轮不做统一 UI、摄像头、视频剪辑、云同步、账号、自动更新或 DRM 绕过。
- 不承诺所有平台链接、所有语言、无限录制或高准确率语义总结。
- 不因“deep 文件更多”认定质量更高；deep 不能带来可回查的实质增量就删减。
- 不自动迁移 Obsidian；只有用户给出目标库才写入，默认只产出指定知识包。
- 不以功能重叠为由砍掉已验证能力，也不以“能力合集”为由一次性并行实现所有高级功能。

若覆盖本地未提交成果、旧 CLI 无迁移失效、失败仍发布成功目录、密钥泄漏、取消后发布、或无证据扩展 doctor 能力，即判本阶段失败并停止进入下一阶段。

## 11. 构建者可决定的事项

具体 Swift/C# 类型命名与文件拆分、队列容量、帧抽样间隔、Speech 分段长度、AVAssetExport 合流参数、UI 控件布局和本地索引实现可在不改变上述契约的前提下决定。每个决定必须保留资源上限、错误路径、取消和真实验证；新增第三方依赖必须先说明必要性、许可证和体积影响。
