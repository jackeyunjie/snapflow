import AppKit
import CoreText

struct TextLayout {
    static func font(for annotation: Annotation) -> NSFont {
        let size = annotation.fontSize
        let base: NSFont
        switch annotation.fontName ?? "System" {
        case "Rounded":
            let system = NSFont.systemFont(ofSize: size, weight: .semibold)
            if let descriptor = system.fontDescriptor.withDesign(.rounded), let rounded = NSFont(descriptor: descriptor, size: size) {
                base = rounded
            } else {
                base = system
            }
        case "Serif": base = NSFont(name: "Times New Roman", size: size) ?? NSFont.systemFont(ofSize: size)
        case "Monospaced": base = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        default: base = NSFont.systemFont(ofSize: size)
        }
        return annotation.isBold ?? true ? NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask) : base
    }

    static func bounds(for annotation: Annotation) -> CGRect {
        let attributes = attributes(for: annotation, color: .black)
        let lines = annotation.text.split(separator: "\n", omittingEmptySubsequences: false)
        let naturalWidth = lines.map { line in
            NSAttributedString(string: String(line), attributes: attributes).size().width
        }.max() ?? annotation.fontSize
        let width = min(4096, max(annotation.fontSize, annotation.textWidth ?? naturalWidth))
        let attributed = NSAttributedString(string: annotation.text, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let measured = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: 0),
            nil,
            CGSize(width: width, height: 32_768),
            nil
        )
        return CGRect(
            x: annotation.start.x,
            y: annotation.start.y,
            width: ceil(width),
            height: min(32_768, ceil(max(annotation.fontSize * 1.2, measured.height)))
        )
    }

    static func draw(_ annotation: Annotation, color: NSColor) {
        guard let context = NSGraphicsContext.current else { return }
        let rect = bounds(for: annotation)
        let attributed = NSAttributedString(string: annotation.text, attributes: attributes(for: annotation, color: color))
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: rect, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        CTFrameDraw(frame, context.cgContext)
    }

    private static func attributes(for annotation: Annotation, color: NSColor) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        return [
            .font: font(for: annotation),
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
    }
}
