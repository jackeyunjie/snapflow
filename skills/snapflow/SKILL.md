---
name: snapflow
description: Use when a user asks to capture the Mac screen or a specific window with SnapFlow, record a time-bounded MP4/GIF, perform local OCR, export a public Feishu table with attachments, apply deterministic annotations, edit a .snapflow project, or render clipboard/Markdown/CSV tables into banded or full-width table images through the repository CLI.
---

# SnapFlow

## 核心约定

使用仓库内的 `bin/snapflow`，不要依赖鼠标坐标模拟。它复用 SnapFlow 的真实截图、Vision OCR 和渲染引擎，不需要 MCP。普通截图、录屏、OCR 和 `table-shot` 不需要网络；`table-export` 只在用户明确要求时访问给定公开飞书链接。

把下面的路径替换为实际仓库位置，只设置一次：

```bash
SNAPFLOW="/absolute/path/to/snapflow/bin/snapflow"
```

入口或 App 不存在，或 Sources/Resources/Package.swift/scripts/build-app.sh 比 App 可执行文件新时才会先构建；普通 CLI 调用不会因 git 工作树有修改而重复构建或重签。构建日志写 stderr，不污染 JSON stdout。不要修改全局 PATH。若本机 ad-hoc 包重建后权限失败，请到系统设置重新绑定当前 `dist/SnapFlow.app`，不要依赖反复重建或绕过授权。

## 工作顺序

1. 执行 `"$SNAPFLOW" doctor --json`。检查 `screenRecordingGranted`；为 `false` 时停止截图，请用户打开 SnapFlow 完成授权，不要循环重试或自动打开系统设置。
2. 需要窗口截图时执行 `"$SNAPFLOW" windows list --json`，根据用户指定的应用和标题选择 `windowID`（如要截微信，可直接在 `items` 里找 `application` 为 `微信` 或 `WeChat`、`title` 为 `微信` 的主窗口项）。`windows list` 会列出**其他桌面空间（Space）或被遮挡**的真实主窗口；`capture --mode window --window-id <id>` 会**自动激活对应 App、切到该窗口所在桌面并置前稳定后抓取完整窗口**，因此你可以直接完成跨桌面窗口截图，无需请用户先手动切换窗口。`windowID` 可能过期，失败时重新读列表重试一次，不要写死旧 ID。
3. 在用户明确要求的范围内截图。输出到新文件，先查看返回的绝对路径、像素尺寸和 SHA256。
4. 用图片读取工具查看结果，再按需执行本机 OCR 或 JSON 编辑。坐标使用图像像素、顶部原点；操作按数组顺序执行，裁切会影响后续坐标空间。
5. 返回输出路径、尺寸和校验值；敏感内容只在当前用户任务中处理。

成功 JSON 写 stdout；错误 JSON 写 stderr。始终检查退出码：2 输入，3 权限，4 对象不存在，5 捕获/编码，6 输出已存在，7 OCR 无文字。完整参数以 `"$SNAPFLOW" --help` 为准。

## 安全边界

只在当前用户任务中截图，不做后台监控。只有用户明确要求录屏时才执行 `record`，必须给出 1–120 秒的固定时长；只有明确要求分钟录制时才使用 `--duration-minutes`，不得启动无限录制或后台定时录制。超过 1 分钟的实验验收必须得到用户明确同意，并加 `--allow-experimental-duration`；当前仅允许 30 分钟验收，结果带 `experimental:true`，不得把它当作已开放的长录制能力，60/120 分钟会被拒绝。CLI 默认 `--audio none`，GIF 永远无声；只有用户明确选择时才使用 `system`、`microphone` 或 `mix`，麦克风/混音需要先在 App 中授权，CLI 不弹权限框。分钟录制每 300 秒分段并写出 timeline.json，取消不发布完整文件，部分结果只保留在明确的 partial 目录。不上传、不删除、不发消息、从不写剪贴板；仅 `table-shot` 显式加 `--clipboard` 时只读剪贴板表格，其余命令不读剪贴板。默认不覆盖文件；只有用户明确允许时才添加 `--overwrite`。需要确认参数或输出路径时使用 `--dry-run`。历史路径也可能敏感，只在用户要求时调用 `history --json`。

