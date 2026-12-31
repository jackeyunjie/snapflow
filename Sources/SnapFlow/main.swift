import AppKit
import AVFoundation
import ScreenCaptureKit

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
        var planner = ScrollStepPlanner(regionHeightPoints: 400)
        let initialDistance = planner.distancePoints
        planner.recordAdded(pixels: 1200, frameHeightPixels: 800)
        guard planner.distancePoints < initialDistance else {
            fatalError("ScrollStepPlanner should shrink step after large jump")
        }
        let shrunk = planner.distancePoints
        planner.recordAdded(pixels: 20, frameHeightPixels: 800)
        guard planner.distancePoints > shrunk else {
            fatalError("ScrollStepPlanner should grow step after tiny addition")
        }
        for _ in 0..<40 {
            planner.recordAdded(pixels: 500, frameHeightPixels: 800)
        }
        guard planner.distancePoints >= 32 && planner.distancePoints <= 400 * 0.62 + 1 else {
            fatalError("ScrollStepPlanner distance out of safe bounds: \(planner.distancePoints)")
        }
        print("Scroll smoke PASS: exact seams, duplicates/end, unrelated rejection, 32768-compatible limits, step planner")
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

var diagnosticRegionCaptureRetain: AnyObject?
if let index = CommandLine.arguments.firstIndex(of: "--region-crop-smoke") {
    let outputDir = CommandLine.arguments.indices.contains(index + 1)
        ? CommandLine.arguments[index + 1]
        : "Artifacts/region-crop-smoke"
    Task { @MainActor in
        do {
            let service = CaptureService()
            diagnosticRegionCaptureRetain = service
            let screen = NSScreen.screens.first ?? NSScreen.main!
            let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
            let sampleRect = CGRect(
                x: (screen.frame.width * 0.2).rounded(),
                y: (screen.frame.height * 0.2).rounded(),
                width: min(640, screen.frame.width * 0.5).rounded(),
                height: min(420, screen.frame.height * 0.5).rounded()
            )
            let regionImage = try await service.captureRegion(rect: sampleRect, displayID: displayID)
            let fullImage = try await service.captureRegion(rect: CGRect(origin: .zero, size: screen.frame.size), displayID: displayID)
            guard let fullCG = fullImage.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let regCG = regionImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                throw CaptureError.captureFailed("region-crop-smoke missing cgImage")
            }
            let expectedW = Int((sampleRect.width * screen.backingScaleFactor).rounded())
            let expectedH = Int((sampleRect.height * screen.backingScaleFactor).rounded())
            guard abs(regCG.width - expectedW) <= 2, abs(regCG.height - expectedH) <= 2 else {
                throw CaptureError.captureFailed("region-crop-smoke pixel size mismatch: \(regCG.width)x\(regCG.height) expected \(expectedW)x\(expectedH)")
            }
            // Compare sampled interior pixels with full-screen capture crop
            let scale = screen.backingScaleFactor
            let x0 = Int(sampleRect.minX * scale)
            let y0 = Int(sampleRect.minY * scale)
            var totalDiff = 0.0
            var count = 0
            let repFull = NSBitmapImageRep(cgImage: fullCG)
            let repReg = NSBitmapImageRep(cgImage: regCG)
            for y in stride(from: 8, to: min(regCG.height, expectedH) - 8, by: 7) {
                for x in stride(from: 8, to: min(regCG.width, expectedW) - 8, by: 7) {
                    let a = repReg.colorAt(x: x, y: y) ?? .black
                    let b = repFull.colorAt(x: x0 + x, y: y0 + y) ?? .black
                    var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
                    var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
                    a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
                    b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
                    totalDiff += (abs(r1 - r2) + abs(g1 - g2) + abs(b1 - b2)) / 3 * 255
                    count += 1
                }
            }
            let meanDiff = count > 0 ? totalDiff / Double(count) : 999
            try FileManager.default.createDirectory(atPath: outputDir, withIntermediateDirectories: true)
            try CaptureRenderer.pngData(for: regionImage)?.write(to: URL(fileURLWithPath: outputDir).appendingPathComponent("region.png"))
            guard meanDiff < 3.0 else {
                FileHandle.standardError.write("region-crop-smoke mismatch meanDiff=\(meanDiff)\n".data(using: .utf8)!)
                exit(2)
            }
            print("Region crop smoke PASS: \(regCG.width)x\(regCG.height), mean pixel diff=\(String(format: "%.3f", meanDiff))")
            exit(0)
        } catch {
            FileHandle.standardError.write("region-crop-smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

var diagnosticScrollCaptureRetain: ScrollCaptureController?
if CommandLine.arguments.contains("--scroll-capture-run") {
    let envVars = ProcessInfo.processInfo.environment
    let parts = (envVars["SNAPFLOW_SCROLL_RECT"] ?? "").split(separator: ",").compactMap { Double($0) }
    let displayID = UInt32(envVars["SNAPFLOW_SCROLL_DISPLAY"] ?? "") ?? 0
    let outPath = envVars["SNAPFLOW_SCROLL_OUT"] ?? ""
    guard !outPath.isEmpty, parts.count == 4, displayID != 0 else {
        FileHandle.standardError.write("Usage: SNAPFLOW_SCROLL_RECT=x,y,w,h SNAPFLOW_SCROLL_DISPLAY=id SNAPFLOW_SCROLL_OUT=/path/out.png SnapFlow --scroll-capture-run\n".data(using: .utf8)!)
        exit(2)
    }
    Task { @MainActor in
        let controller = ScrollCaptureController()
        controller.enableKeyTap = false
        if envVars["SNAPFLOW_SCROLL_MODE"] == "manual" {
            controller.preferredInitialMode = .manualAssist
        }
        if let finishAfterRaw = envVars["SNAPFLOW_SCROLL_FINISH_AFTER"], let finishAfter = Double(finishAfterRaw), finishAfter > 0 {
            Task { @MainActor [weak controller] in
                try? await Task.sleep(nanoseconds: UInt64(finishAfter * 1_000_000_000))
                guard let controller else { return }
                controller.finish()
            }
        }
        diagnosticScrollCaptureRetain = controller
        controller.onComplete = { image in
            do {
                guard let data = CaptureRenderer.pngData(for: image) else { throw ScrollStitchError.invalidImage }
                let url = URL(fileURLWithPath: outPath)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url)
                let summary = controller.lastSummary
                let payload: [String: Any] = [
                    "path": url.path,
                    "pixelWidth": summary?.pixelWidth ?? 0,
                    "pixelHeight": summary?.pixelHeight ?? 0,
                    "frameCount": summary?.frameCount ?? 0,
                    "durationSeconds": summary?.durationSeconds ?? 0,
                    "stopReason": summary?.stopReason ?? "unknown"
                ]
                let json = try JSONSerialization.data(withJSONObject: payload, options: [])
                print(String(data: json, encoding: .utf8) ?? "{}")
                fflush(stdout)
                exit(0)
            } catch {
                FileHandle.standardError.write("write failed: \(error.localizedDescription)\n".data(using: .utf8)!)
                exit(2)
            }
        }
        controller.onCancel = {
            FileHandle.standardError.write("scroll capture cancelled\n".data(using: .utf8)!)
            exit(4)
        }
        controller.onFailure = { error in
            FileHandle.standardError.write("scroll capture failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(5)
        }
        controller.begin(region: CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3]), displayID: displayID)
    }
}

if CommandLine.arguments.contains("--selection-scroll-toolbar-smoke") {
    let prevFront = NSWorkspace.shared.frontmostApplication
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let screenSize = screen.frame.size
    let outPath = ProcessInfo.processInfo.environment["SNAPFLOW_SMOKE_OUT"] ?? "/tmp/selection-scroll-toolbar.png"

    func makeWin(preferScroll: Bool, scrollRects: UnsafeMutablePointer<[CGRect]>, normalCount: UnsafeMutablePointer<Int>) -> AreaSelectionWindow {
        let img = NSImage(size: screenSize)
        return AreaSelectionWindow(
            screen: screen,
            image: img,
            preferScrollCapture: preferScroll,
            onScrollCapture: { rect in scrollRects.pointee.append(rect) },
            completion: { result in if result != nil { normalCount.pointee += 1 } else { normalCount.pointee += 1 } }
        )
    }

    func mouse(_ type: NSEvent.EventType, _ p: CGPoint, in view: NSView, window: NSWindow) -> NSEvent {
        let winPoint = NSPoint(x: p.x, y: view.bounds.height - p.y)
        return NSEvent.mouseEvent(
            with: type, location: winPoint, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1.0
        )!
    }

    func drag(view: NSView, window: NSWindow, from a: CGPoint, to b: CGPoint) {
        view.mouseDown(with: mouse(.leftMouseDown, a, in: view, window: window))
        view.mouseDragged(with: mouse(.leftMouseDragged, b, in: view, window: window))
        view.mouseUp(with: mouse(.leftMouseUp, b, in: view, window: window))
    }

    func key(_ code: UInt16, in view: NSView, window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code
        )!
    }

    func runChecks() throws -> (CGRect, CGRect) {
        // 1. Toolbar click on 长截图 button
        var scroll1: [CGRect] = []
        var normal1 = 0
        let w1 = makeWin(preferScroll: false, scrollRects: &scroll1, normalCount: &normal1)
        let v1 = w1.contentView!
        let startA = CGPoint(x: 120, y: 100), startB = CGPoint(x: 880, y: 660)
        drag(view: v1, window: w1, from: startA, to: startB)
        let buttons1 = w1.diagnosticToolbarButtons()
        let nonOverlap = !buttons1.contains { a in buttons1.contains { b in a.id != b.id && a.rect.intersects(b.rect) } }
        guard nonOverlap, buttons1.allSatisfy({ $0.fitsText }), buttons1.contains(where: { $0.id == "ocrText" }), buttons1.contains(where: { $0.id == "annotate" }) else {
            throw CaptureError.captureFailed("toolbar layout buttons overlap or text truncated: \(buttons1.map(\.id))")
        }
        guard let scrollBtn = buttons1.first(where: { $0.id == "scrollCapture" }) else {
            throw CaptureError.captureFailed("scrollCapture toolbar button missing")
        }
        let btnCenter = CGPoint(x: scrollBtn.rect.midX, y: scrollBtn.rect.midY)
        v1.mouseDown(with: mouse(.leftMouseDown, btnCenter, in: v1, window: w1))
        w1.close()
        guard scroll1.count == 1, normal1 == 0 else {
            throw CaptureError.captureFailed("toolbar click did not route to scroll capture: scroll=\(scroll1.count) normal=\(normal1)")
        }
        let r1 = scroll1[0]
        guard abs(r1.minX - 120) <= 1.5, abs(r1.minY - 100) <= 1.5, abs(r1.width - 760) <= 1.5, abs(r1.height - 560) <= 1.5 else {
            throw CaptureError.captureFailed("selection rect mismatch from toolbar click: \(r1)")
        }

        // 2. Keyboard L shortcut
        var scroll2: [CGRect] = []
        var normal2 = 0
        let w2 = makeWin(preferScroll: false, scrollRects: &scroll2, normalCount: &normal2)
        let v2 = w2.contentView!
        drag(view: v2, window: w2, from: startA, to: startB)
        v2.keyDown(with: key(37, in: v2, window: w2))
        w2.close()
        guard scroll2.count == 1, normal2 == 0 else {
            throw CaptureError.captureFailed("L key did not start scroll capture: \(scroll2.count), normal \(normal2)")
        }

        // 3. Menu preferScrollCapture + Enter
        var scroll3: [CGRect] = []
        var normal3 = 0
        let w3 = makeWin(preferScroll: true, scrollRects: &scroll3, normalCount: &normal3)
        let v3 = w3.contentView!
        drag(view: v3, window: w3, from: startA, to: startB)
        v3.keyDown(with: key(36, in: v3, window: w3))
        w3.close()
        guard scroll3.count == 1, normal3 == 0 else {
            throw CaptureError.captureFailed("preferScrollCapture Enter did not route to scroll: \(scroll3.count), normal \(normal3)")
        }

        // 4. Render toolbar visual for offscreen QA
        var scroll4: [CGRect] = []
        var normal4 = 0
        let w4 = makeWin(preferScroll: false, scrollRects: &scroll4, normalCount: &normal4)
        let v4 = w4.contentView!
        drag(view: v4, window: w4, from: startA, to: startB)
        guard let bar4 = w4.diagnosticToolbarBarRect() else {
            throw CaptureError.captureFailed("toolbar bar rect missing")
        }
        let cropRect = bar4.insetBy(dx: -10, dy: -8).integral
        guard let rep = v4.bitmapImageRepForCachingDisplay(in: cropRect) else {
            throw CaptureError.captureFailed("bitmapImageRepForCachingDisplay failed")
        }
        v4.cacheDisplay(in: cropRect, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: outPath))
        }
        w4.close()
        return (r1, cropRect)
    }

    do {
        let (rect, cropRect) = try runChecks()
        try runModeSwitchChecks()
        prevFront?.activate(options: [])
        print("Selection scroll toolbar & mode switch smoke PASS: rect=\(rect), renderedToolbar=\(cropRect), out=\(outPath)")
        exit(0)
    } catch {
        prevFront?.activate(options: [])
        FileHandle.standardError.write("Selection scroll toolbar smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(2)
    }
}

