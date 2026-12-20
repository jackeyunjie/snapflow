# SnapFlow 官网与下载托管方案

更新日期：2026-12-07

## 1. 结论

SnapFlow 建议使用独立子域名 **`snapflow.opcai.cc`** 作为官方产品说明与下载入口。

当前优先使用**实道时代**的阿里云 ECS：其 Alibaba Cloud Linux、4 核 16 GiB、5 Mbps 配置比学森灵境的 Windows Server、2 核 4 GiB、3 Mbps 更适合部署 Nginx 静态网站。

微信群用于发布通知和收集反馈，官网用于产品说明和版本管理，GitHub 用于源码、Release 和 Issues。下载量增加后，ZIP、DMG 等大文件应迁移到 OSS + CDN，ECS 主要负责网页和下载跳转。

## 2. 公司与资源对应关系

| 公司 | 当前资源 | 建议用途 |
|---|---|---|
| 嘉和万兴 | `OPCAI.CC` 域名及 DNS 管理 | 配置 `snapflow.opcai.cc` 的域名解析，配合域名核验 |
| 实道时代 | 乌兰察布 ECS，Alibaba Cloud Linux，4 核 16 GiB，5 Mbps | 首选官网服务器，部署 Nginx、HTTPS 和静态下载页 |
| 学森灵境 | 北京 ECS，Windows Server 2022，2 核 4 GiB，3 Mbps | 可作为备用，不作为当前首选 |

三家公司均由同一实际控制人控制，因此资源使用授权较容易协调。但 ICP 备案仍按公司法人主体处理，不会自动视为同一备案主体。

## 3. 推荐架构

```text
微信群：更新通知、用户反馈
        ↓
https://snapflow.opcai.cc
        ↓
实道时代 ECS：Nginx 静态官网、版本信息、下载跳转
        ↓
OSS + CDN 或 GitHub Releases：Windows ZIP、Mac DMG

GitHub：源码、Release、Issues
```

少量内测用户阶段可以先由 ECS 同时提供网页和 ZIP 下载，不需要账号系统或复杂后端。用户增多后，应把大文件转移到 OSS + CDN。

## 4. 域名与服务器配置

### DNS

在嘉和万兴管理的域名 DNS 中添加：

| 记录类型 | 主机记录 | 记录值 | TTL |
|---|---|---|---|
| `A` | `snapflow` | 实道时代 ECS 当前公网 IP | 初始 600 秒 |

域名在品牌文字中可以写作 `OPCAI.CC`，URL 统一使用小写 `snapflow.opcai.cc`。

### ECS

- 使用 Nginx 提供静态网页。
- 安全组和系统防火墙只开放 `80`、`443`。
- SSH `22` 仅允许管理 IP，不对全网开放。
- 为 `snapflow.opcai.cc` 配置有效的 HTTPS 证书。
- 现有 `*.opcai.cc` 泛域名证书如覆盖该子域名，可复用；否则单独申请。
- 不影响 `opcai.cc` 主站及其他现有服务。

## 5. 网站与下载目录

建议页面：

- `https://snapflow.opcai.cc/`：产品介绍与下载入口。
- `https://snapflow.opcai.cc/changelog`：版本更新记录。
- `https://snapflow.opcai.cc/downloads/<version>/`：固定版本文件与校验信息。

下载页必须区分：

- Mac 与 Windows。
- 正式版、公开 Beta、技术预览。
- 版本号、更新日期、文件大小、SHA256。
- 系统要求、已有功能、未包含功能和已知限制。
- 安装步骤、安全提示、反馈入口和历史版本。

不要反复覆盖同一个 ZIP 或 DMG。固定版本文件应不可变，另设“最新版”入口或元数据文件。

## 6. 当前可发布内容

### Windows

使用新包：

`SnapFlow-Windows-0.1.0-preview.2-win-x64.zip`

