import AppKit
import Vision

enum OCRError: LocalizedError {
    case invalidImage
    case noText
    case recognitionFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidImage: "无法读取用于 OCR 的图片。"
        case .noText: "没有识别到文字，剪贴板未被修改。"
        case .recognitionFailed(let message): "本机识别失败：\(message)"
        }
    }
}

struct OCRService {
    static func recognize(image: NSImage) async throws -> String {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw OCRError.invalidImage
        }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.minimumTextHeight = 0.008
                request.customWords = ["SnapFlow", "CleanShot", "OCR"]
                if let supported = try? request.supportedRecognitionLanguages() {
                    let preferred = ["zh-Hans", "zh-Hant", "en-US"].filter { supported.contains($0) }
                    if !preferred.isEmpty { request.recognitionLanguages = preferred }
                }
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    let observations = request.results ?? []
                    let lines = observations.sorted { lhs, rhs in
                        let verticalDifference = lhs.boundingBox.minY - rhs.boundingBox.minY
                        if abs(verticalDifference) > 0.008 {
                            return lhs.boundingBox.minY > rhs.boundingBox.minY
                        }
                        return lhs.boundingBox.minX < rhs.boundingBox.minX
                    }.compactMap { $0.topCandidates(1).first?.string }
                    let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.isEmpty {
                        continuation.resume(throwing: OCRError.noText)
                    } else {
                        continuation.resume(returning: text)
                    }
                } catch {
                    continuation.resume(throwing: OCRError.recognitionFailed(error.localizedDescription))
                }
            }
        }
    }

    @MainActor
    @discardableResult
    static func copyText(_ text: String) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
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
