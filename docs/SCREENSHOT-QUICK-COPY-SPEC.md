# SnapFlow「截图即复制 · 对标飞书」体验规范与双端落地交接 SPEC

> 文档日期：2026-12-26
> 编写方：Windows 侧 Kimi Code（已在 Windows 真机实现、部署并完成端到端验证）
> 接收方：Mac 侧 Kimi Code（在 macOS 上按本规范完成 Mac 落地与真机验收）
> 目的：用户明确要求「把这个事说清楚写成文档，Mac 将来也面临同样的修改，不想说第二遍」。本文自包含背景、用户原话、飞书交互规范、双端源码根因（已逐行核实，非猜测）、Mac 修改清单与验收用例。**Mac 侧无需用户再补充口述，直接按本文执行。**

---

## 0. 给 Mac 侧 Kimi Code 的一句话执行指令

读完本文件后，在 **macOS 对应的开发分支**（不要直接改 Windows 分支 `feature/windows-pure-recording-preview3`，建议在 `feature/capture-upgrade` 或新建 `feature/mac-quick-copy` 分支）完成：

1. 区域截图/窗口截图/全屏截图完成后**默认立即把纯图像写入系统剪贴板**（不混入文件 URL），**不再默认弹出需要手动点「复制」的 QuickAccess 卡片**；
2. **关闭全部框选浮层并把焦点还给截图前的原前台应用**，让用户截完直接 `Cmd+V` 就能粘进刚才的输入框；
3. 补齐**双击选框内完成**、鼠标可点的工具条「✓ 完成（复制）」、Esc 取消不弹主窗口、防叠罗汉、拖拽连续不被工具条打断；
4. 按需「标注」入口进入 `EditorWindow` 时**先把原图复制进剪贴板保底**，并支持 `Return` / `Cmd+Return` 完成复制并关闭、`Esc` 直接关闭且同样还原焦点；
5. 跑完本文第 7 节全部验收用例（**必须在飞书或微信真实输入框里验证 `Cmd+V` 粘出来的是内联图片而非文件附件**，并跑剪贴板类型检查确认无 `.fileURL`），如实汇报已测与未测项。

---

## 1. 用户原话与核心诉求（最高优先级，勿稀释）

用户在 Windows 真机使用中的原话：

> 「我们截完图马上就是复制和黏贴，我们现在还需要复制，专门点一下复制才能去粘贴。我觉得这个步骤怨太多了，我现在使用中最多的还是飞书截屏，就是便捷进上，尽量让用户少操作就可以完成任务。我觉得这是一个很重要的。」

> 「觉得你可以重点研究一下飞书的这个截屏软件，它的设计上还是有很多可取之处的。我们起码达到它的水平。」

> 「那这个修改的话，是不是需要文档呢？这个把这事说清楚，因为 Mac 它将来也面临这个问题的修改，到时候我不想说第二遍了。」

**核心结论（产品第一原则）**：

- 用户截图的第一目的是**「拿去粘贴到当前对话/文档里」**，不是「打开一个编辑器慢慢处理」。
- 一切附加功能（标注、保存 PNG/JPEG、OCR、钉图、长截图、GIF）都**按需进入**，绝不能挡在「截图 → 粘贴」这条主路径前面。
- 衡量标准只有一条：**不标注的普通截图，用户操作步数是否达到飞书水平（热键 → 框选 → 完成即走 → 直接 `Cmd+V` / `Ctrl+V`，中间 0 次额外点击、0 次手动切窗口、0 个拦截弹窗）。**

---

## 2. 飞书截图交互规范（本 SPEC 的目标契约）

以下是把飞书截图「好用」拆解成的可测试行为契约，双端通用：

### 2.1 主路径（0 额外点击，第一优先级）

流程：`截图热键` → 屏幕冻结并出现框选浮层（键盘焦点必须在浮层上）→ 拖框（可拖边角微调、框内拖动移动）→ 任一完成手势 → 立即完成。

**完成手势（三选一均可，必须都支持）**：

1. **双击选框内部**（双击点在有效选区内才完成，点在空白处不算）；
2. **按 Enter / Return**（无论当前焦点落在哪个按钮上，都是「确认当前模式」，绝不变成「触发焦点按钮」）；
3. **鼠标点击工具条上的主按钮「✓ 完成」**（按钮文案要让用户一眼知道完成后就复制好了，例如 Windows 用「✓ 完成复制」）。

**完成后的 5 个必须动作（同一拍完成，缺一不可）**：

