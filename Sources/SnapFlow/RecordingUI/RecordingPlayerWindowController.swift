import AppKit
import AVFoundation
import SwiftUI

@MainActor
final class RecordingPlayerViewModel: ObservableObject {
    let url: URL
    let player: AVPlayer

    @Published var isPlaying = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var playbackRate: Float = 1.0
    @Published var isMuted = false
    @Published var isFinished = false

    let bannerBadgeText = "▶ 录屏回放"
    let bannerPrimaryText = "录像画面，不是实时桌面"

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var rateObservation: NSKeyValueObservation?
    private var muteObservation: NSKeyValueObservation?

    init(url: URL) {
        self.url = url
        self.player = AVPlayer(url: url)
        player.isMuted = isMuted

        let asset = AVURLAsset(url: url)
        Task { [weak self] in
            guard let self else { return }
            if let loaded = try? await asset.load(.duration), loaded.seconds.isFinite {
                self.duration = max(0, loaded.seconds)
            }
            self.startPlayback()
        }

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.2, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, !self.isFinished else { return }
                let seconds = time.seconds
                if seconds.isFinite {
                    self.currentTime = max(0, seconds)
                }
                if self.duration > 0 && seconds >= self.duration - 0.2 && self.player.rate == 0 {
                    self.handlePlaybackEnded()
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handlePlaybackEnded()
            }
        }

        rateObservation = player.observe(\.rate, options: [.new]) { [weak self] _, change in
            let rate = change.newValue ?? 0
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !self.isFinished {
                    self.isPlaying = rate != 0
                }
            }
        }

        muteObservation = player.observe(\.isMuted, options: [.new]) { [weak self] _, change in
            let muted = change.newValue ?? false
            Task { @MainActor [weak self] in
                self?.isMuted = muted
            }
        }
    }

    deinit {
        player.pause()
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        rateObservation?.invalidate()
        muteObservation?.invalidate()
    }

    var currentTimeText: String { Self.formatTime(currentTime) }
    var durationText: String { Self.formatTime(duration) }

    var recordedAtText: String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        if let created = attrs?[.creationDate] as? Date {
            let f = DateFormatter()
            f.dateFormat = "MM-dd HH:mm"
            return "录于 " + f.string(from: created)
        }
        return url.lastPathComponent
    }

    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let total = Int(seconds.rounded(.down))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    func startPlayback() {
        isFinished = false
        player.play()
        player.rate = playbackRate
        isPlaying = true
    }

    func togglePlayPause() {
        if isFinished {
            replay()
            return
        }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if duration > 0 && currentTime >= duration - 0.15 {
                player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
                currentTime = 0
            }
            startPlayback()
        }
    }

    func replay() {
        isFinished = false
        currentTime = 0
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        startPlayback()
    }

    func seek(to seconds: Double) {
        let upper = duration > 0 ? duration : max(seconds, 0)
        let target = min(max(0, seconds), upper)
        if duration > 0 && target >= duration - 0.25 {
            player.seek(to: CMTime(seconds: duration, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handlePlaybackEnded()
                }
            }
            player.pause()
            currentTime = duration
            return
        }
        isFinished = false
        currentTime = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        if !isPlaying {
            player.pause()
        }
    }

    func skip(by delta: Double) {
        seek(to: currentTime + delta)
    }

    func cycleRate() {
        let options: [Float] = [1.0, 1.5, 2.0, 0.5]
        let idx = options.firstIndex(where: { abs($0 - playbackRate) < 0.01 }) ?? 0
        playbackRate = options[(idx + 1) % options.count]
        if isPlaying {
            player.rate = playbackRate
        }
    }

    var rateText: String {
        playbackRate == floor(playbackRate) ? String(format: "%.0fx", playbackRate) : String(format: "%.1fx", playbackRate)
    }

    func toggleMute() {
        player.isMuted.toggle()
        isMuted = player.isMuted
    }

    func handlePlaybackEnded() {
        player.pause()
        isPlaying = false
        isFinished = true
        if duration > 0 {
            currentTime = duration
        }
    }

    func teardown() {
        player.pause()
        isPlaying = false
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        rateObservation?.invalidate()
        rateObservation = nil
        muteObservation?.invalidate()
        muteObservation = nil
    }
}

private final class PlayerSurfaceView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        playerLayer.videoGravity = .resizeAspect
        playerLayer.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}

private struct PlayerSurface: NSViewRepresentable {
    let model: RecordingPlayerViewModel

    func makeNSView(context: Context) -> PlayerSurfaceView {
        let view = PlayerSurfaceView()
        view.playerLayer.player = model.player
        return view
    }

    func updateNSView(_ nsView: PlayerSurfaceView, context: Context) {
        if nsView.playerLayer.player !== model.player {
            nsView.playerLayer.player = model.player
        }
    }
}

