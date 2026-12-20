# 瞬图 SnapFlow 双端技术内测说明

以下正文可直接复制到微信群。Windows 附件使用 `SnapFlow-Windows-0.1.0-preview.2-win-x64.zip`，不要使用旧的 `SnapFlow-Windows-0.1.0-preview.zip`。

---

【瞬图 SnapFlow 限定技术内测｜非正式版】

这是一款本机截图与标注工具。本轮邀请小范围试用，不代表 Mac / Windows 全平台正式版，也不是 CleanShot X 完整平替。请勿用于重要或敏感截图。

Windows 用户
1. 下载附件 `SnapFlow-Windows-0.1.0-preview.2-win-x64.zip`，完整解压后双击 `SnapFlow.Windows.exe`。
2. 支持全屏、窗口、区域截图，多行中文文字、箭头、撤销、PNG/JPEG 导出和本机历史。
3. 支持命令行本机 OCR，不上传图片。可在解压目录运行：`.\SnapFlow.Windows.Cli.exe ocr .\你的图片.png --json`。
4. 自包含运行环境，无需另装 .NET Runtime。当前已在 Windows 11 单显示器、150% DPI 环境实测；Windows 10 19041、多显示器和混合 DPI 尚未验证。
5. 暂无录屏/GIF、滚动截图、云同步和自动更新。

Mac 用户
请使用现有公开 0.2.0 Beta 1，而不是把 Windows 预览包的功能理解为 Mac 公开版功能：
https://github.com/jackeyunjie/snapflow/releases/tag/v0.2.0-beta.1
仅支持 Apple Silicon Mac + macOS 14 或更高版本。打开 DMG 后把 SnapFlow 拖入“应用程序”。

共同注意事项
- 两个版本都没有完成正式代码签名/公证，系统可能显示安全提示；不要关闭 SmartScreen、Gatekeeper 或执行其他安全绕过命令。
- 截图、标注、历史和 OCR 默认只在本机处理，不上传。
- Windows 包 SHA256：`beb543f05df27df71bea44a2d95dfa7ddd79a540cca245b4de7d2d8bad280656`。
- 反馈请提供系统版本、显示器数量及缩放比例、具体操作和完整错误提示。分享截图前请先脱敏。

---

## 发送者备注

- Windows 新 ZIP 已从干净目录发布，并从 ZIP 解压后重新验证 GUI、CLI、区域截图和 OCR。
- Mac 最新 0.3.0 候选功能没有包含在上述公开 0.2.0 链接中；本说明不宣称 Mac 用户可以使用录屏/GIF、滚动截图等候选功能。
- 真正发送前只需把 Windows ZIP 作为附件，并复制上方正文；不要把旧的 Windows 预览 ZIP 一起发出。