1. **纯图像立即进剪贴板**：剪贴板只放图像数据（Windows 标准位图 `CF_DIB`/`Bitmap`；Mac 用 `NSPasteboardTypePNG` 或 `NSImage` 数据），**绝不混入文件路径 / `NSURL` 文件 URL**，防止微信/飞书把它当成「文件附件」粘贴。
2. **本地历史静默保存**：继续写入本地历史以便找回，但保存失败不得阻塞剪贴板复制，且绝不弹出「另存为」对话框。
3. **界面全部收起**：框选浮层全部关闭；**不自动打开标注编辑器、不自动弹出主面板、不弹出常驻的预览卡片**。
4. **焦点还给原前台窗口/App**：把焦点还给按下截图热键之前用户正在操作的窗口（例如飞书聊天输入框）。如果本软件主窗口在截图前是隐藏或最小化的，截图后**继续保持隐藏，绝不弹到前台抢焦点**。
5. **轻反馈、零弹窗**：只允许两种反馈——(a) 飞书式完全静默（浮层消失即反馈）；或 (b) 一个 **1.5 秒左右自动消失、不抢键盘焦点（`NOACTIVATE`）、鼠标穿透或不可点击**的小提示（如「已复制到剪贴板，可直接 Ctrl+V 粘贴」）。**严禁**弹 `MessageBox` / `NSAlert` 提示「复制成功，请点击确定」。

### 2.2 取消路径（Esc）

- 按 `Esc` 立即关闭全部框选浮层，取消本次截图；
- **不弹出主面板**（热键触发且主窗口原本隐藏/最小化时保持隐藏）；
- 把焦点还给截图前的原前台窗口/App；
- 不修改剪贴板内容。

### 2.3 标注路径（按需进入，也要最少操作）

- **入口**：选框工具条上的「标注」按钮，或键盘快捷键（Windows 定为 `Space`；Mac 见 5.3 节关于 `keyCode 49` 的兼容方案）。
- **进入编辑器时的保底复制**：打开编辑器第一件事就是把**未标注的原图**复制进剪贴板——这样即使用户不想标了直接关掉，剪贴板里也已经有图可粘。
- **编辑器内快捷键**：
  - `Enter` / `Return`（或 `Ctrl+C` / `Cmd+C`）：渲染当前标注结果 → 写入剪贴板 → **立即关闭编辑器**；
  - `Esc`：**直接关闭编辑器**（剪贴板里仍有保底原图）；
  - `Ctrl+Z` / `Cmd+Z`：撤销上一步标注。
- **编辑器关闭后**：同样执行「主窗口按截图前状态恢复（热键触发且原本隐藏则不弹）+ 焦点还给原前台窗口」，不额外弹窗。
- **远期演进（P1）**：飞书的标注是在**选框浮层内直接画箭头/文字/马赛克**，画完点 ✓ 一次完成，连独立编辑器窗口都不弹。本阶段允许用「独立编辑器减阻版」先达标；若 Mac 侧能直接在 `AreaSelectionView` 内联标注，体验会更接近飞书，值得优先做。

### 2.4 稳定性与防干扰硬规则（Windows 实测踩坑总结）

1. **防叠罗汉**：已有区域选择浮层打开时再按截图热键，**只能激活已有的那个浮层到前台**，绝不新开第二个全屏浮层叠在上面（否则用户按 Esc 关了一个还有一个，会觉得软件「退不出去」）。
2. **框选浮层必须拿到键盘焦点**：从后台全局热键弹出框选浮层时，必须确保它是前台活动窗口（Windows 用 `AttachThreadInput` + `SetForegroundWindow`；Mac 用 `NSApp.activate` + `makeKeyAndOrderFront`），保证 `Esc` / `Enter` 一定被框选浮层接住，绝不漏给背后的微信/文档。
3. **拖拽必须锁定鼠标捕获**：按下鼠标左键开始画框/移动/缩放时，必须锁定鼠标捕获（Windows `this.Capture = true`），松手时释放（`Capture = false`）。
   - 原因：工具条紧贴选框下方实时跟随（`选框底边 + 12px`），鼠标向下拖拽时轨迹会反复穿进工具条矩形。若不锁捕获，鼠标进入工具条后移动和松手事件被工具条抢走，导致**选区尺寸卡死、拖拽断线甚至松手误触按钮**。
   - 同理：拖拽进行中工具条浮动位置不得把按钮送到鼠标当前坐标下挡住拖拽；若采用自绘单一视图（如 Mac `AreaSelectionView` 内部用代码画工具条按钮而非 `NSView` 子控件），天然不会因子视图抢 `mouseDragged` 而断流，但仍需确保命中测试只在松手点击时判断按钮区域。
