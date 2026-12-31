---
name: snapflow
description: Use when a user asks to capture the Mac screen or a specific window with SnapFlow, record fullscreen or background single-window MP4 (time-bounded or graceful SIGINT stop-and-save), transcribe an MP4 to a plain-text .txt via DeepSeek ASR with upfront cost dry-run and --confirm-cost gate, perform local OCR, export a public Feishu table with attachments, apply deterministic annotations, edit a .snapflow project, or render clipboard/Markdown/CSV tables into banded or full-width table images through the repository CLI.
---

# SnapFlow

## 核心约定

使用仓库内的 `bin/snapflow`（或 `/Applications/SnapFlow.app/Contents/MacOS/SnapFlow`），不要依赖鼠标坐标模拟。它复用 SnapFlow 的截图、Vision OCR、ScreenCaptureKit 录制、AVFoundation 导出和渲染引擎，不需要 MCP。

**能力边界（重要）**：SnapFlow 只提供原子能力（截图、录屏、转文字稿、OCR、表格出图、确定性编辑、公开飞书表导出）。它**不**解析视频号链接、**不**自动总结成 Skill、**不**写 Obsidian、**不**做 AI 摘要或后台自动转写。上层编排（例如「视频号链接 → 出文字版 Skill」）由 Agent 组合外部专用 Skill 完成：
- 视频号/公开链接或本地视频：优先用 `read-wechat-channel-video` 获取源视频（能拿到源文件就不要录屏），再把本地 `.mp4` 交给 `snapflow transcribe` 出 `.txt`；拿不到源只能在线播放时，才用 `snapflow record --mode window` 自动后台录屏兜底。
- 把得到的 `.txt` 交给 `cangjie-skill` 等专门蒸馏 Skill 提炼成文字版 Skill。整个过程无需用户手动录屏、手动点停止或手动导出。

把下面的路径替换为实际位置，只设置一次：

```bash
SNAPFLOW="/absolute/path/to/snapflow/bin/snapflow"
# 或用已安装的 App（避免源码改动触发重新构建）：
# SNAPFLOW="/Applications/SnapFlow.app/Contents/MacOS/SnapFlow"
```

入口或 App 不存在，或 Sources/Resources/Package.swift/scripts/build-app.sh 比 App 可执行文件新时才会先构建；普通 CLI 调用不会因 git 工作树有修改而重复构建或重签。构建日志写 stderr，不污染 JSON stdout。不要修改全局 PATH。

## 工作顺序

1. 执行 `"$SNAPFLOW" doctor --json`。检查 `screenRecordingGranted`；为 `false` 时停止截图/录屏，请用户打开 SnapFlow 完成授权，不要循环重试或自动打开系统设置。
2. 需要窗口截图或单窗口录屏时执行 `"$SNAPFLOW" windows list --json`，根据用户指定的应用和标题选择 `windowID`（例如微信找 `application` 为 `微信` 或 `WeChat`、`title` 为 `微信` 的主窗口项）。`windowID` 可能过期，失败时重新读列表重试一次，不要写死旧 ID。
3. 在用户明确要求的范围内执行原子命令。默认输出到新文件，先查看返回的绝对路径、尺寸/时长和 SHA256。
4. 用图片读取工具查看截图结果；对 `.mp4` 用 `transcribe` 拿 `.txt` 后读取文本，不要逐帧把大量视频图塞进上下文。需要画面信息时只按需少量抽帧（优先本机 `ocr`）。
5. 返回输出路径与关键指标；敏感内容只在当前用户任务中处理。

成功 JSON 写 stdout；错误 JSON 写 stderr。始终检查退出码：2 输入/参数/缺 Key，3 权限，4 对象不存在或取消，5 捕获/编码/转写全部失败，6 输出已存在，7 OCR 无文字。完整参数以 `"$SNAPFLOW" --help` 为准。

## 安全边界与计费门禁