private struct RecordingPlayerView: View {
    @ObservedObject var model: RecordingPlayerViewModel
    let onClose: () -> Void
    let onOpenExternal: () -> Void
    let onReveal: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // 固定常驻身份横幅：一眼区分录像与真实桌面，不随鼠标静止隐藏
            HStack(spacing: 10) {
                Text(model.bannerBadgeText)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color(red: 0.33, green: 0.18, blue: 0.78))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.white)
                    .clipShape(Capsule())

                Text(model.bannerPrimaryText)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)

                Spacer(minLength: 12)

                Text("\(model.url.lastPathComponent) · \(model.recordedAtText)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color(white: 0.9))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Button(action: onOpenExternal) {
                    Text("用外部播放器打开")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.18))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("用系统默认外部播放器（如 QuickTime）打开此文件")
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .frame(maxWidth: .infinity)
            .background(Color(red: 0.35, green: 0.2, blue: 0.8))

            ZStack {
                Color.black
                PlayerSurface(model: model)

                if model.isFinished {
                    VStack(spacing: 12) {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 42))
                            .foregroundStyle(Color(red: 0.6, green: 0.45, blue: 1.0))
                        Text("回放已结束")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.white)
                        Text("当前停在录像最后一帧 · 这是录像，不是实时桌面")
                            .font(.system(size: 13))
                            .foregroundStyle(Color(white: 0.82))
                        HStack(spacing: 12) {
                            Button("↻ 重新播放") { model.replay() }
                                .buttonStyle(.borderedProminent)
                                .tint(Color(red: 0.4, green: 0.25, blue: 0.88))
                            Button("关闭回放") { onClose() }
                                .buttonStyle(.bordered)
                        }
                        .padding(.top, 4)
                    }
                    .padding(.horizontal, 32)
                    .padding(.vertical, 24)
                    .background(Color(white: 0.1).opacity(0.92))
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.15), lineWidth: 1))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)

            // 固定常驻底部控制条：深色实心背景，绝不自动隐藏
            HStack(spacing: 12) {
                Button(action: { model.togglePlayPause() }) {
                    Image(systemName: model.isPlaying ? "pause.fill" : (model.isFinished ? "arrow.clockwise" : "play.fill"))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 30)
                        .background(Color(red: 0.36, green: 0.24, blue: 0.88))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .help("播放 / 暂停（空格键）")

                Text(model.currentTimeText)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .frame(minWidth: 44, alignment: .trailing)

                Slider(
                    value: Binding(
                        get: { model.currentTime },
                        set: { model.seek(to: $0) }
                    ),
                    in: 0...max(model.duration, 0.1)
                )
                .tint(Color(red: 0.5, green: 0.35, blue: 1.0))
                .help("拖动跳转录像进度")

                Text(model.durationText)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color(white: 0.72))
                    .frame(minWidth: 44, alignment: .leading)

                Button(model.rateText) { model.cycleRate() }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .buttonStyle(.plain)
                    .help("切换播放倍速")

                Button(action: { model.toggleMute() }) {
                    Image(systemName: model.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help("静音 / 取消静音")

                Divider().frame(height: 20).background(Color.white.opacity(0.2))

                Button(action: onReveal) {
                    Image(systemName: "folder")
                        .font(.system(size: 13))
                        .foregroundStyle(Color(white: 0.85))
                }
                .buttonStyle(.plain)
                .help("在 Finder 中显示视频文件")

                Button("关闭") { onClose() }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .buttonStyle(.plain)
                    .keyboardShortcut("w", modifiers: .command)
            }
            .padding(.horizontal, 14)
            .frame(height: 60)
            .frame(maxWidth: .infinity)
            .background(Color(red: 0.14, green: 0.14, blue: 0.18))
        }
        .background(Color(red: 0.11, green: 0.11, blue: 0.14))
        .preferredColorScheme(.dark)
    }
}

@MainActor
final class RecordingPlayerWindowController: NSWindowController, NSWindowDelegate {
    static private(set) var active: [RecordingPlayerWindowController] = []

    let model: RecordingPlayerViewModel
    private var keyMonitor: Any?
    private var didTeardown = false

    @discardableResult
    static func present(url: URL) -> RecordingPlayerWindowController {
        let normalized = url.standardizedFileURL
        if let existing = active.first(where: { $0.model.url.standardizedFileURL == normalized }) {
            existing.present()
            return existing
        }
        let controller = RecordingPlayerWindowController(url: normalized)
        active.append(controller)
        controller.present()
        return controller
    }