4. **工具条与高 DPI 规则**：
   - 按钮宽度按实际字体测量文字宽度自适应（`MeasureText + 内边距`），兼容 100% / 125% / 150% / 200% 缩放，**文字绝不截断、按钮两两不重叠**。
   - 提示条高度紧凑（一行字高约 30~40 像素），紧贴工具条上方，不飘在半空、不形成大面积遮挡块。
   - 空选区（宽高 < 4px）与有效选区的浮层定位分支要清晰，空选区时工具条固定在屏幕底部安全位置。
5. **剪贴板写入重试**：剪贴板偶尔被其他软件短暂占用，复制失败应做 3~5 次短间隔重试（例如每次间隔 60ms），尽量保证一次成功。

---

## 3. 双端源码根因诊断（均已直接读源码核实，非猜测）

### 3.1 Windows 旧版根因（改造前）

- `windows/SnapFlow.Windows/Program.cs`：区域截图完成后走 `CaptureImage`，无条件 `new AnnotationEditorForm(...).Show(this)` 弹出 1100×800 独立编辑器，**此时剪贴板里根本没有图片**；`finally { Show(); }` 还会把主窗口弹出来抢焦点。
- `AnnotationEditorForm.cs`：只有「完成并复制」按钮，无 `Enter` / `Ctrl+C` 快捷键；且默认工具是箭头，普通截图也进这里纯属绕路。
- `RegionSelectionForm.cs` 叠加的交互缺陷：
  - 不支持双击完成；
  - `Enter`/`Esc` 未设 `SuppressKeyPress`，且焦点在按钮上时 `ProcessDialogKey` 会先拦截 `Enter` 去触发焦点按钮 Click（例如「截图」模式切换按钮），导致按 Enter 关不掉框选窗；
  - 后台热键 `ShowDialog` 不保证键盘焦点在框选窗上，`Esc` 会漏给背后的应用；
  - 未设 `Capture = true`，向下拖框时鼠标撞进跟随选框底部移动的工具条后丢失鼠标捕获，选区卡死甚至误点按钮；
  - `hintPanel` 只设宽不设高（默认 100px 大白块），且空选区传非 `null` 的 `Rectangle` 导致提示条飘半空；
  - 150% DPI 下「长截图」文字宽 64px 而按钮固定宽 62px 导致截字；布局分支读 `.Visible` 在父窗体未显示时误返回 `false`，造成按钮位置重叠。
  - 连按两次 `Ctrl+Alt+S` 会叠出多个全屏框选窗。

### 3.2 Mac 当前版根因（逐行核实当前仓库源码）

源码目录：`Sources/SnapFlow/`

1. **截完不复制，弹常驻卡片等用户点复制**：
   - `AppDelegate.swift:84-92`：`captureService.onCapture` 收到结果后执行 `CaptureStore.shared.save(...)` 然后 **`self.quickAccess.show(item: item)`**。
   - `QuickAccessController.swift`（第 19-43 行）：创建 `344×236` 的 `NSPanel` 浮出「截图已就绪」卡片；**没有任何自动关闭定时器**（第 6 行状态初始为「已保存到本机历史」，只有手动点右上角 × 或执行动作后卡片才变化/关闭）。
   - 用户必须在这张卡片上手动点 **「复制」按钮**（`QuickAccessController.swift:159` `actionButton("复制", ...)` → `.copy` → 第 82 行 `CaptureStore.shared.copyToPasteboard(item)`）才能把图放进剪贴板。**这正是用户抱怨的「专门点一下复制才能去粘贴」在 Mac 上的同款问题！**
   - 卡片位置固定在右下角（`position(panel)` 第 69-77 行，距右 24px、距底 24px），一直挂在屏幕上直到手动关。
2. **复制时混入了文件 URL，可能粘成附件而非图片**：
   - `CaptureStore.swift:73-78`：
     ```swift
     func copyToPasteboard(_ item: CaptureItem) -> Bool {
         guard let image = image(for: item) else { return false }
         let pasteboard = NSPasteboard.general
         pasteboard.clearContents()
         return pasteboard.writeObjects([image, item.url as NSURL])
     }
     ```
   - 同时写入 `[image, item.url as NSURL]`（界面文案写死「PNG 与文件已复制」）。在 macOS 上部分应用粘贴时会优先处理 `NSFilenamesPboardType` / `fileURL`（文件路径），**导致粘贴出来变成文件图标/附件卡片，而不是内联图片**——这会直接破坏「截完马上粘贴」的目标！
   - 对比：`EditorWindow.swift:72-77` 的 `copyImage()` 写法 `pasteboard.clearContents(); pasteboard.writeObjects([output])` 是纯图像写法，是正确方向（保持不含 URL）。
