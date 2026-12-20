# Structured Table Export Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 用一条 SnapFlow CLI 命令把飞书公开多维表格导出为完整 PNG、CSV、JSON 和原始附件。

**Architecture:** Swift 负责参数、生命周期、输出安全和 JSON；系统 WebKit 建立独立公开页面会话。独立 JavaScript 连接器读取视图、解密附件并生成表格 DOM，WebKit 以 1 倍像素生成整表快照。

**Tech Stack:** Swift 6 / SwiftPM / AppKit / WebKit / JavaScript WebCrypto；无第三方依赖。

**Spec:** `docs/superpowers/specs/2026-12-06-structured-table-export-design.md`

## Global Constraints

- 首版仅支持 `https://my.feishu.cn/share/base/view/<shareToken>`，独立非持久网页会话，不读取 Cookie。
- 输出目录必须全新；`--dry-run` 不联网、不写入；首版 `table-export` 不支持 `--overwrite`。
- 任一记录或附件不完整即失败，不发布半成品，不输出隐藏字段或解密参数。
- 使用现有应用内诊断，不新增测试框架；不 commit、push 或修改公开 Release。

## Review Focus

- 非公开 URL、分页、登录或超时必须有边界明确的错误；Task 2 和真实/诊断验收。
- 附件名冲突、路径穿越、无效 Base64 和解密失败不得产生输出；Task 1/3 诊断。
- 多次导出、目标目录已存在和中途失败不得覆盖旧文件或留下目标半成品；Task 3。
- 宽表、多行文本、多附件和高 DPR 不得导致截断或重复拼接；Task 2/4。
- CLI、Skill 与实现不得把公开飞书连接器夸大为通用网页或私有文档能力；Task 5。

---

### Task 1: 导出模型、URL 与安全输出

**Files:**
- Create: `Sources/SnapFlow/TableExport/TableExportModels.swift`, `TableExportOutput.swift`
- Modify: `Sources/SnapFlow/main.swift`

**Interfaces:**
- Produces: `TableExportPayload`、`TableAttachmentPayload`、`TableExportResult`。
- Produces: `TableExportSupport.shareToken(from:) throws -> String`、`TableExportOutput.write(payload:image:to:) throws -> TableExportResult`。

- [ ] 新增 `--table-export-smoke` 的 RED 骨架：合法/非法 URL、CSV 引号与换行、路径穿越、无效附件 Base64、目标目录已存在必须失败。
- [ ] 实现 payload 解码与字段/附件计数一致性校验，JSON 附件路径由 Swift 重新生成，不信任网页路径。
- [ ] 实现同级临时目录、CSV BOM、JSON sorted keys、PNG 魔数/附件解码校验、成功移动与失败清理；输出描述包含 SHA256。
- [ ] 运行诊断确认模型与输出安全通过。

### Task 2: WebKit 会话与飞书公开连接器

**Files:**
- Create: `Sources/SnapFlow/TableExport/WebTableExporter.swift`, `Sources/SnapFlow/TableExport/Resources/FeishuPublicTable.js`
- Modify: `Package.swift`, `scripts/build-app.sh`

**Interfaces:**
- Produces: `WebTableExporter.extract() async throws -> TableExportPayload`、`snapshot() async throws -> NSImage`。
- JS 返回 `{title, connector, schemaVersion, rowCount, columnCount, attachmentCount, width, height, csv, json, attachments}`；附件含原始字节 Base64。

- [ ] 用合成页面/错误分支验证未支持 URL、分页、空记录、API 错误、附件失败和 120 秒超时的 RED 行为。
- [ ] 实现 `WKNavigationDelegate` + `callAsyncJavaScript`，限制 `.nonPersistent()` 和 120 秒，continuation 只完成一次。
- [ ] 连接器按 `colInfos.hidden` 取可见列，按 `rankMap` 排序；保留原始值，通用识别所有可见附件字段，不硬编码字段 ID。
- [ ] 实现 `cdn_url_v2` + Base64 + AES-GCM、附件 Blob 解码和表格 DOM；链接仅用 http/https，文本仅用 `textContent`。
- [ ] 设置完整 WebKit frame 与 `snapshotWidth`，按 1 倍像素输出，限制 100 MP/32768 高。
- [ ] 将 SwiftPM 资源包复制进 `.app`，确认 debug 和打包后均能找到连接器。

### Task 3: CLI 与端到端输出

**Files:**
- Create: `Sources/SnapFlow/CLI/TableExportCommands.swift`
- Modify: `Sources/SnapFlow/CLI/AgentCLI.swift`, `Sources/SnapFlow/CLI/OutputWriter.swift`（仅在复用需要时）

**Interfaces:**
- CLI: `table-export <url> --output <new-directory> [--dry-run] --json`。

- [ ] 先验证缺少 URL/output、非 HTTPS、已有目录和 `--overwrite` 的 RED 结果；dry-run 必须无网络、无文件。
- [ ] 接入 dispatch/help；成功后返回目录、行列/附件数、PNG 尺寸及所有文件 SHA256。
- [ ] 将提取失败、网页登录要求、超时、输出冲突映射为现有 JSON 错误码，不输出堆栈或会话信息。
- [ ] 重跑 `--table-export-smoke`、现有 `--diagnostic-error-smoke` 和构建。

### Task 4: 真实公开表验收

**Files:**
- 生成 git 忽略的 `Artifacts/feishu-table-export-20261206/`。

- [ ] release 构建并对用户给出的公开链接执行真实 `table-export`。
- [ ] 用 JSON 解析器断言 43 行、15 个可见列、43 个链接、43 张附件及 rank 顺序；CSV 回读为 44 行（含表头）。
- [ ] 解码全部附件并检查数量、尺寸和文件哈希；检查最终目录无临时文件、无密钥/nonce。
- [ ] 目验 `table.png` 首尾行、最右列和附件，确认没有重复表头、重复行或空白附件。

### Task 5: 文档与候选发布边界

**Files:**
- Modify: `README.md`, `Resources/BETA-README.txt`, `skills/snapflow/SKILL.md`

- [ ] 添加一条真实命令和输出目录说明，标明仅公开飞书视图、无 Cookie、全新目录、失败不发布。
- [ ] 更新 Agent 工作顺序：先 dry-run，再真实导出，再解析 JSON 和目验图片。
- [ ] 运行 debug/release、codesign、相关诊断和真实 CLI；检查 git 状态并清理临时探针，不发布或推送。
