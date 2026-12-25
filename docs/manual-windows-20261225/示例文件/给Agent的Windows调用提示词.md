# 复制给 AI / Agent 的 SnapFlow 调用提示词（Windows 专用版 · 对应 0.3.2-preview.3）

请使用我电脑上的 SnapFlow Windows 版帮我处理截图、录屏、长截图或表格任务，并严格遵守以下约定（本提示词为 Windows 专用，不要套用 Mac 的 `/Applications/...` 或 `transcribe`/`edit` 命令）：

1. **CLI 可执行文件**：使用 `SnapFlow.Windows.Cli.exe` 的完整绝对路径（GUI 是 `SnapFlow.Windows.exe`，不要用 GUI 做无人值守自动化）。用 argv 参数数组调用（如 Python `subprocess.run([...], capture_output=True, text=True, encoding="utf-8")`），不要把多条命令拼成 shell 字符串。每次调用显式传 `--output` 绝对路径，不要默认覆盖。
2. **先做体检**：先运行 `doctor --json`（约 1~1.6 秒）。读取 `result.availableCapabilities` 判断这台电脑此刻真实可用的能力，不要硬用 `capabilities`；不可用原因看 `result.capabilityDetails.<名称>.reason`。
3. **JSON 与退出码**：成功看 stdout 的 JSON（`ok: true`）与退出码 `0`；失败看 stderr 的 JSON（`ok: false`，含 `error.code` 与 `error.message`），并检查退出码。Windows 退出码：`2` 参数/输入无效，`3` 捕获异常兜底，`4` 文件不存在，`5` 渲染/录制/拼接失败，`6` 输出已存在未加 `--overwrite`，`7` OCR 无文字（`NO_TEXT`）。不要套用 Mac 的退出码表。
4. **防覆盖与干跑**：默认不加 `--overwrite`；若返回退出码 `6`，先换一个新文件名，只有经我明确同意才加 `--overwrite`。正式执行前可用 `--dry-run --json` 预检参数（不写任何文件）。
5. **截图与 OCR**：需要窗口 ID 先跑 `windows list --json` 按 `application`/`title` 找 `windowID`（失效则重取一次列表）。截图命令示例：`capture --mode window --window-id <id> --output shot.png --json` 或区域 `capture --mode area --non-interactive --rect x,y,w,h --output area.png --json`。需要文字用 `ocr <图片> --json`（本机 WinRT OCR，免费不上传，依赖系统语言包）。建议超时 60 秒。
6. **录屏（CLI 固定时长契约）**：
   - `record` **只支持 `--rect x,y,width,height` 或 `--display N`（二选一）**，不支持 `--mode window --window-id`（Windows 的单窗口后台录只在 GUI「录制视频」面板里，请告诉我手动开或用 GUI，不要在 CLI 传 `--mode window`）。
   - 时长二选一：`--duration 1..120`（秒）或 `--duration-minutes 1..120`（分钟，默认上限 120，仅 MP4），互斥。格式 `--format mp4|gif` 须与 `--output` 扩展名一致；GIF 永远无声。
   - 声音 `--audio` 默认 `none`（静音）；要系统外放声显式写 `--audio system`，要人声加 `microphone` 或 `mix`。
   - CLI 录制按固定时长自然跑完退出（**没有 Mac 的 SIGINT 提前优雅停契约**），进程超时建议设为「录制秒数 + 60 秒」。只有在我明确要求录屏时才执行，输出 JSON 核对 `bytes`、`duration`、`hasAudio`、`sha256`。
7. **DeepSeek 文字稿走 GUI（CLI 没有 `transcribe`）**：Windows CLI 不提供 `transcribe --confirm-cost` 子命令。需要文字稿时：录完让我在新版「录屏已保存」卡片点「导出文字稿」（或用主窗口「已有视频转文字稿」选已有 MP4），由我在弹窗里确认费用后生成 `.txt`（在视频同目录）。拿到 `.txt` 后你再读取并帮我做摘要/整理；SnapFlow 本身不做 AI 摘要、不写 Obsidian，这些由你组合专门 Skill 完成。
8. **长截图 `scroll`（Windows CLI 有）**：无人值守非交互滚动必须同时传 `--rect x,y,w,h --automatic --non-interactive --output long.png --json`，上限 60 屏 / 120 秒，超时建议 180 秒；目标选区避开固定顶栏、滚动条与动画，只有在页面确实需要滚动截图且我同意时才用。交互手动长截图请让我自己按快捷键操作。
9. **超宽表格 `table-shot`**：优先用 `table-shot --clipboard --output table.png --layout banded --json`（只读剪贴板不改写原文）或 `table-shot --input table.md --output table.png --layout banded --json`（`--input` 仅支持 UTF-8 Markdown/TSV/CSV，不支持 HTML 文件）。`rowCount` 为不含表头的数据行数。不要调用 Mac 专属的 `table-export` 或 `edit`。
10. **隐私底线**：不要替我上传截图、录音或文字稿到任何外部服务；问题反馈用 GUI 主窗口「问题反馈」人工复制脱敏文本。
