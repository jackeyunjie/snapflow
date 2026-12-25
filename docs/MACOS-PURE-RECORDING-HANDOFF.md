# 给 Mac 端 Kimi Code 的交接任务：SnapFlow Mac 纯录屏同步（目标版本 0.3.0-beta.8）

> 使用方式：在 Mac 电脑上打开 Kimi Code，把本文档**全文复制粘贴**给 Mac 上的 Kimi Code 执行（或让它直接阅读本文件路径）。Windows 端已完成同名纯录屏版 `0.3.2-preview.3` 并上线阿里云官网，本任务是把 Mac 录屏能力同步对齐到同一产品语义。

## 0. 背景与硬边界（先读）

- 当前 Mac 公开最新版为 `v0.3.0-beta.7`（build 10），远端分支 `feature/capture-upgrade` HEAD 为 `0439a1e`（仅比 tag `v0.3.0-beta.7` 多一条 README 下载链接更新）。
- Mac 与 Windows 是两套独立原生实现（Mac = Swift / AppKit / ScreenCaptureKit；Windows = .NET 8 WinForms）。**只对齐用户场景、交互语义、DeepSeek ASR 接口契约与输出格式，不移植 WinForms/C# 代码，不把 ffmpeg 变成 Mac 运行依赖。**
- 当前 Mac 代码已核实差距：
  - `Sources/SnapFlow/Media/RecordingWindowController.swift`：`durationPopup` 写死 `["120 秒", "1 分钟"]`；当前是参数设置窗，只能录当前显示器，无飞书会议共享式「屏幕 / 单窗口」卡片选择。
  - `Sources/SnapFlow/CLI/RecordingCommands.swift`（约 114–115 行）：`--duration-minutes > 1` 强制要求 `--allow-experimental-duration` 且只放行 30 分钟。
  - 没有「导出声音 / 导出文字稿 / 已有视频转文字稿 / 问题反馈」功能。
- 仓库纪律：未经确认不碰 `main`、不 force push；**本机无商业代码签名时用固定证书 `SnapFlow Local CodeSign` 构建**（避免 ad-hoc CDHash 变化导致屏幕录制/辅助功能权限失效）。
- Windows 纯录屏参考代码已推送到远端独立分支 **`feature/windows-pure-recording-preview3`**。只读查看命令（不要 checkout 覆盖你的 Mac 工作分支）：
  `git fetch origin feature/windows-pure-recording-preview3`
  `git show origin/feature/windows-pure-recording-preview3:windows/SnapFlow.Windows/RecordingPickerForm.cs`（其余文件名同理：`RecordingControlForm.cs`、`RecordingCompletionForm.cs`、`DeepSeekAsrClient.cs`、`FeedbackInfoBuilder.cs`、`FeedbackForm.cs`）。

## 1. 产品目标（对齐 Windows 纯录屏版体验）

Mac 用户在腾讯会议、网课、访谈场景下：**像飞书会议「共享」一样点卡片选屏幕或单个窗口 → 选声音开始录 → 想录多久录多久（无 2 分钟限制）→ 点「停止并保存」→ 在保存卡片直接导出声音或转成纯文字 `.txt`**。截图、长截图、宽表分带、`table-export` 等既有 Mac 能力全部保留，不退化。

## 2. 具体实现需求（Swift / AppKit / AVFoundation 原生）

### A. 选择录制内容面板（新建，参考 Windows `RecordingPickerForm.cs` 语义）

1. 入口：菜单栏「录制视频…」和欢迎页主按钮（新增显式入口，文案「录制视频 MP4」）；原「屏幕录制」旧设置窗可保留作高级参数入口或合并替换，但**默认主路径走新面板**。
2. 面板内容：
   - 顶部说明：「和飞书会议『共享』一样：点卡片选屏幕或窗口」+ 右上角搜索框（实时过滤窗口卡片标题 / App 名）。
   - 智能推荐条：显示当前推荐的窗口（默认选当前前台 App 的主窗口，排除 SnapFlow 自身窗口与不可见辅助窗；复用 `beta.7` 跨桌面/遮挡窗口枚举同源逻辑），附「恢复推荐」按钮。
   - 「屏幕」卡片区：每个 `NSScreen` 一张卡（缩略图、分辨率、说明「录整个屏幕：上面显示什么录什么」）。
   - 「窗口」卡片区：候选窗口卡片（缩略图、窗口标题、所属 App、尺寸），点击选中高亮。用 ScreenCaptureKit `SCWindow` 单窗口采集（`SCContentFilter(desktopIndependentWindow:)`）：**只录该窗口，被别的窗口/弹窗遮挡不录进遮挡物**。
     - 如实提示：Mac 下窗口被**最小化**会停画面，面板副标题写明「只录选中的窗口：被盖住也干净，别最小化」。
   - 手动框选区域入口：走区域框选选一块矩形录制（松手不偷跑，确认选区后再开录）。
   - 底部固定栏（**彻底去掉分钟时长下拉框**）：
     - 声音下拉：`系统声音`（默认）/ `麦克风` / `系统+麦克风` / `静音`（复用现有 `RecordingAudioController` / `AudioSampleMixer` 音频模式）。
     - 录制大小：原始尺寸 / 1080p 上限 / 720p 上限（等比缩放保持宽高比）；鼠标指针开关（默认显示）。
     - 保存位置说明：`~/Movies/SnapFlow/`（自动创建；文件名 `屏幕录制-yyyyMMdd-HHmmss.mp4`，重名自动加 `-2` 不覆盖）。
     - 蓝色主按钮「● 开始录制」与「取消」。