- **CLI 与 GUI 剪贴板行为严格隔离**：下述「不写剪贴板」只约束 CLI 与 Agent 自动化命令；自公开内测版 `0.3.0-beta.9`（build 14）起，**GUI** 区域/全屏/窗口截图默认直接纯图复制进剪贴板（不混文件 URL）并还原原前台 App 焦点、不弹卡片，框选按 `T` 或点「提取文字」走本机 Vision 离线 OCR 把纯文本复制进剪贴板（无字保底复制原图、不弹错），原地标注支持快捷键 `R` 方框、`O`/`E` 圆圈、`M` 马赛克、`A` 箭头、`P` 画笔、`Space` 原地画方框（上方 8 色圆点换色，`Enter`/`✓` 带标注合成复制，`⌫` 撤销），点「精修」才进编辑器。用户若在电脑上让你帮他截图后直接粘贴，提醒他直接用 GUI 快捷键 `⌃⌥S`（或兼容键 `⌃⌥1`）框选按 Return/双击/点「✓ 完成复制」即可。GUI 录制面板另有默认关闭的「播完自动停 → 定时自动停」可选开关（按设定秒数自动停止保存，无 CLI 参数；Agent 自动录屏请继续用 CLI `record --duration` / `--duration-minutes` 或 SIGINT/SIGTERM 优雅停止）。
- 截图、普通录屏、`ocr`、`edit`、`table-shot` 等 **CLI 命令** 全程本地、不联网、不写剪贴板（仅 `table-shot` 显式加 `--clipboard` 时只读剪贴板表格）。`table-export` 只在用户明确要求时访问给定公开飞书链接。
- **CLI 永不自动上传音频**：`transcribe` 不加 `--confirm-cost`（或加 `--dry-run`）时只返回时长、100 秒分段数和按 0.78 元/小时估算的预算 JSON（`dryRun:true, networkUsed:false`），**零网络、零扣费**。只有用户明确同意预算、且你在命令里显式加 `--confirm-cost` 时，才会把非静音 16kHz 单声道 WAV 段上传到 DeepSeek 官方 `https://api.deepseek.com/v1/tools/asr`。
- DeepSeek Key 读取顺序：优先读可选环境变量 `SNAPFLOW_DEEPSEEK_API_KEY`（供 Agent/脚本/CI 显式注入、不落盘，也不写进任何日志或报错文本），未设置时读 SnapFlow GUI「语音转写设置…」写入 macOS 钥匙串的条目（服务名 `SnapFlow.DeepSeek`，由 App 自身创建、同签名主体读取免密）。CLI 不写 Key、不弹 Key 输入框；不要改用 `security` 命令往 `SnapFlow.DeepSeek` 塞外部创建的条目（跨主体 ACL 会触发系统密码框）。未配 Key 时 `transcribe --confirm-cost` 返回退出码 2 `INVALID_INPUT` 且不联网。
- 只有用户明确要求录屏时才执行 `record`：`--duration` 为 1–120 秒，`--duration-minutes` 为 **1–120 分钟**（直接可用，无需 `--allow-experimental-duration`），两者互斥，`--duration-minutes` 只支持 MP4。`record --mode window` 只支持 MP4。不要为逃避时长参数而循环重启短录制拼接。
- **Agent 无人值守自动录制**：`record --mode window --window-id <id>` 在后台直接采集该窗口，**不激活目标 App、不切桌面、不抢用户焦点**，被其他窗口遮挡也只录该窗口（目标窗口被最小化会停画面，需提醒用户别最小化）。CLI `record` 收到 `SIGINT`/`SIGTERM` 时会**优雅停止并保存已录成品 MP4**（退出码 0，JSON `partial:false`、`stoppedEarly:true` 表示信号提前结束），而不是丢弃文件。因此 Agent 可以给一个充足的最长时长上限（如 `--duration-minutes 120`），自己监测播放结束后向录制进程发 `SIGINT` 收尾，全程不需要用户点停止。
- `record` 默认 `--audio none`（静音）；要录扬声器声音必须显式加 `--audio system`（`system` 是系统全局输出声音；`microphone` / `mix` 需要先在 App 中授权麦克风，CLI 不弹权限框）。GIF 永远无声。
- CLI 默认不覆盖文件；只有用户明确允许时才添加 `--overwrite`。需要确认参数或输出路径时使用 `--dry-run`。历史路径可能敏感，只在用户要求时调用 `history --json`。不要调用内部诊断参数（如 `--scroll-capture-run`、`--occlusion-record-smoke`、`--fixture-window`、`--ui-session-e2e-smoke`）驱动用户屏幕或窗口。