长截图（滚动截图）只能由用户在 App 界面明确启动：`⌃⌥1` 框选后点击工具条「长截图」（快捷键 `L`），或菜单“滚动截图…”。`0.3.0-beta.6` 起在 App 内提供「自动滚动 / 手动滚动」两种模式并可随时在悬浮条上互切：自动模式自动滚拼并在到底后自动完成、弹 Quick Access；手动模式由用户滚鼠标滚轮、程序自动重叠拼接并在用户点完成后弹出结果。未授予辅助功能权限时不能自动滚动，可用手动模式。CLI 不向 Agent 提供滚动命令；不要替用户开启或触发自动滚动，也不要调用内部诊断参数（如 `--scroll-capture-run`、`--scroll-sample`）去驱动屏幕滚动。

`table-export` 首版只接受 `https://my.feishu.cn/share/base/view/<shareToken>` 公开链接。它使用独立非持久 WebKit 会话，不读取已有浏览器 Cookie，不输出隐藏字段或附件解密参数。输出必须是全新目录，不支持 `--overwrite`；任一记录或附件失败都不发布目录。不要把该连接器说成通用网页或私有文档导出。

## 六个示例

### 1. 发现窗口并截图

```bash
"$SNAPFLOW" doctor --json
"$SNAPFLOW" windows list --json
WINDOW_ID=12345  # 替换为列表中用户指定窗口的实际 ID
"$SNAPFLOW" capture --mode window --window-id "$WINDOW_ID" --output "$PWD/snapflow-window.png" --json
```

也可使用 `capture --mode fullscreen`，或 `capture --mode area --display <实际显示器ID> --rect <x,y,w,h>`；区域截图使用逻辑点、顶部原点。

### 2. 本机 OCR

```bash
"$SNAPFLOW" ocr "$PWD/snapflow-window.png" --json
```

检查 `result.text`。无文字返回退出码 7，不要把它当作成功或反复识别。小图会在本机有限次尝试放大、对比度增强与字面识别；成功时查看 `attempts` 和 `selectedStrategy`，无文字时查看 `error.attempts`、`error.originalWidth`、`error.originalHeight` 和完整处理建议。若仍失败，扩大选区以包含完整文字及少量边缘，不要猜测文字；emoji、模糊和装饰字体可能无法完整识别。Vision 引擎异常与真正的空图分开报告。

### 3. 固定时长录制 MP4 或 GIF

仅在用户明确要求录屏后执行。先确认权限与计划，再启动一次有明确终点的录制：

```bash
"$SNAPFLOW" doctor --json
"$SNAPFLOW" record --mode fullscreen --display 5 --duration 5 --fps 8 --width 640 --output "$PWD/snapflow-demo.gif" --dry-run --json
"$SNAPFLOW" record --mode fullscreen --display 5 --duration 5 --fps 8 --width 640 --output "$PWD/snapflow-demo.gif" --json
"$SNAPFLOW" record --mode fullscreen --duration 5 --audio system --output "$PWD/snapflow-system.mp4" --json
"$SNAPFLOW" record --mode fullscreen --duration-minutes 1 --audio none --output "$PWD/snapflow-minute.mp4" --json
```

把 `--display` 替换为 `doctor.result.displays` 中的实际显示器 ID，`.gif` 可改为 `.mp4`。`--duration` 为 1–120 秒，`--fps` 为 1–30，`--width`/`--max-width` 为 160–1920。CLI 不传 `--audio` 即静音，GIF 仍无声。分钟录制会生成 MP4 与同名 `timeline.json`；MP4 使用紧凑采集内容时间轴，`timeBasis` 为 `capture`，真实段边界由 `firstSamplePTS`、`lastSampleEndPTS` 和 `gapBefore` 表达。若 timeline 的 `partial` 为 true 或返回 `PARTIAL_OUTPUT`，只能读取错误 envelope 顶层 `result.artifacts` 明确列出的分段（旧候选也可读 `error.result.artifacts`），不能声称完整录制成功。`audioFrameCount` 和 `droppedAudioFrames` 是 PCM 样本帧数，不是 AAC packet 数。检查返回的 `format`、`duration`、`frameCount`、`droppedFrames`、`pixelWidth`、`pixelHeight`、`bytes`、`audioMode`、`audioFrameCount`、`droppedAudioFrames` 与 `sha256`，不要仅根据进程退出就假定媒体有效。不要在命令末尾加 `&` 让它后台运行。

