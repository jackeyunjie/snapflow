import AppKit

setvbuf(stdout, nil, _IONBF, 0)

if AgentCLI.handles(CommandLine.arguments) {
    AgentCLI.run(CommandLine.arguments)
}

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
let appDelegate = MainActor.assumeIsolated { AppDelegate() }
application.delegate = appDelegate

if let argumentIndex = CommandLine.arguments.firstIndex(of: "--render-sample") {
    let document = CaptureDocument(image: SampleFactory.makeImage())
    document.style = CanvasStyle(background: .aurora, padding: 64, cornerRadius: 22, shadow: 0.8)
    document.annotations = [
        Annotation(kind: .arrow, start: CGPoint(x: 520, y: 470), end: CGPoint(x: 780, y: 315)),
        Annotation(kind: .rectangle, start: CGPoint(x: 125, y: 110), end: CGPoint(x: 900, y: 155)),
        Annotation(kind: .counter, start: CGPoint(x: 1040, y: 500), end: CGPoint(x: 1040, y: 500), number: 1)
    ]
    let output = CaptureRenderer.render(document: document)
    let fallback = URL(fileURLWithPath: "Artifacts/render-sample.png")
    let destination = CommandLine.arguments.indices.contains(argumentIndex + 1)
        ? URL(fileURLWithPath: CommandLine.arguments[argumentIndex + 1])
        : fallback
    try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let data = CaptureRenderer.pngData(for: output) else {
        fatalError("Could not encode sample")
    }
    try? data.write(to: destination)
    print("Rendered \(destination.path): \(Int(output.size.width))x\(Int(output.size.height)), \(data.count) bytes")
    exit(0)
}

if CommandLine.arguments.contains("--list-windows") {
    Task { @MainActor in
        let service = CaptureService()
        do {
            for window in try await service.listAvailableWindows() {
                print("\(window.windowID)\t\(window.owningApplication?.applicationName ?? "?")\t\(window.title ?? "")\t\(window.frame)")
            }
            exit(0)
        } catch {
            FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!)
            exit(3)
        }
    }
}