3. **区域框选手势与鼠标完成入口不足**：
   - `AreaSelectionWindow.swift`（`AreaSelectionView`）：
     - `mouseUp`（第 195-198 行）只把 `operation = .none` 结束拖动，**不完成截图**；
     - `mouseDown`（第 151 行起）**没有处理 `event.clickCount == 2` 双击完成**（已 grep 确认全文件无 `clickCount`）；
     - 完成只能靠键盘 Return（`keyDown` 第 211-231 行：`case 36, 76` 触发 `onFinish?(selection)`），选框周围**没有鼠标可点的「完成」按钮工具条**（对不习惯记键盘确认的用户不友好，也不像飞书有 ✓ 按钮可点）。
     - `keyDown` 第 217-219 行 **`case 49:`（`kVK_Space`）当前功能是「若 `selection == nil` 则 `selection = defaultSelection()` 生成默认选区」**——Mac 若引入 `Space` 作为「标注」快捷键，**必须兼容这条既有逻辑**（建议：`selection == nil` 时 Space 仍生成默认选区；`selection != nil` 时 Space 进入标注，详见 5.3）。
   - `AreaSelectionWindow` 本身是 `NSPanel`（`styleMask: [.borderless, .nonactivatingPanel]`），但 `present()`（第 57-61 行）调用了 `NSApp.activate(ignoringOtherApps: true)` 激活本应用；截图完成或取消后，代码里**未见显式恢复原前台应用激活**（`CaptureService.captureArea` 完成回调只调 `self.onCapture?(...)` 或 `self.onCancel?()`，AppDelegate 的 `onCapture` 去弹卡片，`onCancel` 在 `configureCaptureCallbacks` 附近——Mac 落地时请确认 `onCancel` 也恢复原前台 App，不弹主面板/欢迎窗）。

---

## 4. Windows 本次已落地实现（供 Mac 对照参考）

本 SPEC 对应代码已提交在 Windows 分支 `feature/windows-pure-recording-preview3`（具体 commit 见 GitHub 文件历史；Windows 本机已部署到 `%LOCALAPPDATA%\Programs\SnapFlow` 运行并实测）。

> 诚实边界说明：
> - Windows 本次采用「截完即复制 + 双击/Enter/按钮完成 + 空格按需进减阻版独立标注编辑器」，**尚未把标注画线内联进选框浮层**（内联画箭头/马赛克列为后续 P1）。
> - Windows 线上阿里云官网 ZIP（`0.3.2-preview.3`）目前仍是改造前的包，**本次改动尚未重打发布官网 ZIP，也未改包内 `先读我.txt` 与 README 以免与线上包不一致**。后续发布新版 Windows ZIP 时需同步更新官网文案与使用说明书。

### 4.1 Windows 改动文件清单

