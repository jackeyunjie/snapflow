import AppKit
import CoreGraphics

struct ScrollStepPlanner {
    private(set) var distancePoints: Double
    private let minimumPoints: Double
    private let maximumPoints: Double
    private let preferredPoints: Double

    init(regionHeightPoints: Double) {
        let h = max(40, regionHeightPoints)
        preferredPoints = h * 0.42
        minimumPoints = max(32, h * 0.2)
        maximumPoints = max(64, h * 0.62)
        distancePoints = preferredPoints
    }

    mutating func backOffForMiss() {
        distancePoints = max(minimumPoints, distancePoints * 0.55)
    }

    mutating func recordAdded(pixels added: Int, frameHeightPixels: Int) {
        let fh = Double(max(1, frameHeightPixels))
        let ratio = Double(max(0, added)) / fh
        if ratio < 0.12 {
            distancePoints = min(maximumPoints, distancePoints * 1.45)
        } else if ratio > 0.80 {
            distancePoints = max(minimumPoints, distancePoints * 0.72)
        } else {
            distancePoints = distancePoints * 0.8 + preferredPoints * 0.2
        }
    }

    func wheelDeltaPoints() -> Int32 {
        Int32(max(20, min(1200, distancePoints.rounded())))
    }
}

struct ScrollSessionSummary {
    let frameCount: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let durationSeconds: Double
    let stopReason: String
}

private final class ScrollHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class ScrollBorderView: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor(calibratedRed: 0.2, green: 0.439, blue: 1.0, alpha: 1).setStroke()
        let path = NSBezierPath(rect: bounds.insetBy(dx: 1.5, dy: 1.5))
        path.lineWidth = 3
        path.stroke()
    }
}

@MainActor
final class ScrollCaptureController: NSObject {
    enum Mode {
        case auto
        case manualAssist
    }

    enum StopReason: String {
        case userFinished
        case bottomReached
        case limitReached
    }

    var onComplete: ((NSImage) -> Void)?
    var onCancel: (() -> Void)?
    var onFailure: ((Error) -> Void)?
    var preferredInitialMode: Mode?
    private(set) var lastSummary: ScrollSessionSummary?
    var enableKeyTap = true
    private(set) var mode: Mode = .auto

    private let captureService = CaptureService()
    private var stitcher = ScrollStitcher()
    private var planner: ScrollStepPlanner?
    private var region: CGRect?
    private var displayID: UInt32?
    private var backingScale: Double = 2

    private var borderPanel: NSPanel?
    private var hudPanel: NSPanel?
    private let statusLabel = NSTextField(labelWithString: "正在准备长截图…")
    private let detailLabel = NSTextField(labelWithString: "")
    private let modeSegment = NSSegmentedControl(labels: ["自动滚动", "手动滚动"], trackingMode: .selectOne, target: nil, action: nil)
    private let permissionButton = NSButton(title: "开启权限", target: nil, action: nil)
    private let pauseButton = NSButton(title: "暂停", target: nil, action: nil)
    private let finishButton = NSButton(title: "✓ 完成", target: nil, action: nil)
    private let cancelButton = NSButton(title: "取消", target: nil, action: nil)

    private var loopTask: Task<Void, Never>?
    private var deadlineTimer: Timer?
    private var startedAt = Date()
    private var closed = false
    private var paused = false
    private var stallCount = 0
    private var manualDueToPermission = false
    private var missRetryCount = 0
    private var manualMissCount = 0
    private var lastStepPoints: Int32 = 0
    private var framePixelHeight = 1
    private var lastAcceptedImage: NSImage?
    private var pendingSample: NSImage?

    private let scrollSource = CGEventSource(stateID: .hidSystemState)
    private var eventTapPort: CFMachPort?
    private var eventTapRunLoopSource: CFRunLoopSource?