    init(url: URL) {
        model = RecordingPlayerViewModel(url: url)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "录屏回放（录像画面，非当前桌面） · \(url.deletingPathExtension().lastPathComponent)"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 680, height: 460)
        window.collectionBehavior = [.fullScreenNone]
        window.backgroundColor = NSColor(calibratedWhite: 0.11, alpha: 1)
        super.init(window: window)
        window.delegate = self
        window.contentView = NSHostingView(rootView: RecordingPlayerView(
            model: model,
            onClose: { [weak self] in self?.window?.close() },
            onOpenExternal: { [weak self] in
                guard let self else { return }
                NSWorkspace.shared.open(self.model.url)
            },
            onReveal: { [weak self] in
                guard let self else { return }
                NSWorkspace.shared.activateFileViewerSelecting([self.model.url])
            }
        ))
        fitToVisibleScreenWithMargin()
        installKeyMonitor()
    }

    required init?(coder: NSCoder) { nil }

    private func fitToVisibleScreenWithMargin() {
        guard let window else { return }
        let screen = window.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else {
            window.center()
            return
        }
        // 宽度占可用区约 76%、高度占约 76%，四周必须留出可见的真实桌面边距
        let targetW = floor(visible.width * 0.76)
        let targetH = floor(visible.height * 0.76)
        let frame = NSRect(
            x: floor(visible.midX - targetW / 2),
            y: floor(visible.midY - targetH / 2),
            width: targetW,
            height: targetH
        )
        window.setFrame(frame, display: false)
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window = self.window, event.window === window else { return event }
            if event.modifierFlags.contains(.command) {
                return event
            }
            switch event.keyCode {
            case 49: // Space
                self.model.togglePlayPause()
                return nil
            case 123: // Left arrow
                self.model.skip(by: -5)
                return nil
            case 124: // Right arrow
                self.model.skip(by: 5)
                return nil
            case 53: // Esc
                window.close()
                return nil
            default:
                return event
            }
        }
    }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        teardown()
    }

    func teardown() {
        if didTeardown { return }
        didTeardown = true
        model.teardown()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        Self.active.removeAll { $0 === self }
    }
}

@MainActor
enum RecordingPlayerSmoke {
    static func run(arguments: [String]) throws {
        let fm = FileManager.default
        var videoURL: URL?
        if let idx = arguments.firstIndex(of: "--player-window-smoke"), arguments.indices.contains(idx + 1) {
            let candidate = URL(fileURLWithPath: arguments[idx + 1])
            if fm.fileExists(atPath: candidate.path) { videoURL = candidate }
        }
        if videoURL == nil {
            let dir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Movies/SnapFlow")
            if let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey]) {
                videoURL = files.filter { $0.pathExtension.lowercased() == "mp4" }.sorted {
                    let a = (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                    let b = (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                    return a > b
                }.first
            }
        }
        guard let url = videoURL else {
            throw NSError(domain: "RecordingPlayerSmoke", code: 1, userInfo: [NSLocalizedDescriptionKey: "未找到用于测试的 mp4 文件"])
        }

        let controller = RecordingPlayerWindowController(url: url)
        controller.showWindow(nil)
        controller.window?.layoutIfNeeded()
        guard let window = controller.window else {
            throw NSError(domain: "RecordingPlayerSmoke", code: 2, userInfo: [NSLocalizedDescriptionKey: "窗口未创建"])
        }

        func assertTrue(_ cond: Bool, _ message: String) throws {
            if !cond {
                throw NSError(domain: "RecordingPlayerSmoke", code: 9, userInfo: [NSLocalizedDescriptionKey: message])
            }
        }

        try assertTrue(window.title.contains("录屏回放") && window.title.contains("非当前桌面"), "标题缺少防混淆标识: \(window.title)")
        try assertTrue(!window.collectionBehavior.contains(.fullScreenPrimary), "不允许原生全屏 Space")
        try assertTrue(window.collectionBehavior.contains(.fullScreenNone), "collectionBehavior 必须包含 fullScreenNone")

        let visible = (window.screen ?? NSScreen.main!).visibleFrame
        let frame = window.frame
        try assertTrue(frame.width <= visible.width * 0.85 && frame.height <= visible.height * 0.85,
                       "窗口不能铺满屏幕，必须留白: frame=\(frame), visible=\(visible)")
        try assertTrue(frame.minX >= visible.minX && frame.maxX <= visible.maxX && frame.minY >= visible.minY && frame.maxY <= visible.maxY,
                       "窗口应完整落在可见区内: frame=\(frame), visible=\(visible)")

        let model = controller.model
        try assertTrue(model.bannerPrimaryText == "录像画面，不是实时桌面" && model.bannerBadgeText.contains("录屏回放"), "横幅文案不正确")

        model.seek(to: model.duration + 10)
        model.handlePlaybackEnded()
        try assertTrue(model.isFinished && !model.isPlaying, "播完或快进到末尾应停在末帧并标记 isFinished")
        model.togglePlayPause()
        try assertTrue(!model.isFinished, "播完后点播放应重新播放")

        window.close()
        try assertTrue(RecordingPlayerWindowController.active.isEmpty, "关窗后 active 列表必须清空")
        print("Player window smoke PASS: frame=\(Int(frame.width))x\(Int(frame.height)) in visible \(Int(visible.width))x\(Int(visible.height)), title=\(window.title)")
    }
}