| 文件 | 改动内容 |
|---|---|
| `Program.cs` | `StartAreaCaptureAsync` 在 `Hide()` 前记录 `wasVisible`（排除最小化）和 `previousForeground`；取消时按 `wasVisible` 恢复主窗口或还回原前台焦点；新增 `CaptureQuickScreenshotAsync`：截完立即 `ClipboardService.CopyImage`、静默存历史（try/catch 不阻塞）、默认不弹编辑器、主窗口原本隐藏则保持隐藏并 `RestorePreviousForeground` 还回焦点、弹 `CopyToastForm`；`annotate == true` 时才 `ShowDialog()` 打开标注编辑器，关闭后同样不弹主窗口并还焦点；`activeRegionPicker` 字段做防重入锁，重复热键只激活已有框选窗；全屏截图与窗口截图也改为默认直接复制。 |
| `RegionSelectionForm.cs` | 新增 `AnnotateRequested` 属性；新增「标注」按钮（仅 Screenshot 模式显示）与 `Space` 进入标注；新增 `OnMouseDoubleClick` 双击选框内直接完成；`Confirm()` 加 `closing` 幂等保护，`Enter`/`Esc` 设 `SuppressKeyPress = true` 并新增 `ProcessDialogKey` 兜底确保 Enter 永远是确认、Esc 永远是取消；`OnShown` 用 `AttachThreadInput` + `SetForegroundWindow` 强制拿键盘焦点；`OnMouseDown` 设 `Capture = true`、`OnMouseUp` 释放 `Capture = false` 根治拖拽穿工具条断流；空选区传 `null` 给 `ComputeSelectionOverlays` 并用 `hasBox` 判断提示条位置；提示条高度固定紧凑（30~42px）；所有按钮宽度按 `TextRenderer.MeasureText` 自适应；布局分支改用局部 `isShot`/`isMp4` 布尔变量不读 `.Visible`。 |
| `AnnotationEditorForm.cs` | 「完成并复制 (Enter)」按钮移到工具条第一位；`OnShown` 先把原图复制进剪贴板保底；`OnKeyDown` 支持 `Enter` / `Ctrl+C` 完成复制并关闭、`Esc` 直接关闭；状态栏提示更新。 |
| `ClipboardService.cs` | `CopyImage` 增加 5 次 `ExternalException` 重试（间隔 60ms），保持用户已验证可正常粘贴的标准位图格式。 |
| `CopyToastForm.cs`（新增） | `WS_EX_NOACTIVATE` + `WS_EX_TOOLWINDOW` 不抢焦点无边框小提示，`WM_NCHITTEST` 返回 `HTTRANSPARENT` 鼠标完全穿透，1.5 秒 `Timer` 自动关闭，位于屏幕右下角不挡输入区。 |
| `windows/tests/RecordingCore.Tests/FormsLayoutGeometryTests.cs` | 新增截图工具条按钮互不重叠、文字宽度不截断、提示条高度 ≤42 断言；新增 `RegionSelection_DragThroughToolbarKeepsSelectionAndReleasesCapture` 像素级拖拽精度测试。**33 项单测全部通过（33 passed / 0 failed）**，net48 `Legacy` 工程编译 0 错误。 |

### 4.2 Windows 当前快捷键与手势契约

| 场景 | 手势 / 按键 | 行为 |
|---|---|---|
| 唤起或启动软件主面板 | `Ctrl + Alt + P` | 未运行则启动，已运行则激活到前台（单实例守护，不重复开） |
| 区域截图 | `Ctrl + Alt + S` | 打开框选浮层（强制键盘焦点、防叠罗汉） |
| 框选内直接完成并复制 | 双击选框内 / `Enter` / 点「✓ 完成复制」 | 纯图进剪贴板 → 界面全收 → 焦点回原窗口 → 1.5s 鼠标穿透提示 |
| 进入标注后完成 | 先按 `Space` 或点「标注」→ 画完后按 `Enter` 或 `Ctrl+C` 或点「完成并复制 (Enter)」 | 原图保底复制 → 打开编辑器 → 标注结果进剪贴板并关闭 → 焦点回原窗口 |
| 取消截图 / 关闭标注窗 | `Esc` | 取消/关闭，不弹主窗口，焦点回原窗口（标注窗内 Esc 时剪贴板有保底原图） |
| 录制视频 | `Ctrl + Alt + R` | 打开录屏选择面板；录制中再按即停止保存（本次未改录屏逻辑） |

---

## 5. Mac 精确修改清单（按文件与函数执行）

### 5.1 剪贴板：拆分为「纯图复制」与「文件复制」，杜绝混入 `fileURL`

文件：`Sources/SnapFlow/CaptureStore.swift`

1. 将现有 `copyToPasteboard(_ item: CaptureItem)` 拆开（或改语义并新增专用方法），建议改为：

```swift
@discardableResult
func copyImageToPasteboard(_ image: NSImage) -> Bool {
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { return false }
    let pb = NSPasteboard.general
    pb.clearContents()
    return pb.setData(png, forType: .png)
}

@discardableResult
func copyFileURLToPasteboard(_ item: CaptureItem) -> Bool {
    let pb = NSPasteboard.general
    pb.clearContents()
    return pb.writeObjects([item.url as NSURL])
}
```

2. 说明：写入 `.png` 原始数据是最通用、最干净的做法（飞书、微信、备忘录、Safari 均优先识别为内联图片），且 `clearContents()` 保证不会残留上一次的文件 URL。`copyImageToPasteboard` 也可保留 `writeObjects([image])` 兼容（`EditorWindow.copyImage` 已验证该写法可用），**关键是绝不写入 `item.url as NSURL`**。
3. `QuickAccessController.swift:81-83` 的 `.copy` 分支若保留卡片功能，也改为调用纯图复制，状态文案改为「已复制图片，可直接粘贴」。

### 5.2 主路径：默认截完即复制、不弹常驻卡片、焦点还给原前台 App