    override init() {
        super.init()
        captureService.onScrollCapture = { [weak self] rect, did in
            self?.begin(region: rect, displayID: did)
        }
        captureService.onCancel = { [weak self] in self?.cancel() }
        captureService.onFailure = { [weak self] error in self?.failBeforeSession(error) }

        modeSegment.target = self
        modeSegment.action = #selector(modeSegmentChanged(_:))
        modeSegment.font = .systemFont(ofSize: 12, weight: .medium)
        modeSegment.selectedSegment = 0
        modeSegment.setAccessibilityLabel("长截图模式选择")
        modeSegment.setContentHuggingPriority(.required, for: .horizontal)
        modeSegment.setContentCompressionResistancePriority(.required, for: .horizontal)

        permissionButton.target = self
        permissionButton.action = #selector(openAccessibilitySettings)
        pauseButton.target = self
        pauseButton.action = #selector(pauseOrResumeAction)
        finishButton.target = self
        finishButton.action = #selector(finish)
        cancelButton.target = self
        cancelButton.action = #selector(cancel)

        for button in [permissionButton, pauseButton, finishButton, cancelButton] {
            button.bezelStyle = .rounded
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        finishButton.bezelColor = NSColor(calibratedRed: 0.2, green: 0.439, blue: 1.0, alpha: 1)
        finishButton.attributedTitle = NSAttributedString(string: "✓ 完成", attributes: [
            .foregroundColor: NSColor.white,
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold)
        ])
    }

    func begin(region initialRegion: CGRect? = nil, displayID initialDisplayID: UInt32? = nil) {
        guard region == nil, !closed, loopTask == nil else { return }
        if let initialRegion, let initialDisplayID {
            startLiveSession(region: initialRegion, displayID: initialDisplayID)
        } else {
            startSelectionFallback()
        }
    }

    func presentHUD() {
        hudPanel?.orderFrontRegardless()
        borderPanel?.orderFrontRegardless()
    }

    private func startSelectionFallback() {
        closed = false
        captureService.captureArea(preferScrollCapture: true)
    }

    private func failBeforeSession(_ error: Error) {
        guard !closed else { return }
        closed = true
        teardownOverlays()
        if let onFailure {
            onFailure(error)
        } else {
            onCancel?()
        }
    }

