import AppKit
import UniformTypeIdentifiers

@MainActor
final class RecordingSessionCoordinator {
    private final class ActiveSessionState: @unchecked Sendable {
        let id = UUID()
        let controller: SegmentedRecordingController
        let viewModel: RecordingControlViewModel
        let panel: RecordingControlPanelWindow
        var boundaryWindow: RecordingBoundaryWindow?
        let choice: RecordingChoice
        let config: RecordingSessionConfig
        var timer: Timer?
        var recordTask: Task<Void, Never>?
        var isStopping = false
        var cancelRequestedByUser = false
        var didFinish = false
        var autoStopTriggered = false

        init(controller: SegmentedRecordingController, viewModel: RecordingControlViewModel, panel: RecordingControlPanelWindow, choice: RecordingChoice, config: RecordingSessionConfig) {
            self.controller = controller
            self.viewModel = viewModel
            self.panel = panel
            self.choice = choice
            self.config = config
        }
    }

    var onShowError: ((Error) -> Void)?

    private var pickerController: RecordingPickerWindowController?
    private var regionSelectionWindow: RecordingRegionSelectionWindow?
    private var activeSession: ActiveSessionState?
    private var completionWindows: [RecordingCompletionWindowController] = []
    private var settingsWindow: TranscriptionSettingsWindowController?
    private var feedbackWindow: FeedbackWindowController?

    var isRecordingActive: Bool {
        guard let s = activeSession else { return false }
        return !s.isStopping
    }

    var isStoppingActive: Bool { activeSession?.isStopping == true }
    var hasActiveSession: Bool { activeSession != nil }

    var completionCountForTesting: Int { completionWindows.count }
    var lastCompletionForTesting: RecordingCompletionWindowController? { completionWindows.last }
    var activeCapsulePanelForTesting: RecordingControlPanelWindow? { activeSession?.panel }
    var activeBoundaryWindowForTesting: RecordingBoundaryWindow? { activeSession?.boundaryWindow }
    var activeCapsuleViewModelForTesting: RecordingControlViewModel? { activeSession?.viewModel }