文件：`Sources/SnapFlow/AppDelegate.swift`（`captureService.onCapture` 第 84-92 行）

1. **记录原前台应用**：
   - 在 `CaptureService.captureArea` / `captureFullscreen` / `WindowSelectionWindow` 截图入口（即调用 `NSApp.activate` 或显示浮层之前）记录 `let previousApp = NSWorkspace.shared.frontmostApplication`（若该 App 是自己则记为 nil）。建议在 `CaptureService` 属性或 AppDelegate 属性中保存。
2. **截完立即复制纯图 + 静默保存历史**：
   - `onCapture` 中照旧 `try CaptureStore.shared.save(image: result.image, source: result.source)` 存历史（用 `try?` 或 `do-catch` 容错，历史失败不应阻止复制），然后立即 `CaptureStore.shared.copyImageToPasteboard(result.image)`。
3. **不再默认 `quickAccess.show(item: item)`**：
   - 默认路径直接不调用 `quickAccess.show`；如果你希望保留一个轻反馈，新增一个**1.5 秒自动关闭、`nonactivatingPanel`、鼠标穿透（`panel.ignoresMouseEvents = true`）**的小条提示「已复制图片，可直接 Cmd+V」，或者干脆完全静默（飞书就是完全静默）。
   - 建议给菜单加一项勾选项「截图后显示预览卡片」，**默认关闭**；只有用户主动开启时才弹 `quickAccess.show(item:)`。这样兼顾喜欢旧卡片的人，主路径默认达标。
4. **恢复焦点到原前台 App**：
   - 完成和取消（`onCancel`）都要做恢复：若 `previousApp` 非空且仍在运行，调用 `previousApp.activate(options: [])`（或兼容写法 `activate(options: [.activateIgnoringOtherApps])`，按项目最低 macOS 部署版本选择）；若 `previousApp` 为空或就是自己，不要强行激活自己的主面板/欢迎窗（确保欢迎窗、主面板不因 `applicationShouldHandleReopen` 或 `quickAccess` 而弹出来）。
   - 检查 `AppDelegate.applicationShouldHandleReopen`（第 35-38 行）：目前当没有可见窗口时 reopen 会 `showWelcome()`。截完图执行 `previousApp?.activate` 是在激活别的 App，不会触发自己的 reopen；但要确保取消路径 `onCancel` 里**没有调用 `showWelcome()` 或打开主窗口**（请到 `AppDelegate` 中 `onCancel` 的赋值处核实并保持一致）。

### 5.3 框选浮层：双击完成、鼠标工具条、Space 兼容、拖拽不断流

文件：`Sources/SnapFlow/AreaSelectionWindow.swift`（`AreaSelectionView`）

1. **双击完成**：
   - 在 `mouseDown(with event: NSEvent)` 开头处理：若 `event.clickCount == 2` 且当前 `selection` 非空且包含当前点击点（屏幕/视图坐标换算一致）→ 直接调用 `onFinish?(selection)` 并 `return`（同时避免触发后续移动拖拽状态）。
2. **鼠标可点的选区工具条（强烈建议加，对齐飞书 ✓ 按钮）**：
   - 当选区有效（`selection.width >= 4` 且 `selection.height >= 4`）时，在选框下方绘制/显示一个紧凑工具条（选框下方空间不足时放选框上方），至少包含按钮：「✓ 完成」、「标注」、「保存」、「取消」。
   - 若用子 `NSView`/`NSButton` 实现，**拖拽画框期间（`mouseDown` 到 `mouseUp` 之间）确保鼠标拖拽事件不被工具条子视图拦截**：AppKit 推荐在 `mouseDown` 里进入自循环跟踪（`while` 循环读 `nextEvent(matching: [.leftMouseDragged, .leftMouseUp])`）处理绘制选区直到鼠标松开——这是 macOS 截图框选最标准的写法，能 100% 保证拖拽连续、绝不被子视图抢事件，松开鼠标后再刷新工具条位置。项目当前用的是 `mouseDragged` 回调方式，若保留该方式，请确保拖拽时不移动工具条进入鼠标前方，或工具条仅在非拖拽态响应鼠标。
   - 点击「✓ 完成」→ 等同于 Return 完成（走默认即复制路径）；点击「标注」→ 把当前选区图像交给编辑器路径；点击「取消」→ `onFinish?(nil)`（同 Esc）。
