import AppKit
import Foundation

struct SmartRegionCandidate: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let choice: RecordingChoice
    let localRect: CGRect
    let thumbnail: NSImage?
}

@MainActor
enum SmartRegionAdvisor {
    struct WindowTarget {
        let windowID: UInt32
        let appName: String
        let title: String
        let localRect: CGRect // 相对目标屏幕左上角（单位 point）
    }

    /// 读取当前屏幕上最前的主应用窗口（排除 SnapFlow 自身与系统小窗），转为相对 screen 左上角的 localRect
    static func frontWindowTarget(for screen: NSScreen) -> WindowTarget? {
        guard let did = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return nil }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        let primaryH = NSScreen.screens.first?.frame.height ?? screen.frame.height
        for w in list {
            let layer = (w["kCGWindowLayer"] as? NSNumber)?.intValue ?? 0
            guard layer == 0 else { continue }
            let pid = (w["kCGWindowOwnerPID"] as? NSNumber)?.int32Value ?? 0
            if pid == ownPID { continue }
            guard let b = w["kCGWindowBounds"] as? [String: Any],
                  let gx = (b["X"] as? NSNumber)?.doubleValue,
                  let gy = (b["Y"] as? NSNumber)?.doubleValue,
                  let gw = (b["Width"] as? NSNumber)?.doubleValue,
                  let gh = (b["Height"] as? NSNumber)?.doubleValue,
                  gw >= 380, gh >= 260 else { continue }
            let cocoa = NSRect(x: gx, y: primaryH - CGFloat(gy) - CGFloat(gh), width: CGFloat(gw), height: CGFloat(gh))
            let inter = cocoa.intersection(screen.frame)
            guard !inter.isNull, inter.width >= 300, inter.height >= 200 else { continue }
            // 转为相对屏幕左上角 localRect（与 RecordingChoice.area 的 localRect 定义一致）
            let local = CGRect(
                x: inter.minX - screen.frame.minX,
                y: screen.frame.maxY - inter.maxY,
                width: inter.width,
                height: inter.height
            )
            let app = w["kCGWindowOwnerName"] as? String ?? ""
            let title = w["kCGWindowName"] as? String ?? ""
            let wid = (w["kCGWindowNumber"] as? NSNumber)?.uint32Value ?? 0
            _ = did
            return WindowTarget(windowID: wid, appName: app, title: title, localRect: local)
        }
        return nil
    }

    static func screenPixelBuffer(image: NSImage) -> (pixels: [UInt8], width: Int, height: Int)? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (buf, w, h)
    }

    private static func luma(_ p: [UInt8], _ idx: Int) -> Int {
        (Int(p[idx]) * 299 + Int(p[idx + 1]) * 587 + Int(p[idx + 2]) * 114) / 1000
    }

    /// 在窗口像素框内找竖直分界线（局部最强峰值，彼此间隔至少 minGapPx）
    static func findVerticalSplitPeaks(
        pixels: [UInt8], width: Int, height: Int,
        windowPx: CGRect, maxPeaks: Int = 2
    ) -> [Int] {
        let wx0 = max(1, Int(windowPx.minX))
        let wx1 = min(width - 1, Int(windowPx.maxX))
        let wy0 = max(0, Int(windowPx.minY + windowPx.height * 0.16))
        let wy1 = min(height - 1, Int(windowPx.minY + windowPx.height * 0.80))
        let winW = wx1 - wx0
        guard winW >= 200, wy1 > wy0 + 50 else { return [] }

        let searchStart = wx0 + Int(Double(winW) * 0.05)
        let searchEnd = wx0 + Int(Double(winW) * 0.52)
        guard searchEnd > searchStart + 4 else { return [] }

        var grad = [Double](repeating: 0, count: width)
        for x in searchStart..<searchEnd {
            var gs = 0.0
            for y in stride(from: wy0, to: wy1, by: 3) {
                let a = y * width + (x - 2)
                let b = y * width + x
                gs += abs(Double(luma(pixels, a * 4) - luma(pixels, b * 4)))
            }
            grad[x] = gs
        }
        let maxG = grad[searchStart..<searchEnd].max() ?? 0
        guard maxG > 0 else { return [] }

        var candidates: [(x: Int, strength: Double)] = []
        for x in (searchStart + 2)..<(searchEnd - 2) {
            if grad[x] >= grad[x - 1] && grad[x] >= grad[x + 1] && grad[x] >= maxG * 0.28 {
                candidates.append((x, grad[x]))
            }
        }
        candidates.sort { $0.strength > $1.strength }

        let minSep = max(45, Int(Double(winW) * 0.055))
        var picked: [Int] = []
        for c in candidates {
            if picked.allSatisfy({ abs($0 - c.x) >= minSep }) {
                picked.append(c.x)
                if picked.count >= maxPeaks { break }
            }
        }
        return picked.sorted() // 从左到右
    }

    static func thumbnail(from fullImage: NSImage, localRect: CGRect, screenSize: CGSize) -> NSImage? {
        guard let cg = fullImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let sx = CGFloat(cg.width) / max(1, screenSize.width)
        let sy = CGFloat(cg.height) / max(1, screenSize.height)
        let px = CGRect(
            x: (localRect.minX * sx).rounded(.down),
            y: (localRect.minY * sy).rounded(.down),
            width: (localRect.width * sx).rounded(),
            height: (localRect.height * sy).rounded()
        ).integral.intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard !px.isNull, px.width >= 2, px.height >= 2, let sub = cg.cropping(to: px) else { return nil }
        return NSImage(cgImage: sub, size: localRect.size)
    }

    static func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let inter = a.intersection(b)
        if inter.isNull || inter.isEmpty { return 0 }
        let ia = inter.width * inter.height
        let ua = a.width * a.height + b.width * b.height - ia
        return ua > 0 ? ia / ua : 0
    }

    static func buildCandidates(
        fullScreenImage: NSImage,
        screen: NSScreen,
        window: WindowTarget?,
        lastArea: RecordingChoice?
    ) -> [SmartRegionCandidate] {
        guard let did = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return [] }
        let screenW = screen.frame.width, screenH = screen.frame.height
        let fullLocal = CGRect(x: 0, y: 0, width: screenW, height: screenH)
        var out: [SmartRegionCandidate] = []
        var lastLocal: CGRect? = nil

        func add(title: String, subtitle: String, local: CGRect) {
            let clamped = local.intersection(fullLocal)
            guard !clamped.isNull, clamped.width >= 80, clamped.height >= 80 else { return }
            for exist in out where iou(exist.localRect, clamped) > 0.86 { return }
            let choice = RecordingChoice.area(displayID: did, localRect: clamped)
            let thumb = thumbnail(from: fullScreenImage, localRect: clamped, screenSize: screen.frame.size)
            let sub = subtitle.isEmpty ? "\(Int(clamped.width)) × \(Int(clamped.height)) · 只录这块画面" : "\(Int(clamped.width)) × \(Int(clamped.height)) · \(subtitle)"
            out.append(SmartRegionCandidate(id: UUID().uuidString, title: title, subtitle: sub, choice: choice, localRect: clamped, thumbnail: thumb))
        }

        // 1. 上次框选区域（若存在）放最前方便一键沿用
        if let last = lastArea, let lr = last.localRect {
            lastLocal = lr
            add(title: "上次框选区域", subtitle: "沿用上次框好的范围", local: lr)
        }

        // 2. 基于窗口垂直边界的去侧栏候选
        if let win = window, let buf = screenPixelBuffer(image: fullScreenImage) {
            let sx = CGFloat(buf.width) / screenW
            let sy = CGFloat(buf.height) / screenH
            let winPx = CGRect(x: win.localRect.minX * sx, y: win.localRect.minY * sy, width: win.localRect.width * sx, height: win.localRect.height * sy)
            let peaks = findVerticalSplitPeaks(pixels: buf.pixels, width: buf.width, height: buf.height, windowPx: winPx, maxPeaks: 2)
            let isKimi = win.appName.lowercased().contains("kimi")
            let isWeChat = win.appName.contains("微信") || win.appName.lowercased().contains("wechat")

            let topTrim = min(56, win.localRect.height * 0.08)
            let rightX = win.localRect.maxX
            let bottomY = win.localRect.maxY

            if peaks.count >= 2 {
                // 第 2 峰（去掉左侧多栏）：聚焦右侧视频/预览主体
                let x2 = CGFloat(peaks[1]) / sx
                let title: String
                if isWeChat { title = "只录右侧视频/画面（去左侧多栏）" }
                else if isKimi { title = "右侧预览/对话区（去左侧多栏）" }
                else { title = "聚焦右侧主体（去左侧多栏）" }
                add(title: title, subtitle: "推荐 · 不带侧边栏", local: CGRect(x: win.localRect.minX + x2 + 6, y: win.localRect.minY + topTrim, width: (rightX - (win.localRect.minX + x2 + 6)), height: bottomY - (win.localRect.minY + topTrim)))
            }
            if let p1 = peaks.first {
                let x1 = CGFloat(p1) / sx
                let title: String
                if isKimi { title = "对话正文区（去左侧项目栏）" }
                else if isWeChat { title = "微信对话区（去联系人列表）" }
                else { title = "去左侧列表（保留右侧内容）" }
                let lx = win.localRect.minX + x1 + 6
                add(title: title, subtitle: "去左侧栏", local: CGRect(x: lx, y: win.localRect.minY + topTrim, width: rightX - lx, height: bottomY - (win.localRect.minY + topTrim)))
            }
        }

        // 3. 完整窗口（含侧栏）
        if let win = window {
            let label = win.appName.isEmpty ? "最前窗口" : "\(win.appName) 窗口"
            add(title: "整个窗口（含侧栏）", subtitle: label, local: win.localRect)
        }

        // 4. 满屏（整块屏幕）
        add(title: "满屏（整块屏幕）", subtitle: "整块屏幕全部录下", local: fullLocal)

        // 过滤掉与 lastLocal 完全重复的冗余候选但保留满屏；限制最多 5 张卡片
        var trimmed = Array(out.prefix(5))
        if trimmed.count < 2 {
            trimmed = [
                SmartRegionCandidate(id: UUID().uuidString, title: "满屏（整块屏幕）", subtitle: "\(Int(screenW)) × \(Int(screenH))", choice: .area(displayID: did, localRect: fullLocal), localRect: fullLocal, thumbnail: thumbnail(from: fullScreenImage, localRect: fullLocal, screenSize: screen.frame.size))
            ]
        }
        _ = lastLocal
        return trimmed
    }
}

