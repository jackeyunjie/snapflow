import AppKit
import AVFoundation
import CoreGraphics
import Foundation

private final class RecordingBoundaryView: NSView {
    var boxRect = CGRect.zero
    var labelRect: CGRect?
    var labelText: String = "正在录制"
    let accentColor = NSColor(calibratedRed: 1.0, green: 0.23, blue: 0.19, alpha: 1)

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard boxRect.width > 4, boxRect.height > 4 else { return }
        accentColor.setStroke()
        let border = NSBezierPath(rect: boxRect)
        border.lineWidth = 3.0
        border.lineJoinStyle = .miter
        border.stroke()

        guard let labelRect else { return }
        let font = NSFont.boldSystemFont(ofSize: 11.5)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        var shown = labelText
        let maxW = labelRect.width
        while (shown as NSString).size(withAttributes: attrs).width > maxW - 18, shown.count > 6 {
            shown = String(shown.dropLast(2)) + "…"
        }
        accentColor.setFill()
        NSBezierPath(roundedRect: labelRect, xRadius: 6, yRadius: 6).fill()
        let size = (shown as NSString).size(withAttributes: attrs)
        (shown as NSString).draw(at: CGPoint(x: labelRect.minX + max(8, (maxW - size.width - 14) / 2), y: labelRect.minY + (labelRect.height - size.height) / 2), withAttributes: attrs)
    }
}

struct BoundaryLayoutGeometry {
    let outerFrame: NSRect
    let boxRectInView: CGRect
    let labelRectInView: CGRect?
}

@MainActor
final class RecordingBoundaryWindow: NSPanel {
    private let choice: RecordingChoice
    private let viewModel: RecordingControlViewModel
    private let boundaryView = RecordingBoundaryView(frame: .zero)
    private var refreshTimer: Timer?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    static func shouldShow(for choice: RecordingChoice) -> Bool {
        // 整屏录制时屏幕外没有画布，任何屏幕内提示图形都会进成品，因此整屏不画边界框（只留顶部计时胶囊）
        choice.kind != .screen
    }

    static func targetFrameCocoa(for choice: RecordingChoice) -> NSRect {
        switch choice.kind {
        case .area:
            let screen = screenForDisplay(choice.displayID) ?? NSScreen.main ?? NSScreen.screens[0]
            let local = (choice.localRect ?? .zero).standardized
            let x = screen.frame.minX + local.minX
            let y = screen.frame.maxY - local.minY - local.height
            return NSRect(x: x, y: y, width: local.width, height: local.height)
        case .window:
            if let wid = choice.windowID, let frame = liveWindowFrameCocoa(windowID: wid) {
                return frame
            }
            let screen = screenForDisplay(choice.displayID) ?? NSScreen.main ?? NSScreen.screens[0]
            let w = min(choice.sizePoints.width > 20 ? choice.sizePoints.width : 800, screen.frame.width - 40)
            let h = min(choice.sizePoints.height > 20 ? choice.sizePoints.height : 600, screen.frame.height - 40)
            return NSRect(x: screen.frame.midX - w / 2, y: screen.frame.midY - h / 2, width: w, height: h)
        case .screen:
            let screen = screenForDisplay(choice.displayID) ?? NSScreen.main ?? NSScreen.screens[0]
            return screen.frame
        }
    }

    /// 所有提示线框与标签全部放在被录制矩形外部（至少 4.5pt 净距），从几何上保证 0 像素进入录制区
    static func geometry(for choice: RecordingChoice) -> BoundaryLayoutGeometry {
        let target = targetFrameCocoa(for: choice)
        let screen = screenForDisplay(choice.displayID) ?? NSScreen.main ?? NSScreen.screens[0]
        let spaceAbove = screen.frame.maxY - target.maxY
        let spaceBelow = target.minY - screen.frame.minY
        let topPad: CGFloat
        let bottomPad: CGFloat
        let labelMode: Int // 1 上, -1 下, 0 不画标签
        if spaceAbove >= 38 {
            topPad = 38
            bottomPad = 12
            labelMode = 1
        } else if spaceBelow >= 38 {
            topPad = 12
            bottomPad = 38
            labelMode = -1
        } else {
            topPad = 12
            bottomPad = 12
            labelMode = 0
        }
        let sidePad: CGFloat = 14
        let boxInset: CGFloat = 6
        let outerW = target.width + sidePad * 2
        let outerH = topPad + target.height + bottomPad
        let outerFrame = NSRect(x: target.minX - sidePad, y: target.minY - bottomPad, width: outerW, height: outerH)
        let boxRectInView = CGRect(x: sidePad - boxInset, y: topPad - boxInset, width: target.width + boxInset * 2, height: target.height + boxInset * 2)
        let labelRectInView: CGRect?
        if labelMode == 1 {
            labelRectInView = CGRect(x: sidePad, y: 2, width: min(320, max(190, target.width)), height: 22)
        } else if labelMode == -1 {
            labelRectInView = CGRect(x: sidePad, y: boxRectInView.maxY + 4, width: min(320, max(190, target.width)), height: 22)
        } else {
            labelRectInView = nil
        }
        return BoundaryLayoutGeometry(outerFrame: outerFrame, boxRectInView: boxRectInView, labelRectInView: labelRectInView)
    }