3. **键盘处理 `keyDown`**：
   - `Return`（36）/ 小键盘 Enter（76）：保持直接 `onFinish?(selection)`（返回默认即复制路径），若 `selection == nil` 保持现有 `defaultSelection()` 逻辑不变。
   - `Esc`（53）：`onFinish?(nil)` 返回取消，外层确保不弹主窗口并恢复原前台 App。
   - `Space`（49）**兼容既有逻辑**（原代码 `selection == nil` 时生成默认选区）：
     - 推荐规则：`selection == nil` 时保持原样生成默认选区；`selection != nil` 时进入「标注」（与 Windows `Space` 标注对齐，且不破坏老习惯）。
     - 用布尔属性（如 `var annotateRequested = false`）区分「普通完成（即复制）」与「标注后复制」，在 `AreaSelectionResult` 里增加 `let openEditorForAnnotation: Bool` 传给 `CaptureService` / `AppDelegate`，让 `onCapture` 根据该标志决定是「直接复制不弹窗」还是「复制保底后打开编辑器」。
   - 更新选区旁提示文字（如果画了提示文字）为：`双击 / Return 复制 · 有选区按空格标注 · Esc 取消`。

### 5.4 编辑器（按需进入时）：保底复制 + 键盘一键完成 + 关闭还原焦点

文件：`Sources/SnapFlow/EditorWindow.swift`、`AppDelegate.swift`（`openEditor` / `present`）

1. `EditorWindowController.present()` 或窗口显示时：先调用一次纯图复制（保底原图进剪贴板），让用户进编辑器后想直接粘贴也不落空。
2. 键盘快捷键（注意避开文字输入框正在编辑文字时的回车冲突：当焦点不在文本输入框时触发）：
   - `Return`（无修饰键）或 `Cmd+Return`：调用现有 `copyImage()`（它已是纯图 `writeObjects([output])` 写法，正确）→ **关闭编辑器窗口**。
   - `Cmd+C`：在未选中标注对象或常规态下也可绑定 `copyImage()`（若编辑器已有对象复制语义冲突，则只用 `Return` / `Cmd+Return` 并在按钮文案上写明快捷键）。
   - `Esc`：`performClose(nil)` 直接关闭窗口（原图保底已在剪贴板）。
3. 编辑器窗口关闭回调（`editor.onClose`，`AppDelegate.swift:44-49`）中：除了清理 `editors` 数组，**不要弹主面板/欢迎窗**，且若是本次「标注后复制」流程，关闭时确保焦点回到截图前的原前台 App（而不是留在 SnapFlow 空桌面）。
4. 主窗口按钮或菜单里「历史记录打开图片」走原有 `openEditor` 逻辑不受影响（看历史主动编辑时保留编辑窗口合理；同样支持 `Return` 完成复制关闭即可）。

---

## 6. 双端统一验收清单（Mac 必须真机逐项实测）

环境准备：在 Mac 真机构建运行新版 SnapFlow。准备一个用于粘贴的目标 App（**优先真实微信或飞书 Mac 客户端聊天窗口**，其次可用「备忘录」或文本编辑器）。测试时先把 SnapFlow 主面板/欢迎窗关掉或隐藏（只留菜单栏后台运行），模拟用户真实后台使用。