if CommandLine.arguments.contains("--window-switch-smoke") {
    func solidImage(_ color: NSColor, pixelSize: CGSize) -> NSImage {
        let w = Int(pixelSize.width), h = Int(pixelSize.height)
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(color.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let cg = ctx.makeImage()!
        return NSImage(cgImage: cg, size: NSSize(width: w, height: h))
    }

    func centerIsRed(_ image: NSImage) -> Bool {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let c = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2) else { return false }
        return c.redComponent > 0.8 && c.blueComponent < 0.2
    }

    func centerIsBlue(_ image: NSImage) -> Bool {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let c = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2) else { return false }
        return c.blueComponent > 0.8 && c.redComponent < 0.2
    }

    func keyEvt(_ code: UInt16, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
    }

    func mouseEvt(_ type: NSEvent.EventType, visualPoint: CGPoint, view: NSView, window: NSWindow) -> NSEvent {
        let winPoint = NSPoint(x: visualPoint.x, y: view.bounds.height - visualPoint.y)
        return NSEvent.mouseEvent(with: type, location: winPoint, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1.0)!
    }

    do {
        // A. Pure rules
        let screenMain = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let primaryH = screenMain.height
        let selfBundle: String? = "com.jackeyunjie.snapflow.testbundle"
        // Filter out 30px menu bar helper, tiny cursor 64x64, offscreen 500x500 placeholder, alpha=0
        if WindowCandidateRules.makeCandidate(windowID: 1, processID: 10, appName: "微信", title: "", bundleID: "com.tencent.xinWeChat", layer: 0, alpha: 1, cgFrame: CGRect(x: 0, y: 0, width: 1920, height: 30), isOnScreen: false, ownBundleID: selfBundle, ownProcessID: 999) != nil { throw CaptureError.captureFailed("30px bar not filtered") }
        if WindowCandidateRules.makeCandidate(windowID: 2, processID: 10, appName: "CursorUIViewService", title: "", bundleID: nil, layer: 0, alpha: 1, cgFrame: CGRect(x: 0, y: 0, width: 64, height: 64), isOnScreen: false, ownBundleID: selfBundle, ownProcessID: 999) != nil { throw CaptureError.captureFailed("cursor window not filtered") }
        if WindowCandidateRules.makeCandidate(windowID: 3, processID: 10, appName: "App", title: "", bundleID: nil, layer: 0, alpha: 1, cgFrame: CGRect(x: 0, y: 580, width: 500, height: 500), isOnScreen: false, ownBundleID: selfBundle, ownProcessID: 999) != nil { throw CaptureError.captureFailed("offscreen 500x500 placeholder not filtered") }
        if WindowCandidateRules.makeCandidate(windowID: 4, processID: 10, appName: "App", title: "", bundleID: nil, layer: 0, alpha: 0, cgFrame: CGRect(x: 0, y: 0, width: 800, height: 600), isOnScreen: false, ownBundleID: selfBundle, ownProcessID: 999) != nil { throw CaptureError.captureFailed("alpha=0 window not filtered") }
        if WindowCandidateRules.makeCandidate(windowID: 5, processID: 10, appName: "Own", title: "", bundleID: selfBundle, layer: 0, alpha: 1, cgFrame: CGRect(x: 0, y: 0, width: 800, height: 600), isOnScreen: true, ownBundleID: selfBundle, ownProcessID: 999) != nil { throw CaptureError.captureFailed("self window not filtered") }

        let wechatMain = WindowCandidateRules.makeCandidate(windowID: 3913, processID: 77, appName: "微信", title: "微信", bundleID: "com.tencent.xinWeChat", layer: 0, alpha: 1, cgFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080), isOnScreen: false, ownBundleID: selfBundle, ownProcessID: 999)!
        let wechatTwin = WindowCandidateRules.makeCandidate(windowID: 4613, processID: 77, appName: "微信", title: "", bundleID: "com.tencent.xinWeChat", layer: 0, alpha: 1, cgFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080), isOnScreen: false, ownBundleID: selfBundle, ownProcessID: 999)!
        let kimiWin = WindowCandidateRules.makeCandidate(windowID: 110, processID: 88, appName: "Kimi Code", title: "Kimi Code", bundleID: "com.kimi.code", layer: 0, alpha: 1, cgFrame: CGRect(x: 107, y: 61, width: 1680, height: 900), isOnScreen: true, ownBundleID: selfBundle, ownProcessID: 999)!
        let sortedCands = WindowCandidateRules.deduplicateAndSort([(wechatTwin, 20), (wechatMain, 50), (kimiWin, 30)])
        guard sortedCands.count == 2, sortedCands[0].windowID == 110, sortedCands[1].windowID == 3913 else {
            throw CaptureError.captureFailed("dedup/z-order failed: \(sortedCands.map { $0.windowID })")
        }
        // Small window inside large window must NOT evict the large main window
        let smallInner = WindowCandidateRules.makeCandidate(windowID: 3871, processID: 77, appName: "微信", title: "小浮窗", bundleID: "com.tencent.xinWeChat", layer: 0, alpha: 1, cgFrame: CGRect(x: 820, y: 309, width: 280, height: 380), isOnScreen: true, ownBundleID: selfBundle, ownProcessID: 999)!
        let coexist = WindowCandidateRules.deduplicateAndSort([(smallInner, 5), (wechatMain, 40)])
        guard coexist.count == 2, coexist.contains(where: { $0.windowID == 3913 }) else {
            throw CaptureError.captureFailed("inner small window wrongly evicted main window: \(coexist.map { $0.windowID })")
        }

        // Negative coordinate secondary screen localRect check
        let secScreen = CGRect(x: -1920, y: 200, width: 1920, height: 1080)
        let localNeg = WindowCandidateRules.localRectInScreen(cgFrame: CGRect(x: -1800, y: 240, width: 800, height: 600), screenFrame: secScreen, primaryHeight: primaryH)
        guard abs(localNeg.minX - 120) < 0.001, abs(localNeg.minY - 440) < 0.001 else {
            throw CaptureError.captureFailed("negative screen localRect wrong: \(localNeg)")
        }

        // B1. Preset selection confirm crops from current image
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let pxSize = CGSize(width: screen.frame.width * screen.backingScaleFactor, height: screen.frame.height * screen.backingScaleFactor)
        let redImg = solidImage(.red, pixelSize: pxSize)
        let blueImg = solidImage(.blue, pixelSize: pxSize)
        let preset = CGRect(x: 100, y: 100, width: 600, height: 400)
        var presetResult: AreaSelectionResult?
        let wp0 = AreaSelectionWindow(screen: screen, image: redImg, initialSelection: preset, completion: { r in presetResult = r })
        if let v = wp0.contentView { v.keyDown(with: keyEvt(36)) }
        guard let pr = presetResult, centerIsRed(pr.image), pr.region.equalTo(preset) else {
            throw CaptureError.captureFailed("preset initialSelection confirm did not crop correctly")
        }
        wp0.close()

        // B2. Desktop switch background refresh clears stale selection, then new drag crops NEW background
        var refreshedResult: AreaSelectionResult?
        let w1 = AreaSelectionWindow(screen: screen, image: redImg, initialSelection: preset, onRefreshBackground: { blueImg }, completion: { r in refreshedResult = r })
        w1.updateBackgroundImage(blueImg)
        if let v = w1.contentView {
            v.keyDown(with: keyEvt(36))
        }
        guard refreshedResult == nil else {
            throw CaptureError.captureFailed("background refresh should clear stale selection before re-framing")
        }
        if let v = w1.contentView {
            let a = CGPoint(x: 120, y: 120), b = CGPoint(x: 720, y: 520)
            v.mouseDown(with: mouseEvt(.leftMouseDown, visualPoint: a, view: v, window: w1))
            v.mouseDragged(with: mouseEvt(.leftMouseDragged, visualPoint: b, view: v, window: w1))
            v.mouseUp(with: mouseEvt(.leftMouseUp, visualPoint: b, view: v, window: w1))
            v.keyDown(with: keyEvt(36))
        }
        guard let rr = refreshedResult, centerIsBlue(rr.image), !centerIsRed(rr.image) else {
            throw CaptureError.captureFailed("after background refresh and re-framing, crop is not the new background")
        }
        w1.close()

        // C. Tab cycles windowHints
        let hints = [AreaWindowHint(rect: CGRect(x: 100, y: 100, width: 400, height: 300), label: "窗口A"), AreaWindowHint(rect: CGRect(x: 600, y: 150, width: 500, height: 350), label: "微信")]
        var tabResult: AreaSelectionResult?
        let w2 = AreaSelectionWindow(screen: screen, image: redImg, initialSelection: hints[0].rect, windowHints: hints, completion: { r in tabResult = r })
        if let v = w2.contentView {
            v.keyDown(with: keyEvt(48))
            v.keyDown(with: keyEvt(36))
        }
        guard let tr = tabResult, tr.region.equalTo(hints[1].rect) else {
            throw CaptureError.captureFailed("Tab did not cycle to second window hint: \(String(describing: tabResult?.region))")
        }
        w2.close()

        // D. Single click without drag on window hint selects whole window rect
        var tapResult: AreaSelectionResult?
        let w3 = AreaSelectionWindow(screen: screen, image: redImg, windowHints: hints, completion: { r in tapResult = r })
        if let v = w3.contentView {
            let p = CGPoint(x: hints[1].rect.midX, y: hints[1].rect.midY)
            v.mouseMoved(with: mouseEvt(.mouseMoved, visualPoint: p, view: v, window: w3))
            v.mouseDown(with: mouseEvt(.leftMouseDown, visualPoint: p, view: v, window: w3))
            v.mouseUp(with: mouseEvt(.leftMouseUp, visualPoint: p, view: v, window: w3))
            v.keyDown(with: keyEvt(36))
        }
        guard let tr2 = tapResult, tr2.region.equalTo(hints[1].rect) else {
            throw CaptureError.captureFailed("single tap on window hint did not select full window rect: \(String(describing: tapResult?.region))")
        }
        w3.close()

        // E. Drag from inside a window hint >4pt still performs custom rect selection
        var dragResult: AreaSelectionResult?
        let w4 = AreaSelectionWindow(screen: screen, image: redImg, windowHints: hints, completion: { r in dragResult = r })
        if let v = w4.contentView {
            let a = CGPoint(x: 620, y: 200), b = CGPoint(x: 900, y: 460)
            v.mouseDown(with: mouseEvt(.leftMouseDown, visualPoint: a, view: v, window: w4))
            v.mouseDragged(with: mouseEvt(.leftMouseDragged, visualPoint: b, view: v, window: w4))
            v.mouseUp(with: mouseEvt(.leftMouseUp, visualPoint: b, view: v, window: w4))
            v.keyDown(with: keyEvt(36))
        }
        guard let dr = dragResult, abs(dr.region.width - 280) < 1.5, abs(dr.region.height - 260) < 1.5 else {
            throw CaptureError.captureFailed("drag inside hint did not custom-frame: \(String(describing: dragResult?.region))")
        }
        w4.close()

        // F. W key and top hint pill click both invoke onPickOtherWindow
        var wCount = 0
        let w5 = AreaSelectionWindow(screen: screen, image: redImg, windowHints: hints, onPickOtherWindow: { wCount += 1 }, completion: { _ in })
        if let v = w5.contentView {
            v.keyDown(with: keyEvt(13))
        }
        guard wCount == 1 else { throw CaptureError.captureFailed("W key did not invoke onPickOtherWindow") }
        // Render draw once to populate hintPillRect
        if let v = w5.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            let center = CGPoint(x: v.bounds.midX, y: 20 + 19)
            v.mouseDown(with: mouseEvt(.leftMouseDown, visualPoint: center, view: v, window: w5))
        }
        guard wCount == 2 else { throw CaptureError.captureFailed("hint pill click did not invoke onPickOtherWindow: \(wCount)") }
        w5.close()

        print("Window switch smoke PASS: rules/filter/z-order/localRect + background refresh crop uses new pixels + Tab cycle + window tap + drag custom + W/pill picker trigger")
        exit(0)
    } catch {
        FileHandle.standardError.write("Window switch smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(2)
    }
}