### B. 录制控制与不限时长

- 复用并加固现有 `SegmentedRecordingController`（300 秒分段 + 原生合流）与 `ScreenRecorder.allowsEarlyStop`：用户不点停止就不因分钟数自动结束（内部防失控上限可设 24 小时，正常会议 1–2 小时不设门槛）。
- 录制开始后显示**深色实体悬浮控制舱**（参考 Windows `RecordingControlForm.cs`）：
  - 常驻悬浮层级（全桌面 Space 可见），不抢键盘焦点（非激活面板风格，点击按钮可用）。
  - 明确显示：录制目标名、`HH:mm:ss` 计时、红色「■ 停止并保存」、灰色「取消」（取消弹二次确认，确认放弃则不发布成品）。
  - 提示可用快捷键停止（若复用/新增全局热键，在控制舱标注组合键；同时确保再按录制快捷键不会开第二个录制，而是执行「停止并保存」）。
- 结束后合并分段为单个 MP4（AAC 48 kHz 双声道），合并成功后清理临时分段目录；描述中如实记录实际音轨时长/丢帧状态。

### C. 录完保存卡片 + 导出声音 + DeepSeek 导出文字稿

录制完成弹出保存卡片（参考 Windows `RecordingCompletionForm.cs`，也可接入 Quick Access 样式但须包含以下全部按钮与状态）：

- 信息：`录屏已保存！时长 mm:ss（或 hh:mm:ss）`、分辨率、文件大小、`含声音（模式）/ 静音`，以及音轨完整性提示（正常 / 有少量丢帧）。
- 文件位置与全路径展示。
- 按钮：
  - `▶ 播放视频`（系统默认播放器打开）
  - `📋 复制视频文件`（NSPasteboard 写文件 URL）
  - `打开所在文件夹`（Finder reveal）
  - `🎵 导出声音`：**用 AVFoundation 原生导出 `.m4a`**（`AVAssetExportSession` 导出 AAC 音轨，如 `AVAssetExportPresetAppleM4A` / passthrough），纯本地、零上传、**不引入 ffmpeg 依赖**（Mac 上 MP3 不作为默认承诺，界面只写 M4A）。
  - `📝 导出文字稿`（DeepSeek 官方语音识别，契约见第 3 节，已实测参数）
- 主界面/菜单新增「已有视频转文字稿…」：选择一个已有 `.mp4` 直接打开同一个导出卡片（`导出声音` / `导出文字稿`），不用重新录。

### D. DeepSeek 语音转文字精确契约（Windows 版已实测跑通，直接照此用 Swift `URLSession` 实现）

以下参数逐条摘自 Windows `DeepSeekAsrClient.cs` 真实实现，**不要自行改成 OpenAI Whisper 兼容格式（DeepSeek 这个接口不传 model 字段）**：

1. **HTTP 请求**：
   - `POST https://api.deepseek.com/v1/tools/asr`
   - Header：`Authorization: Bearer <用户的 DeepSeek API Key>`
   - Body：`multipart/form-data`，**只有一个字段 `file`**：文件名 `<段名>.wav`，`Content-Type: audio/wav`。**不加 `model` 字段。**
2. **音频格式硬要求**：16 位 PCM WAV（`audioFormat = 1, bitsPerSample = 16`），建议 **16 kHz 单声道**；每段 **≤120 秒**（Windows 用 `SegmentSeconds = 100`），每段文件 **≤8 MiB**（超过会报 HTTP 413）。
   - Mac 免 ffmpeg 转换方案：用 `AVAssetReader` 从视频音轨读出 PCM 并转为 16 kHz 单声道 Int16 PCM，按 100 秒切分后手工写标准 44 字节 WAV 头 + PCM 数据（纯 Swift 几十行，完全本地处理，零外部依赖）。
