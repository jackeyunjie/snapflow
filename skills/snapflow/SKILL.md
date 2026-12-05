---
name: snapflow
description: Use when a user asks to capture the Mac screen or a specific window with SnapFlow, perform local OCR, apply deterministic annotations, or edit a .snapflow project through the repository CLI.
---

# SnapFlow

## 核心约定

使用仓库内的 `bin/snapflow`，不要依赖鼠标坐标模拟。它复用 SnapFlow 的真实截图、Vision OCR 和渲染引擎，不需要网络或 MCP。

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

只在当前用户任务中截图，不做后台监控。不上传、不删除、不发消息、不修改剪贴板。默认不覆盖文件；只有用户明确允许时才添加 `--overwrite`。需要确认参数或输出路径时使用 `--dry-run`。历史路径也可能敏感，只在用户要求时调用 `history --json`。

## 三个示例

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

检查 `result.text`。无文字返回退出码 7，不要把它当作成功或反复识别。

### 3. 确定性地编辑图像

```bash
set -euo pipefail
set -o noclobber
cat > "$PWD/snapflow-operations.json" <<'JSON'
{
  "style": {"background": "paper", "padding": 24, "cornerRadius": 12, "shadow": 0.3},
  "operations": [
    {"type": "text", "at": [60, 70], "text": "重点", "fontSize": 28, "color": "#E5484D"},
    {"type": "arrow", "from": [70, 120], "to": [280, 240], "lineWidth": 5},
    {"type": "pixelate", "rect": [40, 300, 240, 80]}
  ]
}
JSON
"$SNAPFLOW" edit "$PWD/snapflow-window.png" --operations "$PWD/snapflow-operations.json" --output "$PWD/snapflow-edited.png" --dry-run --json
"$SNAPFLOW" edit "$PWD/snapflow-window.png" --operations "$PWD/snapflow-operations.json" --output "$PWD/snapflow-edited.png" --json
```

按返回的图像尺寸调整坐标。支持 arrow、rectangle、ellipse、text、counter、highlighter、pencil、pixelate、crop；也可输入 `.snapflow` 项目。原文件不被修改。

## 常见问题

- `OUTPUT_EXISTS`：选择新路径；不要为绕过保护而自动添加 `--overwrite`。
- `PERMISSION_REQUIRED`：交由用户授权，不在 CLI 中弹窗。
- `NOT_FOUND`：重新执行 `windows list --json`，旧窗口 ID 不再可信。
- `INVALID_INPUT`：修正参数、坐标或 JSON，不要关闭边界校验。
