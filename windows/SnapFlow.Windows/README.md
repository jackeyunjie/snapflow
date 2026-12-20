# SnapFlow Windows 原生里程碑

> **当前状态：已在真实 Windows 10.0.22631.6199 上使用 .NET SDK 8.0.205 完成 GUI / CLI 构建、win-x64 自包含发布、基础截图验收和本机 OCR 验收。**
> 当前仅覆盖单显示器与 150% DPI；多显示器和更多硬件仍待验收。未上传公开安装包，未进行代码签名。

## 范围

当前使用 .NET 8 WinForms，目标为 Windows 10 19041+ x64：

- 全屏、窗口和区域截图；区域支持多显示器虚拟屏幕与负坐标的实现，实际多显示器仍待验证。
- 多行文字、箭头、撤销；PNG / JPEG 导出。
- GUI 截图自动进入本机历史；不自动上传。
- `doctor`、`windows list`、`capture`、`history`、`ocr` JSON CLI。
- 本机 `Windows.Media.Ocr` 识别，优先中文（简体）并支持英文回退；小图仅做有限放大与对比度尝试，不上传图片。
- 默认拒绝覆盖，图片尺寸与像素总量受限。

明确不在当前范围内：录屏、GIF、滚动截图、`.snapflow` 项目编辑、云同步、安装器、自动更新与代码签名。不要把该版本称为与 macOS 全功能平齐。

## 真实 Windows 验收（2026-12-06）

- GUI 和 CLI 在 .NET SDK 8.0.205 下均为 0 警告、0 错误，`build.ps1` 自包含发布成功。脚本已补上 UTF-8 BOM，修复 PowerShell 5.1 对无 BOM 中文脚本的解析错误。
- `doctor`、18 个窗口的枚举、历史、原始 stdout/stderr JSON 和退出码均已验证。
- 全屏输出 2560×1600，非交互区域输出 800×600，Kimi Code 窗口输出 2582×1537；PNG 均可解码，SHA256 一致并已目验。
- 重复输出返回退出码 6 / `OUTPUT_EXISTS`，原文件 SHA256 不变；`--dry-run` 不写文件。
- GUI 完成区域取消、全屏/窗口/区域截图、两行中文文字、箭头、撤销、PNG/JPEG 导出和历史重新打开。GUI 历史写入 `%LOCALAPPDATA%\SnapFlow\Captures`，CLI 截图不写 GUI 历史。
- 系统为 150% DPI；非 DPI 感知 PowerShell 显示 1707×1067 逻辑像素，SnapFlow 正确输出 2560×1600 物理像素。最大化和负坐标窗口已覆盖。
- 最小化窗口返回可读 JSON 错误且不写文件；完全被编辑器遮挡的主窗口通过 `PrintWindow` 输出 820×540 并目验。
- OCR 正常图中英文一次识别成功；180×48 低对比小图在原图为空后通过 2 倍放大识别成功；真实中文标注截图识别返回 563 个字符。
- 空白图返回退出码 7 / `NO_TEXT` 和 3 次尝试诊断；文件缺失返回 4 / `NOT_FOUND`；损坏图片和 32769×1 超限图片返回 2 / `INVALID_INPUT`。
- 本机仅安装 `zh-Hans-CN` OCR 语言，中文引擎创建成功，独立英文引擎不可用；测试中英文混合文本已由中文引擎识别。

验收输出保存在 `artifacts\acceptance\`。当前只有一台物理显示器，未验证第二台显示器、有效的负坐标显示器布局、真实微信失败用户名原图和更多 OCR 语言包缺失分支。

## 在真实 Windows 上构建

安装 .NET 8 SDK 后，在本目录执行：

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

输出目录为 `artifacts\win-x64\`。需要复制整个目录，而不只是 exe。脚本使用自包含发布，目标机器不必另装 .NET Runtime；它不创建安装包，也不签名，系统可能对未签名程序显示安全提示。

仅做编译检查时也可运行：

```powershell
dotnet build .\SnapFlow.Windows.csproj
dotnet build .\SnapFlow.Windows.Cli.csproj
```

## CLI

以下命令假设当前目录为 `artifacts\win-x64`。Agent 使用独立控制台子系统的 `SnapFlow.Windows.Cli.exe`，PowerShell 会同步等待进程并保留 stdout/stderr 与 `$LASTEXITCODE`；`SnapFlow.Windows.exe` 是无参数启动的 GUI 程序。

```powershell
.\SnapFlow.Windows.Cli.exe doctor --json
.\SnapFlow.Windows.Cli.exe windows list --json
.\SnapFlow.Windows.Cli.exe capture --mode fullscreen --display 0 --output .\screen.png --json
.\SnapFlow.Windows.Cli.exe capture --mode window --window-id 123456 --output .\window.png --json
.\SnapFlow.Windows.Cli.exe capture --mode area --rect 100,100,800,600 --output .\area.png --json
.\SnapFlow.Windows.Cli.exe history --json
.\SnapFlow.Windows.Cli.exe ocr .\window.png --json
```

- Windows 的 `--display` 是 `Screen.AllScreens` 的序号，坐标为物理像素、顶部原点。
- `capture --mode area` 不传 `--rect` 时打开交互框选；Agent 非交互调用应传 `--non-interactive --rect x,y,width,height`。
- `windowID` 来自 `windows list`，窗口关闭或最小化后可能不可用；先还原最小化窗口再截图。
- CLI 截图只写显式 `--output`，不额外写 GUI 历史；GUI 历史默认位于 `%LOCALAPPDATA%\SnapFlow\Captures`。
- `--dry-run` 只验证参数，不截图、不弹框选、不写输出；`--overwrite` 才允许替换已有文件。
- OCR 返回 `path`、`text`、`characters`、`originalWidth`、`originalHeight`、`selectedStrategy`、`attempts`。`attempts` 包含策略、缩放、尺寸、字符数和增强标记；Windows OCR API 不提供置信度，因此 `confidence` 为 `null`，不伪造数值。
- OCR 无文字返回退出码 7 / `NO_TEXT`；输入错误为 2，文件不存在为 4，引擎失败为 5，输出冲突为 6。无文字时请保留完整文字和少量边缘；emoji、模糊和装饰字体可能无法完整识别。

窗口捕获先调用 Win32 `PrintWindow`，失败时回退到屏幕像素。硬件加速、遮挡、受保护内容或特殊窗口可能有兼容差异；程序不绕过内容保护。

## 后续验收

1. 在第二台物理显示器上验证不同 DPI、负坐标、主副屏切换和跨屏区域。
2. 用真实微信失败用户名原图继续定位识别边界；合成样本通过不代表所有真实图片都能识别。
3. 在只有英文或其他语言包的系统上验证回退和 `OCR_UNAVAILABLE` 分支。
4. 后续按交接顺序实现滚动截图，再考虑录屏/GIF；不得提前宣称这些能力已包含。
