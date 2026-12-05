# SnapFlow Agent Interface 设计

## 目标

让 Agent 不依赖鼠标坐标模拟，也能完成权限检查、发现窗口、截图、OCR、按指令编辑和交付。人类继续使用现有菜单栏、Quick Access 和编辑器。

## 当前问题

- 已有 `--capture-*` 是诊断入口，不是稳定、可组合的公开 CLI。
- 自定义选择层偏视觉坐标，键盘和辅助功能信息不足。
- 没有给 Agent 的安全流程和稳定机器输出。

## 正式命令面

- `snapflow doctor --json`：只读报告版本、系统、芯片、屏幕录制与辅助功能状态；不请求权限、不访问网络。
- `snapflow windows list --json`：返回可截取窗口的 ID、应用、标题和顶部原点逻辑坐标。
- `snapflow capture --mode fullscreen|window|area ... --output <path> --json`：窗口使用 `--window-id`；区域使用 `--display <CGDirectDisplayID>` 与 `--rect x,y,w,h`。不提供交互式默认框选，交互框选仍走 App。
- `snapflow ocr <image> --json`：本机识别并返回文本，不修改剪贴板。
- `snapflow edit <image|snapflow> --operations <json> --output <png|jpg> --json`：应用样式与标注操作；原始文件不被修改。
- `snapflow history --json`：只读列出本机历史。
- `snapflow --help`、`snapflow --version`；`--json` 可放在命令前后。
- `--dry-run` 验证并输出执行计划，不截图、不写文件；默认拒绝覆盖，只有 `--overwrite` 才允许替换。

## 数据契约

- 成功：`{"ok":true,"command":"...","result":{...}}`。
- 错误：`{"ok":false,"error":{"code":"...","message":"..."}}`。
- 图像输出包含绝对路径、像素宽高、字节数和 SHA256。
- 操作文件坐标为 **图像像素、顶部原点**；转换到编辑器底部原点时集中处理。
- 操作类型：arrow、rectangle、ellipse、text、counter、highlighter、pencil、pixelate、crop。
- 可选样式：background、padding、cornerRadius、shadow。
- 操作按数组顺序执行；裁切会改变后续操作的当前图像坐标空间。
- 退出码：0 成功；2 参数/输入；3 权限；4 对象不存在；5 捕获/编码；6 输出已存在；7 OCR 无文字。

## 安全与边界

- CLI 不自动弹权限框；权限缺失返回 `PERMISSION_REQUIRED`，由用户决定是否到 App 授权。
- 默认不上传、不修改剪贴板、不删除、不发消息、不覆盖。
- Agent 只在用户明确要求的任务里截图；不做后台监控。
- 不通过 CLI 假装建立超出 macOS 权限的安全边界。
- 不实现 MCP；出现多个客户端的真实接入需求后再包装 CLI。
- 不在全局 PATH 安装或修改用户其他目录；仓库内 `bin/snapflow` 可从任意当前目录调用。

## 可访问性

- 区域选择：空格创建选区、方向键移动、`+`/`-` 调整、Enter 确认、Esc 取消；提供可读标签。
- 窗口选择：Tab/Shift-Tab 切换、Enter 截取、Esc 取消；读出当前应用和标题。
- 标注画布：提供工具说明、选中对象摘要、标注对象列表和方向键移动。

## 验收

- 从项目目录之外调用 `bin/snapflow`，doctor、help、history、windows list 均返回可解析 JSON。
- 真实窗口 ID 截图、指定区域截图、OCR、JSON 编辑和导出全链路通过。
- 缺参数、无效矩形、错误 ID、输出已存在、无文字分别返回对应错误码，且不覆盖原文件。
- 键盘不借助鼠标完成区域选择与窗口选择。
- Agent Skill 通过官方 quick_validate，并包含三个可复制示例。

## 发布纪律

本次只在本地工作树实现和验证，不自动 commit、push、修改 Release 或代发群消息。