- 大小：75,862,401 字节。
- SHA256：`beb543f05df27df71bea44a2d95dfa7ddd79a540cca245b4de7d2d8bad280656`。
- 状态：技术预览，不是正式稳定版。
- 已验证：Windows 11、单显示器、150% DPI 下的 GUI、CLI、截图和本机 OCR。
- 未验证：Windows 10 19041、多显示器、混合 DPI。
- 不包含：录屏/GIF、滚动截图、云同步和自动更新。
- 不要发布旧的 `SnapFlow-Windows-0.1.0-preview.zip`。

### Mac

当前公开发布入口：

https://github.com/jackeyunjie/snapflow/releases/tag/v0.2.0-beta.1

- 公开版本为 `0.2.0 Beta 1`。
- 仅支持 Apple Silicon Mac + macOS 14 或更高版本。
- 最新 `0.3.0` 候选功能不能算作公开 `0.2.0` 的能力。
- 如果后续自行托管 DMG，应上传实际验收过的文件并记录独立 SHA256，不能仅改写链接。

微信群正文见 `docs/WECHAT-INTERNAL-BETA.md`。

## 7. ICP 备案与跨公司接入

虽然三家公司由同一实际控制人控制，备案仍需按法人主体及云服务商要求处理。

- 如果某家公司已有可用的 ICP 备案，优先沿用该主体，并在阿里云确认“新增接入/变更接入”的要求。
- 如果三家均未备案，可以考虑以实道时代为网站主办者，使用其 ECS 办理；嘉和万兴的域名配合完成域名核验和解析。
- 尽量减少“域名主体—备案主体—云账号/服务器主体”的不一致。
- 在北京或乌兰察布等中国大陆节点公开提供网站服务前，应先完成所需的 ICP 备案及接入手续。
- 不以“内部测试”为由规避备案要求，具体资料以阿里云备案审核为准。

## 8. 带宽评估

当前 Windows ZIP 约 75.9 MB：

- 3 Mbps 理论下载时间约 3.4 分钟。
- 5 Mbps 理论下载时间约 2 分钟。
- 上述仅为单人满速理论值，实际下载更慢，多人同时下载会明显占满带宽。

因此，实道时代 ECS 可以承担当前小范围内测，但不适合长期直接承担大量安装包下载。公开分发建议使用 OSS + CDN。

## 9. 安全边界

- 域名和 HTTPS 不能代替 Windows 代码签名、Apple 签名和公证。
- 不通过网页引导用户关闭 SmartScreen、Gatekeeper 或其他安全功能。
- 下载目录关闭不必要的目录浏览和写入权限。
- 只允许授权发布流程上传安装包，防止文件被替换。
- 保留历史版本、SHA256 和回滚能力。
- 不在网页、日志或公告中放置敏感截图、凭据或用户隐私。

## 10. 上线检查清单

- [ ] 确定网站主办者、ICP 备案主体和接入方式。
- [ ] 确认嘉和万兴允许域名用于 SnapFlow，实道时代允许 ECS 用于官网。
- [ ] 添加 `snapflow` 的 DNS `A` 记录。
- [ ] 部署 Nginx 和静态下载页。
- [ ] 配置 HTTPS 并检查证书域名、有效期和自动续期。
- [ ] 上传新的 Windows Preview 2，不使用旧预览包。
- [ ] 接入 Mac 公开 Beta 链接或上传实际验收的 DMG。
- [ ] 校验下载文件大小、SHA256、Content-Type 和完整下载结果。
- [ ] 从公网分别验证 Windows 和 Mac 下载流程。
- [ ] 检查手机与电脑页面展示、微信群点击跳转和反馈入口。
- [ ] 记录回滚方式，并监控带宽；需要时迁移大文件到 OSS + CDN。

## 11. 尚待确定

- 最终 ICP 备案主体与接入方式。
- HTTPS 证书来源及续期方式。
- 大文件是否立即使用 OSS + CDN，还是内测期间暂由 ECS 承载。
- Mac 最新候选版的构建、签名、公证与托管计划。
