# 瞬图 SnapFlow

一款 Mac 原生截图工具，目标是在静态截图工作流中对标 CleanShot X：截图之后立即复制、拖拽、标注和美化，不必先去找文件。

当前为 **v0.1 群内测版**，不是完整功能平替。代码仓库已公开，提供 beta DMG；正式签名和公证仍待补齐。

## 下载试用（普通用户推荐）

1. 打开 [Beta 1 下载页](https://github.com/jackeyunjie/snapflow/releases/tag/v0.1.0-beta.1)。
2. 下载 `SnapFlow-0.1.0-beta.1.dmg`。
3. 打开 DMG，把 SnapFlow 拖进“应用程序”，再从启动台打开。
4. 按 `⌃⌥1` 开始区域截图，按自己的意愿授权屏幕录制权限。

仅支持 **Apple Silicon Mac + macOS 14+**。这是 ad-hoc 本地签名的群内测包，尚未完成 Apple 公证；如果系统阻止打开，请不要执行安全绕过命令，把完整提示和系统版本反馈到 Issues。

## 已实现

- 菜单栏常驻；区域、当前显示器全屏、窗口截图。
- 区域冻结画面框选、八向调整、Enter 确认、Esc 取消；Retina 像素裁切。
- 窗口高亮、点选和取消；过滤 WindowManager 辅助表面。
- 截图后右下角 Quick Access：复制 PNG/文件、另存、编辑、钉图、关闭。
- 本地历史：恢复、复制、编辑、钉图；删除时移入废纸篓。
- 标注：选择、移动、删除、撤销/重做、箭头、矩形、椭圆、文字、递增序号、高亮、画笔、像素化。
- 美化与导出：裁切、渐变背景、留白、圆角、阴影、PNG/JPEG。
- `.snapflow` 可编辑项目，可通过 macOS 文件关联重新打开。
- Vision 本机中英文 OCR；可复制文本，或把图片和 OCR 文本同时放入剪贴板交给 AI。
- 默认快捷键：区域 `⌃⌥1`、全屏 `⌃⌥2`、窗口 `⌃⌥3`、打开剪贴板图片 `⌃⌥4`。
- 内置示例图，未授予截图权限时也能使用编辑器。

## 明确未包含

录屏、GIF、视频编辑、滚动长截图、云分享、团队协作、账号系统、自动更新、Windows 版。界面上也明确标注这些不是当前版本能力。

## 构建

要求 macOS 14+ 与 Swift 命令行工具，不需要完整 Xcode，无第三方依赖。

```bash
git clone https://github.com/jackeyunjie/snapflow.git
cd snapflow
swift build
./scripts/build-app.sh release
open dist/SnapFlow.app
```

构建脚本会生成图标、组装 `.app`，并做 **ad-hoc 本地签名**。这不是 Apple Developer 签名和公证；分享给别人前仍需补齐正式分发流程。

重新制作同样的 beta DMG：

```bash
./scripts/package-beta.sh
```

## 使用

1. 从欢迎页点“开始区域截图”，或按 `⌃⌥1`。
2. macOS 请求屏幕录制权限时，按自己的意愿授权。截图只在本机处理。
3. 截图完成后，右下角悬浮卡可以直接复制、另存、编辑或钉图。
4. 在 Quick Access 的“更多”菜单中可做 OCR 或“复制给 AI”。
5. 编辑器中的像素化会进入最终导出像素，但仍建议分享前人工检查敏感信息。

权限被拒绝时，可以从菜单栏进入“屏幕录制权限设置…”，或先打开示例图。若系统权限状态发生变化，按 macOS 提示重启应用。

## 可重复诊断

所有诊断都可用 `SNAPFLOW_HOME` 把历史数据隔离到项目目录，避免污染真实图库。

```bash
# 渲染示例
.build/debug/SnapFlow --render-sample Artifacts/render-sample.png

# 真实 ScreenCaptureKit 调用
.build/debug/SnapFlow --capture-fullscreen Artifacts/fullscreen.png
.build/debug/SnapFlow --capture-area Artifacts/area.png
.build/debug/SnapFlow --capture-window Artifacts/window.png
.build/debug/SnapFlow --list-windows

# 项目回读、Vision OCR 与安全诊断
.build/debug/SnapFlow --project-smoke
.build/debug/SnapFlow --ocr-sample
.build/debug/SnapFlow --safety-smoke

# 界面诊断
SNAPFLOW_HOME="$PWD/Artifacts/ui-output" .build/debug/SnapFlow --quick-access-sample
SNAPFLOW_HOME="$PWD/Artifacts/ui-output" .build/debug/SnapFlow --history-sample
SNAPFLOW_HOME="$PWD/Artifacts/ui-output" .build/debug/SnapFlow --editor-sample
```

`--capture-window-id <SCWindow ID> <output.png>` 可绕开点选层，单独验证指定窗口捕获。

## 本机验收记录（2026-12-02）

- debug/release 构建与 `.app` 本地签名验证通过。
- 真实全屏截图输出 3840×2160。
- 真实区域框选输出 1013×1125，内容、裁切位置和 Retina 比例正确。
- 窗口点选选中 Qoder 并输出 2880×1800；修复了整屏背景窗口抢先命中的问题。
- Esc 取消会正常退出且不生成文件。
- Quick Access 的复制、另存、钉图均已真实点击确认；历史可从磁盘恢复。
- 编辑器中实际绘制箭头、输入中文、撤销/重做、设置 80px 留白并完成裁切。
- 通过保存面板生成 `.snapflow`、`ui-export.png` 和 `ui-export.jpg`；两种图片均目验为 1200×760。
- 通过 `open -a SnapFlow.app ui-project.snapflow` 成功重新打开可编辑项目。
- Vision 实际识别出示例中的中英文，包括 `订单号 SF-20261202`；剪贴板同时包含 OCR 文本和 PNG/TIFF 图片类型。
- 全局热键 `⌃⌥2` 已触发真实截图并显示 Quick Access。
- 审查后修复并复验：同路径另存不再删除源文件；畸形项目会被拒绝；本应用窗口不会进入新截图；快速重复区域截图只保留一个选择层；控制器关闭后释放；撤销位图有 256 MiB 预算；热键失败会明确提示；权限弹窗提供设置、重试和示例入口。
- `--safety-smoke` 在旧同路径实现上实际失败，修复后通过；畸形项目校验同时通过。

### 尚未完成或尚未验证

- 外部应用拖放：已确认 `onDrag` 与原生拖拽会话会启动，但自动验收未证明落到 Finder 后生成文件；因此不把这一项标为通过。
- 多显示器窗口选择目前只做了坐标实现，未在第二台物理显示器上实测。
- 没有模拟“用户拒绝屏幕录制权限”的系统状态；恢复入口已接入，但拒绝分支尚未实测。
- 未做压力测试、辅助功能完整审计、正式签名、公证和公开分发。

## 结构

- `CaptureService` / 选择窗口：系统截图与几何转换。
- `CaptureStore`：本地文件、历史、复制与另存。
- `QuickAccessController`：截图后的即时动作。
- `CaptureDocument` / `CaptureRenderer`：编辑状态与统一预览/导出。
- `AnnotationCanvas` / `EditorWindow`：画布和编辑器。
- `ProjectDocument`：可编辑项目格式。
- `OCRService`：本机 Vision 识别与安全剪贴板写入。
- `AppDelegate` / `HotKeyService`：菜单栏、文件关联、快捷键和权限恢复。

设计见 `docs/superpowers/specs/2026-12-02-snapflow-v01-design.md`；实施计划见 `docs/superpowers/plans/2026-12-02-snapflow-v01.md`。