    func presentPicker(activate: Bool = true) {
        if activeSession != nil {
            if let panel = activeSession?.panel {
                panel.orderFrontRegardless()
            }
            return
        }
        if let picker = pickerController {
            picker.present(activate: activate)
            return
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let hint: Int32?
        if let cur = NSWorkspace.shared.frontmostApplication?.processIdentifier, cur != ownPID {
            hint = cur
        } else {
            hint = NonSelfFrontmostTracker.shared.lastFrontmostPID
        }
        let picker = RecordingPickerWindowController(frontmostPIDHint: hint)
        picker.onStart = { [weak self] choice, config in
            self?.startRecording(choice: choice, config: config)
        }
        picker.onPickArea = { [weak self] config in
            self?.beginAreaSelection(config: config)
        }
        picker.onRepeatLastArea = { [weak self] config in
            self?.startLastAreaOrPick(config: config)
        }
        picker.onCancel = { [weak self] in
            self?.closePicker()
        }
        pickerController = picker
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: picker.window, queue: .main
        ) { [weak self, weak picker] _ in
            Task { @MainActor in
                guard let self, let picker, self.pickerController === picker else { return }
                self.pickerController = nil
            }
        }
        picker.present(activate: activate)
        Task { @MainActor [weak picker] in
            guard let picker else { return }
            let screen = NSScreen.screens.first(where: {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32) == picker.viewModel.recommendedChoice?.displayID
            }) ?? NSScreen.main ?? NSScreen.screens[0]
            guard let did = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return }
            let targetScreen = screen
            if let img = try? await CaptureService().captureRegion(rect: CGRect(origin: .zero, size: targetScreen.frame.size), displayID: did) {
                let cands = SmartRegionAdvisor.buildCandidates(
                    fullScreenImage: img, screen: targetScreen,
                    window: SmartRegionAdvisor.frontWindowTarget(for: targetScreen),
                    lastArea: Self.savedLastAreaChoice()
                )
                picker.viewModel.applySmartCandidates(cands)
            }
        }
    }

    func closePicker() {
        pickerController?.close()
        pickerController = nil
    }

    func toggleFromHotKey() {
        switch RecordingToggleLogic.action(isRecording: isRecordingActive, isStopping: isStoppingActive) {
        case .stopAndSave:
            stopAndSave()
        case .openPicker:
            presentPicker()
        case .ignore:
            break
        }
    }

    func beginAreaSelection(config: RecordingSessionConfig) {
        closePicker()
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main,
              let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let service = CaptureService()
                let image = try await service.captureRegion(rect: CGRect(origin: .zero, size: screen.frame.size), displayID: displayID)
                let window = RecordingRegionSelectionWindow(screen: screen, backgroundImage: image) { [weak self] rect in
                    Task { @MainActor in
                        guard let self else { return }
                        self.regionSelectionWindow = nil
                        if let rect {
                            self.startRecording(choice: .area(displayID: displayID, localRect: rect), config: config)
                        } else {
                            self.presentPicker()
                        }
                    }
                }
                self.regionSelectionWindow = window
                window.present()
            } catch {
                self.reportError(error)
            }
        }
    }

    @discardableResult
    func startRecording(choice: RecordingChoice, config: RecordingSessionConfig, customOutputDirectory: URL? = nil) -> Bool {
        guard activeSession == nil else {
            // 绝不开第二个录制；录制中触发开始等价于请求停止并保存
            stopAndSave()
            return false
        }
        closePicker()
        let directory = customOutputDirectory ?? RecordingOutputNaming.moviesDirectory()
        do {
            try RecordingOutputNaming.ensureDirectory(directory)
        } catch {
            reportError(error)
            return false
        }
        let outputURL = RecordingOutputNaming.uniqueVideoURL(in: directory)
        let options = RecordingSessionFactory.makeOptions(
            choice: choice, config: config, outputURL: outputURL,
            overwrite: false, allowsPermissionPrompt: true
        )
        let controller = SegmentedRecordingController()
        let vm = RecordingControlViewModel(targetName: choice.displayName)
        let panel = RecordingControlPanelWindow(viewModel: vm)
        panel.positionInitial(on: screenForCapsule(choice))

        let state = ActiveSessionState(controller: controller, viewModel: vm, panel: panel, choice: choice, config: config)
        switch config.autoStopMode {
        case .manual:
            vm.autoStopHintText = ""
        case .duration:
            let secs = max(1, config.autoStopSeconds)
            vm.autoStopHintText = String(format: "定时自动停 · 剩余 %d 秒", Int(ceil(secs)))
        }
        vm.onStopAndSave = { [weak self] in self?.stopAndSave() }
        vm.onCancel = { [weak self] in self?.confirmCancelActiveRecording() }

        rememberAreaIfNeeded(choice)
        var boundary: RecordingBoundaryWindow? = nil
        if RecordingBoundaryWindow.shouldShow(for: choice) {
            boundary = RecordingBoundaryWindow(choice: choice, viewModel: vm)
            state.boundaryWindow = boundary
        }
        activeSession = state
        panel.orderFrontRegardless()
        boundary?.present()

        var keepFrontTick = 0
        state.timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self, weak state] _ in
            Task { @MainActor in
                guard let self, let state, !state.didFinish, !state.isStopping else { return }
                let elapsed = state.controller.elapsed
                state.viewModel.elapsedSeconds = elapsed
                switch state.config.autoStopMode {
                case .manual:
                    break
                case .duration:
                    let target = state.config.autoStopSeconds
                    let remaining = max(0, target - elapsed)
                    state.viewModel.autoStopHintText = String(format: "定时自动停 · 剩余 %d 秒", Int(ceil(remaining)))
                    if target > 0, elapsed >= target {
                        state.autoStopTriggered = true
                        self.stopAndSave()
                        return
                    }
                }
                keepFrontTick += 1
                if keepFrontTick % 4 == 0 {
                    state.panel.orderFrontRegardless()
                }
            }
        }
        state.recordTask = Task { @MainActor [weak self, weak state] in
            guard let self, let state else { return }
            do {
                let descriptor = try await controller.record(options: options)
                self.finishSession(state, result: .success(descriptor))
            } catch {
                self.finishSession(state, result: .failure(error))
            }
        }
        return true
    }

    func stopAndSave() {
        guard let state = activeSession, !state.isStopping else { return }
        state.isStopping = true
        state.viewModel.isStopping = true
        state.viewModel.statusText = state.autoStopTriggered ? "已自动停止，正在合并保存…" : "正在合并并保存…"
        state.timer?.invalidate()
        state.timer = nil
        let controller = state.controller
        Task { @MainActor in await controller.stop() }
    }

    func confirmCancelActiveRecording() {
        guard let state = activeSession, !state.isStopping else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "确认取消本次录制？"
        alert.informativeText = "确认放弃后不会生成成品视频文件，本次已录的临时分段会被清理；点「继续录制」则不受影响。"
        alert.addButton(withTitle: "确认放弃录制")
        alert.addButton(withTitle: "继续录制")
        if alert.runModal() == .alertFirstButtonReturn {
            cancelActiveRecording()
        }
    }

    func cancelActiveRecording() {
        guard let state = activeSession else { return }
        state.cancelRequestedByUser = true
        state.isStopping = true
        state.viewModel.isStopping = true
        state.viewModel.statusText = "正在取消并清理…"
        state.timer?.invalidate()
        state.timer = nil
        let controller = state.controller
        Task { @MainActor in await controller.cancel() }
    }

    private func finishSession(_ state: ActiveSessionState, result: Result<RecordingDescriptor, Error>) {
        guard !state.didFinish else { return }
        state.didFinish = true
        state.timer?.invalidate()
        state.timer = nil
        state.panel.orderOut(nil)
        state.panel.close()
        state.boundaryWindow?.close()
        state.boundaryWindow = nil
        if activeSession === state { activeSession = nil }

        switch result {
        case .success(let descriptor):
            if state.cancelRequestedByUser {
                try? FileManager.default.removeItem(atPath: descriptor.path)
                return
            }
            _ = showCompletionCard(
                for: URL(fileURLWithPath: descriptor.path), descriptor: descriptor,
                isExistingVideo: false, audioMode: state.config.audioMode
            )
            NSSound(named: NSSound.Name("Glass"))?.play()
        case .failure(let error):
            if state.cancelRequestedByUser || isCancelledError(error) {
                return
            }
            if state.isStopping, case RecordingError.noFrames = error {
                return
            }
            if case RecordingError.partialOutput(let details) = error {
                RuntimeErrorLog.record(error)
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "录制未完整合并，部分分段已保留"
                alert.informativeText = "已录制的分段保存在：\n\(details.timelinePath ?? "临时目录")\n\n你可以重试或点「问题反馈」把情况发给作者。"
                alert.addButton(withTitle: "打开所在文件夹")
                alert.addButton(withTitle: "好")
                if alert.runModal() == .alertFirstButtonReturn, let path = details.timelinePath {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
                return
            }
            reportError(error)
        }
    }

    @discardableResult
    func showCompletionCard(
        for videoURL: URL, descriptor: RecordingDescriptor? = nil,
        isExistingVideo: Bool, audioMode: RecordingAudioMode? = nil, activate: Bool = true
    ) -> RecordingCompletionWindowController {
        let vm = RecordingCompletionViewModel(
            videoURL: videoURL, descriptor: descriptor,
            isExistingVideo: isExistingVideo, audioMode: audioMode
        )
        vm.onOpenSettings = { [weak self] in self?.presentTranscriptionSettings() }
        let controller = RecordingCompletionWindowController(viewModel: vm)
        controller.onOpenSettings = { [weak self] in self?.presentTranscriptionSettings() }
        controller.onClose = { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.completionWindows.removeAll { $0 === controller }
        }
        completionWindows.append(controller)
        controller.present(activate: activate)
        return controller
    }

    @discardableResult
    func handleSelectedVideoForTranscript(url: URL, activate: Bool = true) -> RecordingCompletionWindowController {
        showCompletionCard(for: url, descriptor: nil, isExistingVideo: true, audioMode: nil, activate: activate)
    }

    func presentOpenPanelForExistingVideo() {
        let panel = NSOpenPanel()
        panel.title = "已有视频转文字稿"
        panel.message = "选择一个已有的 .mp4 视频，直接打开同一个导出卡片（导出声音 / 导出文字稿），不用重新录。"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "mp4")].compactMap { $0 }
        panel.allowsOtherFileTypes = false
        if panel.runModal() == .OK, let url = panel.url {
            _ = handleSelectedVideoForTranscript(url: url)
        }
    }

    func presentTranscriptionSettings(activate: Bool = true) {
        if let settingsWindow {
            settingsWindow.present()
            return
        }
        let controller = TranscriptionSettingsWindowController()
        controller.onClose = { [weak self] in self?.settingsWindow = nil }
        settingsWindow = controller
        controller.present()
        _ = activate
    }

    func presentFeedback(activate: Bool = true) {
        if let feedbackWindow {
            feedbackWindow.present()
            return
        }
        let controller = FeedbackWindowController()
        controller.onClose = { [weak self] in self?.feedbackWindow = nil }
        feedbackWindow = controller
        controller.present()
        _ = activate
    }

    private static let lastAreaRectKey = "SnapFlowLastRecordingAreaRect"
    private static let lastAreaDisplayKey = "SnapFlowLastRecordingAreaDisplayID"

    private func rememberAreaIfNeeded(_ choice: RecordingChoice) {
        guard choice.kind == .area, let rect = choice.localRect else { return }
        UserDefaults.standard.set(NSStringFromRect(rect), forKey: Self.lastAreaRectKey)
        UserDefaults.standard.set(choice.displayID, forKey: Self.lastAreaDisplayKey)
    }

    static func savedLastAreaChoice() -> RecordingChoice? {
        let ud = UserDefaults.standard
        guard let raw = ud.string(forKey: lastAreaRectKey) else { return nil }
        let rect = NSRectFromString(raw)
        guard rect.width >= 16, rect.height >= 16 else { return nil }
        let savedDID = (ud.object(forKey: lastAreaDisplayKey) as? NSNumber)?.uint32Value ?? 0
        let matched = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32) == savedDID }
            ?? NSScreen.main
        let did = matched?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? savedDID
        return .area(displayID: did, localRect: rect)
    }

    func startLastAreaOrPick(config: RecordingSessionConfig = RecordingSessionConfig()) {
        guard activeSession == nil else {
            activeSession?.panel.orderFrontRegardless()
            return
        }
        if let saved = Self.savedLastAreaChoice() {
            _ = startRecording(choice: saved, config: config)
        } else {
            beginAreaSelection(config: config)
        }
    }

    private func screenForCapsule(_ choice: RecordingChoice) -> NSScreen {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32) == choice.displayID
        } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private func reportError(_ error: Error) {
        RuntimeErrorLog.record(error)
        if let onShowError {
            onShowError(error)
        } else {
            let alert = NSAlert()
            alert.messageText = "录制/转写出问题"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }

    private func isCancelledError(_ error: Error) -> Bool {
        if case RecordingError.cancelled = error { return true }
        if case TranscriptionError.cancelled = error { return true }
        return error is CancellationError
    }
}