    private func startLiveSession(region: CGRect, displayID: UInt32) {
        guard let screen = NSScreen.screens.first(where: {
            $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 == displayID
        }), region.width >= 20, region.height >= 20 else {
            failBeforeSession(CaptureError.invalidSelection)
            return
        }
        self.region = region.standardized
        self.displayID = displayID
        self.backingScale = screen.backingScaleFactor
        self.planner = ScrollStepPlanner(regionHeightPoints: region.height)
        let wantMode = preferredInitialMode ?? .auto
        self.mode = (wantMode == .auto && AXIsProcessTrusted()) ? .auto : .manualAssist
        self.manualDueToPermission = (wantMode == .auto && !AXIsProcessTrusted())
        self.closed = false
        self.paused = false
        self.stallCount = 0
        self.stitcher = ScrollStitcher()
        self.startedAt = Date()

        presentOverlays(region: region.standardized, screen: screen)
        installKeyboardTapIfAllowed()
        updateButtonTitles()
        statusLabel.stringValue = mode == .auto ? "自动滚动 · 正在准备长截图…" : "手动滚动 · 手动滚轮自动拼接"
        detailLabel.stringValue = mode == .auto ? "到底自动完成，可随时切「手动滚动」" : "滚轮自动拼接，可随时切「自动滚动」"

        deadlineTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.closed else { return }
                if Date().timeIntervalSince(self.startedAt) >= 120 {
                    self.finishInternal(reason: .limitReached)
                } else {
                    self.updateButtonTitles()
                }
            }
        }

        loopTask = Task { @MainActor [weak self] in
            await self?.runLoop()
        }
    }

    private func runLoop() async {
        guard let region, let displayID else { return }

        do {
            try await Task.sleep(nanoseconds: 220_000_000)
            guard !closed, !Task.isCancelled else { return }
            let first = try await captureService.captureRegion(rect: region, displayID: displayID)
            guard !closed, !Task.isCancelled else { return }
            _ = try stitcher.append(first)
            lastAcceptedImage = first
            if let cg = first.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                framePixelHeight = max(1, cg.height)
            }
            updateStatus(
                status: mode == .auto ? "自动滚动 · 已拼 \(stitcher.frameCount) 屏" : "手动滚动 · 已拼 \(stitcher.frameCount) 屏",
                detail: defaultDetailLine()
            )
        } catch {
            guard !closed else { return }
            failBeforeSession(error)
            return
        }

        while !Task.isCancelled && !closed {
            if stitcher.frameCount >= 60 || Date().timeIntervalSince(startedAt) >= 120 {
                finishInternal(reason: .limitReached)
                return
            }

            if paused {
                updateStatus(
                    status: "已暂停自动滚动 · 已拼 \(stitcher.frameCount) 屏",
                    detail: "点「继续」恢复自动滚，或点「✓ 完成」立即保存"
                )
                try? await Task.sleep(nanoseconds: 150_000_000)
                continue
            }

            if mode == .auto {
                if !AXIsProcessTrusted() {
                    mode = .manualAssist
                    manualDueToPermission = true
                    updateButtonTitles()
                    updateStatus(
                        status: "辅助功能权限已关闭 · 切换为手动跟随拼接",
                        detail: "直接滚鼠标滚轮也会自动拼接已截 \(stitcher.frameCount) 屏"
                    )
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    continue
                }

                let distance = planner?.wheelDeltaPoints() ?? Int32(region.height * 0.42)
                lastStepPoints = distance
                postScroll(pixelDelta: -distance, region: region, displayID: displayID)
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !closed, !Task.isCancelled else { return }

                let img: NSImage
                do {
                    img = try await captureService.captureRegion(rect: region, displayID: displayID)
                } catch {
                    guard !closed else { return }
                    updateStatus(
                        status: "正在重试截取这一帧…",
                        detail: "已保留 \(stitcher.frameCount) 屏 · 高度 \(stitcher.outputHeight) px"
                    )
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    continue
                }
                guard !closed, !Task.isCancelled else { return }

                do {
                    let previousHeight = stitcher.outputHeight
                    let update = try stitcher.append(img)
                    lastAcceptedImage = img
                    switch update.status {
                    case .appended:
                        missRetryCount = 0
                        let added = max(0, update.outputHeight - previousHeight)
                        planner?.recordAdded(pixels: added, frameHeightPixels: framePixelHeight)
                        let ratio = Double(added) / Double(max(1, framePixelHeight))
                        stallCount = ratio < 0.03 ? stallCount + 1 : 0
                        Self.debugLog("step appended: +\(added)px, output=\(update.outputHeight)px, overlap=\(update.overlap)px, conf=\(Int(update.confidence * 100))%, nextStep=\(self.planner?.distancePoints ?? 0)pt")
                        updateStatus(
                            status: "正在自动滚动 · 已拼 \(stitcher.frameCount) 屏",
                            detail: "高度 \(update.outputHeight) px · 到末尾自动完成，也可随时点「✓ 完成」"
                        )
                        if stallCount >= 4 {
                            finishInternal(reason: .bottomReached)
                            return
                        }
                    case .duplicate:
                        stallCount += 1
                        Self.debugLog("duplicate frame, stallCount=\(self.stallCount)")
                        updateStatus(
                            status: "画面暂未变化 · 等待加载或确认到底…",
                            detail: "已拼 \(stitcher.frameCount) 屏 · 高度 \(stitcher.outputHeight) px"
                        )
                        if stallCount >= 5 {
                            finishInternal(reason: .bottomReached)
                            return
                        }
                        try? await Task.sleep(nanoseconds: 240_000_000)
                    case .end:
                        Self.debugLog("stitcher reported .end -> auto finish")
                        finishInternal(reason: .bottomReached)
                        return
                    }
                } catch {
                    if let stitchError = error as? ScrollStitchError {
                        if case .heightLimit = stitchError {
                            finishInternal(reason: .limitReached)
                            return
                        }
                        if case .frameLimit = stitchError {
                            finishInternal(reason: .limitReached)
                            return
                        }
                    }
                    missRetryCount += 1
                    Self.debugLog("overlap miss #\(self.missRetryCount): \(String(describing: error))")
                    if missRetryCount < 4 {
                        planner?.backOffForMiss()
                        updateStatus(
                            status: "正在微调步长并对齐重叠 · 已拼 \(stitcher.frameCount) 屏",
                            detail: "自动回找画面重叠中（第 \(missRetryCount) 次），无需手动操作"
                        )
                        let backUp = Int32(Double(max(20, lastStepPoints)) * 0.55)
                        postScroll(pixelDelta: backUp, region: region, displayID: displayID)
                        try? await Task.sleep(nanoseconds: 280_000_000)
                        continue
                    }
                    mode = .manualAssist
                    manualDueToPermission = false
                    stallCount = 0
                    missRetryCount = 0
                    updateButtonTitles()
                    updateStatus(
                        status: "画面跳变较大，已暂停自动滚 · 已保留 \(stitcher.frameCount) 屏",
                        detail: "可手动滚轮继续拼接，或点上方「自动滚动」再试 /「✓ 完成」保存"
                    )
                    continue
                }
            } else {
                if manualDueToPermission, AXIsProcessTrusted() {
                    manualDueToPermission = false
                    mode = .auto
                    stallCount = 0
                    missRetryCount = 0
                    updateButtonTitles()
                    updateStatus(
                        status: "辅助功能已就绪 · 开始自动滚动",
                        detail: "已保留 \(stitcher.frameCount) 屏，接下来无需手动滚动"
                    )
                    continue
                }
                do {
                    let sample = try await captureService.captureRegion(rect: region, displayID: displayID)
                    guard !closed, !Task.isCancelled else { return }
                    if let accepted = lastAcceptedImage, !imagesEqual(sample, accepted) {
                        do {
                            _ = try stitcher.append(sample)
                            lastAcceptedImage = sample
                            manualMissCount = 0
                            updateStatus(
                                status: "手动滚动 · 已自动拼 \(stitcher.frameCount) 屏",
                                detail: "滚轮即拼 · 高 \(stitcher.outputHeight) px · 点 ✓ 结束"
                            )
                        } catch {
                            manualMissCount += 1
                            if manualMissCount >= 15 {
                                // User jumped more than one screen without overlap: re-anchor at current frame safely.
                                lastAcceptedImage = sample
                                manualMissCount = 0
                                updateStatus(
                                    status: "手动滚动 · 跳变后已重新对齐 · 已拼 \(stitcher.frameCount) 屏",
                                    detail: "已保留前段，小幅滚轮接着拼 · 高 \(stitcher.outputHeight) px"
                                )
                            } else {
                                updateStatus(
                                    status: "手动滚动 · 正在对齐画面 · 已拼 \(stitcher.frameCount) 屏",
                                    detail: "滚慢半屏更稳 · 已保留 \(stitcher.outputHeight) px"
                                )
                            }
                        }
                    }
                } catch {
                    updateStatus(
                        status: "截取暂时失败，正在重试…",
                        detail: "已保留 \(stitcher.frameCount) 屏 · 可点「✓ 完成」保存"
                    )
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }

    nonisolated private static func debugLog(_ message: String) {
        guard ProcessInfo.processInfo.environment["SNAPFLOW_SCROLL_DEBUG"] == "1" else { return }
        FileHandle.standardError.write("[scroll-debug] \(message)\n".data(using: .utf8)!)
    }

    private func defaultDetailLine() -> String {
        mode == .auto
            ? "高 \(stitcher.outputHeight) px · 到底自动完成 · Esc 结束"
            : "滚轮即自动拼接 · 已保留 \(stitcher.outputHeight) px"
    }

    private func updateStatus(status: String, detail: String) {
        guard !closed else { return }
        statusLabel.stringValue = status
        detailLabel.stringValue = detail
    }

    private func postScroll(pixelDelta: Int32, region: CGRect, displayID: UInt32) {
        let cgBounds = CGDisplayBounds(CGDirectDisplayID(displayID))
        let point = CGPoint(x: cgBounds.minX + region.midX, y: cgBounds.minY + region.midY)
        guard let event = CGEvent(
            scrollWheelEvent2Source: scrollSource, units: .pixel, wheelCount: 1,
            wheel1: pixelDelta, wheel2: 0, wheel3: 0
        ) else { return }
        event.location = point
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.post(tap: .cghidEventTap)
    }

    private func imagesEqual(_ lhs: NSImage, _ rhs: NSImage) -> Bool {
        guard let a = lhs.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let b = rhs.cgImage(forProposedRect: nil, context: nil, hints: nil),
              a.width == b.width, a.height == b.height else { return false }
        let bytesA = a.bytesPerRow * a.height
        let bytesB = b.bytesPerRow * b.height
        guard bytesA == bytesB, bytesA > 0,
              let pa = a.dataProvider?.data,
              let pb = b.dataProvider?.data else { return false }
        return CFDataGetLength(pa) == CFDataGetLength(pb) &&
            CFDataGetLength(pa) > 0 &&
            memcmp(CFDataGetBytePtr(pa), CFDataGetBytePtr(pb), CFDataGetLength(pa)) == 0
    }

    private func presentOverlays(region: CGRect, screen: NSScreen) {
        let cocoaRect = CGRect(
            x: screen.frame.minX + region.minX,
            y: screen.frame.maxY - region.maxY,
            width: region.width,
            height: region.height
        ).integral

        let border = ScrollHUDPanel(
            contentRect: cocoaRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        border.level = .floating
        border.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        border.isOpaque = false
        border.backgroundColor = .clear
        border.hasShadow = false
        border.ignoresMouseEvents = true
        border.hidesOnDeactivate = false
        border.isReleasedWhenClosed = false
        border.contentView = ScrollBorderView(frame: NSRect(origin: .zero, size: cocoaRect.size))
        border.setFrame(cocoaRect, display: true)
        border.orderFrontRegardless()
        borderPanel = border

        let hudSize = CGSize(width: 660, height: 58)
        let gap: CGFloat = 10
        var hudY = cocoaRect.minY - gap - hudSize.height
        if hudY < screen.frame.minY + 8 {
            let aboveY = cocoaRect.maxY + gap
            if aboveY + hudSize.height <= screen.frame.maxY - 8 {
                hudY = aboveY
            } else {
                hudY = max(screen.frame.minY + 8, min(screen.frame.maxY - hudSize.height - 8, cocoaRect.maxY - hudSize.height - 8))
            }
        }
        let hudX = min(max(screen.frame.minX + 8, cocoaRect.midX - hudSize.width / 2), screen.frame.maxX - hudSize.width - 8)
        let hudFrame = CGRect(x: hudX, y: hudY, width: hudSize.width, height: hudSize.height)

        let hud = ScrollHUDPanel(
            contentRect: hudFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hud.level = .floating
        hud.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hud.isOpaque = false
        hud.backgroundColor = .clear
        hud.hasShadow = true
        hud.hidesOnDeactivate = false
        hud.isReleasedWhenClosed = false

        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: hudSize))
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor(calibratedWhite: 0.82, alpha: 1).cgColor

        statusLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        statusLabel.lineBreakMode = .byTruncatingTail
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingTail

        let leftStack = NSStackView(views: [statusLabel, detailLabel])
        leftStack.orientation = .vertical
        leftStack.alignment = .leading
        leftStack.spacing = 2
        leftStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        leftStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let buttonsStack = NSStackView(views: [modeSegment, permissionButton, pauseButton, finishButton, cancelButton])
        buttonsStack.orientation = .horizontal
        buttonsStack.spacing = 8
        buttonsStack.setContentHuggingPriority(.required, for: .horizontal)
        buttonsStack.setContentCompressionResistancePriority(.required, for: .horizontal)

        let outer = NSStackView(views: [leftStack, buttonsStack])
        outer.orientation = .horizontal
        outer.spacing = 14
        outer.alignment = .centerY
        outer.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(outer)
        NSLayoutConstraint.activate([
            outer.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 16),
            outer.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -14),
            outer.topAnchor.constraint(equalTo: effect.topAnchor, constant: 9),
            outer.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -9),
            leftStack.widthAnchor.constraint(lessThanOrEqualToConstant: 280)
        ])

        hud.contentView = effect
        hud.setFrame(hudFrame, display: true)
        hud.orderFrontRegardless()
        hudPanel = hud
    }

    private func updateButtonTitles() {
        modeSegment.selectedSegment = (mode == .auto ? 0 : 1)
        permissionButton.isHidden = !(mode == .manualAssist && !AXIsProcessTrusted())
        pauseButton.isHidden = (mode != .auto)
        pauseButton.title = paused ? "继续" : "暂停"
    }

    func setMode(_ newMode: Mode, userInitiated: Bool = true) {
        guard !closed else { return }
        if newMode == .auto {
            guard AXIsProcessTrusted() else {
                updateButtonTitles()
                if userInitiated {
                    updateStatus(
                        status: "自动滚动需要辅助功能权限 · 暂保持手动",
                        detail: "点「开启权限」去设置开启，或先滚鼠标滚轮自动拼接（已保留 \(stitcher.frameCount) 屏）"
                    )
                }
                return
            }
            if mode != .auto {
                mode = .auto
                paused = false
                manualDueToPermission = false
                stallCount = 0
                missRetryCount = 0
                manualMissCount = 0
                pendingSample = nil
            }
            updateButtonTitles()
            if userInitiated {
                updateStatus(
                    status: "自动滚动 · 已拼 \(stitcher.frameCount) 屏",
                    detail: "到底自动完成，可随时切「手动滚动」"
                )
            }
        } else {
            if mode != .manualAssist {
                mode = .manualAssist
                paused = false
                manualDueToPermission = false
                stallCount = 0
                missRetryCount = 0
                manualMissCount = 0
                pendingSample = nil
            }
            updateButtonTitles()
            if userInitiated {
                updateStatus(
                    status: "手动滚动 · 已自动拼 \(stitcher.frameCount) 屏",
                    detail: "滚轮即拼 · 点「✓ 完成」或 Enter/Esc 结束"
                )
            }
        }
    }

    func diagnosticModeSnapshot() -> String {
        "mode=\(mode == .auto ? "auto" : "manual"),segment=\(modeSegment.selectedSegment),pauseHidden=\(pauseButton.isHidden),pauseTitle=\(pauseButton.title),permissionHidden=\(permissionButton.isHidden),manualDueToPermission=\(manualDueToPermission)"
    }

    @objc private func modeSegmentChanged(_ sender: NSSegmentedControl) {
        setMode(sender.selectedSegment == 0 ? .auto : .manualAssist, userInitiated: true)
    }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        statusLabel.stringValue = "请在系统设置开启 SnapFlow 辅助功能权限…"
        detailLabel.stringValue = "开启后可点「自动滚动」切换；当前继续滚轮也会自动拼接"
    }

    @objc private func pauseOrResumeAction() {
        guard !closed else { return }
        guard mode == .auto else { return }
        paused.toggle()
        updateButtonTitles()
        if !paused {
            stallCount = 0
            updateStatus(
                status: "自动滚动 · 已拼 \(stitcher.frameCount) 屏",
                detail: defaultDetailLine()
            )
        } else {
            updateStatus(
                status: "已暂停自动滚动 · 已拼 \(stitcher.frameCount) 屏",
                detail: "点「继续」恢复自动滚，或切到「手动滚动」由你掌控"
            )
        }
    }

    private func installKeyboardTapIfAllowed() {
        guard enableKeyTap, AXIsProcessTrusted(), eventTapPort == nil else { return }
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let controller = Unmanaged<ScrollCaptureController>.fromOpaque(refcon).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let port = controller.eventTapPort {
                        CGEvent.tapEnable(tap: port, enable: true)
                    }
                    return Unmanaged.passUnretained(event)
                }
                guard type == .keyDown, !controller.closed else { return Unmanaged.passUnretained(event) }
                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                if keyCode == 53 || keyCode == 36 || keyCode == 76 {
                    DispatchQueue.main.async {
                        controller.finishFromKeyboard()
                    }
                    return nil
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: refcon
        ) else { return }

        eventTapPort = port
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        eventTapRunLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    private func finishFromKeyboard() {
        guard !closed else { return }
        if stitcher.frameCount == 0 {
            cancel()
        } else {
            finishInternal(reason: .userFinished)
        }
    }

    @objc func finish() {
        finishInternal(reason: .userFinished)
    }

    private func finishInternal(reason: StopReason) {
        guard !closed else { return }
        guard stitcher.frameCount > 0 else {
            cancel()
            return
        }
        do {
            let image = try stitcher.render()
            closed = true
            loopTask?.cancel()
            loopTask = nil
            let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            lastSummary = ScrollSessionSummary(
                frameCount: stitcher.frameCount,
                pixelWidth: cg?.width ?? Int(image.size.width),
                pixelHeight: cg?.height ?? Int(image.size.height),
                durationSeconds: Date().timeIntervalSince(startedAt),
                stopReason: reason.rawValue
            )
            teardownOverlays()
            onComplete?(image)
        } catch {
            guard !closed else { return }
            closed = true
            loopTask?.cancel()
            loopTask = nil
            teardownOverlays()
            if let onFailure {
                onFailure(error)
            } else {
                onCancel?()
            }
        }
    }

    @objc func cancel() {
        guard !closed else { return }
        closed = true
        loopTask?.cancel()
        loopTask = nil
        teardownOverlays()
        onCancel?()
    }

    private func teardownOverlays() {
        if let source = eventTapRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let port = eventTapPort {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        eventTapRunLoopSource = nil
        eventTapPort = nil

        deadlineTimer?.invalidate()
        deadlineTimer = nil
        captureService.cancel()

        borderPanel?.orderOut(nil)
        borderPanel?.close()
        borderPanel = nil
        hudPanel?.orderOut(nil)
        hudPanel?.close()
        hudPanel = nil
    }

}
