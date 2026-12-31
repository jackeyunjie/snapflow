import AppKit

@MainActor
enum QuickCopySmoke {
    @MainActor
    static func presentVisualPreview() {
        guard let screen = NSScreen.main else { exit(2) }
        let frame = screen.frame
        let bg = CaptureRenderer.makeBitmap(width: Int(frame.width), height: Int(frame.height)) {
            NSColor(calibratedRed: 0.95, green: 0.96, blue: 0.99, alpha: 1).setFill()
            NSRect(origin: .zero, size: frame.size).fill()
        }
        let card = NSRect(x: frame.midX - 380, y: frame.midY - 260, width: 760, height: 520)
        let cardImg = CaptureRenderer.makeBitmap(width: Int(frame.width), height: Int(frame.height)) {
            NSColor(calibratedRed: 0.95, green: 0.96, blue: 0.99, alpha: 1).setFill()
            NSRect(origin: .zero, size: frame.size).fill()
            NSColor.white.setFill()
            NSBezierPath(roundedRect: NSRect(x: card.minX, y: card.minY, width: card.width, height: card.height), xRadius: 16, yRadius: 16).fill()
            let title = NSAttributedString(string: "微信 · 聊天演示窗口（仅供标注预览）", attributes: [
                .font: NSFont.boldSystemFont(ofSize: 22), .foregroundColor: NSColor.darkGray
            ])
            title.draw(at: CGPoint(x: card.minX + 32, y: card.minY + card.height - 60))
            let body = NSAttributedString(string: "姓名：测试用户     微信号：demo_2026\n订单金额：¥ 128.50      手机号：138-0000-1234\n\n这里展示框选后的工具条：方框、圆圈、马赛克图标下直接带中文名。\n按 R / O / M 即可原地画，色板换颜色，✓ 完成复制。", attributes: [
                .font: NSFont.systemFont(ofSize: 17), .foregroundColor: NSColor(calibratedWhite: 0.2, alpha: 1)
            ])
            body.draw(in: NSRect(x: card.minX + 32, y: card.minY + 120, width: card.width - 64, height: 260))
        }
        // 将坐标从 Cocoa 转为 flipped view 的 local 区域（AreaSelectionWindow 的 selection 用 view flipped 坐标）
        let sel = NSRect(x: card.minX, y: frame.maxY - card.maxY, width: card.width, height: card.height)
        let win = AreaSelectionWindow(screen: screen, image: cardImg, initialSelection: sel, completion: { _ in })
        win.orderFrontRegardless()
        // 预置一个蓝色圆圈 + 一个红色方框 + 一片马赛克的展示
        if let v = win.contentView {
            // 直接通过模拟按键和鼠标事件走真实绘制路径
            v.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber, context: nil, characters: "r", charactersIgnoringModifiers: "r", isARepeat: false, keyCode: 15)!)
            let start = CGPoint(x: sel.minX + 40, y: sel.minY + 60)
            let end = CGPoint(x: sel.minX + 230, y: sel.minY + 130)
            postDrag(start: start, end: end, view: v, window: win)
            v.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber, context: nil, characters: "o", charactersIgnoringModifiers: "o", isARepeat: false, keyCode: 31)!)
            postDrag(start: CGPoint(x: sel.minX + 270, y: sel.minY + 60), end: CGPoint(x: sel.minX + 420, y: sel.minY + 130), view: v, window: win)
            v.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber, context: nil, characters: "m", charactersIgnoringModifiers: "m", isARepeat: false, keyCode: 46)!)
            postDrag(start: CGPoint(x: sel.minX + 35, y: sel.minY + 160), end: CGPoint(x: sel.minX + 480, y: sel.minY + 240), view: v, window: win)
            // 切回方框展示色板
            v.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber, context: nil, characters: "r", charactersIgnoringModifiers: "r", isARepeat: false, keyCode: 15)!)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            win.close()
            exit(0)
        }
    }

    private static func postDrag(start: CGPoint, end: CGPoint, view: NSView, window: NSWindow) {
        drag(from: start, to: end, steps: 8, view: view, window: window)
    }
    private static func keyEvent(_ code: UInt16, flags: NSEvent.ModifierFlags = [], window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code
        )!
    }

    private static func mouseEvent(_ type: NSEvent.EventType, visualPoint: CGPoint, clickCount: Int = 1, view: NSView, window: NSWindow) -> NSEvent {
        let winPoint = NSPoint(x: visualPoint.x, y: view.bounds.height - visualPoint.y)
        return NSEvent.mouseEvent(
            with: type, location: winPoint, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: clickCount, pressure: 1.0
        )!
    }

    private static func click(_ visualPoint: CGPoint, clickCount: Int = 1, view: NSView, window: NSWindow) {
        view.mouseDown(with: mouseEvent(.leftMouseDown, visualPoint: visualPoint, clickCount: clickCount, view: view, window: window))
        if clickCount == 1 {
            view.mouseUp(with: mouseEvent(.leftMouseUp, visualPoint: visualPoint, clickCount: 1, view: view, window: window))
        }
    }

    private static func drag(from a: CGPoint, to b: CGPoint, steps: Int = 24, view: NSView, window: NSWindow) {
        view.mouseDown(with: mouseEvent(.leftMouseDown, visualPoint: a, view: view, window: window))
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            view.mouseDragged(with: mouseEvent(.leftMouseDragged, visualPoint: p, view: view, window: window))
        }
        view.mouseUp(with: mouseEvent(.leftMouseUp, visualPoint: b, view: view, window: window))
    }

    static func run() throws {
        let pb = NSPasteboard.general
        let savedString = pb.string(forType: .string)
        let savedPNG = pb.data(forType: .png)
        let savedHTML = pb.data(forType: .html)
        defer {
            pb.clearContents()
            if let savedPNG { pb.setData(savedPNG, forType: .png) }
            if let savedHTML { pb.setData(savedHTML, forType: .html) }
            if savedPNG == nil, savedHTML == nil, let savedString { pb.setString(savedString, forType: .string) }
        }

        var failures: [String] = []
        func check(_ condition: Bool, _ label: String) {
            if condition {
                print("PASS: \(label)")
            } else {
                print("FAIL: \(label)")
                failures.append(label)
            }
        }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("snapflow-quick-copy-smoke-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = CaptureStore(directory: tempDir)
        let sample = CaptureRenderer.makeBitmap(width: 320, height: 120) {
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: 320, height: 120).fill()
            NSColor.black.setFill()
            NSBezierPath(rect: NSRect(x: 20, y: 20, width: 160, height: 60)).fill()
        }
        let item = try store.save(image: sample, source: .sample)

        store.copyToPasteboard(item)
        check(pb.data(forType: .png) != nil && pb.data(forType: .fileURL) == nil, "copyToPasteboard writes pure PNG without fileURL")
        check(pb.types?.contains(.fileURL) == false, "pasteboard types list has no public.file-url")

        check(store.copyFileURLToPasteboard(item) && pb.data(forType: .fileURL) != nil, "copyFileURLToPasteboard writes fileURL as separate intent")
        check(store.copyImageToPasteboard(sample), "copyImageToPasteboard returns true")
        check(pb.data(forType: .png) != nil && pb.data(forType: .fileURL) == nil, "copyImageToPasteboard clears previous fileURL and keeps pure PNG")

        let cleanCases: [(String, String)] = [
            ("CleanShot Text OCR 2026 本 机 截 图 测 试", "CleanShot Text OCR 2026 本机截图测试"),
            ("本\u{3000}机\t截  图", "本机截图"),
            ("第一行 本 机\n第二行 提 字", "第一行本机\n第二行提字"),
            ("微信 用户名 ABC", "微信用户名 ABC"),
            ("打开那个文件夹", "打开那个文件夹"),
            ("CleanShot OCR Copy Text", "CleanShot OCR Copy Text")
        ]
        for (input, expected) in cleanCases {
            let actual = OCRService.cleanOCRText(input)
            check(actual == expected, "cleanOCRText(\(input.debugDescription)) == \(expected.debugDescription) (got \(actual.debugDescription))")
        }
        check(OCRService.copyText("本 机 截 图") && pb.string(forType: .string) == "本机截图" && pb.data(forType: .fileURL) == nil, "OCRService.copyText cleans CJK spaces and writes plain string")

        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            throw CaptureError.captureFailed("no screen")
        }
        let preset = CGRect(x: 160, y: 140, width: 420, height: 280)
        let bg = CaptureRenderer.makeBitmap(width: Int(screen.frame.width), height: Int(screen.frame.height)) {
            NSColor.white.setFill()
            NSRect(origin: .zero, size: screen.frame.size).fill()
        }

        func runKey(_ code: UInt16, flags: NSEvent.ModifierFlags = [], preferredAction: AreaActionKind = .copyImage, initial: CGRect? = preset) -> AreaSelectionResult? {
            var result: AreaSelectionResult? = nil
            var called = 0
            let w = AreaSelectionWindow(screen: screen, image: bg, preferredAction: preferredAction, initialSelection: initial, completion: { r in called += 1; result = r })
            w.contentView?.keyDown(with: keyEvent(code, flags: flags, window: w))
            w.close()
            return called == 1 ? result : nil
        }

        check(runKey(17)?.actionKind == .ocrText, "pressing T with valid selection returns .ocrText")
        check(runKey(17, flags: .command) == nil, "Cmd+T does NOT trigger OCR")
        check(runKey(17, flags: .shift) == nil, "Shift+T does NOT trigger OCR")
        check(runKey(17, initial: nil) == nil, "T with no selection does nothing")

        check(runKey(49)?.actionKind == nil, "Space with valid selection stays in selection for inline annotation (no window switch)")
        check(runKey(49, flags: .control) == nil, "Ctrl+Space (input source switch) is not intercepted")

        // 飞书式原地标注：快捷键 R 方框 / O 圆圈 / M 马赛克 原地画，色板换色，Enter 带标注合成复制
        var inlineResult: AreaSelectionResult?
        let wInline = AreaSelectionWindow(screen: screen, image: bg, initialSelection: preset, completion: { r in inlineResult = r })
        if let v = wInline.contentView {
            v.keyDown(with: keyEvent(15, window: wInline)) // R
            check(wInline.diagnosticActiveTool == .rectangle, "pressing R selects 方框 tool inline")
            drag(from: CGPoint(x: preset.minX + 30, y: preset.minY + 30), to: CGPoint(x: preset.minX + 180, y: preset.minY + 110), steps: 10, view: v, window: wInline)
            v.keyDown(with: keyEvent(31, window: wInline)) // O
            check(wInline.diagnosticActiveTool == .ellipse, "pressing O selects 圆圈 tool inline")
            drag(from: CGPoint(x: preset.minX + 200, y: preset.minY + 30), to: CGPoint(x: preset.minX + 300, y: preset.minY + 100), steps: 10, view: v, window: wInline)
            v.keyDown(with: keyEvent(46, window: wInline)) // M
            check(wInline.diagnosticActiveTool == .pixelate, "pressing M selects 马赛克 tool inline")
            drag(from: CGPoint(x: preset.minX + 30, y: preset.minY + 150), to: CGPoint(x: preset.minX + 180, y: preset.minY + 210), steps: 10, view: v, window: wInline)
            // 切回 R 方框并点色板把颜色换成蓝色（索引 4），再画一个方框
            v.keyDown(with: keyEvent(15, window: wInline))
            if let swatch = wInline.diagnosticPaletteSwatchCenter(4) {
                click(swatch, view: v, window: wInline)
            }
            drag(from: CGPoint(x: preset.minX + 210, y: preset.minY + 150), to: CGPoint(x: preset.minX + 320, y: preset.minY + 210), steps: 10, view: v, window: wInline)
            if let c = wInline.diagnosticColorHexOfLastAnnotation() {
                check(c.blue > 0.8 && c.red < 0.4, "palette swatch click changes new annotation color to blue")
            } else {
                check(false, "last annotation exists after inline drawing")
            }
            check(wInline.diagnosticAnnotationCount == 4, "inline R/O/M drawing creates 4 annotations (rect, ellipse, pixelate, rect)")
            v.keyDown(with: keyEvent(36, window: wInline)) // Enter
        }
        wInline.close()
        if let r = inlineResult {
            let containsBlue = r.image.cgImage(forProposedRect: nil, context: nil, hints: nil).map { cg -> Bool in
                let bmp = NSBitmapImageRep(cgImage: cg)
                var found = false
                for y in stride(from: 5, to: bmp.pixelsHigh - 5, by: 1) where !found {
                    for x in stride(from: 5, to: bmp.pixelsWide - 5, by: 1) {
                        if let c = bmp.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), c.blueComponent > 0.8, c.redComponent < 0.4 {
                            found = true
                            break
                        }
                    }
                }
                return found
            } ?? false
            check(r.actionKind == .copyImage && containsBlue, "Enter after inline drawing copies composited image containing blue annotation")
        } else {
            check(false, "Enter after inline drawing completes with non-nil result")
        }

        // 修饰键组合不误触工具快捷键（如 Cmd+R）
        var modResult: AreaSelectionResult?
        let wMod = AreaSelectionWindow(screen: screen, image: bg, initialSelection: preset, completion: { r in modResult = r })
        if let v = wMod.contentView {
            v.keyDown(with: keyEvent(15, flags: .command, window: wMod))
            check(wMod.diagnosticActiveTool == .select && modResult == nil, "Cmd+R does not switch tool or trigger action")
        }
        wMod.close()
        var defaultThenEnter: AreaSelectionResult?
        var defaultEnterCount = 0
        let wSpaceNil = AreaSelectionWindow(screen: screen, image: bg, initialSelection: nil, completion: { r in defaultEnterCount += 1; defaultThenEnter = r })
        if let v = wSpaceNil.contentView {
            v.keyDown(with: keyEvent(49, window: wSpaceNil))
            let defaultGenerated = wSpaceNil.diagnosticToolbarButtons().isEmpty == false
            check(defaultGenerated && defaultEnterCount == 0, "Space with no selection creates default selection without finishing")
            v.keyDown(with: keyEvent(36, window: wSpaceNil))
        }
        wSpaceNil.close()
        check(defaultEnterCount == 1 && defaultThenEnter?.actionKind == .copyImage, "Enter after Space-default completes as .copyImage")

        check(runKey(36)?.actionKind == .copyImage, "Return in normal mode returns .copyImage")
        check(runKey(36, preferredAction: .ocrText)?.actionKind == .ocrText, "Return in OCR entry mode returns .ocrText")

        var dblResult: AreaSelectionResult?
        let wDbl = AreaSelectionWindow(screen: screen, image: bg, initialSelection: preset, completion: { r in dblResult = r })
        if let v = wDbl.contentView {
            click(CGPoint(x: preset.midX, y: preset.midY), clickCount: 2, view: v, window: wDbl)
        }
        wDbl.close()
        check(dblResult?.actionKind == .copyImage, "double-click inside selection completes as .copyImage")

        var dblOutsideCompleted = false
        let wDblOut = AreaSelectionWindow(screen: screen, image: bg, initialSelection: preset, completion: { r in if r != nil { dblOutsideCompleted = true } })
        if let v = wDblOut.contentView {
            click(CGPoint(x: preset.maxX + 80, y: preset.midY), clickCount: 2, view: v, window: wDblOut)
        }
        wDblOut.close()
        check(!dblOutsideCompleted, "double-click OUTSIDE selection does not complete")

        var ocrDblResult: AreaSelectionResult?
        let wOcrDbl = AreaSelectionWindow(screen: screen, image: bg, preferredAction: .ocrText, initialSelection: preset, completion: { r in ocrDblResult = r })
        if let v = wOcrDbl.contentView {
            click(CGPoint(x: preset.midX, y: preset.midY), clickCount: 2, view: v, window: wOcrDbl)
        }
        wOcrDbl.close()
        check(ocrDblResult?.actionKind == .copyImage, "in OCR entry mode double-click STILL falls back to .copyImage")

        func clickToolbar(id: String, preferredAction: AreaActionKind = .copyImage) -> AreaSelectionResult? {
            var result: AreaSelectionResult? = nil
            let w = AreaSelectionWindow(screen: screen, image: bg, preferredAction: preferredAction, initialSelection: preset, completion: { r in result = r })
            if let v = w.contentView, let btn = w.diagnosticToolbarButtons().first(where: { $0.id == id }) {
                click(CGPoint(x: btn.rect.midX, y: btn.rect.midY), view: v, window: w)
            }
            w.close()
            return result
        }

        check(clickToolbar(id: "ocrText")?.actionKind == .ocrText, "toolbar 提取文字 button returns .ocrText")
        check(clickToolbar(id: "annotate")?.actionKind == .annotate, "toolbar 标注 button returns .annotate")
        check(clickToolbar(id: "confirm")?.actionKind == .copyImage, "toolbar ✓ 完成复制 button returns .copyImage")
        check(clickToolbar(id: "confirm", preferredAction: .ocrText)?.actionKind == .ocrText, "toolbar ✓ 提取文字 button in OCR mode returns .ocrText")
        check(clickToolbar(id: "cancel") == nil, "toolbar 取消 button cancels (nil result)")

        var scrollCount = 0
        var normalCountOnL = 0
        let wL = AreaSelectionWindow(screen: screen, image: bg, initialSelection: preset, onScrollCapture: { _ in scrollCount += 1 }, completion: { _ in normalCountOnL += 1 })
        wL.contentView?.keyDown(with: keyEvent(37, window: wL))
        wL.close()
        check(scrollCount == 1 && normalCountOnL == 0, "L key still triggers long screenshot and never finishes OCR/copy")

        var escNilCount = 0
        var escNonNil = false
        let wEsc = AreaSelectionWindow(screen: screen, image: bg, initialSelection: preset, completion: { r in escNilCount += 1; if r != nil { escNonNil = true } })
        wEsc.contentView?.keyDown(with: keyEvent(53, window: wEsc))
        wEsc.close()
        check(escNilCount == 1 && !escNonNil, "Esc calls completion(nil) cleanly")

        let layoutRects: [CGRect] = [
            preset,
            CGRect(x: 120, y: screen.frame.height - 180, width: 500, height: 160),
            CGRect(x: max(20, screen.frame.width - 700), y: max(20, screen.frame.height * 0.45), width: 640, height: max(120, screen.frame.height * 0.5))
        ]
        var layoutAllOK = true
        for rect in layoutRects {
            let w = AreaSelectionWindow(screen: screen, image: bg, initialSelection: rect, completion: { _ in })
            let btns = w.diagnosticToolbarButtons()
            let hasRequired = ["ocrText", "annotate", "scrollCapture", "cancel", "confirm"].allSatisfy { id in btns.contains(where: { $0.id == id }) }
            let nonOverlap = !btns.contains { a in btns.contains { b in a.id != b.id && a.rect.intersects(b.rect) } }
            let fits = btns.allSatisfy { $0.fitsText && !$0.title.isEmpty }
            if btns.count != 13 || !hasRequired || !nonOverlap || !fits {
                layoutAllOK = false
            }
            w.close()
        }
        check(layoutAllOK, "toolbar layout in below/above/inside placements has 13 non-overlapping buttons and zero text truncation")

        let t6Start = CGPoint(x: 120, y: 90)
        let t6End = CGPoint(x: 860, y: 760)
        var t6EnterResult: AreaSelectionResult?
        let wT6b = AreaSelectionWindow(screen: screen, image: bg, completion: { r in t6EnterResult = r })
        if let v = wT6b.contentView {
            drag(from: t6Start, to: t6End, steps: 40, view: v, window: wT6b)
            v.keyDown(with: keyEvent(36, window: wT6b))
        }
        wT6b.close()
        if let r = t6EnterResult {
            check(abs(r.region.minX - t6Start.x) <= 1.5 && abs(r.region.minY - t6Start.y) <= 1.5 && abs(r.region.width - (t6End.x - t6Start.x)) <= 1.5 && abs(r.region.height - (t6End.y - t6Start.y)) <= 1.5, "drag through toolbar position keeps exact selection size and Enter completes")
        } else {
            check(false, "drag through toolbar position keeps exact selection size and Enter completes")
        }

        let doc = CaptureDocument(image: sample)
        doc.style = CanvasStyle(background: .transparent, padding: 0, cornerRadius: 0, shadow: 0)
        doc.annotations = [Annotation(kind: .arrow, start: CGPoint(x: 30, y: 90), end: CGPoint(x: 180, y: 30), lineWidth: 6)]
        let annotated = CaptureRenderer.render(document: doc)
        check(store.copyImageToPasteboard(annotated) && pb.data(forType: .png) != nil && pb.data(forType: .fileURL) == nil, "rendered annotated image copies as pure PNG without fileURL")

        let beforeKey = NSApp.keyWindow
        CopyToastController.shared.show("已复制图片，可直接 Cmd+V 粘贴", duration: 0.4)
        let toastPanel = NSApp.windows.compactMap { $0 as? NSPanel }.first { $0.ignoresMouseEvents && $0.isVisible }
        check(toastPanel != nil, "CopyToast panel is visible and ignores mouse events")
        if let tp = toastPanel {
            check(!tp.canBecomeKey && !tp.canBecomeMain && NSApp.keyWindow === beforeKey, "CopyToast never becomes key/main and does not steal focus")
        } else {
            check(false, "CopyToast never becomes key/main and does not steal focus")
        }
        CopyToastController.shared.close()

        if !failures.isEmpty {
            throw CaptureError.captureFailed("QuickCopy smoke failed \(failures.count) checks: \(failures.joined(separator: " | "))")
        }
    }
}
