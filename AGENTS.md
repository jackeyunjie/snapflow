# AGENTS.md · AI 复刻已成功验证 APP 工作区

> 本目录是「调研 → 产品化 → 复刻开发」的合集工作区。规则生效机制：全局层见 `~/.agents/rules/`，本文件管项目级。

## 项目结构

- `RuleScope/dsh-rule-lens/` — RuleScope 家族内核插件（DSH 本地插件，零依赖纯 ESM）。远程仓库：`git@github.com:jackeyunjie/dsh-rule-lens.git`（public）
- `落地文档-DSH-RuleLens规则透镜产品生态/` — 该产品的完整档案：01 调研 / 02 定位生态 / 03 路线图 / 04 命名 / 05 发布文 / 06 发布手册
- `落地文档-*/`、`AIWORK开放平台/` 等 — 其他项目的落地文档，命名惯例：`NN-主题.md` 编号文档
- `dsh-rules-lens新手说明.html` — 原版插件的新手说明（复刻参照物，勿删）

## 工作纪律

1. **文档回写**：改了 RuleScope 插件功能/路线/命名，必须回写 `落地文档-DSH-RuleLens规则透镜产品生态/` 对应编号的文档
2. **git 变更需用户点头**：commit/push 前明确告知；push 走 SSH（见下条）
3. **DSH 插件开发**：签名以本机 `/opt/homebrew/lib/node_modules/@deepseek-ai/dsh/node_modules/@deepseek-ai/*/lib/types/index.d.ts` 为准（当前 rc.6）；写完必跑 `node --check`；验证用隔离 `DSH_HOME`，不污染真实环境
4. **文档与实现对齐**：对外文档（新手说明/发布文）里的功能描述必须与 `lib/*.js` 实现逐条核对，不许虚构功能

## 本机环境要点

- **GitHub 推送走 SSH**：github.com:443 直连不稳（git https 超时），SSH 已认证为 `jackeyunjie`，远程一律用 `git@github.com:...`；详细排障 SOP 见 `~/.agents/rules/00-github-ssh-fallback.md`
- 本机代理端口 7897 可用（命令行需要时 `-x http://127.0.0.1:7897`）
- **qmd 本地检索引擎已实装**（2026-10-16，v2.8.3 上游版）：中文嵌入=Qwen3-Embedding（改 `~/.config/qmd/index.yml` 的 `models.embed` 生效，env 变量无效）；模型下载须 `HF_ENDPOINT=https://hf-mirror.com` + 代理；MCP 常驻 `http://localhost:8181/mcp`（无认证仅本机）；实测报告见 `落地文档-Obsidian-ThinkDoKit/09-qmd实装与中文检索实测报告.md`
- **DSH CLI(rc.6) 与 Desktop 凭据格式冲突已解**（2026-10-16）：Desktop 写 `~/.dsh/.credentials.yaml` 为 version/refs/records 结构，rc.6 只认扁平 ref→string；web profile 经 `~/.dsh/profiles/web/cordis.patch.yml` 改读 CLI 专用扁平副本 `~/.dsh/.credentials-cli.yaml`（0600，Desktop 密钥更新后需手动同步）。RuleScope link 开发须先在插件仓库 `npm ci`，否则 `dsh --profile web` 因 peer 解析失败启动即死
- webbridge 浏览器扩展与守护进程版本可能不匹配，浏览器自动化超时先查版本