    private static func screenForDisplay(_ displayID: UInt32) -> NSScreen? {
        NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32) == displayID }
    }

    private static func liveWindowFrameCocoa(windowID: UInt32) -> NSRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(windowID)) as? [[String: Any]],
              let first = list.first,
              let boundsDict = first["kCGWindowBounds"] as? [String: Any],
              let x = (boundsDict["X"] as? NSNumber)?.doubleValue,
              let y = (boundsDict["Y"] as? NSNumber)?.doubleValue,
              let w = (boundsDict["Width"] as? NSNumber)?.doubleValue,
              let h = (boundsDict["Height"] as? NSNumber)?.doubleValue,
              w > 10, h > 10 else { return nil }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? CGFloat(h)
        return NSRect(x: CGFloat(x), y: primaryHeight - CGFloat(y) - CGFloat(h), width: CGFloat(w), height: CGFloat(h))
    }

    init(choice: RecordingChoice, viewModel: RecordingControlViewModel) {
        self.choice = choice
        self.viewModel = viewModel
        let geo = Self.geometry(for: choice)
        super.init(
            contentRect: geo.outerFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        setFrame(geo.outerFrame, display: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        ignoresMouseEvents = true
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        sharingType = .none
        boundaryView.frame = NSRect(origin: .zero, size: geo.outerFrame.size)
        contentView = boundaryView
        applyGeometry(geo)
        updateLabel()
    }

    required init?(coder: NSCoder) { nil }

    private func applyGeometry(_ geo: BoundaryLayoutGeometry) {
        boundaryView.boxRect = geo.boxRectInView
        boundaryView.labelRect = geo.labelRectInView
        boundaryView.frame = NSRect(origin: .zero, size: geo.outerFrame.size)
    }

    private var shortTargetName: String {
        switch choice.kind {
        case .area:
            let r = (choice.localRect ?? .zero)
            return "区域 \(Int(r.width))×\(Int(r.height))"
        case .window:
            let base = choice.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? choice.appName : choice.title
            let cleaned = base.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? "窗口" : String(cleaned.prefix(12))
        case .screen:
            return "整屏"
        }
    }

    private func updateLabel() {
        boundaryView.labelText = "● 正在录制 \(shortTargetName) · \(viewModel.timeText)"
        boundaryView.needsDisplay = true
    }

    func present() {
        orderFrontRegardless()
        updateLabel()
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshPosition()
            }
        }
    }

    private func refreshPosition() {
        let geo = Self.geometry(for: choice)
        if abs(geo.outerFrame.origin.x - frame.origin.x) > 0.5 || abs(geo.outerFrame.origin.y - frame.origin.y) > 0.5 ||
            abs(geo.outerFrame.size.width - frame.size.width) > 0.5 || abs(geo.outerFrame.size.height - frame.size.height) > 0.5 {
            setFrame(geo.outerFrame, display: true)
        }
        applyGeometry(geo)
        updateLabel()
    }

    func allowCaptureForShowcase() {
        sharingType = .readOnly
    }

    override func close() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        super.close()
    }
}

