import AppKit
import Vision

struct OCRAttempt: Encodable, Equatable {
    let strategy: String
    let scale: Double
    let confidence: Double
    let characters: Int
    let error: String?

    init(strategy: String, scale: Double, confidence: Double, characters: Int, error: String? = nil) {
        self.strategy = strategy
        self.scale = scale
        self.confidence = confidence
        self.characters = characters
        self.error = error
    }
}

struct OCRReport: Encodable {
    let text: String
    let originalWidth: Int
    let originalHeight: Int
    let selectedStrategy: String
    let attempts: [OCRAttempt]
}

enum OCRError: LocalizedError {
    case invalidImage
    case noText(width: Int, height: Int, attempts: [OCRAttempt])
    case recognitionFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidImage: "无法读取用于 OCR 的图片。"
        case .noText(let width, let height, _):
            "没有识别到文字（原图 \(width)×\(height) 像素）。请让选区包含完整文字并保留少量边缘；emoji、模糊或装饰字体可能无法识别。剪贴板未被修改。"
        case .recognitionFailed(let message): "本机识别失败：\(message)"
        }
    }
}

struct OCRService {
    private struct Pass {
        let text: String
        let confidence: Double
        let attempt: OCRAttempt

        var score: Double { confidence + min(Double(text.count), 100) * 0.0005 }
    }

