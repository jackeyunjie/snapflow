import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class RecordingCompletionViewModel: ObservableObject {
    let videoURL: URL
    let descriptor: RecordingDescriptor?
    let isExistingVideo: Bool
    let initialAudioMode: RecordingAudioMode?

    @Published var durationText = "--:--"
    @Published var resolutionText = "读取中…"
    @Published var fileSizeText = "—"
    @Published var audioLabel = "—"
    @Published var audioIntegrityText = "读取中…"
    @Published var actionStatus = ""
    @Published var lastExportedM4A: URL?

    @Published var isConfirmationPending = false
    @Published var pendingConfirmationSummary: TranscriptCostSummary?
    @Published var needsAPIKeyConfiguration = false
    @Published var isTranscribing = false
    @Published var hasFailedSegments = false
    @Published var transcriptStatus = ""
    @Published var transcriptProgressValue: Double = 0
    @Published var transcriptOutputURL: URL?
    @Published var transcriptTextToCopy = ""

    var onOpenSettings: (() -> Void)?
    var onTranscriptAudioExportDidComplete: ((URL) -> Void)?

    // Test-only overrides (never persisted, never used unless set internally)
    var testAPIKeyOverride: String?
    var testEndpointOverride: URL?
    var testWorkDirectoryOverride: URL?

    private var activeRunner: DeepSeekTranscriptionRunner?
    private var cachedSegmentURLs: [URL]?
    private var cachedWorkDirectory: URL?

    init(videoURL: URL, descriptor: RecordingDescriptor?, isExistingVideo: Bool, audioMode: RecordingAudioMode?) {
        self.videoURL = videoURL
        self.descriptor = descriptor
        self.isExistingVideo = isExistingVideo
        self.initialAudioMode = audioMode
        if let bytes = (try? FileManager.default.attributesOfItem(atPath: videoURL.path)[.size] as? NSNumber)?.intValue {
            fileSizeText = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        }
        if let descriptor {
            applyMetrics(
                duration: descriptor.duration, audioDuration: descriptor.audioDuration,
                width: descriptor.pixelWidth, height: descriptor.pixelHeight,
                hasAudio: descriptor.hasAudio, droppedAudio: descriptor.droppedAudioFrames,
                audioMode: RecordingAudioMode(rawValue: descriptor.audioMode) ?? audioMode
            )
        } else {
            Task { [weak self] in await self?.loadMetadata() }
        }
    }

    func loadMetadata() async {
        let asset = AVURLAsset(url: videoURL)
        do {
            let duration = try await asset.load(.duration).seconds
            var width = 0
            var height = 0
            if let vTrack = try await asset.loadTracks(withMediaType: .video).first {
                let size = try await vTrack.load(.naturalSize)
                let transform = try await vTrack.load(.preferredTransform)
                let applied = size.applying(transform)
                width = Int(abs(applied.width).rounded())
                height = Int(abs(applied.height).rounded())
            }
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            let hasAudio = !audioTracks.isEmpty
            var audioDuration: Double? = nil
            if let aTrack = audioTracks.first {
                audioDuration = try await aTrack.load(.timeRange).duration.seconds
            }
            applyMetrics(
                duration: duration, audioDuration: audioDuration, width: width, height: height,
                hasAudio: hasAudio, droppedAudio: 0, audioMode: hasAudio ? (initialAudioMode ?? .system) : .none
            )
        } catch {
            transcriptStatus = "读取视频信息失败：\(error.localizedDescription)"
        }
    }

    private func applyMetrics(duration: Double, audioDuration: Double?, width: Int, height: Int, hasAudio: Bool, droppedAudio: Int, audioMode: RecordingAudioMode?) {
        let mode = hasAudio ? (audioMode ?? .system) : .none
        durationText = Self.formatDuration(duration)
        if width > 0, height > 0 {
            resolutionText = "\(width) × \(height)"
        } else {
            resolutionText = "—"
        }
        if mode == .none || !hasAudio {
            audioLabel = "静音"
            audioIntegrityText = "音轨完整性：静音录制（无音轨）"
        } else {
            audioLabel = isExistingVideo ? "含声音（原视频音轨）" : RecordingAudioLabels.completionLabel(for: mode)
            let aDur = audioDuration ?? 0
            let gap = abs(duration - aDur)
            if gap <= 0.5, droppedAudio < 48_000 {
                audioIntegrityText = String(format: "音轨完整性：正常（音轨 %.2fs / 画面 %.2fs）", aDur, duration)
            } else {
                audioIntegrityText = String(format: "音轨完整性：有少量丢帧或缺口（音轨 %.2fs / 画面 %.2fs，丢帧样本 %d）", aDur, duration, droppedAudio)
            }
        }
    }

    static func formatDuration(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    var headlineText: String {
        isExistingVideo ? "视频已就绪 · 时长 \(durationText)" : "录屏已保存！时长 \(durationText)"
    }

    var fullPathText: String { videoURL.path }

    // MARK: - 基础导出动作

    func play() {
        RecordingPlayerWindowController.present(url: videoURL)
    }

    @discardableResult
    func copyFileToPasteboard() -> Bool {
        let pb = NSPasteboard.general
        pb.clearContents()
        let ok = pb.writeObjects([videoURL as NSURL])
        actionStatus = ok ? "已复制视频文件，可直接在微信/访达按 Cmd+V 粘贴" : "复制视频文件失败"
        return ok
    }

    func revealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([videoURL])
    }

    func revealExportedM4A() {
        guard let lastExportedM4A else { return }
        NSWorkspace.shared.activateFileViewerSelecting([lastExportedM4A])
    }

    func playExportedM4A() {
        guard let lastExportedM4A else { return }
        NSWorkspace.shared.open(lastExportedM4A)
    }

    @discardableResult
    func exportAudio() async throws -> URL {
        do {
            let url = try await AudioExporter.exportM4A(from: videoURL)
            lastExportedM4A = url
            actionStatus = "已本地导出 M4A 音频：\(url.lastPathComponent)（未上传任何文件）"
            onTranscriptAudioExportDidComplete?(url)
            return url
        } catch {
            RuntimeErrorLog.record(error)
            actionStatus = error.localizedDescription
            throw error
        }
    }

    // MARK: - 导出文字稿（确认门禁）

    @discardableResult
    func requestExportTranscript(presentModal: Bool = true) async -> TranscriptCostSummary? {
        guard !isTranscribing else { return nil }
        do {
            let duration = try await DeepSeekAudioExtractor.probeAudioDuration(videoURL: videoURL)
            let summary = TranscriptCostEstimator.summarize(durationSeconds: duration)
            let keyConfigured = (testAPIKeyOverride?.isEmpty == false) || DeepSeekKeyStore.isConfigured()
            isConfirmationPending = true
            pendingConfirmationSummary = summary
            needsAPIKeyConfiguration = !keyConfigured
            if presentModal {
                let alert = NSAlert()
                alert.alertStyle = keyConfigured ? .informational : .warning
                alert.messageText = "导出文字稿 · 上传确认"
                alert.informativeText = summary.lines.joined(separator: "\n") +
                    (keyConfigured ? "\n\n确认后才开始本地切片与上传；点「取消」零网络、零扣费。" : "\n\n当前状态：未配置 DeepSeek API Key。请先在「语音转写设置」中填写 Key。")
                if keyConfigured {
                    alert.addButton(withTitle: "确认上传并转写")
                    alert.addButton(withTitle: "取消")
                    let response = alert.runModal()
                    if response == .alertFirstButtonReturn {
                        await confirmTranscriptUpload()
                    } else {
                        cancelTranscriptConfirmation()
                    }
                } else {
                    alert.addButton(withTitle: "打开语音转写设置…")
                    alert.addButton(withTitle: "取消")
                    let response = alert.runModal()
                    cancelTranscriptConfirmation()
                    if response == .alertFirstButtonReturn { onOpenSettings?() }
                }
            }
            return summary
        } catch {
            RuntimeErrorLog.record(error)
            transcriptStatus = error.localizedDescription
            return nil
        }
    }

    func cancelTranscriptConfirmation() {
        isConfirmationPending = false
        pendingConfirmationSummary = nil
        needsAPIKeyConfiguration = false
        transcriptStatus = "已取消上传确认：未产生任何网络流量或识别扣费。"
    }

    func confirmTranscriptUpload() async {
        guard isConfirmationPending, !isTranscribing else { return }
        guard let apiKey = (testAPIKeyOverride?.isEmpty == false ? testAPIKeyOverride : DeepSeekKeyStore.load()), !apiKey.isEmpty else {
            isConfirmationPending = false
            onOpenSettings?()
            return
        }
        isConfirmationPending = false
        let workDir = testWorkDirectoryOverride ?? TranscriptionJobPaths.jobDirectory(forVideo: videoURL)
        let endpoint = testEndpointOverride ?? DeepSeekASRClient.defaultEndpoint
        await runTranscription(apiKey: apiKey, workDirectory: workDir, endpoint: endpoint, reuseSegments: false)
    }

    func retryIncompleteSegments() async {
        guard hasFailedSegments, !isTranscribing else { return }
        guard let apiKey = (testAPIKeyOverride?.isEmpty == false ? testAPIKeyOverride : DeepSeekKeyStore.load()), !apiKey.isEmpty else {
            onOpenSettings?()
            return
        }
        let workDir = cachedWorkDirectory ?? (testWorkDirectoryOverride ?? TranscriptionJobPaths.jobDirectory(forVideo: videoURL))
        let endpoint = testEndpointOverride ?? DeepSeekASRClient.defaultEndpoint
        await runTranscription(apiKey: apiKey, workDirectory: workDir, endpoint: endpoint, reuseSegments: true)
    }

    func cancelTranscription() {
        activeRunner?.cancel()
        transcriptStatus = "正在取消剩余转写请求…"
    }

    func openTranscript() {
        guard let url = transcriptOutputURL else { return }
        NSWorkspace.shared.open(url)
    }

    func copyTranscriptText() {
        guard !transcriptTextToCopy.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(transcriptTextToCopy, forType: .string)
        actionStatus = "已复制文字稿全文到剪贴板。"
    }

    private func runTranscription(apiKey: String, workDirectory: URL, endpoint: URL, reuseSegments: Bool) async {
        isTranscribing = true
        transcriptProgressValue = 0
        defer { isTranscribing = false }
        do {
            let segmentURLs: [URL]
            if reuseSegments, let cached = cachedSegmentURLs, !cached.isEmpty {
                segmentURLs = cached
            } else {
                transcriptStatus = "正在本地提取音轨并切成 100 秒一段的 16kHz WAV（尚未上传）…"
                let audioDir = workDirectory.appendingPathComponent("audio", isDirectory: true)
                if !reuseSegments {
                    try? FileManager.default.removeItem(at: audioDir)
                }
                let extracted = try await DeepSeekAudioExtractor.extractWAVSegments(from: videoURL, to: audioDir)
                segmentURLs = extracted.segmentURLs
                cachedSegmentURLs = segmentURLs
            }
            cachedWorkDirectory = workDirectory
            guard !segmentURLs.isEmpty else {
                transcriptStatus = "没有提取到音频样本，无法转写。"
                return
            }
            transcriptStatus = "正在上传到 DeepSeek 转写（最多 3 段并发，静音段已本地免费跳过）…"
            let runner = DeepSeekTranscriptionRunner(
                apiKey: apiKey, endpoint: endpoint, workDirectory: workDirectory
            )
            activeRunner = runner
            defer { activeRunner = nil }
            let result = try await runner.run(wavFiles: segmentURLs) { [weak self] p in
                Task { @MainActor in
                    guard let self else { return }
                    self.transcriptProgressValue = p.total > 0 ? Double(p.processed) / Double(p.total) : 0
                    self.transcriptStatus = "转写进行中：已处理 \(p.processed)/\(p.total) 段（成功 \(p.succeeded)，失败 \(p.failed)）…"
                }
            }
            try Task.checkCancellation()
            let text = TranscriptOutputBuilder.buildText(results: result.chunks)
            let url = try TranscriptOutputBuilder.writeTranscript(text, forVideo: videoURL)
            transcriptOutputURL = url
            transcriptTextToCopy = text
            hasFailedSegments = result.failedCount > 0
            transcriptProgressValue = 1
            if result.failedCount == 0 {
                if text == TranscriptOutputBuilder.allSilentMessage {
                    transcriptStatus = "已完成：未检测到说话声（纯静音已在本地跳过、未上传未扣费），说明已写入 \(url.lastPathComponent)。"
                } else {
                    transcriptStatus = "转写完成！\(result.completedCount)/\(result.total) 段成功，文字稿已保存到视频同目录：\(url.lastPathComponent)。"
                }
            } else {
                transcriptStatus = "部分完成：\(result.completedCount) 段成功，\(result.failedCount) 段失败。已保存 \(url.lastPathComponent)（含失败行占位），点「重试未完成段」只补传失败段、不重复扣费。"
            }
        } catch {
            if error is CancellationError || isCancelledTranscriptionError(error) {
                transcriptStatus = "已取消转写：未生成新的文字稿；已完成段保留在本地断点目录，下次继续不重复上传。"
            } else {
                RuntimeErrorLog.record(error)
                transcriptStatus = "转写未完成：\(error.localizedDescription)"
            }
        }
    }

    private func isCancelledTranscriptionError(_ error: Error) -> Bool {
        if case TranscriptionError.cancelled = error { return true }
        return false
    }
}

