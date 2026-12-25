# SnapFlow 使用说明书与关系图（Windows 纯录屏版 `0.3.2-preview.3` 核对版）

本目录是 **Windows 侧**专用说明书与关系图资料包，按 Windows `0.3.2-preview.3` 源码与本机 CLI 实测逐条核对整理（2026-12-25/26）。

> 为什么不用 Mac 交接包直接替换：Mac 版说明书主体按 Mac `beta.8` 与 GitHub 旧 Windows `0.3.1` 编写，含 Mac 专属快捷键（`⌃⌥S`）、Mac 专属 CLI（`transcribe`/`edit`/`table-export`）和 Mac 架构图。Windows 当前推荐下载为阿里云官网 `https://snapflow.superalpha.com.cn/` 的纯录屏版 `0.3.2-preview.3`（SHA256 `134a96d56705f26d12a67b6c9bd242aacf45f8110e39da984649de581e5170d7`）。

## 文件清单

| 文件 | 用途 |
|---|---|
| `SnapFlow-使用说明书与关系图-Windows版-单文件便携.html` | **双击浏览器直接打开**（内嵌 3 张 3000px 关系图 base64，左侧搜索 + 代码复制按钮，可单独发文件不丢图） |
| `SnapFlow-使用说明书-Windows纯录屏版.md` | Markdown 版说明书（复制进文档 / 知识库用） |
| `关系图1-Windows功能全景与使用流程.png` | Windows 功能全景与使用流程图（3000px 宽 PNG） |
| `关系图2-Windows架构与Agent调用边界.png` | Windows 架构与真实 CLI 调用边界图（3000px 宽 PNG） |
| `关系图3-双端能力对照与竞品定位.png` | Windows `0.3.2-preview.3` vs Mac `0.3.0-beta.8` 逐项对照 + 竞品定位图（3000px 宽 PNG） |
| `关系图-Windows纯录屏版-矢量网页源.html` | 三张图的 HTML 矢量排版源（浏览器无限放大不糊，可改文字后重新截图） |
| `示例文件/给Agent的Windows调用提示词.md` | 可直接复制给 Windows 上的 AI Agent 的调用约束提示词 |
| `示例文件/windows-agent-示例.py` | 已在本机真实跑通的 Python argv 调用示例（含退出码 6 防覆盖断言与 `SNAPFLOW_HOME` 隔离） |
| `示例文件/table-示例.md`、`table-分带示例.png`、`实测结果.json` | 示例输入、真实生成的分带图与脚本实测输出记录 |
| `交付说明-先看.txt` | 交付包总说明与三端下载速查 |

## 快速运行示例脚本

```powershell
python "示例文件/windows-agent-示例.py" "C:\path\to\SnapFlow.Windows.Cli.exe"
```

- 国内三端下载官网：<https://snapflow.superalpha.com.cn/>
