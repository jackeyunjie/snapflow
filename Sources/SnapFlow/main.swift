import AppKit
import AVFoundation

setvbuf(stdout, nil, _IONBF, 0)

if AgentCLI.handles(CommandLine.arguments) {
    AgentCLI.run(CommandLine.arguments)
}

let application = NSApplication.shared
let launchArgs = CommandLine.arguments.dropFirst()
let interactiveCaptureDiagnostic = launchArgs.contains("--capture-area") || launchArgs.contains("--capture-window")
let isDiagnosticLaunch = !interactiveCaptureDiagnostic && launchArgs.contains { $0.hasPrefix("--") && $0 != "--welcome" }
application.setActivationPolicy(isDiagnosticLaunch ? .accessory : .regular)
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

if CommandLine.arguments.contains("--ocr-small-smoke") {
    func makeProbe(text: String, width: Int, height: Int, fontSize: Double) -> NSImage {
        CaptureRenderer.makeBitmap(width: width, height: height) {
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: width, height: height).fill()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
                .foregroundColor: NSColor.black
            ]
            NSAttributedString(string: text, attributes: attributes).draw(at: CGPoint(x: 6, y: 5))
        }
    }
    Task { @MainActor in
        do {
            let normal = try await OCRService.recognizeDetailed(image: makeProbe(text: "向阳乔木", width: 160, height: 36, fontSize: 16))
            let small = try await OCRService.recognizeDetailed(image: makeProbe(text: "陈小群", width: 140, height: 28, fontSize: 12))
            guard normal.text == "向阳乔木", small.text == "陈小群",
                  normal.originalWidth == 160, small.originalHeight == 28,
                  small.attempts.count >= 2 else {
                fatalError("Small OCR regression: \(normal) / \(small)")
            }
            do {
                _ = try await OCRService.recognizeDetailed(image: makeProbe(text: "", width: 120, height: 30, fontSize: 12))
                fatalError("Blank image produced OCR text")
            } catch OCRError.noText(let width, let height, let attempts) {
                guard width == 120, height == 30, !attempts.isEmpty else {
                    fatalError("OCR failure diagnostics missing")
                }
                print("Blank OCR rejection PASS")
            }
            print("Small OCR smoke PASS: \(small.selectedStrategy), \(small.attempts.count) attempts")
            exit(0)
        } catch {
            FileHandle.standardError.write("Small OCR smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--text-smoke") {
    do {
        let text = "微信用户名需要完整显示，支持多行文字和自动换行。"
        let narrow = Annotation(
            kind: .text, start: .zero, text: text, fontSize: 28,
            textWidth: 90, fontName: "Serif", isBold: false
        )
        var wide = narrow
        wide.textWidth = 420
        guard TextLayout.bounds(for: narrow).height > TextLayout.bounds(for: wide).height else {
            fatalError("Text width did not change wrapping")
        }
        let orderingProbe = Annotation(
            kind: .text, start: CGPoint(x: 30, y: 30), text: "W\n.",
            fontSize: 60, textWidth: 240, fontName: "Monospaced", isBold: false
        )
        let orderingImage = CaptureRenderer.makeBitmap(width: 320, height: 240) {
            TextLayout.draw(orderingProbe, color: .red)
        }
        guard let orderingCG = orderingImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            fatalError("Text ordering image missing")
        }
        let orderingURL = URL(fileURLWithPath: "Artifacts/text-ordering.png")
        try FileManager.default.createDirectory(at: orderingURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try CaptureRenderer.pngData(for: orderingImage)?.write(to: orderingURL)
        let pixels = NSBitmapImageRep(cgImage: orderingCG)
        var upperInk = 0
        var lowerInk = 0
        for y in 0..<240 {
            for x in 0..<320 {
                guard let color = pixels.colorAt(x: x, y: y),
                      color.alphaComponent > 0.5, color.redComponent > 0.5 else { continue }
                if y < 120 { upperInk += 1 } else { lowerInk += 1 }
            }
        }
        guard upperInk > lowerInk * 2 else {
            fatalError("Text lines draw in reverse order: upper \(upperInk), lower \(lowerInk)")
        }
        let legacy = Annotation(kind: .text, start: .zero, text: "legacy")
        let legacyData = try JSONEncoder().encode(legacy)
        let legacyObject = try JSONSerialization.jsonObject(with: legacyData) as? [String: Any]
        guard legacyObject?["textWidth"] == nil,
              let decodedLegacy = try? JSONDecoder().decode(Annotation.self, from: legacyData),
              decodedLegacy.textWidth == nil, decodedLegacy.fontName == nil, decodedLegacy.isBold == nil else {
            fatalError("Legacy text compatibility failed")
        }
        let document = CaptureDocument(image: SampleFactory.makeImage())
        document.annotations = [narrow]
        guard let data = CaptureRenderer.pngData(for: CaptureRenderer.render(document: document)), !data.isEmpty else {
            fatalError("Text rendering failed")
        }
        let url = URL(fileURLWithPath: "Artifacts/text-smoke.snapflow")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ProjectDocument.save(document: document, to: url)
        let reopened = try ProjectDocument.open(from: url)
        guard reopened.annotations[0].textWidth == 90,
              reopened.annotations[0].fontName == "Serif",
              reopened.annotations[0].isBold == false else {
            fatalError("Text style project roundtrip failed")
        }
        print("Text smoke PASS: multiline wrapping, legacy decode, style project roundtrip")
        exit(0)
    } catch {
        FileHandle.standardError.write("Text smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(2)
    }
}

if CommandLine.arguments.contains("--gif-smoke") {
    do {
        let frames = (0..<6).map { index in
            GIFFrame(image: CaptureRenderer.makeBitmap(width: 96, height: 64) {
                NSColor(calibratedRed: Double(index) / 6, green: 0.3, blue: 0.8, alpha: 1).setFill()
                NSRect(x: 0, y: 0, width: 96, height: 64).fill()
            }, duration: 0.1)
        }
        let output = URL(fileURLWithPath: "Artifacts/gif-smoke.gif")
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: output)
        try GIFEncoder.encode(frames: frames, to: output, loopCount: 0)
        guard let source = CGImageSourceCreateWithURL(output as CFURL, nil),
              CGImageSourceGetCount(source) == 6,
              let first = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              first[kCGImagePropertyPixelWidth] as? Int == 96,
              first[kCGImagePropertyPixelHeight] as? Int == 64,
              let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any],
              let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any],
              gif[kCGImagePropertyGIFLoopCount] as? Int == 0 else {
            fatalError("GIF frame count, dimensions or loop mismatch")
        }
        guard (try? GIFEncoder.encode(frames: [], to: output)) == nil,
              (try? GIFEncoder.encode(frames: [GIFFrame(image: frames[0].image, duration: 0)], to: output, overwrite: true)) == nil,
              (try? GIFEncoder.encode(frames: [frames[0], GIFFrame(image: CaptureRenderer.makeBitmap(width: 32, height: 64) {}, duration: 0.1)], to: output, overwrite: true)) == nil else {
            fatalError("GIF accepted empty frames, zero delay or inconsistent sizes")
        }
        guard CGImageSourceGetCount(source) == 6 else { fatalError("Failed GIF encoding damaged the old output") }
        try GIFEncoder.encode(frames: Array(frames.prefix(2)), to: output, overwrite: true)
        guard let overwritten = CGImageSourceCreateWithURL(output as CFURL, nil),
              CGImageSourceGetCount(overwritten) == 2 else {
            fatalError("Authorized GIF overwrite did not replace the output")
        }
        print("GIF smoke PASS: 6 frames, 96x64, loop 0, invalid inputs preserved old file, 2-frame overwrite")
        exit(0)
    } catch {
        FileHandle.standardError.write("GIF smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(2)
    }
}

if CommandLine.arguments.contains("--segmented-export-smoke") {
    Task { @MainActor in
        do {
            try await RecordingDiagnostics.segmentedExportSmoke()
            exit(0)
        } catch {
            FileHandle.standardError.write("Segmented export smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--segmented-early-stop-smoke") {
    Task { @MainActor in
        do {
            try await RecordingDiagnostics.segmentedEarlyStopSmoke()
            exit(0)
        } catch {
            FileHandle.standardError.write("Segmented early-stop smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--segmented-recording-smoke") {
    Task { @MainActor in
        do {
            try await RecordingDiagnostics.segmentedRecordingSmoke()
            exit(0)
        } catch {
            FileHandle.standardError.write("Segmented recording smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--audio-correctness-smoke") {
    Task { @MainActor in
        do {
            try await RecordingDiagnostics.audioCorrectnessSmoke()
            exit(0)
        } catch {
            FileHandle.standardError.write("Audio correctness smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--microphone-lifecycle-smoke") {
    Task { @MainActor in
        do {
            try await RecordingDiagnostics.microphoneLifecycleSmoke()
            exit(0)
        } catch {
            FileHandle.standardError.write("Microphone lifecycle smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--audio-timestamp-smoke") {
    Task { @MainActor in
        do {
            try await RecordingDiagnostics.audioTimestampSmoke()
            exit(0)
        } catch {
            FileHandle.standardError.write("Audio timestamp smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--audio-mixer-smoke") {
    Task { @MainActor in
        do {
            try RecordingDiagnostics.audioMixerSmoke()
            exit(0)
        } catch {
            FileHandle.standardError.write("Audio mixer smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--audio-writer-smoke") {
    Task { @MainActor in
        do {
            try await RecordingDiagnostics.audioWriterSmoke()
            exit(0)
        } catch {
            FileHandle.standardError.write("Audio writer smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--recording-writer-smoke") {
    Task { @MainActor in
        do {
            let directory = URL(fileURLWithPath: "Artifacts")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let output = directory.appendingPathComponent("recording-writer-smoke-\(UUID().uuidString).mp4")
            let writer = try VideoFrameWriter(outputURL: output, width: 64, height: 48, fps: 12)
            for index in 0..<6 {
                var pixelBuffer: CVPixelBuffer?
                guard CVPixelBufferCreate(kCFAllocatorDefault, 64, 48, kCVPixelFormatType_32BGRA, nil, &pixelBuffer) == kCVReturnSuccess,
                      let pixelBuffer else { fatalError("Video probe buffer creation failed") }
                CVPixelBufferLockBaseAddress(pixelBuffer, [])
                if let address = CVPixelBufferGetBaseAddress(pixelBuffer) {
                    memset(address, Int32(50 + index * 30), CVPixelBufferGetBytesPerRow(pixelBuffer) * 48)
                }
                CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
                var format: CMFormatDescription?
                guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &format) == noErr,
                      let format else { fatalError("Video probe format creation failed") }
                var timing = CMSampleTimingInfo(
                    duration: CMTime(value: 1, timescale: 12),
                    presentationTimeStamp: CMTime(seconds: 6 + Double(index) / 12, preferredTimescale: 600),
                    decodeTimeStamp: .invalid
                )
                var sample: CMSampleBuffer?
                guard CMSampleBufferCreateForImageBuffer(
                    allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, dataReady: true,
                    makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
                    sampleTiming: &timing, sampleBufferOut: &sample
                ) == noErr, let sample else { fatalError("Video probe sample creation failed") }
                writer.append(sample)
                try await Task.sleep(nanoseconds: 84_000_000)
            }
            let writtenFrameCount = try await writer.finish().videoFrames
            print("Video probe wrote", writtenFrameCount, "frames")
            guard writtenFrameCount == 6 else { fatalError("Video writer frame count mismatch: \(writtenFrameCount)") }
            let asset = AVURLAsset(url: output)
            let duration = try await asset.load(.duration).seconds
            guard abs(duration - 0.5) < 0.1 else { fatalError("First-frame PTS was not normalized: \(duration)") }
            let cancelledOutput = directory.appendingPathComponent("recording-cancelled-\(UUID().uuidString).mp4")
            let cancelledWriter = try VideoFrameWriter(outputURL: cancelledOutput, width: 64, height: 48, fps: 12)
            await cancelledWriter.cancel()
            guard !FileManager.default.fileExists(atPath: cancelledOutput.path) else {
                fatalError("Cancelled recording left a published MP4")
            }
            try? FileManager.default.removeItem(at: output)
            print("Recording writer smoke PASS: first PTS normalized, 6 frames, 0.5s, cancellation cleanup")
            exit(0)
        } catch {
            FileHandle.standardError.write("Recording writer smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--recording-cancel-smoke") {
    Task { @MainActor in
        do {
            guard let displayID = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else {
                throw CaptureError.displayUnavailable
            }
            let output = URL(fileURLWithPath: "/tmp/SnapFlow-cancel-\(UUID().uuidString).mp4")
            let recorder = ScreenRecorder()
            recorder.allowsPermissionPrompt = false
            recorder.automaticallyStopsAtLimit = false
            try await recorder.start(displayID: displayID, format: .mp4, durationLimit: 1, outputURL: output)
            try await Task.sleep(nanoseconds: 500_000_000)
            await recorder.cancel()
            guard !recorder.isRecording, !FileManager.default.fileExists(atPath: output.path) else {
                fatalError("Recording cancellation published an output")
            }
            do {
                _ = try await recorder.stop()
                fatalError("Cancelled recording could be stopped twice")
            } catch RecordingError.invalidConfiguration {
                print("Cancelled recording rejects a second stop PASS")
            }
            print("Recording cancellation smoke PASS: real display, no published output")
            exit(0)
        } catch {
            FileHandle.standardError.write("Recording cancellation smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if let index = CommandLine.arguments.firstIndex(of: "--scroll-real-smoke") {
    do {
        guard CommandLine.arguments.indices.contains(index + 2) else {
            fatalError("Usage: --scroll-real-smoke <first.png> <second.png>")
        }
        let first = try ProjectDocument.readImage(at: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
        let second = try ProjectDocument.readImage(at: URL(fileURLWithPath: CommandLine.arguments[index + 2]))
        var stitcher = ScrollStitcher()
        _ = try stitcher.append(first)
        let update = try stitcher.append(second)
        guard update.overlap == 760, update.outputHeight == 2360, update.confidence >= 0.9 else {
            fatalError("Real repeated-text overlap mismatch: \(update)")
        }
        let output = try stitcher.render()
        let url = URL(fileURLWithPath: "Artifacts/scroll-probes/scroll-real-stitched.png")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try CaptureRenderer.pngData(for: output)?.write(to: url)
        print("Real scroll smoke PASS: 760px overlap, 1040x2360, confidence \(update.confidence)")
        exit(0)
    } catch {
        FileHandle.standardError.write("Real scroll smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(2)
    }
}

if CommandLine.arguments.contains("--scroll-smoke") {
    do {
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: "Artifacts/scroll-probes"), withIntermediateDirectories: true)
        let document = CaptureRenderer.makeBitmap(width: 96, height: 320) {
            for y in 0..<320 {
                for x in 0..<96 {
                    NSColor(
                        calibratedRed: Double((x * 13 + y * 17) % 256) / 255,
                        green: Double((x * 3 + y * 29) % 256) / 255,
                        blue: Double((x * 7 + y * 11) % 256) / 255,
                        alpha: 1
                    ).setFill()
                    NSRect(x: x, y: y, width: 1, height: 1).fill()
                }
            }
        }
        guard let source = document.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            fatalError("Scroll source image missing")
        }
        func frame(_ offset: Int) throws -> NSImage {
            guard let cropped = source.cropping(to: CGRect(x: 0, y: offset, width: 96, height: 80)) else {
                throw ScrollStitchError.invalidImage
            }
            return NSImage(cgImage: cropped, size: NSSize(width: 96, height: 80))
        }
        var stitcher = ScrollStitcher()
        guard try stitcher.append(try frame(0)).outputHeight == 80,
              try stitcher.append(try frame(40)).overlap == 40,
              try stitcher.append(try frame(40)).status == .duplicate,
              try stitcher.append(try frame(40)).status == .end,
              try stitcher.append(try frame(80)).outputHeight == 160,
              try stitcher.append(try frame(120)).outputHeight == 200 else {
            fatalError("Known scroll overlap or duplicate handling failed")
        }
        let output = try stitcher.render()
        guard output.size == NSSize(width: 96, height: 200) else {
            fatalError("Scroll output size mismatch: \(output.size)")
        }
        let originalPixels = NSBitmapImageRep(cgImage: source)
        guard let outputCG = output.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            fatalError("Scroll output image missing")
        }
        let outputPixels = NSBitmapImageRep(cgImage: outputCG)
        for y in [0, 79, 80, 119, 120, 159, 160, 199] {
            guard originalPixels.colorAt(x: 47, y: y) == outputPixels.colorAt(x: 47, y: y) else {
                fatalError("Scroll seam pixel mismatch at \(y)")
            }
        }
        print("Scroll smoke: base seams PASS")
        let wrongWidth = CaptureRenderer.makeBitmap(width: 95, height: 80) {}
        guard (try? stitcher.append(wrongWidth)) == nil,
              (try? stitcher.append(CaptureRenderer.makeBitmap(width: 96, height: 80) {
                  NSColor.white.setFill()
                  NSRect(x: 0, y: 0, width: 96, height: 80).fill()
              })) == nil,
              try stitcher.render().size.height == 200 else {
            fatalError("Mismatched or unrelated scroll content was not rejected safely")
        }
        func repeatedTextFrame(firstLine: Int, shade: Double, badge: Bool) -> NSImage {
            CaptureRenderer.makeBitmap(width: 1040, height: 780) {
                NSColor.white.setFill()
                NSRect(x: 0, y: 0, width: 1040, height: 780).fill()
                for row in 0..<26 {
                    let text = String(format: "LINE %03d / 第%03d行 — 每一行都有唯一编号。 repeated repeated", firstLine + row, firstLine + row)
                    let annotation = Annotation(
                        kind: .text, start: CGPoint(x: 8, y: Double(780 - (row + 1) * 34)),
                        text: text, fontSize: 24, textWidth: 1000, fontName: "Monospaced", isBold: false
                    )
                    TextLayout.draw(annotation, color: NSColor(calibratedWhite: shade, alpha: 1))
                }
                if badge {
                    NSColor.black.setFill()
                    NSRect(x: 280, y: 360, width: 100, height: 40).fill()
                }
            }
        }
        let repeatedA = repeatedTextFrame(firstLine: 1, shade: 0, badge: true)
        let repeatedB = repeatedTextFrame(firstLine: 11, shade: 0.015, badge: false)
        try CaptureRenderer.pngData(for: repeatedA)?.write(to: URL(fileURLWithPath: "Artifacts/scroll-probes/repeated-a.png"))
        try CaptureRenderer.pngData(for: repeatedB)?.write(to: URL(fileURLWithPath: "Artifacts/scroll-probes/repeated-b.png"))
        var repeated = ScrollStitcher()
        _ = try repeated.append(repeatedA)
        let repeatedUpdate = try repeated.append(repeatedB)
        guard repeatedUpdate.overlap == 440, repeatedUpdate.outputHeight == 1120 else {
            fatalError("Repeated text and local overlay produced a false overlap")
        }
        print("Scroll smoke: repeated text PASS")
        var smallOverlap = ScrollStitcher()
        _ = try smallOverlap.append(try frame(0))
        let shortUpdate = try smallOverlap.append(try frame(60))
        guard shortUpdate.overlap == 20, shortUpdate.outputHeight == 140 else {
            fatalError("Exact overlap below one third was rejected")
        }
        var limited = ScrollStitcher(maxHeight: 120)
        _ = try limited.append(try frame(0))
        _ = try limited.append(try frame(40))
        guard (try? limited.append(try frame(80))) == nil,
              try limited.render().size.height == 120 else {
            fatalError("Scroll height limit was not enforced")
        }
        let outputURL = URL(fileURLWithPath: "Artifacts/scroll-smoke.png")
        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = CaptureRenderer.pngData(for: output) else { fatalError("Scroll output encoding failed") }
        try data.write(to: outputURL)
        print("Scroll smoke PASS: exact seams, duplicates/end, unrelated rejection, 32768-compatible limits")
        exit(0)
    } catch {
        FileHandle.standardError.write("Scroll smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(2)
    }
}

if CommandLine.arguments.contains("--diagnostic-error-smoke") {
    Task { @MainActor in
        var failures: [String] = []
        do {
            let blank = CaptureRenderer.makeBitmap(width: 120, height: 30) {
                NSColor.white.setFill()
                NSRect(x: 0, y: 0, width: 120, height: 30).fill()
            }
            _ = try await OCRService.recognizeDetailed(image: blank)
            failures.append("Blank OCR returned text")
        } catch OCRError.noText {
            let error = CLIError.wrap(OCRError.noText(width: 120, height: 30, attempts: []))
            if !error.message.contains("120×30") || !error.message.contains("边缘") {
                failures.append("OCR no-text details lost: \(error.message)")
            }
        } catch {
            failures.append("Unexpected OCR error: \(error.localizedDescription)")
        }
        if CLIError.wrap(RecordingError.permissionRequired) != .permissionRequired {
            failures.append("Recording permission is not PERMISSION_REQUIRED")
        }
        if CLIError.wrap(RecordingError.noFrames).exitCode != 5 {
            failures.append("Recording noFrames is not a capture/encoding failure")
        }
        if CLIError.wrap(RecordingError.gifFailed(videoPath: "/tmp/source.mp4", message: "boom")).code != "ENCODING_FAILED" {
            failures.append("GIF conversion is not ENCODING_FAILED")
        }
        if !CLIError.wrap(OCRError.recognitionFailed("boom")).message.contains("本机识别失败") {
            failures.append("OCR engine failure context was lost")
        }
        guard failures.isEmpty else {
            FileHandle.standardError.write((failures.joined(separator: "\n") + "\n").data(using: .utf8)!)
            exit(1)
        }
        print("Diagnostic error mapping PASS")
        exit(0)
    }
}

if CommandLine.arguments.contains("--recording-state-smoke") {
    Task { @MainActor in
        do {
            guard let displayID = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else {
                throw CaptureError.displayUnavailable
            }
            let cancelledOutput = URL(fileURLWithPath: "/tmp/SnapFlow-prepare-cancel-\(UUID().uuidString).mp4")
            let preparingRecorder = ScreenRecorder()
            preparingRecorder.allowsPermissionPrompt = false
            preparingRecorder.automaticallyStopsAtLimit = false
            preparingRecorder.diagnosticPreparationHook = {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            let preparation = Task { @MainActor in
                try await preparingRecorder.start(displayID: displayID, format: .mp4, durationLimit: 1, outputURL: cancelledOutput)
            }
            var probes = 0
            while !preparingRecorder.isPreparing && probes < 100 {
                try await Task.sleep(nanoseconds: 10_000_000)
                probes += 1
            }
            guard preparingRecorder.isPreparing else { fatalError("Recorder never entered preparation") }
            await preparingRecorder.cancel()
            do {
                try await preparation.value
                fatalError("Cancelled preparation continued into recording")
            } catch RecordingError.cancelled {
                print("Preparation cancellation returned cancellation PASS")
            }
            try await Task.sleep(nanoseconds: 400_000_000)
            guard !preparingRecorder.isRecording, !preparingRecorder.isPreparing,
                  !FileManager.default.fileExists(atPath: cancelledOutput.path) else {
                fatalError("Cancelled preparation restarted or published output")
            }

            let recorder = ScreenRecorder()
            recorder.allowsPermissionPrompt = false
            recorder.automaticallyStopsAtLimit = false
            let outputs = (0..<4).map { _ in
                URL(fileURLWithPath: "/tmp/SnapFlow-state-\(UUID().uuidString).mp4")
            }
            defer { outputs.forEach { try? FileManager.default.removeItem(at: $0) } }
            for index in 0..<2 {
                try await recorder.start(displayID: displayID, format: .mp4, durationLimit: 1, outputURL: outputs[index])
                try await Task.sleep(nanoseconds: 300_000_000)
                let descriptor = try await recorder.stop()
                guard descriptor.frameCount > 0, FileManager.default.fileExists(atPath: outputs[index].path) else {
                    fatalError("Recording session \(index) did not publish valid output")
                }
            }
            print("Repeated start-stop after success PASS")

            let fixedLimitOutput = URL(fileURLWithPath: "/tmp/SnapFlow-fixed-limit-\(UUID().uuidString).mp4")
            defer { try? FileManager.default.removeItem(at: fixedLimitOutput) }
            let fixedLimitRecorder = ScreenRecorder()
            fixedLimitRecorder.allowsPermissionPrompt = false
            fixedLimitRecorder.automaticallyStopsAtLimit = false
            try await fixedLimitRecorder.start(
                displayID: displayID, format: .mp4, durationLimit: 120, outputURL: fixedLimitOutput
            )
            try await Task.sleep(nanoseconds: 300_000_000)
            do {
                _ = try await fixedLimitRecorder.stop()
                throw RecordingError.encodingFailed("默认固定 120 秒契约错误接受了提前停止。")
            } catch RecordingError.encodingFailed(let message) {
                guard message.contains("生成的视频时长与本次请求不符") else {
                    throw RecordingError.encodingFailed(message)
                }
            }
            guard !FileManager.default.fileExists(atPath: fixedLimitOutput.path) else {
                throw RecordingError.encodingFailed("固定 120 秒契约拒绝时留下了输出。")
            }
            print("Fixed 120-second contract still rejects early stop without GUI opt-in PASS")

            let manualStopOutput = URL(fileURLWithPath: "/tmp/SnapFlow-manual-early-stop-\(UUID().uuidString).mp4")
            defer { try? FileManager.default.removeItem(at: manualStopOutput) }
            let manualStopRecorder = ScreenRecorder()
            manualStopRecorder.allowsPermissionPrompt = false
            manualStopRecorder.automaticallyStopsAtLimit = false
            manualStopRecorder.allowsEarlyStop = true
            try await manualStopRecorder.start(
                displayID: displayID, format: .mp4, durationLimit: 120, outputURL: manualStopOutput
            )
            try await Task.sleep(nanoseconds: 500_000_000)
            let manualStopDescriptor = try await manualStopRecorder.stop()
            guard manualStopDescriptor.frameCount > 0,
                  manualStopDescriptor.duration > 0.1,
                  manualStopDescriptor.duration < 5,
                  FileManager.default.fileExists(atPath: manualStopOutput.path) else {
                throw RecordingError.encodingFailed("GUI 手动提前停止未发布已录制片段。")
            }
            print("Manual early stop within 120-second window PASS: \(manualStopDescriptor.duration)s, \(manualStopDescriptor.frameCount) frames")

            try await recorder.start(displayID: displayID, format: .mp4, durationLimit: 1, outputURL: outputs[2])
            recorder.injectStreamFailureForDiagnostic(RecordingError.encodingFailed("diagnostic stream failure"))
            let startedWaiting = Date()
            do {
                try await AgentRecordingCommands.waitForDuration(5, recorder: recorder)
                fatalError("Stream failure was hidden by the duration wait")
            } catch RecordingError.encodingFailed(let message) {
                guard message.contains("diagnostic stream failure") else { throw RecordingError.encodingFailed(message) }
            }
            guard Date().timeIntervalSince(startedWaiting) < 2,
                  !FileManager.default.fileExists(atPath: outputs[2].path) else {
                fatalError("Stream failure waited too long or published output")
            }
            try await recorder.start(displayID: displayID, format: .mp4, durationLimit: 1, outputURL: outputs[3])
            await recorder.cancel()
            guard !recorder.isRecording, !FileManager.default.fileExists(atPath: outputs[3].path) else {
                fatalError("Recorder did not recover after stream failure")
            }
            let lateRecorder = ScreenRecorder()
            lateRecorder.allowsPermissionPrompt = false
            lateRecorder.automaticallyStopsAtLimit = false
            let lateOutput = URL(fileURLWithPath: "/tmp/SnapFlow-late-cancel-\(UUID().uuidString).mp4")
            lateRecorder.diagnosticBeforeStopReturn = { await lateRecorder.cancel() }
            try await lateRecorder.start(displayID: displayID, format: .mp4, durationLimit: 1, outputURL: lateOutput)
            try await Task.sleep(nanoseconds: 300_000_000)
            do {
                _ = try await lateRecorder.stop()
                throw RecordingError.encodingFailed("停止返回前的取消仍返回了成功。")
            } catch RecordingError.cancelled {}
            guard !FileManager.default.fileExists(atPath: lateOutput.path) else {
                throw RecordingError.encodingFailed("停止返回前的取消留下了完整输出。")
            }
            print("Late cancellation rollback PASS")
            print("Recording state smoke PASS: preparation cancel, repeated sessions, async failure, recovery, late cancellation")
            exit(0)
        } catch {
            FileHandle.standardError.write("Recording state smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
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
var diagnosticRecording: RecordingWindowController?
if CommandLine.arguments.contains("--recording-sample") {
    Task { @MainActor in
        diagnosticRecording = RecordingWindowController()
        diagnosticRecording?.present()
    }
}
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

if CommandLine.arguments.contains("--scroll-sample") {
    Task { @MainActor in
        if let encodedRect = ProcessInfo.processInfo.environment["SNAPFLOW_SCROLL_TEST_RECT"] {
            let values = encodedRect.split(separator: ",").compactMap { Double($0) }
            if values.count == 4,
               let displayID = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 {
                appDelegate.captureScrollingForDiagnostic(
                    region: CGRect(x: values[0], y: values[1], width: values[2], height: values[3]),
                    displayID: displayID
                )
                return
            }
        }
        appDelegate.captureScrolling()
    }
}

if CommandLine.arguments.contains("--table-export-smoke") {
    do {
        try TableExportDiagnostics.run()
        exit(0)
    } catch {
        FileHandle.standardError.write("Table export smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(2)
    }
}

if CommandLine.arguments.contains("--table-export-web-smoke") {
    Task { @MainActor in
        do {
            try await TableExportDiagnostics.runWebSmoke()
            exit(0)
        } catch {
            FileHandle.standardError.write("Table export web smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--table-shot-smoke") {
    do {
        try TableSnapshotDiagnostics.runSmoke()
    } catch {
        FileHandle.standardError.write("table-shot smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(2)
    }
}

application.run()
