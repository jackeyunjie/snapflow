# SnapFlow Structured Table Export 设计

## 目标与已批准路线

按用户确认的 CYAD 路线继续：功能可以重叠，以真实用户好用为准。新增 `table-export`，先把飞书公开多维表格完整导出为图片、结构化数据和附件，解决超宽表格只能截到视口的问题。保留现有截图、OCR、录屏/GIF 和滚动截图工作，不重写应用。

## 已验证事实

- 系统 WebKit 使用独立的非持久会话，不读取任何已有浏览器 Cookie，可以打开用户给出的公开分享页并读取 43 条记录；无需 Playwright、浏览器调试或第三方依赖。
- 公开页的 `records_and_meta` 返回完整记录和视图配置；推荐卡经页面自身的附件接口取得，再用 AES-GCM 解密。前次浏览器实测 43 行、15 个可见列、43 张附件均可完整生成。
- 该能力来自飞书公开页面内部接口，不是稳定公共 OpenAPI。连接器必须独立、可替换，失败时明确报告，不假装支持所有飞书页面。

## 方案取舍

1. **采用：Swift CLI + 系统 WebKit + 独立 JavaScript 连接器。** 与现有 SwiftPM/AppKit 一致，零第三方依赖；网页会话由 WebKit 自己建立，不导出 Cookie。
2. 不采用：直接 `URLSession` 调接口。实测匿名调用返回 `Login Required`，无法完成页面会话建立。
3. 不采用：要求用户安装 Node/Playwright，或读取现有 Chrome/Safari 会话。增加安装和权限复杂度，不符合大道至简。
4. 不做通用 OCR 表格按钮。OCR 无法可靠保留原始链接、附件和屏幕外记录。

## 首版契约

命令：

```bash
snapflow table-export <public-feishu-view-url> --output <new-directory> --json
snapflow table-export <public-feishu-view-url> --output <new-directory> --dry-run --json
```

- 首版只接受 `https://my.feishu.cn/share/base/view/<shareToken>`。其他 URL、私有页面、登录态页面和分页未取完的数据明确报错。
- `--dry-run` 只校验 URL 与新目录路径，不访问网络、不创建目录或文件。
- 输出目录必须不存在；首版不支持 `--overwrite`，避免删除或覆盖用户已有目录。
- 成功输出：`table.png`、`table.csv`（UTF-8 BOM）、`table.json` 和 `attachments/`（无附件时不创建空目录）。
- JSON 包含 schema 版本、来源、连接器、可见列、按 rank 排序的记录及原始可见字段值、附件元数据和相对路径；不输出隐藏字段、Cookie、附件解密密钥或 nonce。
- 任意可见附件字段均可处理，不写死 `fldAD54RZH`、雷达编号或推荐卡字段；支持一个单元格多个附件。
- 行数与 `recordsNum` 必须一致，`hasMore=true` 必须拒绝。任一附件失败则整个导出失败，不用空白图冒充成功。
- 表格由原始数据重新渲染，图片按 1 倍像素截取，避免前次 2 倍像素长图重复拼接。超过 100 MP 或 32768 像素高度安全拒绝。
- 网络和渲染限时 120 秒；失败清理临时目录，不发布半成品。

## 安全与隐私

- 只读取用户明确给出的公开 URL；不上传到 SnapFlow 或其他服务，不读取历史、剪贴板或其他浏览器数据。
- WebKit 使用 `.nonPersistent()`，首版不保存登录态；需要登录时报告“公开分享不可用或需要登录”，不引导绕过。
- 文件名只使用记录内附件名经清理后的形式，禁止路径穿越；输出写入同级临时目录，全部成功后移动到目标目录。
- 本批不实现通用网站表格、私有文档、Windows、GUI、自动更新、签名、公证或公开发布；这些仍按原路线另行验收。

## 验收

- 应用内诊断覆盖 URL 校验、CSV 转义、附件路径、输出目录冲突、JSON 可回读和失败清理。
- debug/release 构建、现有 CLI 错误诊断和 codesign 通过。
- 真实导出用户给出的公开表：43 行、15 列、43 个链接、43 张附件；JSON/CSV 可解析，附件图片可解码。
- 对最终 `table.png` 目验首行、末行、最右列和附件，不得重复表头或重复行。
- 更新 README、BETA README 和 Agent Skill，明确首版公开飞书视图的边界，不 commit、push 或修改公开 Release。
