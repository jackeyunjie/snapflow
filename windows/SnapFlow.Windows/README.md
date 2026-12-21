# SnapFlow Windows 原生里程碑

> **当前状态：已在 macOS 上使用 .NET SDK 8.0.428 完成 GUI / CLI 编译和 win-x64 自包含发布；Windows 真机启动与运行未验证。**
> 尚未上传公开安装包。macOS 编译与 PE 文件检查不能代替 Windows 实际启动、截图和中文标注验收。

## 范围

首个里程碑使用 .NET 8 WinForms，目标为 Windows 10 19041+ x64：

- 全屏、窗口和区域截图；区域支持多显示器虚拟屏幕与负坐标。
- 多行文字、箭头、撤销；PNG / JPEG 导出。
- GUI 截图自动进入本机历史；不自动上传。
- `doctor`、`windows list`、`capture`、`history` JSON CLI。
- 默认拒绝覆盖，图片尺寸与像素总量受限。

明确不在本里程碑内：OCR、录屏、GIF、滚动截图、`.snapflow` 项目编辑、云同步、安装器、自动更新与代码签名。不要把这些源码称为与 macOS 全功能平齐。

## 在真实 Windows 上构建

安装 .NET 8 SDK 后，在本目录执行：

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

输出目录为 `artifacts\win-x64\`。需要复制整个目录，而不只是 exe。脚本使用自包含发布，目标机器不必另装 .NET Runtime；它不创建安装包，也不签名，系统可能对未签名程序显示安全提示。

仅做编译检查时也可运行：

```powershell
dotnet build .\SnapFlow.Windows.csproj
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
```

- Windows 的 `--display` 是 `Screen.AllScreens` 的序号，坐标为物理像素、顶部原点。
- `capture --mode area` 不传 `--rect` 时打开交互框选；Agent 非交互调用应传 `--non-interactive --rect x,y,width,height`。
- `windowID` 来自 `windows list`，窗口关闭或最小化后可能不可用；先还原最小化窗口再截图。
- CLI 截图只写显式 `--output`，不额外写 GUI 历史；GUI 历史默认位于 `%LOCALAPPDATA%\SnapFlow\Captures`。
- `--dry-run` 只验证参数，不截图、不弹框选、不写输出；`--overwrite` 才允许替换已有文件。

窗口捕获先调用 Win32 `PrintWindow`，失败时回退到屏幕像素。硬件加速、遮挡、受保护内容或特殊窗口可能有兼容差异，必须在真实 Windows 上逐个验收；程序不绕过内容保护。

## 必做 Windows 验收

1. `dotnet build` 与 `build.ps1` 成功，确认 exe 实际启动；记录 Windows 与 SDK 版本。
2. `doctor`、`windows list`、`history` 输出可被 JSON 解析；直接 PowerShell 调用会等待进程，stdout/stderr 重定向有效，错误可通过 `$LASTEXITCODE` 取得非零退出码。
3. 全屏、窗口和区域截图覆盖主屏/副屏、DPI 缩放、负坐标、遮挡和最小化窗口。
4. 输入中文与多行文字，画箭头、撤销，导出 PNG/JPEG 并重新打开目验。
5. 已有输出默认不变，只有明确 `--overwrite` 或保存对话框确认后才替换。
6. GUI 截图进入历史，CLI 不额外写历史；检查路径权限与文件内容。
7. 验证取消框选、非法矩形、错误窗口 ID、超大图片与不可写目录均安全失败。
8. 未实际执行以上步骤前，不发布“Windows 已跑通”或“可直接安装”的声明。