| 编号 | 操作步骤 | 预期结果（全部满足才算过） |
|---|---|---|
| **T1 热键+Return 直接粘贴** | 鼠标点进微信/飞书聊天输入框确保其在前台 → 按 SnapFlow 区域截图热键 → 拖一个框 → 按 `Return` → **不做任何鼠标点击或切窗口**，直接按 `Cmd+V` | 按热键后浮层抢到焦点；`Return` 后浮层消失、主面板/编辑器/常驻卡片均未弹出；焦点已回到微信/飞书输入框；`Cmd+V` 一次就粘出**内联图片**（不是文件附件卡片） |
| **T2 双击选框完成** | 同 T1，拖框后**双击选框内部** → 直接 `Cmd+V` | 与 T1 完全相同：立即复制、无多余窗口、焦点在原聊天框、直接粘出内联图 |
| **T3 点「✓ 完成」按钮**（若做了工具条） | 拖框后鼠标点选框旁「✓ 完成」 → 直接 `Cmd+V` | 与 T1 完全相同 |
| **T4 Esc 干净取消** | 主面板原本隐藏，按截图热键 → 框选或没框选都行 → 按 `Esc` | 全部框选浮层消失，主面板不弹出，焦点回到原输入框，剪贴板内容未被覆盖 |
| **T5 防叠罗汉** | 按一次截图热键不结束 → 再按一次截图热键 | 屏幕上始终只有 **1 个**框选浮层（第二次只是把已有的激活到前台），按一次 `Esc` 即完全退出 |
| **T6 拖拽不断流不误触** | 从屏幕上半部向下拖出一个较高的选框（鼠标轨迹多次穿过选框下方工具条的位置） | 选框尺寸跟手连续、松手后尺寸等于实际拖出的矩形，不卡死、不弹错、不误触工具条按钮；松手后微调边角正常 |
| **T7 标注后一键复制关闭** | 截图热键 → 拖框 → 用标注快捷键/按钮进编辑器（确认此时剪贴板已有原图） → 画一个箭头 → 按 `Return` → 回到原聊天框后 `Cmd+V` | 编辑器打开时原图已在剪贴板；画完按 `Return` 后编辑器立即关闭、主面板不弹、焦点回到原输入框；`Cmd+V` 粘出的图包含刚画的箭头 |
| **T8 标注按 Esc 也有保底图** | 进编辑器后不画或画几笔 → 按 `Esc` | 编辑器关闭，主面板不弹，焦点回原输入框；剪贴板里有图可直接粘贴（保底原图） |
| **T9 剪贴板类型无文件 URL** | 完成任意一次截图后（尚未做其他复制前），在终端执行下方命令检查 `NSPasteboard.general.types` | 输出包含 `NSPasteboardTypePNG`（或 `public.png` / `NSPasteboardTypeTIFF` 图像类型），**不包含 `NSFilenamesPboardType` / `public.file-url`** |
| **T10 Retina/缩放布局检查** | 在 Retina 屏及外接显示器（如有）下截图，观察工具条与提示条 | 所有按钮文字完整显示（「✓ 完成」「标注」「取消」不截断）、按钮之间无重叠、提示文字清晰不遮挡大块内容 |

**T9 终端检查命令（Mac 可直接执行）**：

```bash
swift -e 'import AppKit; let pb = NSPasteboard.general; print(pb.types ?? []); print("hasPNG:", pb.data(forType: .png) != nil); print("hasFileURL:", pb.data(forType: .fileURL) != nil)'
```

预期：`hasPNG: true`（或含 TIFF 图像数据可读）、`hasFileURL: false`（输出 `false` 才表示剪贴板干净不含文件路径）。

**T1 / T7 真实粘贴验证要求**：必须在真实微信或飞书聊天输入框里按 `Cmd+V` 并看输入框内显示的是**图片缩略图**（测试后按 `Esc` 或 `Cmd+Z` 清除输入框草稿、不要点发送骚扰别人，或发给自己文件传输助手/自己的单聊）。把验证过程截图存档作为交付证据。

---

## 7. Mac 交付时的回报格式要求（让用户省心，不用来回追问）

完成后请一次性向用户汇报：

1. **本机是否已装好并启动可用**：安装/替换路径、版本号、正在运行的进程名；
2. **Mac 用户现在怎么用**（对照表：截图热键、完成方式、标注方式、取消方式、录屏方式）；
3. **验收结果逐项表格**（T1~T10 每项标「通过 / 未通过 / 未测」，附真实粘贴截图或剪贴板类型检查输出，**不许只写「代码已改编译通过」就算交付**）；
4. **Git 状态**：改了哪些分支与 commit、是否已 push（按 Mac 仓库纪律 commit/push 前先明确告知用户）；
5. **诚实列出与 Windows 的差异或未做的 P1 项**（例如是否已支持选框内联画箭头、还是独立编辑器；「截图后显示预览卡片」开关默认状态等）。

---

## 8. 附：本次 Windows 侧关键教训（供 Mac 避坑）

1. **WinForms 的 `.Visible` 与 `GetForegroundWindow` 都有隐蔽语义**：父窗体未显示时子控件 `.Visible` 读取可能返回 `false`；Windows 前台锁定会让非前台进程弹出的窗口「看得见但拿不到键盘焦点」——截图浮层必须在显示时主动确保键盘焦点。
2. **框选浮层在鼠标拖拽时必须有鼠标捕获**（否则浮层自身的按钮/工具条都会变成拖拽杀手）。
3. **焦点归还要先于提示展示，且提示窗绝不能抢焦点**：`NOACTIVATE` + 鼠标穿透 + 定时自动关闭是 Windows 轻提示的安全三件套；Mac 对应 `nonactivatingPanel` + `ignoresMouseEvents = true` + `Timer` 自动关闭。
4. **「复制图片」和「复制文件」是两个完全不同的用户意图**：用于马上粘贴的复制必须只写图像数据，混入文件 URL 是「截图看起来复制了、粘出来却是文件」的元凶。