@MainActor
enum RecordingBoundarySmoke {
    static func run() async throws {
        let fm = FileManager.default
        guard let screen = NSScreen.main,
              let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else {
            throw NSError(domain: "RecordingBoundarySmoke", code: 1, userInfo: [NSLocalizedDescriptionKey: "无主屏"])
        }
        let local = CGRect(x: 120, y: 110, width: 640, height: 420)
        let choice = RecordingChoice.area(displayID: displayID, localRect: local)
        try assertCheck(!RecordingBoundaryWindow.shouldShow(for: .screen(displayID: displayID, title: "主屏", pointSize: screen.frame.size)), "整屏模式不应创建屏幕内红框")
        try assertCheck(RecordingBoundaryWindow.shouldShow(for: choice), "区域模式应创建外置红框")

        let vm = RecordingControlViewModel(targetName: choice.displayName)
        let geo = RecordingBoundaryWindow.geometry(for: choice)
        // 1. 严格几何断言：提示框线与标签在全局坐标下与录制区 0 相交
        let target = RecordingBoundaryWindow.targetFrameCocoa(for: choice)
        let expectedTarget = NSRect(x: screen.frame.minX + local.minX, y: screen.frame.maxY - local.minY - local.height, width: local.width, height: local.height)
        try assertCheck(target.isClose(to: expectedTarget), "录制目标矩形换算错误")

        func viewRectToCocoa(_ r: CGRect, outer: NSRect) -> NSRect {
            NSRect(x: outer.minX + r.minX, y: outer.maxY - r.maxY, width: r.width, height: r.height)
        }
        let boxCocoa = viewRectToCocoa(geo.boxRectInView, outer: geo.outerFrame)
        let innerHole = boxCocoa.insetBy(dx: 1.5, dy: 1.5)
        try assertCheck(innerHole.contains(target), "红框线像素与录制区相交: box=\(boxCocoa) target=\(target)")
        if let lr = geo.labelRectInView {
            let labelCocoa = viewRectToCocoa(lr, outer: geo.outerFrame)
            try assertCheck(!labelCocoa.intersects(target), "角标与录制区相交")
        }

        let standalone = RecordingBoundaryWindow(choice: choice, viewModel: vm)
        standalone.present()
        try assertCheck(standalone.ignoresMouseEvents && !standalone.isMovable, "提示框必须鼠标穿透且不可拖动")
        try assertCheck(standalone.collectionBehavior.contains(.canJoinAllSpaces), "必须跨桌面可见")
        try assertCheck(standalone.sharingType == .none, "窗口 sharingType 必须为 none")

        // 2. 真录 3 秒：录制中红框显示、停止后消失，成品全帧扫描鲜红像素为 0（阈值覆盖框线与角标同色）
        let tempDir = fm.temporaryDirectory.appendingPathComponent("snapflow-boundary-smoke-\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let coordinator = RecordingSessionCoordinator()
        coordinator.onShowError = { _ in }
        var cfg = RecordingSessionConfig()
        cfg.audioMode = .none
        cfg.showsCursor = false
        let started = coordinator.startRecording(choice: choice, config: cfg, customOutputDirectory: tempDir)
        try assertCheck(started, "录制应成功启动")

        try await Task.sleep(nanoseconds: 1_200_000_000)
        let liveBoundary = coordinator.activeBoundaryWindowForTesting
        try assertCheck(liveBoundary != nil && liveBoundary!.isVisible, "录制中外置红框必须可见")
        coordinator.stopAndSave()

        var waited: TimeInterval = 0
        while coordinator.hasActiveSession && waited < 20 {
            try await Task.sleep(nanoseconds: 250_000_000)
            waited += 0.25
        }
        try assertCheck(!coordinator.hasActiveSession, "停止后 20 秒内录制会话应结束")
        try assertCheck(coordinator.activeBoundaryWindowForTesting == nil, "录制结束后区域红框必须关闭清理")

        let outputs = (try? fm.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil))?.filter { $0.pathExtension == "mp4" } ?? []
        guard let mp4 = outputs.first else {
            throw NSError(domain: "RecordingBoundarySmoke", code: 2, userInfo: [NSLocalizedDescriptionKey: "未产出测试 mp4"])
        }
        standalone.close()
        let redPixels = try countPromptRedPixels(in: mp4, seconds: [0.4, 1.5])
        try assertCheck(redPixels == 0, "成品视频中不应出现提示红框或角标像素，全帧实扫检出 \(redPixels) 个")

        print("Recording boundary smoke PASS: geometry outside sourceRect, live visible, removed after stop, full-frame redPixelsInVideo=\(redPixels)")
    }

    private static func assertCheck(_ cond: Bool, _ msg: String) throws {
        if !cond {
            throw NSError(domain: "RecordingBoundarySmoke", code: 9, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    private static func countPromptRedPixels(in url: URL, seconds: [Double]) throws -> Int {
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        var total = 0
        for sec in seconds {
            let cg = try gen.copyCGImage(at: CMTime(seconds: sec, preferredTimescale: 600), actualTime: nil)
            let w = cg.width, h = cg.height
            var pixels = [UInt32](repeating: 0, count: w * h)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { continue }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            for p in pixels {
                // little-endian + noneSkipFirst (alpha at byte3, R at byte0): R = low byte, G = next, B = next
                let r = Int(p & 0xFF)
                let g = Int((p >> 8) & 0xFF)
                let b = Int((p >> 16) & 0xFF)
                if r > 215 && g < 80 && b < 80 {
                    total += 1
                }
            }
        }
        return total
    }
}

private extension NSRect {
    func isClose(to other: NSRect, tolerance: CGFloat = 1.5) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance &&
            abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }
}