@MainActor
final class RecordingCompletionWindowController: NSWindowController, NSWindowDelegate {
    let viewModel: RecordingCompletionViewModel
    var onClose: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    init(viewModel: RecordingCompletionViewModel) {
        self.viewModel = viewModel
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 560),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered, defer: false
        )
        window.title = "录制视频 · 导出与文字稿"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        let root = RecordingCompletionView(
            viewModel: viewModel,
            onOpenSettings: { [weak self] in self?.onOpenSettings?() }
        )
        window.contentView = NSHostingView(rootView: root)
    }

    required init?(coder: NSCoder) { nil }

    func present(activate: Bool = true) {
        if activate { NSApp.activate(ignoringOtherApps: true) }
        showWindow(nil)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}

private struct RecordingCompletionView: View {
    @ObservedObject var viewModel: RecordingCompletionViewModel
    let onOpenSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 26)).foregroundStyle(.green)
                Text(viewModel.headlineText).font(.system(size: 20, weight: .bold))
                Spacer()
            }

            VStack(alignment: .leading, spacing: 6) {
                infoRow("分辨率", viewModel.resolutionText)
                infoRow("文件大小", viewModel.fileSizeText)
                infoRow("声音状态", viewModel.audioLabel)
                infoRow("音轨状态", viewModel.audioIntegrityText)
                Text("文件全路径：\(viewModel.fullPathText)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.07)))

            VStack(spacing: 9) {
                HStack(spacing: 10) {
                    Button("▶ 播放视频") { viewModel.play() }
                    Button("📋 复制视频文件") { _ = viewModel.copyFileToPasteboard() }
                    Button("打开所在文件夹") { viewModel.revealInFinder() }
                    Spacer()
                }
                HStack(spacing: 10) {
                    Button("🎵 导出声音") { Task { _ = try? await viewModel.exportAudio() } }
                    Text("M4A 格式 · 纯本地零上传")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("📝 导出文字稿") { Task { _ = await viewModel.requestExportTranscript() } }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                        .disabled(viewModel.isTranscribing)
                }
                .controlSize(.large)
            }

            if viewModel.lastExportedM4A != nil {
                HStack(spacing: 10) {
                    Image(systemName: "music.note").foregroundStyle(.green)
                    Text("M4A 已就绪").font(.caption)
                    Button("播放声音") { viewModel.playExportedM4A() }.controlSize(.small)
                    Button("打开位置") { viewModel.revealExportedM4A() }.controlSize(.small)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("语音转文字（DeepSeek 官方识别）").font(.headline)
                Text(viewModel.transcriptStatus.isEmpty ? "点击上方「导出文字稿」，每次都会先展示时长、段数、参考费用（0.78 元/小时）与隐私说明，你确认后才开始。" : viewModel.transcriptStatus)
                    .font(.system(size: 12))
                    .foregroundStyle(viewModel.transcriptStatus.isEmpty ? Color.secondary : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if viewModel.isTranscribing {
                    ProgressView(value: viewModel.transcriptProgressValue)
                        .progressViewStyle(.linear)
                }
                HStack(spacing: 10) {
                    if viewModel.isTranscribing {
                        Button("取消转写") { viewModel.cancelTranscription() }
                    }
                    if viewModel.hasFailedSegments && !viewModel.isTranscribing {
                        Button("重试未完成段") { Task { await viewModel.retryIncompleteSegments() } }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                    }
                    if viewModel.transcriptOutputURL != nil {
                        Button("打开文字稿") { viewModel.openTranscript() }
                        Button("复制文字") { viewModel.copyTranscriptText() }
                    }
                    Spacer()
                    Button("语音转写设置…", action: onOpenSettings)
                        .buttonStyle(.link)
                        .font(.system(size: 12))
                }
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 4) {
                if !viewModel.actionStatus.isEmpty {
                    Text(viewModel.actionStatus).font(.system(size: 12, weight: .medium)).foregroundStyle(.blue).fixedSize(horizontal: false, vertical: true)
                }
                Text("不自动上传、不保存密钥明文到配置文件、不做 AI 摘要、不写 Obsidian、不后台转写。")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(22)
        .frame(width: 620, height: 560, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).frame(width: 58, alignment: .leading)
            Text(value).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        }
    }
}