3. **响应解析**：JSON 顶层必须有 `"text"` 字符串字段，取其值（可能为空字符串，空字符串也算该段成功完成，保留占位顺序即可）。
4. **静音跳过**：计算该 WAV 的 PCM16 样本峰值绝对值，**peak < 250** 判为静音段——**直接跳过不上传**（本地标记完成、文本记为空/静音），全部段都静音时给出友好提示、生成空正文说明 `.txt` 或提示用户无声音而不上传。
5. **并发、超时与重试**：
   - 并发上限 **3**；单段 HTTP 超时 **150 秒**。
   - 可重试错误：HTTP `429 / 503 / 504 / 408`、网络连接异常/超时 → 按 **`{2, 5, 10}` 秒**退避重试最多 3 次；仍失败记入失败段，不中断整批其他段。
   - 不可重试错误：HTTP `401/403` → 提示「DeepSeek API Key 无效或无权限，请在『语音转写设置』中检查更新」；`402` 或响应含 `Insufficient Balance` → 提示「DeepSeek 账户余额不足，请前往 DeepSeek 开放平台充值后重试」；`413` → 「音频切片超过 8 MiB 大小限制」；`400` → 「音频格式不符合要求（需 16 位 PCM WAV，单段不超过 120 秒）」。任何错误提示与日志都不得包含 Key。
6. **断点与补传**：
   - 转写工作目录放在视频目录旁的临时目录（或 `~/Library/Application Support/SnapFlow/Transcriptions/<job>/`），每完成一段写一个 `result` marker（存该段文本）。
   - 卡片支持「重试未完成段」（只重传失败段，成功段读 marker 不重传、不重复扣费）与「取消转写」（随时取消后续请求）。
7. **Key 管理与费用/隐私门禁**：
   - Key 存 **macOS Keychain**（`kSecClassGenericPassword`），提供「语音转写设置」窗口可填写/更新/清除；绝不写明文到 UserDefaults、日志或代码仓库。
   - **每次点击「导出文字稿」都弹确认框**（不做成默认自动上传）：显示音频总时长、将切成几段、参考费用估算（按刊例价 **0.78 元/小时** 估算 `约 ¥X.XX 元`，注明「以 DeepSeek 官网实时价格与账户账单为准」）与隐私说明（音频段将上传到 DeepSeek 官方 `api.deepseek.com`，不上传任何其他文件）。**用户点「确认上传并转写」才发网络请求**；不点取消零网络流量、零扣费。
8. **输出文件**：
   - 纯文字 **UTF-8 `.txt`**（带不带 BOM 均可，建议 UTF-8 无 BOM 或标准 Mac 可读编码，实测 TextEdit 打开正常），命名 `<视频文件名>-文字稿.txt`（已存在则 `-文字稿-2.txt` 递增，不覆盖旧文件），保存在**视频同一文件夹**。
   - 内容按原始时间顺序拼接各段文本（用换行/段落分隔），失败段写明确占位行（如 `[第 N 段识别失败：<原因>]`），完成后卡片出现「打开文字稿」「复制文字」按钮。
   - 明确不做：不做 AI 摘要、不写 Obsidian、不后台自动转写。

### E. 主窗口「问题反馈」（参考 `FeedbackInfoBuilder.cs`）

- 欢迎页/菜单加「问题反馈」按钮，弹出预览窗口：
  - 自动采集（仅本机）：App 版本与 build、macOS 版本、芯片架构（arm64）、物理内存总量与可用量（ByteCountFormatter GB）、主屏分辨率与缩放、DeepSeek Key 是否已配置（**只写「已配置 / 未配置」布尔状态，绝不读出来放进文本**）、最近一次程序内错误摘要、用户手填一句话补充。
  - 脱敏规则：正则把 `sk-[A-Za-z0-9_\-]{6,}` 替换为 `sk-***`；把 `(api[_ -]?key|token|password|authorization)\s*[:=]\s*...` 的值替换为 `***`；单条错误摘要截断到 600 字。
  - 文本框可核对/修改，**用户亲手点「复制全部反馈信息」才写入剪贴板**，提示「去微信 Ctrl/Cmd+V 发给作者并附一张问题截图」。软件不自动上传任何反馈，不读取录音文件或文字稿内容。

### F. 文档与版本同步（必须同步改，不许留旧说法）