### 4. 确定性地编辑图像

```bash
set -euo pipefail
set -o noclobber
cat > "$PWD/snapflow-operations.json" <<'JSON'
{
  "style": {"background": "paper", "padding": 24, "cornerRadius": 12, "shadow": 0.3},
  "operations": [
    {"type": "text", "at": [60, 70], "text": "重点\n第二行", "fontSize": 28, "textWidth": 240, "fontName": "Monospaced", "bold": false, "color": "#E5484D"},
    {"type": "arrow", "from": [70, 120], "to": [280, 240], "lineWidth": 5},
    {"type": "pixelate", "rect": [40, 300, 240, 80]}
  ]
}
JSON
"$SNAPFLOW" edit "$PWD/snapflow-window.png" --operations "$PWD/snapflow-operations.json" --output "$PWD/snapflow-edited.png" --dry-run --json
"$SNAPFLOW" edit "$PWD/snapflow-window.png" --operations "$PWD/snapflow-operations.json" --output "$PWD/snapflow-edited.png" --json
```

按返回的图像尺寸调整坐标。支持 arrow、rectangle、ellipse、text、counter、highlighter、pencil、pixelate、crop；也可输入 `.snapflow` 项目。原文件不被修改。

### 5. 导出飞书公开整表

先 dry-run，再执行一次真实导出。输出目录必须不存在，不要复用已有目录：

```bash
EXPORT_URL="https://my.feishu.cn/share/base/view/<shareToken>"
EXPORT_DIR="$PWD/feishu-table"
"$SNAPFLOW" table-export "$EXPORT_URL" --output "$EXPORT_DIR" --dry-run --json
"$SNAPFLOW" table-export "$EXPORT_URL" --output "$EXPORT_DIR" --json
```

检查结果中的 `rowCount`、`columnCount`、`attachmentCount`、PNG 尺寸和文件 SHA256。解析 `table.json` 核对原始记录、可见列、链接及附件相对路径；回读 `table.csv`，并用图片工具目验 `table.png` 的首尾行、最右列和附件。任一数量不符或附件无法解码都不要称为完成。`attachments/` 包含解密后的原始图片，`table.json` 不包含密钥或 nonce。

### 6. 剪贴板或表格文本生成分带图（table-shot）

把剪贴板里复制好的表格（网页/飞书/Excel 的 HTML 表格、Markdown 管道表、TSV、CSV）渲染成图片。不需要屏幕录制权限，不会写入剪贴板：

```bash
"$SNAPFLOW" table-shot --clipboard --layout banded --output "$PWD/clip-table.png" --dry-run --json
"$SNAPFLOW" table-shot --clipboard --layout banded --output "$PWD/clip-table.png" --json
"$SNAPFLOW" table-shot --input "$PWD/table.md" --layout both --band-width 1160 --output "$PWD/table.png" --json
```

`--clipboard` 与 `--input` 必须二选一。`--layout` 可选 `banded`（默认，横向按 `--band-width` 分带并重复首列锚点）、`full`（单张整宽原图）或 `both`（同时生成 `<前缀>-banded.png` 和 `<前缀>-full.png`）。`--band-width` 为 560–2400 整数，默认 1160。表格限制为 2–100 列、至少 1 行非空数据（超过 5000 行截断）。剪贴板或文件无表格时返回退出码 2 `INVALID_INPUT`；输入文件不存在返回 4 `NOT_FOUND`；输出已存在返回 6 `OUTPUT_EXISTS`（只有用户明确允许才加 `--overwrite`）。生成后用图片读取工具查看返回的 `outputs[].path` 与尺寸。

## 常见问题

- `OUTPUT_EXISTS`：选择新路径；不要为绕过保护而自动添加 `--overwrite`。
- `PERMISSION_REQUIRED`：交由用户授权，不在 CLI 中弹窗。
- `NOT_FOUND`：重新执行 `windows list --json`，旧窗口 ID 不再可信。
- `INVALID_INPUT`：修正参数、坐标或 JSON，不要关闭边界校验。
