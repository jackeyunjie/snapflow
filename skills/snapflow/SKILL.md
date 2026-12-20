---
name: snapflow
description: Use when a user asks to capture the Mac screen or a specific window with SnapFlow, record a time-bounded MP4/GIF, perform local OCR, export a public Feishu table with attachments, apply deterministic annotations, or edit a .snapflow project through the repository CLI.
---

# SnapFlow

## 核心约定

使用仓库内的 `bin/snapflow`，不要依赖鼠标坐标模拟。它复用 SnapFlow 的真实截图、Vision OCR 和渲染引擎，不需要 MCP。普通截图、录屏和 OCR 不需要网络；`table-export` 只在用户明确要求时访问给定公开飞书链接。

把下面的路径替换为实际仓库位置，只设置一次：

```bash
SNAPFLOW="/absolute/path/to/snapflow/bin/snapflow"
```

入口不存在构建产物时会先构建；构建日志写 stderr，不污染 JSON stdout。不要修改全局 PATH。

## 工作顺序

1. 执行 `"$SNAPFLOW" doctor --json`。检查 `screenRecordingGranted`；为 `false` 时停止截图，请用户打开 SnapFlow 完成授权，不要循环重试或自动打开系统设置。
2. 需要窗口截图时执行 `"$SNAPFLOW" windows list --json`，根据用户指定的应用和标题选择 `windowID`。ID 可能过期，失败就重新读取列表，不要猜测。
3. 在用户明确要求的范围内截图。输出到新文件，先查看返回的绝对路径、像素尺寸和 SHA256。
4. 用图片读取工具查看结果，再按需执行本机 OCR 或 JSON 编辑。坐标使用图像像素、顶部原点；操作按数组顺序执行，裁切会影响后续坐标空间。
5. 返回输出路径、尺寸和校验值；敏感内容只在当前用户任务中处理。

成功 JSON 写 stdout；错误 JSON 写 stderr。始终检查退出码：2 输入，3 权限，4 对象不存在，5 捕获/编码，6 输出已存在，7 OCR 无文字。完整参数以 `"$SNAPFLOW" --help` 为准。

## 安全边界

只在当前用户任务中截图，不做后台监控。只有用户明确要求录屏时才执行 `record`，必须给出 1–120 秒的固定时长，不得启动无限录制或后台定时录制；录屏不含音频。不上传、不删除、不发消息、不修改剪贴板。默认不覆盖文件；只有用户明确允许时才添加 `--overwrite`。需要确认参数或输出路径时使用 `--dry-run`。历史路径也可能敏感，只在用户要求时调用 `history --json`。

滚动截图只能由用户在 App 菜单“滚动截图…”中明确启动。默认由用户手动滚动并点击“下一屏”；不要替用户开启自动滚动，CLI 也不提供滚动命令。

`table-export` 首版只接受 `https://my.feishu.cn/share/base/view/<shareToken>` 公开链接。它使用独立非持久 WebKit 会话，不读取已有浏览器 Cookie，不输出隐藏字段或附件解密参数。输出必须是全新目录，不支持 `--overwrite`；任一记录或附件失败都不发布目录。不要把该连接器说成通用网页或私有文档导出。

## 五个示例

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
```

把 `--display` 替换为实际显示器 ID，`.gif` 可改为 `.mp4`。`--duration` 为 1–120 秒，`--fps` 为 1–30，`--width` 为 160–1920。检查返回的 `format`、`duration`、`frameCount`、`pixelWidth`、`pixelHeight`、`bytes` 与 `sha256`，不要仅根据进程退出就假定媒体有效。不要在命令末尾加 `&` 让它后台运行。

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

## 常见问题

- `OUTPUT_EXISTS`：选择新路径；不要为绕过保护而自动添加 `--overwrite`。
- `PERMISSION_REQUIRED`：交由用户授权，不在 CLI 中弹窗。
- `NOT_FOUND`：重新执行 `windows list --json`，旧窗口 ID 不再可信。
- `INVALID_INPUT`：修正参数、坐标或 JSON，不要关闭边界校验。