- `Sources/SnapFlow/CLI/RecordingCommands.swift` 与 `AgentCLI.swift`：放宽 `--duration-minutes` 为 **1–120 分钟** 直接可用（去掉必须 `--allow-experimental-duration` 且只能 30 分钟的限制；`--duration` 秒级 1–120 契约保持兼容，`--duration` 与 `--duration-minutes` 互斥）。
- `README.md`：更新顶部版本说明（`0.3.0-beta.8`）、屏幕录制段（去掉「GUI 120 秒/1 分钟」与「不提供无限录制」「60/120 分钟不开放」等过时表述，按新 GUI/CLI 能力如实改写；30 分钟以外的长录若未真机跑满，如实写「支持手动停止不限分钟设定，本次真机实测到 XX 分钟」）、安装包版本与下载链接段（指向 `v0.3.0-beta.8`）、「明确未包含」段同步修正。
- `Resources/BETA-README.txt`：同步新版本的录屏与导出说明。
- `WelcomeWindow.swift` 版本展示来自 Info.plist，确保 `CFBundleShortVersionString = 0.3.0-beta.8`、build 号递增（如 11），并在 Release 说明中写清 `Info.plist` 版本号与实际一致。

## 3. 构建、真机验收与发布门禁（全部在 Mac 本机执行）

1. **构建签名**（固定证书，防重绑权限）：
   `SNAPFLOW_SIGN_IDENTITY="SnapFlow Local CodeSign" ./scripts/build-app.sh release`
   若固定证书名不同，以 `security find-identity -v -p codesigning` 里已有的 `SnapFlow Local CodeSign` 为准，并在报告里写明证书指纹。构建后 `codesign --verify --deep --strict /Applications/SnapFlow.app` 通过。
2. **真机必测（不要只用单测代替）**：
   - **60 秒单窗口遮挡录音频**：选「备忘录」或测试页窗口，用另一个窗口盖住它一半，同时扬声器播放人声测试音（如中文播报），录满 60 秒手动停止：
     - 用 `ffprobe` 或 `AVAsset` 验证输出 MP4 可解码、视频时长约 60 秒（误差 <1.5s）、音轨存在且时长与视频一致（差 <0.5s）、非全静音；
     - 回放或抽帧确认**盖在上面的遮挡窗口没有被录进画面**；
     - 验证界面从始至终没有 120 秒 / 1 分钟自动停止，只有点「停止并保存」才结束。
   - **导出声音**：对刚录的 MP4 点「导出声音」→ 本地生成 `.m4a`，用 QuickTime / `afinfo` 验证时长约 60 秒可正常播放。
   - **导出文字稿（真实 Key）**：若 Mac 机有用户的 DeepSeek Key，用一段 ≥30 秒有人说话与 ≥10 秒纯静音间隔的录音测试：确认静音段未触发 400/413，返回文字顺序正确、`.txt` 落在视频同目录、未重名覆盖；Key 确实存入 Keychain 而非明文文件。（若用户不在场或 Key 不在 Mac 上，如实标「真实 Key 转写未测」，不得伪造通过。）
   - **已有视频转文字稿**入口能打开同一卡片。
   - **问题反馈**复制预览文本中无 Key 明文、含测试 `sk-1234567890abcdef` 时被替换为 `sk-***`。
   - **CLI 回归**：`doctor --json`、`windows list --json`、`table-shot`、截图 `capture` 不回归；`record --duration-minutes 2` 不再报 `notImplemented`（可用短时长真跑验证后再停）。
3. **打包与 GitHub Release**：
   - 生成 `SnapFlow-0.3.0-beta.8.dmg` 与 `SnapFlow-0.3.0-beta.8.dmg.sha256`（SHA256 文件内容为 `<64位hex>  SnapFlow-0.3.0-beta.8.dmg`，换行注意 LF）。
   - 发布 GitHub **Prerelease** tag `v0.3.0-beta.8`（`draft=false`、`prerelease=true`，**不要抢 Latest**，上传 DMG 与 `.dmg.sha256` 两个附件，不删历史 Release）。
   - 用无认证 `curl` 下载 Release 的 DMG 核对 SHA256 与本地完全一致（走本机可用代理若直连超时）。
   - 代码 commit 并 push 到分支（按用户现场指定分支，默认 `feature/capture-upgrade`，推送走可用的 token/SSH 与代理，不写死 token 进 git config）。**不修改 Windows 代码。**
4. **交付报告**：列出 DMG 文件名、大小（字节与 MB）、SHA256、GitHub Release URL、commit SHA、真机测试证据与未验证项，并提醒用户回 Windows 会话转告一句：「Mac beta.8 已发布，同步到官网」，Windows 侧会把新 DMG 上传到阿里云官网 `https://snapflow.superalpha.com.cn/` 并做公网全量验收（旧 beta.7 保留作回滚）。
