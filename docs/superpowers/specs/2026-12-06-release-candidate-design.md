# SnapFlow 双平台内测准备设计

## 目标

把当前开发源码推进为可验收的 Mac 内测 DMG，并尽可能在 macOS 上完成 Windows GUI 与控制台 CLI 的真实编译，不再停留在源码说明。

## 已选路径

- Mac 使用 `0.3.0-beta.1` 作为候选版本号，沿用现有 SwiftPM、ad-hoc 签名和 `package-beta.sh`，从 DMG 挂载后的副本验证版本、签名、doctor 与 dry-run。
- Windows 保持 `0.1.0` 独立早期里程碑。因本机没有 .NET SDK，在仓库忽略的 `.tools/dotnet` 安装官方 .NET 8 SDK，不改全局 PATH；先 `build`，再按 `build.ps1` 同等参数 `publish` GUI 与控制台 CLI。
- 不采用“只改群消息、不提供验收产物”的方式，也不把 macOS 编译成功等同于 Windows 运行成功。

## 约束

- 不 commit、push、修改公开 Release 或代发群消息。
- 旧公开 `v0.2.0-beta.1` 下载说明保持历史指向，不把候选包写成已发布。
- 不安装全局工具、不使用 sudo、不绕过签名或系统安全设置。
- Windows 即使编译并生成 exe，也只声称“macOS 上编译通过”；真实 Windows 启动、截图、中文标注、窗口枚举和 `$LASTEXITCODE` 仍需真机验收。
- 不加入新的产品功能，优先证明当前实现可构建、可打包、可复核。

## 验收

- `dist/SnapFlow-0.3.0-beta.1.dmg` 与 SHA256 存在，挂载副本版本为 `0.3.0-beta.1`，签名和真实 CLI 调用通过。
- 两个 Windows 项目均在隔离 SDK 下编译；若失败，先修编译错误再重跑，不隐藏。
- 若成功 publish，保留本地候选目录，明确 Windows 运行未验证；不自动上传或分发。