    static func recognizeDetailed(image: NSImage) async throws -> OCRReport {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw OCRError.invalidImage
        }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try perform(source: source))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    static func recognize(image: NSImage) async throws -> String {
        try await recognizeDetailed(image: image).text
    }

    private static func perform(source: CGImage) throws -> OCRReport {
        let width = source.width
        let height = source.height
        var passes: [Pass] = []
        var attempts: [OCRAttempt] = []

        func runPass(_ image: CGImage, strategy: String, scale: Double, languageCorrection: Bool) -> Pass? {
            do {
                let pass = try run(image, strategy: strategy, scale: scale, languageCorrection: languageCorrection)
                attempts.append(pass.attempt)
                return pass
            } catch {
                attempts.append(OCRAttempt(
                    strategy: strategy, scale: scale, confidence: 0, characters: 0,
                    error: error.localizedDescription
                ))
                return nil
            }
        }

        if let original = runPass(source, strategy: "original", scale: 1, languageCorrection: true) {
            passes.append(original)
            let isSmall = width < 768 || height < 256
            if !original.text.isEmpty && original.confidence >= 0.65 && !isSmall {
                return report(from: passes, attempts: attempts, width: width, height: height)
            }
        }

        let scale = enhancementScale(width: width, height: height)
        if let resized = resize(source, scale: scale) {
            if let literal = runPass(resized, strategy: scale == 1 ? "literal" : "upscaled-literal", scale: scale, languageCorrection: false), !literal.text.isEmpty {
                passes.append(literal)
            }
            if passes.contains(where: { !$0.text.isEmpty && $0.confidence >= 0.8 }) {
                return report(from: passes, attempts: attempts, width: width, height: height)
            }
            if let normalized = normalize(resized),
               let enhanced = runPass(normalized, strategy: "contrast", scale: scale, languageCorrection: false) {
                passes.append(enhanced)
            }
        }
        guard passes.contains(where: { !$0.text.isEmpty }) else {
            if !attempts.isEmpty, attempts.allSatisfy({ $0.error != nil }) {
                let message = attempts.compactMap(\.error).first ?? "未知 Vision 错误"
                throw OCRError.recognitionFailed("\(attempts.count) 次尝试均失败：\(message)")
            }
            throw OCRError.noText(width: width, height: height, attempts: attempts)
        }
        return report(from: passes, attempts: attempts, width: width, height: height)
    }

    private static func report(from passes: [Pass], attempts: [OCRAttempt], width: Int, height: Int) -> OCRReport {
        let candidates = passes.filter { !$0.text.isEmpty }
        guard let best = candidates.max(by: { $0.score < $1.score }) else {
            return OCRReport(text: "", originalWidth: width, originalHeight: height, selectedStrategy: "none", attempts: attempts)
        }
        return OCRReport(
            text: cleanOCRText(best.text),
            originalWidth: width,
            originalHeight: height,
            selectedStrategy: best.attempt.strategy,
            attempts: attempts
        )
    }

    private static func run(_ image: CGImage, strategy: String, scale: Double, languageCorrection: Bool) throws -> Pass {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = languageCorrection
        request.minimumTextHeight = 0
        request.customWords = ["SnapFlow", "CleanShot", "OCR", "WeChat", "微信"]
        if let supported = try? request.supportedRecognitionLanguages() {
            let preferred = ["zh-Hans", "zh-Hant", "en-US"].filter { supported.contains($0) }
            if !preferred.isEmpty { request.recognitionLanguages = preferred }
        }
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let observations = request.results ?? []
        let sorted = observations.sorted { lhs, rhs in
            let verticalDifference = lhs.boundingBox.minY - rhs.boundingBox.minY
            if abs(verticalDifference) > 0.008 { return lhs.boundingBox.minY > rhs.boundingBox.minY }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }
        var weightedConfidence = 0.0
        var characterCount = 0
        let lines = sorted.compactMap { observation -> String? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            weightedConfidence += Double(candidate.confidence) * Double(candidate.string.count)
            characterCount += candidate.string.count
            return candidate.string
        }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let confidence = characterCount == 0 ? 0 : weightedConfidence / Double(characterCount)
        return Pass(
            text: text,
            confidence: confidence,
            attempt: OCRAttempt(strategy: strategy, scale: scale, confidence: confidence, characters: text.count)
        )
    }

    private static func enhancementScale(width: Int, height: Int) -> Double {
        guard width < 768 || height < 256 else { return 1 }
        let desired = max(2, ceil(160 / Double(max(height, 1))))
        let bounded = min(4, desired)
        let pixelLimited = min(4096 / Double(max(width, 1)), 4096 / Double(max(height, 1)))
        return max(1, min(bounded, pixelLimited))
    }

    private static func resize(_ image: CGImage, scale: Double) -> CGImage? {
        guard scale > 1 else { return image }
        let width = Int((Double(image.width) * scale).rounded())
        let height = Int((Double(image.height) * scale).rounded())
        guard width > 0, height > 0, width * height <= 50_000_000,
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static func normalize(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let controls = CIFilter(name: "CIColorControls") else { return nil }
        controls.setValue(input, forKey: kCIInputImageKey)
        controls.setValue(0.0, forKey: kCIInputSaturationKey)
        controls.setValue(1.3, forKey: kCIInputContrastKey)
        controls.setValue(0.02, forKey: kCIInputBrightnessKey)
        guard let output = controls.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }

    static func cleanOCRText(_ raw: String) -> String {
        func isChineseJoinable(_ ch: Character) -> Bool {
            let chinesePunctuation = "，。！？：；、（）《》【】「」『』〈〉—…·￥％＃＠＆＊～＋－＝"
            if chinesePunctuation.contains(ch) { return true }
            guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count <= 2 else { return false }
            let v = scalar.value
            return (0x3400...0x4DBF).contains(v)
                || (0x4E00...0x9FFF).contains(v)
                || (0xF900...0xFAFF).contains(v)
                || (0x20000...0x2FA1F).contains(v)
                || (0x3001...0x303F).contains(v)
        }
        return raw.components(separatedBy: "\n").map { line in
            let chars = Array(line)
            var out = ""
            var i = 0
            while i < chars.count {
                let ch = chars[i]
                if ch.isWhitespace {
                    var j = i
                    while j < chars.count, chars[j].isWhitespace { j += 1 }
                    if let prev = out.last, j < chars.count, isChineseJoinable(prev), isChineseJoinable(chars[j]) {
                    } else if j < chars.count, !out.isEmpty {
                        out.append(" ")
                    }
                    i = j
                } else {
                    out.append(ch)
                    i += 1
                }
            }
            return out
        }.joined(separator: "\n")
    }

    @MainActor
    @discardableResult
    static func copyText(_ text: String) -> Bool {
        let cleaned = cleanOCRText(text)
        guard !cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let pasteboard = NSPasteboard.general
        for attempt in 0..<5 {
            pasteboard.clearContents()
            if pasteboard.setString(cleaned, forType: .string), pasteboard.string(forType: .string) == cleaned {
                return true
            }
            if attempt < 4 { usleep(60_000) }
        }
        return false
    }

    @MainActor
    @discardableResult
    static func copyForAI(image: NSImage, text: String, sourceURL: URL? = nil) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let payload = "以下是同一张截图的本机 OCR 文本，可用于理解图片内容：\n\n\(trimmed)"
        var objects: [NSPasteboardWriting] = [image, payload as NSString]
        if let sourceURL { objects.append(sourceURL as NSURL) }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.writeObjects(objects)
    }
}
