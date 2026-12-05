# SnapFlow Agent Interface Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 交付 Agent 可组合调用的 JSON CLI、安全 Skill 与可键盘操作的截图界面。

**Architecture:** 在现有 SwiftPM 可执行目标内新增 CLI 路由、参数/错误层和编辑操作转换层；复用 `CaptureService`、`CaptureRenderer`、`OCRService`、`CaptureStore`。正式 CLI 在 AppDelegate 创建前分流，不加载菜单栏或全局热键。

**Tech Stack:** Swift 6.3.3、SwiftPM、AppKit、ScreenCaptureKit、Vision、CryptoKit、Core Image。

**Spec:** `docs/superpowers/specs/2026-12-05-agent-interface-design.md`

## Global Constraints

- macOS 14+，零第三方依赖，不改变现有 App 默认交互。
- JSON 标准输出不得混入构建日志或非结构诊断。
- 不自动弹权限框、不覆盖、不上传、不删除、不发消息。
- 不新增独立测试脚手架；使用真实 CLI 调用、应用内诊断和 UI 键盘验收。
- 不做 MCP、不全局安装、不 commit/push、不更新公开 Release。

## Review Focus

- `--json` 下 stdout 必须是合法 JSON；失败也要可读且不泄露敏感内容。
- 区域坐标的顶部原点到编辑器底部原点必须只转换一次；真实输出尺寸核对在 Task 3。
- 重复/过期窗口 ID 和输出已存在必须安全失败；归一化与写入测试在 Task 2。
- 非有限值、过大操作文件和越界操作不能导致崩溃；Task 3 用畸形操作文件验证。
- CLI 不得启动菜单栏、注册热键或请求权限；Task 1 doctor 与 Task 2 真实调用分别确认。

---

### Task 1: CLI 路由、帮助、JSON 与 doctor

**Files:**
- Create: `Sources/SnapFlow/CLI/AgentCLI.swift`, `Sources/SnapFlow/CLI/CLIError.swift`, `Sources/SnapFlow/CLI/CLIOutput.swift`
- Modify: `Sources/SnapFlow/main.swift`

**Interfaces:**
- Produces: `AgentCLI.handles([String]) -> Bool`、`AgentCLI.run([String])`、`CLIError.code/exitCode`、`CLIOutput.success/error`。

- [ ] 在 AppDelegate 之前拦截正式命令；help/version 可独立运行。
- [ ] 实现 JSON envelope、稳定错误码和只读 doctor，不创建菜单栏或请求权限。
- [ ] 运行 `swift build`；从其他当前目录执行 doctor、help、无效命令，分别检查退出码与 JSON 可解析性。

### Task 2: 窗口发现、非交互截图与安全写入

**Files:**
- Create: `Sources/SnapFlow/CLI/CaptureCommands.swift`, `Sources/SnapFlow/CLI/OutputWriter.swift`
- Modify: `Sources/SnapFlow/CaptureService.swift`

**Interfaces:**
- Consumes: Task 1 的参数与输出接口。
- Produces: `CaptureService.captureFullscreen(displayID:)`、`captureArea(rect:displayID:)`、既有窗口 ID 捕获复用。

- [ ] 实现 windows list 与显示 ID 解析，过滤系统辅助窗口。
- [ ] 实现 fullscreen、window-id、区域顶部原点像素/逻辑点转换；只允许当前显示器边界内的有效矩形。
- [ ] 实现原子输出、默认拒绝覆盖、dry-run 和 SHA256 元数据。
- [ ] 从项目外用真实窗口 ID 和区域参数调用；验证尺寸、JSON、错误 ID、无参数、已存在输出和权限分支。

### Task 3: OCR 与 JSON 编辑操作

**Files:**
- Create: `Sources/SnapFlow/CLI/EditOperations.swift`, `Sources/SnapFlow/CLI/ImageCommands.swift`
- Modify: `Sources/SnapFlow/ProjectDocument.swift`

**Interfaces:**
- Produces: `EditOperationFile`、`EditOperation`、`EditStylePatch`；共享项目数值校验。

- [ ] 实现本机 OCR 命令，成功返回文本，无文字时不改剪贴板并返回 `NO_TEXT`。
- [ ] 实现图像/项目读取、样式 patch、操作验证、顶部原点转换和顺序裁切。
- [ ] 实现 PNG/JPEG 输出、默认拒绝覆盖、dry-run、操作数量和文件大小上限。
- [ ] 用示例图执行 OCR 和含 pixelate/arrow/text 的真实编辑；用非有限值、空 points、未知类型和已存在输出验证安全失败。

### Task 4: 键盘与辅助功能

**Files:**
- Modify: `Sources/SnapFlow/AreaSelectionWindow.swift`, `Sources/SnapFlow/WindowSelectionWindow.swift`, `Sources/SnapFlow/AnnotationCanvas.swift`

**Interfaces:**
- 不改变现有鼠标回调接口。

- [ ] 区域选择增加空格创建、方向键移动、加减调整、标签和动态值。
- [ ] 窗口选择增加 Tab/Shift-Tab 循环、Enter 确认、当前窗口可读描述。
- [ ] 画布增加工具说明、选中对象摘要、标注辅助元素和方向键移动。
- [ ] 真实启动应用，仅用键盘创建/调整区域、切换窗口、确认/取消，并检查画布摘要。

### Task 5: 仓库内命令、Agent Skill 与交付文档

**Files:**
- Create: `bin/snapflow`, `skills/snapflow/SKILL.md`, `skills/snapflow/agents/openai.yaml`
- Modify: `README.md`

**Interfaces:**
- Consumes: Tasks 1-4 的稳定命令。

- [ ] 提供可从任意当前目录执行的 `bin/snapflow`，必要时先构建 release，日志只写 stderr。
- [ ] 用官方 `init_skill.py` 初始化 Skill，写清 doctor→发现→截图→读取/编辑→交付的顺序、安全边界和三个示例。
- [ ] 运行 `quick_validate.py`，从其他当前目录执行 Skill 中三组示例。
- [ ] 更新 README 的 CLI/Agent 用法；记录未全局安装、未做 MCP、未提交或发布的边界。

### Task 6: 最终验证与独立审查

**Files:**
- Modify: 仅审查发现涉及的文件。

- [ ] 运行干净 debug/release 构建、安全诊断、项目/OCR 诊断和完整 Agent 链路。
- [ ] 检查 `git status`，清理本次生成的临时文件。
- [ ] 让独立 reviewer 检查 CLI 参数、坐标、安全写入、权限、JSON 纯度与 Skill；修复 Critical/Important 后重跑验证。