@MainActor
private func runModeSwitchChecksImpl() throws {
    do {
        let mc = ScrollCaptureController()
        mc.setMode(.manualAssist, userInitiated: true)
        let snapManual = mc.diagnosticModeSnapshot()
        guard mc.mode == .manualAssist, snapManual.contains("segment=1"), snapManual.contains("pauseHidden=true"), snapManual.contains("manualDueToPermission=false") else {
            throw CaptureError.captureFailed("manual mode snapshot mismatch: \(snapManual)")
        }
        mc.setMode(.manualAssist, userInitiated: true)
        guard mc.mode == .manualAssist, mc.diagnosticModeSnapshot().contains("segment=1") else {
            throw CaptureError.captureFailed("explicit manual mode not preserved")
        }
        mc.setMode(.auto, userInitiated: true)
        if AXIsProcessTrusted() {
            let snapAuto = mc.diagnosticModeSnapshot()
            guard mc.mode == .auto, snapAuto.contains("segment=0"), snapAuto.contains("pauseHidden=false"), snapAuto.contains("pauseTitle=暂停") else {
                throw CaptureError.captureFailed("auto mode snapshot mismatch: \(snapAuto)")
            }
        }
        mc.cancel()
    }
}

private func runModeSwitchChecks() throws {
    try MainActor.assumeIsolated {
        try runModeSwitchChecksImpl()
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

if CommandLine.arguments.contains("--asr-smoke") {
    let env = ProcessInfo.processInfo.environment
    Task { @MainActor in
        do {
            try await TranscriptionDiagnostics.runASRSmoke(
                extractOnlyVideo: env["SNAPFLOW_ASR_EXTRACT_VIDEO"],
                extractOutDir: env["SNAPFLOW_ASR_EXTRACT_OUT"]
            )
            exit(0)
        } catch {
            FileHandle.standardError.write("ASR smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--feedback-smoke") {
    Task { @MainActor in
        do {
            try await TranscriptionDiagnostics.runFeedbackSmoke()
            exit(0)
        } catch {
            FileHandle.standardError.write("Feedback smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if let index = CommandLine.arguments.firstIndex(of: "--export-audio-smoke") {
    let path = CommandLine.arguments.indices.contains(index + 1) && !CommandLine.arguments[index + 1].hasPrefix("--")
        ? CommandLine.arguments[index + 1]
        : nil
    Task { @MainActor in
        do {
            try await TranscriptionDiagnostics.runExportAudioSmoke(inputPath: path)
            exit(0)
        } catch {
            FileHandle.standardError.write("Export M4A smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--recording-ui-smoke") {
    let dir = ProcessInfo.processInfo.environment["SNAPFLOW_UI_SMOKE_DIR"]
    Task { @MainActor in
        do {
            try await RecordingUISmoke.run(appDelegate: appDelegate, screenshotDir: dir)
            exit(0)
        } catch {
            FileHandle.standardError.write("Recording UI smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--occlusion-record-smoke") {
    Task { @MainActor in
        do {
            let ok = try await RecordingRuntimeSmoke.runOcclusionRecordSmoke()
            exit(ok ? 0 : 2)
        } catch {
            FileHandle.standardError.write("Occlusion record smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

var fixtureWindowRetain: NSWindow?
if CommandLine.arguments.contains("--fixture-window") {
    Task { @MainActor in
        fixtureWindowRetain = RecordingRuntimeSmoke.makeFixtureWindow()
    }
}

if CommandLine.arguments.contains("--ui-session-e2e-smoke") {
    Task { @MainActor in
        do {
            try await UISessionE2ESmoke.run(appDelegate: appDelegate)
            exit(0)
        } catch {
            FileHandle.standardError.write("UI session E2E smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--player-window-smoke") {
    do {
        try MainActor.assumeIsolated {
            try RecordingPlayerSmoke.run(arguments: CommandLine.arguments)
        }
        exit(0)
    } catch {
        FileHandle.standardError.write("Player window smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(2)
    }
}

if CommandLine.arguments.contains("--record-ui-showcase") {
    Task { @MainActor in
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        guard let screen = NSScreen.main, let did = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { exit(2) }
        // 全屏纯色垫窗遮住真实桌面内容，保证展示图零隐私泄露
        let bg = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        bg.level = .normal
        bg.backgroundColor = NSColor(calibratedRed: 0.10, green: 0.12, blue: 0.17, alpha: 1)
        bg.orderFrontRegardless()

        let targetRectLocal = CGRect(x: 110, y: 270, width: 700, height: 380)
        let choice = RecordingChoice.area(displayID: did, localRect: targetRectLocal)
        let vm = RecordingControlViewModel(targetName: "区域 700×380")
        vm.elapsedSeconds = 38
        let boundary = RecordingBoundaryWindow(choice: choice, viewModel: vm)
        boundary.allowCaptureForShowcase()
        boundary.present()

        let panel = RecordingControlPanelWindow(viewModel: vm)
        panel.allowCaptureForShowcase()
        let visible = screen.visibleFrame
        panel.setShowcaseOrigin(NSPoint(x: visible.maxX - panel.frame.width - 40, y: visible.maxY - panel.frame.height - 20))
        panel.orderFrontRegardless()

        let vmCompact = RecordingControlViewModel(targetName: "区域 700×380")
        vmCompact.elapsedSeconds = 38
        vmCompact.isCompact = true
        let mini = RecordingControlPanelWindow(viewModel: vmCompact)
        mini.allowCaptureForShowcase()
        mini.setShowcaseOrigin(NSPoint(x: visible.minX + 40, y: visible.maxY - mini.frame.height - 20))
        mini.orderFrontRegardless()

        DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
            panel.close(); mini.close(); boundary.close(); bg.close()
            exit(0)
        }
    }
}

if let demoIdx = CommandLine.arguments.firstIndex(of: "--record-live-demo") {
    Task { @MainActor in
        do {
            let args = CommandLine.arguments
            let outPath = args.indices.contains(demoIdx + 1) ? args[demoIdx + 1] : "/tmp/snapflow-boundary-demo.mp4"
            let secStr = args.indices.contains(demoIdx + 2) ? args[demoIdx + 2] : "6"
            let seconds = Double(secStr) ?? 6
            guard let screen = NSScreen.main,
                  let did = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else {
                throw NSError(domain: "demo", code: 1)
            }
            let w: CGFloat = 960, h: CGFloat = 600
            let local = CGRect(x: screen.frame.width / 2 - w / 2, y: 180, width: w, height: h)
            let choice = RecordingChoice.area(displayID: did, localRect: local)
            var cfg = RecordingSessionConfig()
            cfg.audioMode = .none
            let coordinator = RecordingSessionCoordinator()
            coordinator.onShowError = { err in
                FileHandle.standardError.write("demo error: \(err.localizedDescription)\n".data(using: .utf8)!)
                exit(3)
            }
            _ = coordinator.startRecording(choice: choice, config: cfg, customOutputDirectory: URL(fileURLWithPath: outPath).deletingLastPathComponent())
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            coordinator.stopAndSave()
            var waited: TimeInterval = 0
            while coordinator.hasActiveSession && waited < 20 {
                try await Task.sleep(nanoseconds: 250_000_000)
                waited += 0.25
            }
            // 把 coordinator 完成卡片对应的最新文件复制到指定输出路径
            if let last = coordinator.lastCompletionForTesting?.viewModel.videoURL {
                let dst = URL(fileURLWithPath: outPath)
                try? FileManager.default.removeItem(at: dst)
                try FileManager.default.copyItem(at: last, to: dst)
                print("DEMO_SAVED " + dst.path + " (boundaryWasActive=" + "\(!coordinator.hasActiveSession)" + ")")
            } else {
                print("DEMO_DONE_NO_CARD")
            }
            exit(0)
        } catch {
            FileHandle.standardError.write("demo failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--record-boundary-smoke") {
    Task { @MainActor in
        do {
            try await RecordingBoundarySmoke.run()
            exit(0)
        } catch {
            FileHandle.standardError.write("Recording boundary smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--annotate-preview") {
    Task { @MainActor in
        QuickCopySmoke.presentVisualPreview()
    }
}

if CommandLine.arguments.contains("--smart-region-smoke") {
    Task { @MainActor in
        do {
            try await SmartRegionSmoke.run()
            exit(0)
        } catch {
            FileHandle.standardError.write("Smart region smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--auto-stop-smoke") {
    Task { @MainActor in
        do {
            try await RecordingAutoStopSmoke.run()
            exit(0)
        } catch {
            FileHandle.standardError.write("Auto stop smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            exit(2)
        }
    }
}

if CommandLine.arguments.contains("--quick-copy-smoke") {
    do {
        try MainActor.assumeIsolated {
            try QuickCopySmoke.run()
        }
        print("Quick copy & OCR smoke PASS")
        exit(0)
    } catch {
        FileHandle.standardError.write("Quick copy & OCR smoke failed: \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(2)
    }
}


application.run()


