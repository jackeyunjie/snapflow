import AppKit
import Carbon
import Foundation

private final class RectResultsBox {
    var values: [CGRect?] = []
}

@MainActor
enum RecordingUISmoke {
    static func run(appDelegate: AppDelegate, screenshotDir: String?) async throws {
        // A. Pure models, recommendation, restore, search
        guard RecordingAudioLabels.orderedModes == [.system, .microphone, .mix, .none],
              RecordingAudioLabels.orderedModes.map(RecordingAudioLabels.title) == ["系统声音", "麦克风", "系统+麦克风", "静音"] else {
            throw CaptureError.captureFailed("声音模式顺序或文案不符")
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard RecordingPickerFilter.recommend(from: [
            CaptureWindowCandidate(windowID: 900, processID: ownPID, appName: "瞬图", title: "自身窗口", bundleID: nil, cgFrame: CGRect(x: 0, y: 0, width: 800, height: 600), isOnScreen: true)
        ], frontmostPID: ownPID) == nil else {
            throw CaptureError.captureFailed("推荐未排除 SnapFlow 自身窗口")
        }

        let vm = RecordingPickerViewModel()
        vm.applyScreenList()
        guard !vm.screens.isEmpty, vm.audioMode == .system, vm.sizeCap == .original, vm.showsCursor else {
            throw CaptureError.captureFailed("选择面板默认参数不符（应默认系统声音/原始尺寸/显示鼠标）")
        }
        let memo = CaptureWindowCandidate(windowID: 101, processID: 4242, appName: "备忘录", title: "采访记录-向阳", bundleID: "com.apple.Notes", cgFrame: CGRect(x: 80, y: 80, width: 860, height: 620), isOnScreen: true)
        let wechat = CaptureWindowCandidate(windowID: 202, processID: 777, appName: "微信", title: "微信", bundleID: "com.tencent.xinWeChat", cgFrame: CGRect(x: 200, y: 120, width: 1000, height: 720), isOnScreen: true)
        let safari = CaptureWindowCandidate(windowID: 303, processID: 888, appName: "Safari浏览器", title: "项目排期表", bundleID: "com.apple.Safari", cgFrame: CGRect(x: 320, y: 90, width: 1120, height: 760), isOnScreen: true)
        let stubs = [memo, wechat, safari]
        vm.applyCandidates(stubs, frontmostPIDHint: 4242)
        guard vm.recommendedChoice?.windowID == memo.windowID, vm.selectedChoice?.windowID == memo.windowID else {
            throw CaptureError.captureFailed("默认推荐未选中当前前台 App 主窗口")
        }
        vm.selectedChoice = WindowCardModel(
            id: wechat.windowID, candidate: wechat,
            choice: .window(windowID: wechat.windowID, displayID: vm.recommendedChoice?.displayID ?? 1, title: wechat.title, appName: wechat.appName, pointSize: wechat.cgFrame.size),
            displayTitle: wechat.title, appName: wechat.appName, sizeText: "1000 × 720", thumbnail: nil
        ).choice
        vm.restoreRecommendation()
        guard vm.selectedChoice?.windowID == memo.windowID else {
            throw CaptureError.captureFailed("「恢复推荐」按钮逻辑未恢复推荐项")
        }
        vm.searchText = "微信"
        guard vm.filteredWindows.count == 1, vm.filteredWindows[0].appName == "微信" else {
            throw CaptureError.captureFailed("搜索按 App 名过滤失败")
        }
        vm.searchText = "项目排期"
        guard vm.filteredWindows.count == 1, vm.filteredWindows[0].id == safari.windowID else {
            throw CaptureError.captureFailed("搜索按窗口标题过滤失败")
        }
        vm.searchText = ""
        guard vm.filteredWindows.count == 3 else { throw CaptureError.captureFailed("清空搜索后窗口未恢复") }

        // Size cap math (aspect ratio & even dims)
        let s4k = RecordingSizeCap.p1080.outputPixelSize(for: CGSize(width: 3840, height: 2160))
        let s720 = RecordingSizeCap.p720.outputPixelSize(for: CGSize(width: 3840, height: 2160))
        let portrait = RecordingSizeCap.p720.outputPixelSize(for: CGSize(width: 1080, height: 1920))
        let oddRatio = RecordingSizeCap.p1080.outputPixelSize(for: CGSize(width: 3024, height: 1964))
        guard s4k == CGSize(width: 1920, height: 1080), s720 == CGSize(width: 1280, height: 720),
              portrait == CGSize(width: 720, height: 1280),
              Int(oddRatio.width) % 2 == 0, Int(oddRatio.height) % 2 == 0,
              abs(oddRatio.width / oddRatio.height - 3024.0 / 1964.0) < 0.01 else {
            throw CaptureError.captureFailed("录制大小等比缩放计算错误：\(s4k), \(s720), \(portrait), \(oddRatio)")
        }

        // Factory options (GUI unlimited manual stop, 300s segment, 24h safety cap)
        let sampleChoice = RecordingChoice.window(windowID: 101, displayID: 1, title: "采访记录-向阳", appName: "备忘录", pointSize: CGSize(width: 860, height: 620))
        let factoryOptions = RecordingSessionFactory.makeOptions(
            choice: sampleChoice, config: vm.currentConfig,
            outputURL: URL(fileURLWithPath: "/tmp/factory-sample.mp4")
        )
        guard factoryOptions.totalDurationSeconds == 86_400,
              factoryOptions.segmentDurationLimitSeconds == 300,
              factoryOptions.manualStopPublishesOutput,
              !factoryOptions.writeTimelineSidecar,
              !factoryOptions.verifyFullDecode,
              !factoryOptions.legacyDisplayPointSize,
              factoryOptions.captureTarget == .window(windowID: 101) else {
            throw CaptureError.captureFailed("GUI 录制工厂参数不符（应为手动停止发布、300s 分段、24h 内部安全上限）")
        }
        print("PASS UI-1 Picker model: defaults, recommend/restore, search by app/title, size cap aspect math, factory options")

        // B. Real picker window controller offscreen: no duration popup with 120秒/1分钟
        let pickerController = RecordingPickerWindowController(frontmostPIDHint: 4242)
        pickerController.viewModel.applyScreenList()
        pickerController.viewModel.applyCandidates(stubs, frontmostPIDHint: 4242)
        pickerController.viewModel.searchText = "微信"
        pickerController.window?.layoutIfNeeded()
        pickerController.window?.contentView?.layoutSubtreeIfNeeded()
        let pickerPopups = collectPopUpButtons(in: pickerController.window?.contentView)
        let durationPopupLabels = pickerPopups.flatMap { popup -> [String] in
            popup.itemTitles.filter { $0.contains("120 秒") || $0.contains("1 分钟") || $0.contains("2 分钟") }
        }
        guard durationPopupLabels.isEmpty else {
            throw CaptureError.captureFailed("新选择面板仍含旧分钟时长下拉项：\(durationPopupLabels)")
        }
        pickerController.viewModel.searchText = ""
        pickerController.window?.contentView?.layoutSubtreeIfNeeded()

        // C. Output naming and directory
        let tempDir = URL(fileURLWithPath: "/tmp/SnapFlow-ui-naming-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        guard RecordingOutputNaming.saveDirectoryDescription == "~/Movies/SnapFlow/",
              RecordingOutputNaming.moviesDirectory().path.hasSuffix("Movies/SnapFlow") else {
            throw CaptureError.captureFailed("默认保存目录说明不符")
        }
        let fixedDate = Date(timeIntervalSince1970: 1_800_000_000)
        let v1 = RecordingOutputNaming.uniqueVideoURL(in: tempDir, date: fixedDate)
        guard v1.lastPathComponent.hasPrefix("屏幕录制-"), v1.lastPathComponent.hasSuffix(".mp4") else {
            throw CaptureError.captureFailed("录制文件名格式错误：\(v1.lastPathComponent)")
        }
        FileManager.default.createFile(atPath: v1.path, contents: Data())
        let v2 = RecordingOutputNaming.uniqueVideoURL(in: tempDir, date: fixedDate)
        guard v2.lastPathComponent.hasSuffix("-2.mp4"), v2.lastPathComponent.hasPrefix("屏幕录制-") else {
            throw CaptureError.captureFailed("重名 -2 递增命名失败：\(v2.lastPathComponent)")
        }

        // D. Region selection: mouseUp does NOT trigger recording; Enter / confirm button does
        guard let mainScreen = NSScreen.main else { throw CaptureError.displayUnavailable }
        let bgImage = NSImage(size: mainScreen.frame.size)
        let r1 = RectResultsBox()
        let w1 = RecordingRegionSelectionWindow(screen: mainScreen, backgroundImage: bgImage) { r1.values.append($0) }
        guard let view1 = w1.selectionViewForTesting as? RecordingRegionSelectionView else {
            throw CaptureError.captureFailed("区域选择视图类型异常")
        }
        dragRegion(in: view1, window: w1, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 700, y: 500))
        guard r1.values.isEmpty else {
            throw CaptureError.captureFailed("松手后偷跑触发了开录回调！")
        }
        guard let confirmRect = view1.confirmButtonRectForTesting() else {
            throw CaptureError.captureFailed("区域选择确认按钮未出现")
        }
        clickPoint(in: view1, window: w1, point: CGPoint(x: confirmRect.midX, y: confirmRect.midY))
        guard r1.values.count == 1, let r = r1.values[0] ?? nil,
              abs(r.minX - 100) < 1.5, abs(r.minY - 100) < 1.5, abs(r.width - 600) < 1.5, abs(r.height - 400) < 1.5 else {
            throw CaptureError.captureFailed("点击「确认开始录制」回调区域错误：\(r1.values)")
        }

        let r2 = RectResultsBox()
        let w2 = RecordingRegionSelectionWindow(screen: mainScreen, backgroundImage: bgImage) { r2.values.append($0) }
        let view2 = w2.selectionViewForTesting
        dragRegion(in: view2, window: w2, from: CGPoint(x: 120, y: 140), to: CGPoint(x: 620, y: 480))
        guard r2.values.isEmpty else { throw CaptureError.captureFailed("第二次拖拽松手偷跑") }
        sendKey(36, to: view2, window: w2)
        guard r2.values.count == 1, let rr = r2.values[0] ?? nil, rr.width > 400 else {
            throw CaptureError.captureFailed("Enter 确认选区未生效")
        }

        let r3 = RectResultsBox()
        let w3 = RecordingRegionSelectionWindow(screen: mainScreen, backgroundImage: bgImage) { r3.values.append($0) }
        let view3 = w3.selectionViewForTesting
        dragRegion(in: view3, window: w3, from: CGPoint(x: 120, y: 140), to: CGPoint(x: 620, y: 480))
        sendKey(53, to: view3, window: w3)
        guard r3.values.count == 1, (r3.values[0] ?? nil) == nil else {
            throw CaptureError.captureFailed("Esc 取消选区未返回 nil")
        }
        print("PASS UI-2 Picker has 0 minute-duration popups; naming -2 suffix; region selection mouseUp stays put, confirm/Enter starts, Esc cancels")

        // E. Control capsule non-activating floating panel & HH:mm:ss & toggle logic
        let controlVM = RecordingControlViewModel(targetName: "备忘录 · 采访记录-向阳")
        controlVM.elapsedSeconds = 3661
        guard controlVM.timeText == "01:01:01" else { throw CaptureError.captureFailed("控制舱 HH:mm:ss 计时错误：\(controlVM.timeText)") }
        controlVM.elapsedSeconds = 65
        guard controlVM.timeText == "00:01:05" else { throw CaptureError.captureFailed("控制舱计时 65s 错误") }
        let capsule = RecordingControlPanelWindow(viewModel: controlVM)
        guard !capsule.canBecomeKey, !capsule.canBecomeMain,
              capsule.level == .statusBar,
              capsule.collectionBehavior.contains(.canJoinAllSpaces),
              !capsule.hidesOnDeactivate,
              capsule.styleMask.contains(.nonactivatingPanel),
              !capsule.styleMask.contains(.titled) else {
            throw CaptureError.captureFailed("录制控制舱非激活/全 Space/悬浮层级属性不符")
        }
        var stopClicks = 0
        controlVM.onStopAndSave = { stopClicks += 1 }
        controlVM.onStopAndSave()
        guard stopClicks == 1 else { throw CaptureError.captureFailed("停止并保存按钮回调未触发") }
        guard RecordingToggleLogic.action(isRecording: true, isStopping: false) == .stopAndSave,
              RecordingToggleLogic.action(isRecording: false, isStopping: false) == .openPicker,
              RecordingToggleLogic.action(isRecording: true, isStopping: true) == .ignore else {
            throw CaptureError.captureFailed("热键 toggle 状态机逻辑错误")
        }
        let hk = HotKeyService()
        let hotKeyOK = hk.register(id: 6, keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(controlKey | optionKey)) {}
        hk.invalidate()
        guard hotKeyOK else { throw CaptureError.captureFailed("⌃⌥R 全局热键注册失败（可能被占用）") }
        print("PASS UI-3 Dark non-activating all-Spaces control capsule, HH:mm:ss clock, hotkey toggle rules & ⌃⌥R Carbon registration")

        // F. Completion card, copy video file, export M4A, cancel confirmation 0 network, confirm runs, existing video same card
        let fixtureMP4 = tempDir.appendingPathComponent("已录样片.mp4")
        try await TranscriptionDiagnostics.writeSineMP4(to: fixtureMP4, seconds: 3, toneSeconds: 3)
        let server = try await TranscriptionDiagnostics.startMockServer(tempRoot: tempDir.appendingPathComponent("mock", isDirectory: true))
        defer {
            server.process.terminate()
            if server.process.isRunning { server.process.waitUntilExit() }
        }
        let endpoint = URL(string: "http://127.0.0.1:\(server.port)/v1/tools/asr")!
        let testKey = "sk-uismokekey1234567890abcdef"

        let pb = NSPasteboard.general
        let savedPasteboard = pb.string(forType: .string)
        defer {
            pb.clearContents()
            if let savedPasteboard { pb.setString(savedPasteboard, forType: .string) }
        }

        let cardVM = RecordingCompletionViewModel(videoURL: fixtureMP4, descriptor: nil, isExistingVideo: false, audioMode: .system)
        await cardVM.loadMetadata()
        guard cardVM.audioLabel.contains("含声音"), cardVM.audioIntegrityText.contains("正常"),
              cardVM.resolutionText != "—" else {
            throw CaptureError.captureFailed("保存卡片信息读取不符：\(cardVM.audioLabel), \(cardVM.audioIntegrityText)")
        }
        pb.clearContents()
        pb.setString("KEEP-ME", forType: .string)
        guard cardVM.copyFileToPasteboard() else { throw CaptureError.captureFailed("复制视频文件返回 false") }
        let copiedURLs = pb.readObjects(forClasses: [NSURL.self], options: nil) ?? []
        guard let copiedURL = copiedURLs.first as? URL, copiedURL.standardizedFileURL.path == fixtureMP4.standardizedFileURL.path else {
            throw CaptureError.captureFailed("复制视频文件后剪贴板未包含文件 URL")
        }

        let m4a = try await cardVM.exportAudio()
        guard m4a.pathExtension == "m4a", FileManager.default.fileExists(atPath: m4a.path) else {
            throw CaptureError.captureFailed("保存卡片导出声音未生成 M4A")
        }

        cardVM.testAPIKeyOverride = testKey
        cardVM.testEndpointOverride = endpoint
        cardVM.testWorkDirectoryOverride = tempDir.appendingPathComponent("card-transcribe-work", isDirectory: true)
        let countBeforeCard = try await server.totalCount()
        let summary = await cardVM.requestExportTranscript(presentModal: false)
        guard summary != nil, cardVM.isConfirmationPending, cardVM.pendingConfirmationSummary?.segmentCount == 1 else {
            throw CaptureError.captureFailed("导出文字稿确认门禁未进入待确认状态")
        }
        // User clicks 取消
        cardVM.cancelTranscriptConfirmation()
        let countAfterCancel = try await server.totalCount()
        guard countAfterCancel == countBeforeCard, !cardVM.isConfirmationPending else {
            throw CaptureError.captureFailed("确认弹窗点取消后产生了网络请求！")
        }

        // Stray confirm without pending state also sends nothing
        await cardVM.confirmTranscriptUpload()
        guard try await server.totalCount() == countBeforeCard else {
            throw CaptureError.captureFailed("未确认状态下调用确认仍发起了请求")
        }

        // Confirm button -> runs real transcription through mock and writes .txt next to video
        _ = await cardVM.requestExportTranscript(presentModal: false)
        await cardVM.confirmTranscriptUpload()
        guard let outTxt = cardVM.transcriptOutputURL,
              FileManager.default.fileExists(atPath: outTxt.path),
              outTxt.deletingLastPathComponent().path == fixtureMP4.deletingLastPathComponent().path,
              outTxt.lastPathComponent.hasSuffix("-文字稿.txt"),
              !cardVM.hasFailedSegments else {
            throw CaptureError.captureFailed("确认上传并转写后未在视频同目录生成文字稿：\(cardVM.transcriptStatus)")
        }
        let txtString = try String(contentsOf: outTxt, encoding: .utf8)
        guard txtString.contains("segment-00000.wav") else {
            throw CaptureError.captureFailed("文字稿内容不符合预期：\(txtString)")
        }
        cardVM.copyTranscriptText()
        guard pb.string(forType: .string) == txtString else {
            throw CaptureError.captureFailed("「复制文字」按钮未写入文字稿文本")
        }
        print("PASS UI-4 Completion card: file URL copy, local M4A export, confirm-cancel 0 network, confirm upload writes .txt, copy text")

        // Existing video opens SAME card via coordinator and works
        let coordinator = appDelegate.diagnosticCoordinatorForSmoke()
        let cardController = coordinator.handleSelectedVideoForTranscript(url: fixtureMP4, activate: false)
        cardController.viewModel.testAPIKeyOverride = testKey
        cardController.viewModel.testEndpointOverride = endpoint
        cardController.viewModel.testWorkDirectoryOverride = tempDir.appendingPathComponent("existing-transcribe-work", isDirectory: true)
        let beforeExisting = try await server.totalCount()
        _ = await cardController.viewModel.requestExportTranscript(presentModal: false)
        cardController.viewModel.cancelTranscriptConfirmation()
        let afterExistingCancel = try await server.totalCount()
        guard cardController.viewModel.videoURL == fixtureMP4,
              cardController.viewModel.isExistingVideo,
              cardController.window?.title == "录制视频 · 导出与文字稿",
              afterExistingCancel == beforeExisting else {
            throw CaptureError.captureFailed("已有视频转文字稿未复用同一卡片或取消产生网络请求")
        }
        // Also allow export audio from existing video card
        let m4aExisting = try await cardController.viewModel.exportAudio()
        guard FileManager.default.fileExists(atPath: m4aExisting.path), m4aExisting != m4a else {
            throw CaptureError.captureFailed("已有视频卡片导出 M4A 失败或未防覆盖")
        }
        cardController.close()

        // Menu wiring on AppDelegate
        let menuTitles = appDelegate.diagnosticMenuTitles()
        for expected in ["录制视频", "高级录制参数（GIF / 帧率）", "已有视频转文字稿", "语音转写设置", "问题反馈"] {
            guard menuTitles.contains(where: { $0.hasPrefix(expected) }) else {
                throw CaptureError.captureFailed("菜单缺少入口：\(expected)，当前菜单：\(menuTitles)")
            }
        }

        // G. Optional visual screenshots via screencapture -l (non-activating, window backing store capture)
        if let screenshotDir {
            try? FileManager.default.createDirectory(atPath: screenshotDir, withIntermediateDirectories: true)
            let cardShotVM = RecordingCompletionViewModel(videoURL: fixtureMP4, descriptor: nil, isExistingVideo: false, audioMode: .system)
            await cardShotVM.loadMetadata()
            cardShotVM.transcriptStatus = "转写完成！1/1 段成功，文字稿已保存到视频同目录。"
            let cardShotController = RecordingCompletionWindowController(viewModel: cardShotVM)
            cardShotController.window?.center()
            cardShotController.window?.orderBack(nil)
            cardShotController.window?.contentView?.layoutSubtreeIfNeeded()

            let feedbackShot = FeedbackWindowController(userNote: "微信里按 Cmd+V 粘贴即可")
            feedbackShot.noteField.stringValue = "单窗口录 60 秒测试，反馈预览脱敏 sk-1234567890abcdef"
            feedbackShot.noteChanged()
            feedbackShot.window?.center()
            feedbackShot.window?.orderBack(nil)
            feedbackShot.window?.contentView?.layoutSubtreeIfNeeded()

            pickerController.window?.center()
            pickerController.window?.orderBack(nil)

            try? await Task.sleep(nanoseconds: 600_000_000)
            let shots: [(String, NSWindow?)] = [
                ("recording-picker.png", pickerController.window),
                ("recording-control-capsule.png", capsule),
                ("recording-completion-card.png", cardShotController.window),
                ("feedback-window.png", feedbackShot.window)
            ]
            // Show capsule offscreen-ish via orderBack for backing store capture
            capsule.orderBack(nil)
            try? await Task.sleep(nanoseconds: 300_000_000)
            for (name, win) in shots {
                guard let win, win.windowNumber > 0 else { continue }
                let out = URL(fileURLWithPath: screenshotDir).appendingPathComponent(name)
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-x", "-o", "-l", String(win.windowNumber), out.path]
                try? p.run()
                p.waitUntilExit()
                print("SCREENSHOT_FILE=\(out.path) exists=\(FileManager.default.fileExists(atPath: out.path))")
            }
            cardShotController.close()
            feedbackShot.close()
            capsule.orderOut(nil)
            capsule.close()
        } else {
            capsule.close()
        }
        pickerController.close()

        print("Recording UI smoke ALL PASS: no duration popups, defaults/recommend/search/sizeCap, naming, region confirm gate, nonactivating all-Spaces capsule, hotkey rules & registration, completion card M4A/copy/confirm-gate/transcribe, existing-video same card, menu items")
    }

    private static func collectPopUpButtons(in view: NSView?) -> [NSPopUpButton] {
        guard let view else { return [] }
        var out: [NSPopUpButton] = []
        if let popup = view as? NSPopUpButton { out.append(popup) }
        for sub in view.subviews { out.append(contentsOf: collectPopUpButtons(in: sub)) }
        return out
    }

    private static func mouseEvent(_ type: NSEvent.EventType, visualPoint: CGPoint, view: NSView, window: NSWindow) -> NSEvent {
        let winPoint = NSPoint(x: visualPoint.x, y: view.bounds.height - visualPoint.y)
        return NSEvent.mouseEvent(
            with: type, location: winPoint, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1.0
        )!
    }

    private static func dragRegion(in view: NSView, window: NSWindow, from a: CGPoint, to b: CGPoint) {
        view.mouseDown(with: mouseEvent(.leftMouseDown, visualPoint: a, view: view, window: window))
        view.mouseDragged(with: mouseEvent(.leftMouseDragged, visualPoint: b, view: view, window: window))
        view.mouseUp(with: mouseEvent(.leftMouseUp, visualPoint: b, view: view, window: window))
    }

    private static func clickPoint(in view: NSView, window: NSWindow, point: CGPoint) {
        view.mouseDown(with: mouseEvent(.leftMouseDown, visualPoint: point, view: view, window: window))
        view.mouseUp(with: mouseEvent(.leftMouseUp, visualPoint: point, view: view, window: window))
    }

    private static func sendKey(_ code: UInt16, to view: NSView, window: NSWindow) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code
        )!
        view.keyDown(with: event)
    }
}