长截图（滚动截图）只能由用户在 App 界面明确启动：`⌃⌥1` 框选后点击工具条「长截图」（快捷键 `L`），或菜单“滚动截图…”，在 App 内提供「自动滚动 / 手动滚动」两种模式并可随时互切。CLI 不向 Agent 提供滚动截图命令。

`table-export` 首版只接受 `https://my.feishu.cn/share/base/view/<shareToken>` 公开链接。它使用独立非持久 WebKit 会话，不读取已有浏览器 Cookie，不输出隐藏字段或附件解密参数。输出必须是全新目录，不支持 `--overwrite`；任一记录或附件失败都不发布目录。

## 常用原子调用示例

### 1. 发现窗口并截图 / 后台录制单窗口

```bash
"$SNAPFLOW" doctor --json
"$SNAPFLOW" windows list --json
WINDOW_ID=12345  # 替换为用户指定窗口的实际 windowID
"$SNAPFLOW" capture --mode window --window-id "$WINDOW_ID" --output "$PWD/snapflow-window.png" --json

# 后台静默录该窗口 5 分钟（不抢焦点、遮挡也干净；提前发 SIGINT 可优雅提前保存）
"$SNAPFLOW" record --mode window --window-id "$WINDOW_ID" --duration-minutes 5 --audio system --output "$PWD/meeting.mp4" --json

# 或给长上限，由 Agent 在视频播完时主动结束并保存：
# 先以 Popen 启动 "$SNAPFLOW" record --mode window --window-id "$WINDOW_ID" --duration-minutes 120 --audio system --output "$PWD/long.mp4" --json
# 播放结束后对进程发送 SIGINT（signal.SIGINT），等待退出码 0 并解析 stdout JSON 的 result.path 与 result.duration
```

单窗口与整屏 MP4 为 H.264 + AAC 48 kHz 双声道。单窗口 `system` 音频录制的是系统全局输出声音（与窗口画面分离的两路原生流采集，互不影响遮挡关系）。分钟录制每 300 秒分段并原生合流，`--duration-minutes` 会生成同名 `timeline.json`（紧凑采集内容时间轴，`timeBasis` 为 `capture`）。`--duration` 秒级输出不会生成 timeline。检查返回的 `format`、`duration`、`audioDuration`、`frameCount`、`droppedFrames`、`pixelWidth`、`pixelHeight`、`bytes`、`hasAudio`、`droppedAudioFrames` 与 `sha256`。不要在命令末尾加 `&` 让它脱离你的进程管理失控运行。

### 2. 把 MP4 转成纯文字稿（先预算、确认后执行）

```bash
# 第一步：只取预算（零网络零扣费），把 estimatedYuan / costText 报给用户确认
"$SNAPFLOW" transcribe "$PWD/meeting.mp4" --json

# 第二步：用户同意预算后才加 --confirm-cost 执行
"$SNAPFLOW" transcribe "$PWD/meeting.mp4" --confirm-cost --json
```

