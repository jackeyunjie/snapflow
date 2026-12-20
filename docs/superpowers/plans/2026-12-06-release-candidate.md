# SnapFlow 双平台内测准备实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 制作可挂载验收的 Mac 内测 DMG，并在隔离 .NET SDK 下完成 Windows GUI 与控制台 CLI 的真实编译/发布。

**Architecture:** 沿用现有 macOS 构建和 DMG 脚本；Windows 使用项目内隔离 SDK，不引入运行时依赖或全局环境修改。只推进构建与验收，不扩大功能范围。

**Tech Stack:** SwiftPM、AppKit、hdiutil、.NET 8 WinForms。

**Spec:** `docs/superpowers/specs/2026-12-06-release-candidate-design.md`

## Global Constraints

- 不 commit、push、修改公开 Release 或代发消息。
- Mac 候选版本为 `0.3.0-beta.1`，Windows 里程碑为 `0.1.0`。
- .NET SDK 只放 `.tools/dotnet`，目录必须被 git 忽略。
- Windows 真机运行未验证，不能因 macOS 编译成功而宣称可直接安装。

## Review Focus

- DMG 内版本必须与 CLI、Info.plist、包内说明一致；Task 1 挂载验收。
- 不得把旧 DMG 当新包；Task 1 检查新文件名、哈希和挂载副本命令。
- Windows GUI 与 CLI 不得互相混入多个入口；Task 2 分别构建。
- SDK、构建目录不得进入 git；Task 2/3 检查状态。
- macOS 编译 Windows 不等于 Windows 运行；Task 3 文档明确剩余真机验收。

---

### Task 1: Mac 内测版本与 DMG

**Files:**
- Modify: `Resources/Info.plist`, `Resources/BETA-README.txt`, `Sources/SnapFlow/CLI/AgentCLI.swift`, `README.md`, `.gitignore`
- Output: `dist/SnapFlow-0.3.0-beta.1.dmg`, `dist/SnapFlow-0.3.0-beta.1.dmg.sha256`

**Interfaces:**
- `scripts/package-beta.sh 0.3.0-beta.1` 生成 DMG 与同名 `.sha256`。
- `AgentCLI.version = "0.3.0"`，bundle short version 为 `0.3.0-beta.1`，bundle build 为 `3`。

- [ ] 先检查旧元数据与新候选号不一致，记录 RED。
- [ ] 更新版本、包内说明与开发分支文档，保留公开旧 Release 指向。
- [ ] 构建 DMG 并验证 `hdiutil verify` 和 SHA256。
- [ ] 挂载 DMG，对挂载副本执行 codesign、`doctor --json` 与 `record --dry-run --json`，确认版本和新命令；卸载。

### Task 2: 隔离 SDK 的 Windows 编译与发布

**Files:**
- Create: `.tools/dotnet/`（git 忽略）
- Output: `windows/SnapFlow.Windows/artifacts/win-x64/`

**Interfaces:**
- `.tools/dotnet/dotnet --info` 使用项目内 SDK。
- GUI `SnapFlow.Windows.csproj` 与 CLI `SnapFlow.Windows.Cli.csproj` 分别构建和 publish。

- [ ] 从官方 `dot.net/v1/dotnet-install.sh` 获取安装脚本，安装 .NET 8 到 `.tools/dotnet`，记录版本。
- [ ] 对 GUI 和 CLI 分别执行 `dotnet build -c Release`，修复真实编译错误并重跑。
- [ ] 按 `build.ps1` 同等参数分别 publish 到 `artifacts/win-x64`。
- [ ] 检查 GUI/CLI exe、DLL 与运行配置文件存在；只记录 macOS 编译证据，不声称 Windows 运行通过。

### Task 3: 文档、复核与边界

**Files:**
- Modify: `README.md`, `windows/SnapFlow.Windows/README.md`
- Modify: `.superpowers/sdd/2026-12-06-release-candidate/progress.md`

**Interfaces:**
- 文档明确 Mac 候选包与 Windows 编译产物的不同验收状态。

- [ ] 更新 Mac 包验证记录、Windows SDK 版本与真实编译结果。
- [ ] 跑全部 macOS 诊断、录制生命周期、OCR 错误 JSON、滚动真实帧、签名和 `git diff --check`。
- [ ] 检查 git 状态和构建产物，清理临时挂载点；不提交或推送。
- [ ] 最终列出可直接使用的 Mac 候选包、Windows 编译产物及仍需 Windows 真机完成的验收。