if CommandLine.arguments.contains("--ocr-sample") {
    Task { @MainActor in
        do {
            let text = try await OCRService.recognize(image: SampleFactory.makeImage())
            print("OCR result:\n\(text)")
            guard text.contains("SnapFlow"), text.contains("订单号") else {
                fatalError("OCR missing expected Chinese or English text")
            }
            print("OCR sample PASS")
            exit(0)
        } catch {
            FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--project-smoke") {
    do {
        let document = CaptureDocument(image: SampleFactory.makeImage())
        document.style = CanvasStyle(background: .sunset, padding: 40, cornerRadius: 18, shadow: 0.6)
        document.annotations = [
            Annotation(kind: .arrow, start: CGPoint(x: 200, y: 400), end: CGPoint(x: 700, y: 250)),
            Annotation(kind: .pixelate, start: CGPoint(x: 120, y: 95), end: CGPoint(x: 900, y: 150)),
            Annotation(kind: .text, start: CGPoint(x: 450, y: 520), text: "项目回读成功")
        ]
        let projectURL = URL(fileURLWithPath: "Artifacts/project-smoke.snapflow")
        try FileManager.default.createDirectory(at: projectURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ProjectDocument.save(document: document, to: projectURL)
        let reopened = try ProjectDocument.open(from: projectURL)
        guard reopened.annotations.count == 3, reopened.style.padding == 40 else {
            fatalError("Project roundtrip mismatch")
        }
        let output = CaptureRenderer.render(document: reopened)
        guard let data = CaptureRenderer.pngData(for: output) else { fatalError("PNG encoding failed") }
        let outputURL = URL(fileURLWithPath: "Artifacts/project-smoke.png")
        try data.write(to: outputURL)
        print("Project roundtrip PASS: \(reopened.annotations.count) annotations; output \(Int(output.size.width))x\(Int(output.size.height))")
        exit(0)
    } catch {
        FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!)
        exit(2)
    }
}

if CommandLine.arguments.contains("--safety-smoke") {
    do {
        let store = CaptureStore(directory: URL(fileURLWithPath: "Artifacts/safety-smoke"))
        let item = try store.save(image: SampleFactory.makeImage(), source: .sample)
        try store.saveAs(item, to: item.url)
        guard store.image(for: item) != nil else {
            FileHandle.standardError.write("Same-path save destroyed source\n".data(using: .utf8)!)
            exit(1)
        }
        print("Same-path save PASS")

        let malformed = CaptureDocument(image: SampleFactory.makeImage())
        malformed.style.padding = Double.greatestFiniteMagnitude
        let malformedURL = URL(fileURLWithPath: "Artifacts/safety-smoke/invalid.snapflow")
        try ProjectDocument.save(document: malformed, to: malformedURL)
        do {
            _ = try ProjectDocument.open(from: malformedURL)
            FileHandle.standardError.write("Malformed project was accepted\n".data(using: .utf8)!)
            exit(1)
        } catch {
            print("Malformed project rejection PASS")
        }
        print("Safety smoke PASS")
        exit(0)
    } catch {
        FileHandle.standardError.write("Safety smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(2)
    }
}

if CommandLine.arguments.contains("--keyboard-smoke") {
    let document = CaptureDocument(image: SampleFactory.makeImage())
    document.annotations = [Annotation(kind: .arrow, start: CGPoint(x: 100, y: 100), end: CGPoint(x: 200, y: 150))]
    document.selectedAnnotationID = document.annotations[0].id
    let canvas = AnnotationCanvas(document: document)
    canvas.tool = .select
    canvas.frame = NSRect(x: 0, y: 0, width: 1280, height: 800)
    let window = NSWindow(contentRect: canvas.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = canvas
    window.makeFirstResponder(canvas)
    for (keyCode, expected) in [(UInt16(124), CGPoint(x: 110, y: 100)), (123, CGPoint(x: 100, y: 100)), (126, CGPoint(x: 100, y: 110)), (125, CGPoint(x: 100, y: 100))] {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.shift], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: keyCode) else {
            fatalError("Could not create keyboard event")
        }
        window.sendEvent(event)
        guard document.annotations[0].start == expected else {
            fatalError("Keyboard direction mismatch for keyCode \(keyCode): \(document.annotations[0].start)")
        }
    }
    canvas.display()
    guard let summary = canvas.accessibilityValue() as? String, summary.contains("已选箭头") else {
        fatalError("Selected annotation summary is unavailable")
    }
    window.close()
    print("Keyboard smoke PASS: left/right/up/down, Shift acceleration, selected summary")
    exit(0)
}

var diagnosticCaptureService: CaptureService?
if let modeIndex = CommandLine.arguments.firstIndex(where: { $0.hasPrefix("--capture-") }) {
    let mode = CommandLine.arguments[modeIndex]
    let destinationIndex = modeIndex + (mode == "--capture-window-id" ? 2 : 1)
    let destination = CommandLine.arguments.indices.contains(destinationIndex)
        ? URL(fileURLWithPath: CommandLine.arguments[destinationIndex])
        : URL(fileURLWithPath: "Artifacts/capture.png")
    Task { @MainActor in
        let captureService = CaptureService()
        diagnosticCaptureService = captureService
        captureService.onCapture = { result in
            guard let data = CaptureRenderer.pngData(for: result.image) else {
                FileHandle.standardError.write("Could not encode capture\n".data(using: .utf8)!)
                exit(2)
            }
            try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            do {
                try data.write(to: destination)
                print("Captured \(result.source.rawValue) to \(destination.path): \(Int(result.image.size.width))x\(Int(result.image.size.height))")
                exit(0)
            } catch {
                FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!)
                exit(2)
            }
        }
        captureService.onFailure = { error in
            FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!)
            exit(3)
        }
        captureService.onCancel = {
            print("Capture cancelled")
            exit(4)
        }
        switch mode {
        case "--capture-area": captureService.captureArea()
        case "--capture-window": captureService.captureWindow()
        case "--capture-window-id":
            captureService.captureWindow(id: UInt32(CommandLine.arguments[modeIndex + 1]) ?? 0)
        default: captureService.captureFullscreen()
        }
    }
}

var diagnosticQuickAccess: QuickAccessController?
var diagnosticPin: PinWindowController?
var diagnosticHistory: HistoryWindowController?
var diagnosticEditor: EditorWindowController?
if CommandLine.arguments.contains("--editor-sample") {
    Task { @MainActor in
        do {
            let item = try CaptureStore.shared.save(image: SampleFactory.makeImage(), source: .sample)
            diagnosticEditor = try EditorWindowController(item: item)
            diagnosticEditor?.present()
        } catch {
            FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
} else if CommandLine.arguments.contains("--quick-access-sample") {
    Task { @MainActor in
        do {
            let item = try CaptureStore.shared.save(image: SampleFactory.makeImage(), source: .sample)
            let controller = QuickAccessController()
            controller.onEdit = { selected in
                diagnosticEditor = try? EditorWindowController(item: selected)
                diagnosticEditor?.present()
            }
            controller.onPin = { pinned in
                let pin = PinWindowController(item: pinned)
                diagnosticPin = pin
                pin.present()
            }
            controller.show(item: item)
            diagnosticQuickAccess = controller
            print("Quick Access sample: \(item.id)")
        } catch {
            FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
} else if CommandLine.arguments.contains("--history-sample") {
    Task { @MainActor in
        do {
            _ = try CaptureStore.shared.save(image: SampleFactory.makeImage(), source: .sample)
            let history = HistoryWindowController()
            history.onEdit = { selected in
                diagnosticEditor = try? EditorWindowController(item: selected)
                diagnosticEditor?.present()
            }
            history.onPin = { pinned in
                diagnosticPin = PinWindowController(item: pinned)
                diagnosticPin?.present()
            }
            history.onSample = {
                let controller = QuickAccessController()
                controller.show(item: CaptureStore.shared.list()[0])
                diagnosticQuickAccess = controller
            }
            history.present()
            diagnosticHistory = history
        } catch {
            FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

application.run()