- 输出 `.txt`：UTF-8 无 BOM，默认保存在视频同一文件夹，命名 `<视频名>-文字稿.txt`（重名自动 `-文字稿-2.txt` 递增不覆盖）；也可传 `--output new-name.txt`（已存在需 `--overwrite`）。
- 契约细节：本地 `AVAssetReader` + `AVAudioConverter` 提取 16 kHz 单声道 16 位 PCM WAV（不依赖 ffmpeg），每 100 秒一段（≤120 秒，远低于 8 MiB 上限）；`peak < 250` 的静音段在本地免费跳过不上传；HTTP `POST https://api.deepseek.com/v1/tools/asr`，multipart 只含 `file` 字段（`Content-Type: audio/wav`），**不传 `model`**；并发上限 3，单段超时 150 秒；`429/503/504/408` 与网络/超时异常按 `{2,5,10}` 秒退避最多重试 3 次。
- 断点与幂等重试：断点 marker 存在 `~/Library/Application Support/SnapFlow/Transcriptions/<hash>/`（`result-00000.txt` / `failure-00000.txt`）。重跑相同命令时，`reusedFromCacheSegments` 段读本地 marker **不重传不重复扣费**，只补传未完成段。
- 结果判读：看 `txtPath`、确认文件存在；检查 `partial` 与 `failedSegments`（若有失败段，`.txt` 中对应位置写有 `[第 N 段识别失败：<原因>]`，可再次执行同命令补传后另存新文件）；`skippedSilentSegments` 是本次本地跳过的静音段数。若返回退出码 5 且提示所有段失败，说明没有生成可用文字稿，根据错误信息（如余额不足或 Key 失效）处理后再重试，不要伪造成功。
- 默认错误提示：`401/403` 提示 Key 无效（让用户在 App「语音转写设置」更新）、`402` 或 `Insufficient Balance` 提示余额不足需充值、`413` 切片超限、`400` 音频格式不符。所有错误均不含 Key 明文。

### 3. 本机 OCR

```bash
"$SNAPFLOW" ocr "$PWD/snapflow-window.png" --json
```

检查 `result.text`（已统一经过 `cleanOCRText` 清洗汉字/中文标点间多余空格，保留英文空格与换行）。无文字返回退出码 7，不要当作成功或反复识别。全程本机 Vision 识别、零费用零上传、不写剪贴板。小图放大尝试详情见 `attempts` 与 `selectedStrategy`。

### 4. 确定性地编辑图像

支持通过 `--operations` 的 JSON 文件做确定性编辑（arrow、rectangle、ellipse、text、counter、highlighter、pencil、pixelate、crop 与样式），支持 `.snapflow` 项目；原文件不被修改：

```bash
"$SNAPFLOW" edit "$PWD/snapflow-window.png" --operations "$PWD/ops.json" --output "$PWD/edited.png" --json
```

### 5. 导出飞书公开整表

```bash
"$SNAPFLOW" table-export "https://my.feishu.cn/share/base/view/<shareToken>" --output "$PWD/feishu-table" --dry-run --json
"$SNAPFLOW" table-export "https://my.feishu.cn/share/base/view/<shareToken>" --output "$PWD/feishu-table" --json
```

检查结果中的 `rowCount`、`columnCount`、`attachmentCount`、PNG 尺寸和 SHA256。输出目录必须全新且不存在；任一失败都不发布目录。

### 6. 剪贴板或表格文本生成分带图（table-shot）

```bash
"$SNAPFLOW" table-shot --clipboard --layout banded --output "$PWD/clip-table.png" --dry-run --json
"$SNAPFLOW" table-shot --input "$PWD/table.md" --layout both --band-width 1160 --output "$PWD/table.png" --json
```

`--clipboard` 与 `--input` 必须二选一（`--input` 支持 Markdown / TSV / CSV，不支持 HTML 文件）。`--layout` 可选 `banded`（默认）、`full`、`both`；`--band-width` 为 560–2400 整数，默认 1160。无表格时返回退出码 2 `INVALID_INPUT`，输出已存在返回 6 `OUTPUT_EXISTS`。

## 常见问题

- `OUTPUT_EXISTS`：换新路径；不要为绕过保护自动加 `--overwrite`。
- `PERMISSION_REQUIRED`：交由用户在 App 中授权，不在 CLI 中弹窗。
- `NOT_FOUND`（含窗口不可用）：重新执行 `windows list --json`。
- `INVALID_INPUT`：修正参数；`transcribe` 报 Key 未配置时请用户在 App「语音转写设置…」保存 Key 后重试。
- GUI 用户默认入口：菜单栏「录制视频…」或欢迎页「录制视频 MP4」（快捷键 `⌃⌥R` 打开面板 / 录制中停止并保存）；GUI 录完卡片每次点「导出文字稿」都会弹确认框（GUI 不弹 `--confirm-cost`，而是弹窗确认）。