@MainActor
enum SmartRegionSmoke {
    static func run() async throws {
        func check(_ cond: Bool, _ msg: String) throws {
            if !cond {
                throw NSError(domain: "SmartRegionSmoke", code: 9, userInfo: [NSLocalizedDescriptionKey: msg])
            }
        }

        // 1. 合成多栏图测试竖直分割峰值：画 x=220 和 x=600 两条深色竖线 + 不同亮度区域
        let w = 1200, h = 800
        let bg = CaptureRenderer.makeBitmap(width: w, height: h) {
            NSColor(calibratedWhite: 0.97, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: w, height: h).fill()
            NSColor(calibratedWhite: 0.88, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 220, height: h).fill()
            NSColor(calibratedWhite: 0.92, alpha: 1).setFill()
            NSRect(x: 220, y: 0, width: 380, height: h).fill()
            NSColor(calibratedRed: 0.4, green: 0.5, blue: 0.7, alpha: 1).setFill()
            NSRect(x: 600, y: 0, width: 600, height: h).fill()
            NSColor.black.setFill()
            NSRect(x: 219, y: 0, width: 3, height: h).fill()
            NSRect(x: 599, y: 0, width: 3, height: h).fill()
        }
        guard let (buf, bw, bh) = SmartRegionAdvisor.screenPixelBuffer(image: bg) else {
            throw NSError(domain: "SmartRegionSmoke", code: 1)
        }
        let peaks = SmartRegionAdvisor.findVerticalSplitPeaks(pixels: buf, width: bw, height: bh, windowPx: CGRect(x: 0, y: 0, width: w, height: h), maxPeaks: 2)
        try check(peaks.count == 2, "合成双栏图应检出 2 个竖直边界，实际 \(peaks)")
        try check(abs(peaks[0] - 220) <= 12 && abs(peaks[1] - 600) <= 12, "峰值位置应接近 220 与 600，实际 \(peaks)")

        // 2. 真实屏幕测试
        guard let screen = NSScreen.main else { throw NSError(domain: "SmartRegionSmoke", code: 2) }
        let did = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 1
        let full = try await CaptureService().captureRegion(rect: CGRect(origin: .zero, size: screen.frame.size), displayID: did)
        let win = SmartRegionAdvisor.frontWindowTarget(for: screen)
        let cands = SmartRegionAdvisor.buildCandidates(fullScreenImage: full, screen: screen, window: win, lastArea: RecordingSessionCoordinator.savedLastAreaChoice())
        try check(cands.count >= 2, "真实屏幕候选卡片至少 2 张，实际 \(cands.count)")
        for c in cands {
            try check(c.localRect.minX >= -1 && c.localRect.minY >= -1 && c.localRect.maxX <= screen.frame.width + 1 && c.localRect.maxY <= screen.frame.height + 1, "候选区域必须在屏幕内: \(c.localRect)")
            try check(c.thumbnail != nil, "候选必须有缩略图")
        }
        let vm = RecordingPickerViewModel()
        vm.applyScreenList()
        let defaultBefore = vm.selectedChoice
        vm.applySmartCandidates(cands)
        try check(vm.selectedChoice == defaultBefore, "加载智能候选不应强改原有默认选择")
        vm.applySmartCandidate(cands[0])
        try check(vm.selectedChoice == cands[0].choice, "点选智能卡片后 selectedChoice 应与卡片一致")
        print("Smart region smoke PASS: count=\(cands.count), peaks=\(peaks), titles=\(cands.map { $0.title }.joined(separator: " | "))")
    }
}
