# SnapFlow Windows Legacy 兼容版（.NET Framework 4.8，版本 `0.3.2-legacy.1`）

> **适用对象**：已停更或停服中的早期 Windows——**Windows 7 SP1**、**Windows 8.1**，以及较老的 **Windows 10（1607 / 1809 等）**。同样也兼容 Windows 11。
> 这是 C 路线专门兼容分支：与主线 `0.3.1-preview.1`（.NET 8，使用 Win10 专属 WinRT/WGC）**并行独立**，不替换主线，也不覆盖线上发布包。
> 本交付包**默认已捆绑 Tesseract 5 OCR 运行库与中英文语言包**（在 `tools\tesseract\` 下），解压后 OCR 开箱即用，普通用户不需要另外安装 OCR 软件。

## 〇、给小内存 Win7 办公机定位（替代重型客户端的轻量截图）

这类机器常见痛点是内存小（2GB / 4GB）、机械硬盘，装不上或跑不动飞书这类重型客户端。Legacy 版在内存策略上的定位是：**日常办公截图极轻、常驻极低；OCR 和长截图按需临时用一下、用完释放，不留后台驻留**。

已在 .NET Framework 4.8.1 下用 Windows `GetProcessMemoryInfo` 实测（本机为开发机，真实小内存机器数值以现场自检为准）：

| 使用场景 | 实测进程工作集内存 | 运行方式与释放 |
|---|---|---|
| **GUI 空闲常驻**（主界面挂着不动） | **39.2 MB**（峰值 40.2 MB） | 常驻仅主界面；不加载 OCR 模型、无后台抓屏循环 |
| CLI 单次区域截图 | 峰值 **38.9 MB**（约 0.47s） | 跑完进程退出，0 驻留 |
| CLI `table-shot` 表格出图 | 峰值 **38.2 MB**（约 0.53s） | 跑完即释放 |
| 单次 OCR（调用方主进程 + Tesseract 子进程） | 主进程峰值 **35.1 MB**；Tesseract 子进程峰值 **73.5 MB**（全程约 1 秒） | **Tesseract 只在点 OCR 时临时启动子进程，跑完立即退出（实测退出后 0 个 tesseract 残留进程）**；不用 OCR 时内存占用为 0 |
| 长截图会话（标准 11 屏 `1020×6630`） | 测试宿主进程峰值约 **314.7 MB**（不含浏览器自身） | 段图在会话期间暂存，结束后释放；20–30 屏办公长图峰值相应更高一些 |

**小内存机器使用建议（诚实边界）**：
- **2GB 物理内存机器**：日常截图、标注、表格图非常轻松（几十 MB）；OCR 单次约增加 74MB 临时子进程峰值也能承受；**长截图建议控制在常规长度（例如每次 10–20 屏）**，不要刻意拉满 60 屏 / 50M 像素极端上限（拼接器目前保留段图到最终合并，极限长图瞬时内存会明显升高；若后续 Win7 真机反馈极限长图 OOM，再做流式合并优化）。
- **4GB 物理内存机器**：常规办公截图 + 长截图 + 偶发 OCR 都很宽裕。
- **32 位 Windows 7**：托管主体为 `AnyCPU`，在 32 位系统上是 32 位进程（虚拟地址上限约 2GB），同样建议避免超长满负荷拼接；随包 Tesseract 为 64 位，32 位系统 OCR 需另配 32 位 Tesseract。
- 自检脚本 `self-check.ps1` 已升级：会先报机器内存/位数/.NET Release，**自动记录每一步 CLI 在目标机器上的真实峰值内存 `peakMemMB`**；若未装 .NET 4.8，直接生成一行明确说明而不再刷报错。

## 一、它和主线有什么区别（一张表看懂）

| 模块 | 主线 `0.3.1-preview.1`（.NET 8） | Legacy 兼容版 `0.3.2-legacy.1`（.NET Framework 4.8） |
|---|---|---|
| 运行时 | 自包含 .NET 8（无需装 .NET，但 .NET 8 已于 2026-11-10 停止官方支持） | 依赖系统安装 **.NET Framework 4.8**（装好后双击即用） |
| 截图（全屏/窗口/区域） | GDI + PrintWindow | **相同**：GDI + PrintWindow（Win7 原生支持） |
| 长截图（手动/自动） | 双模式 + 实时悬浮条 | **相同**：共用同一套拼接算法与悬浮条；并修复了 .NET 4.8 下 `Control.DeviceDpi` 返回 96 导致的悬浮条尺寸偏小/文字溢出（改用 Win32 真实窗口 DPI） |
| 悬浮条排除捕获 | `WDA_EXCLUDEFROMCAPTURE`（Win10 2004+） | 仅在真实系统版本 **≥ Win10 2004（10.0.19041）** 时启用（版本号用 `RtlGetVersion` 读取，不受兼容模式虚报影响），旧系统不会退化成黑框 |
| 剪贴板表格分带图 `table-shot` | GDI+ 渲染 + 只读剪贴板 | **相同**：纯 GDI+ 渲染与 Win32 剪贴板读取，不改写剪贴板原文 |
| OCR 文字识别 | Windows 自带 WinRT OCR（仅 Win10+） | **Tesseract 外部进程**（默认使用随包 `tools\tesseract\tesseract.exe` 与 `chi_sim+eng` 语言包，离线识别，走 `stdin/stdout` 管道免落盘） |
| 录屏 MP4 / GIF | WGC 帧源 + Media Foundation H.264/AAC / 内置 GIF89a | **GDI 定时抓帧**帧源（非 WGC）+ 同一套 Media Foundation H.264/AAC / 内置纯托管 GIF 编码（GIF 零外部依赖） |
| `doctor --json` | 动态能力自报 + WGC 探针 | 同样动态自报，`distribution` 为 `windows-legacy-net48`，`videoFrameSource` 为 `gdi`，WGC 项如实报 false，Agent 读 `availableCapabilities` 判断本机此刻可用能力 |

## 二、首次运行前置条件（只需装 .NET Framework 4.8，OCR 已随包自带）

### Windows 7 SP1（最重要，按顺序做）

1. **先补齐两个 SHA-2 根证书补丁**：**KB4490628**（服务栈更新）与 **KB4474419**（SHA-2 代码签名支持）。未打这两个补丁的原版 Win7 SP1 安装 .NET Framework 4.8 会报证书签名错误。
2. 安装微软官方 **.NET Framework 4.8 离线安装包**（`ndp48-x86-x64-allos-enu.exe` 或中文版），装完重启。确认版本：注册表 `HKLM\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full` 的 `Release` ≥ `528040`。
3. **不需要另外安装 OCR**：Tesseract 5.4 运行库已放在程序目录 `tools\tesseract\`，其依赖的 Windows 系统 DLL 均为 Win7 原生自带的经典系统库（`msvcrt`、`kernel32`、`user32`、`advapi32`、`bcrypt` 等，不需要额外安装 VC++ Redistributable）。如果个别精简版 Win7 运行 `tesseract.exe` 失败，可以自行安装 Win7 验证过的 Tesseract 4.1.1 并按第三节配置路径覆盖（`--tessdata-dir` / `--psm` / `stdin stdout` 参数在 Tesseract 4.x 与 5.x 通用）。

### Windows 8.1 / 早期 Windows 10

- 安装 **.NET Framework 4.8** 离线安装包后即可运行；OCR 同样默认使用随包 `tools\tesseract`（也可换成系统已装的 Tesseract）。

## 三、内置与自定义 OCR 路径规则

### 默认（零配置，推荐）
直接运行 `doctor` 或 `ocr`：程序会优先找到同目录下 **`tools\tesseract\tesseract.exe`**，语言包自动指向 **`tools\tesseract\tessdata`**，内含 `chi_sim`（简体中文，Apache-2.0 `tessdata_fast`）、`eng`（英文）、`osd`，默认使用 **`chi_sim+eng` 中英混合识别**。

### 想用外部安装的 Tesseract 覆盖默认路径（可选）
1. `tesseract.exe` 查找顺序：
   - 环境变量 `SNAPFLOW_TESSERACT_EXE`（完整路径）；
   - 环境变量 `SNAPFLOW_TESSERACT_DIR`（目录）下的 `tesseract.exe`；
   - **程序目录下 `tools\tesseract\tesseract.exe`（随包内置）**；
   - 系统 `PATH` 中的 `tesseract.exe`；
   - 系统默认安装目录 `Tesseract-OCR\tesseract.exe`。
2. `tessdata` 目录查找顺序：`SNAPFLOW_TESSDATA_DIR` → `TESSDATA_PREFIX` → Tesseract 所在目录的 `tessdata` → 用户目录 `%LOCALAPPDATA%\SnapFlow\tessdata`。
   - 注意：若只设置了 `SNAPFLOW_TESSERACT_DIR` 指向外部 Tesseract 而希望连语言包也用它自己的，请同时设置 `SNAPFLOW_TESSDATA_DIR=<外部Tesseract的tessdata目录>`（否则语言包候选目录查找顺序里程序内置的 `tessdata` 靠前）。
3. 语言选择：`chi_sim+eng`（都有时）→ `chi_sim` → `eng`。识别通过 `stdin/stdout` 管道完成（`tesseract --tessdata-dir ... stdin stdout -l ... --psm 6 --dpi 150`），不在磁盘写临时图片。默认 `--psm 6` 可用 `SNAPFLOW_TESSERACT_PSM` 修改。
4. 若完全找不到可用 Tesseract 或语言包：`doctor` 的 `ocr`/`gui-ocr` 如实显示 `available=false` 并写明原因；调用 `ocr` 返回退出码 `4`（`OCR_UNAVAILABLE`）。**截图、长截图、标注、表格分带图均不依赖 OCR，照常可用。**

### 开源许可与第三方文件
随包 `tools\tesseract\` 内已附带：
- `LICENSE-Tesseract-Apache-2.0.txt`（Tesseract Apache-2.0 完整许可证）
- `LICENSE-Leptonica-BSD.txt`（Leptonica BSD 许可证）
- `AUTHORS-Tesseract.txt`、`THIRD-PARTY-NOTICE.txt`（各依赖组件与 `chi_sim` 模型来源说明）

## 四、运行与一键自检

1. **完整解压整个 ZIP 目录**（不要只复制 exe；目录里有一组必需的 `System.Text.Json.dll` 等 DLL 与 `.exe.config`，以及 `tools\tesseract` 子目录）。
2. 双击 `SnapFlow.Windows.exe` 打开图形界面；命令行用 `SnapFlow.Windows.Cli.exe`（命令参数与主线一致：`doctor`、`windows`、`capture`、`ocr`、`table-shot`、`scroll`、`record`、`ingest`（本地视频，受 ASR/ffmpeg 条件约束）、`history` 等）。
3. **一键自检**：双击 **`run-self-check.bat`**（脚本为纯 ASCII + PowerShell 2.0 兼容语法，Win7 自带 PowerShell 2.0 可直接跑）。脚本不会移动鼠标、不修改剪贴板，会在 `self-check-output\` 生成 `self-check-summary.txt` 和 `doctor.json`，把这两个文件发回给维护者即可完成 Win7/Win8.1 现场闭环。
   - 自检 6 项：① 系统/.NET 版本与 `doctor`；② 非交互区域截图出 PNG；③ `table-shot --input` TSV 出表格图；④ OCR 探针识别样例汇总；⑤ GIF 2 秒录制；⑥ MP4（H.264 静音）2 秒录制。
4. 未做代码签名。SmartScreen 若提示，点「更多信息」→「仍要运行」。

## 五、Legacy 版已知边界（如实说明）

- **录屏帧源差异**：使用 GDI 定时抓帧，若目标窗口被遮挡会录到遮挡画面；帧率受抓屏与编码耗时自然背压。长截图/悬浮条在 Win10 2004 以下不启用 `WDA_EXCLUDEFROMCAPTURE`，悬浮条默认放在选区外侧避免遮挡。
- **30 分钟长录制**：`long-record-30m` 在 GDI 帧源下未做连续 30 分钟实测，`doctor` 保守标为不可用（可用按分钟分段 `record` 代替）。
- **URL 浏览器播放萃取（`ingest --url --acquire playback`）**：依赖 .NET `ClientWebSocket`，**Windows 7 不支持该 API**（Win8 起系统内建），Win7 上 `doctor` 的 `html5-playback` 如实为不可用。本地视频 `ingest --input` 的可行性以现场 `doctor` 探测的 `ffmpeg/ffprobe` 与 ASR 可用性为准。
- **语音转写 ASR**：`doctor` 通过 PowerShell `System.Speech` 探测中文 `zh-CN` 识别器（脚本已兼容 Win7 PowerShell 2.0，不依赖 `ConvertTo-Json`）。中文版 Win7 通常自带中文识别器，英文版无中文识别器则如实报不可用（此时配置了云端 ASR 环境变量才可用云端转写，`windows-speech-asr` 仍如实报本地识别器缺失）。
- **OCR 模型差异**：Tesseract 与 WinRT OCR 模型不同，清晰屏幕截图文字识别效果实测良好，手写体/艺术字/极小字效果与 WinRT 可能不同；放大与对比度增强重试策略两条分支共用同一套代码。
- **32 位系统与 Win7 N/KN**：托管主体为 `AnyCPU` 可在 32 位 Windows 运行，但随包 `tools\tesseract` 是 **64 位**运行时——32 位 Win7 若需 OCR 请用 32 位 Tesseract 并配置 `SNAPFLOW_TESSERACT_DIR` 与 `SNAPFLOW_TESSDATA_DIR` 指向它。Win7 N/KN（无 Media Foundation）缺 H.264 DLL，`doctor` 会检测 `mfh264enc.dll` 如实标 MP4 不可用（GIF 仍可用）。

## 六、当前验证状态（如实区分三级证据）

- **已在本机 .NET Framework 4.8.1 运行时上直接执行 `net48` 二进制真机验证通过**：
  - GUI/CLI 双工程 Release 编译 **0 错误 0 警告**，自带 `System.Text.Json` 等托管依赖与绑定重定向 `.exe.config`；
  - 反射元数据审计：程序集镜像运行时 `v4.0.30319`、`mscorlib` 引用版本 `4.0.0.0`、**零 WinRT 程序集引用**、全部类型可加载；
  - `doctor --json`（28/30 可用，OCR 探针 Tesseract 识别出 `123`）、`table-shot`（`--input` 与 `--clipboard`，剪贴板前后哈希不变）、非交互区域截图 `640×480`；
  - 中英混合图片经 `ocr` CLI 识别为「订单号 SF2026 测试123」；
  - GDI 帧源录制：GIF 2s（21 帧 `640×480`）、静音 MP4（H.264 `2.09s`）、系统声 MP4（`h264` + `aac` `3.08s`）均可解码；
  - 长截图 S1 真机回归 **A（自动）/ B（手动到底）/ C（自动↔手动互切）/ D（悬浮条可见性/不抢焦/零残留）四项全部 PASS**：A、B 输出 `1020×6630` 对参考高度比 `1.0`、对齐 MAE 约 `0.312–0.313`、接缝偏移恒定零跳变、OCR `001/120` 全中；HUD 在 150% DPI 下物理尺寸恢复 `900×90`。
- **已做静态/依赖与模拟验证**：系统版本门槛（Win7/8.1/1809/2004 边界）与 `doctor` GDI 映射/无 WebSocket 降级等 12 项单测在 `net8` 和 `net48` 双框架下均通过；无 Tesseract 时的 `ocr=false` 降级映射由既有 `doctor` 能力映射单测覆盖。
- **尚未在 Windows 7 SP1 / Windows 8.1 实体机或虚拟机上真机验收**：最终现场闭环请在这类机器上运行一次 `run-self-check.bat` 并回传 `self-check-summary.txt` 与 `doctor.json`。
