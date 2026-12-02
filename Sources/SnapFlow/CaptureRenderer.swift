import AppKit
import CoreImage

enum CaptureRenderer {
    static func outputSize(for document: CaptureDocument) -> CGSize {
        CGSize(
            width: document.image.size.width + document.style.padding * 2,
            height: document.image.size.height + document.style.padding * 2
        )
    }

    static func render(document: CaptureDocument) -> NSImage {
        let size = outputSize(for: document)
        let roundedWidth = size.width.rounded()
        let roundedHeight = size.height.rounded()
        guard roundedWidth.isFinite,
              roundedHeight.isFinite,
              roundedWidth > 0,
              roundedHeight > 0,
              roundedWidth <= 32_768,
              roundedHeight <= 32_768,
              roundedWidth * roundedHeight <= 50_000_000 else {
            return NSImage()
        }
        let width = Int(roundedWidth)
        let height = Int(roundedHeight)
        return makeBitmap(width: width, height: height) {
            let outputRect = CGRect(x: 0, y: 0, width: width, height: height)
            let style = document.style
            if style.background != .transparent {
                let gradient = NSGradient(colors: style.background.colors)
                gradient?.draw(in: outputRect, angle: 38)
            }

            let contentRect = CGRect(
                x: style.padding,
                y: style.padding,
                width: document.image.size.width,
                height: document.image.size.height
            )
            let rounded = NSBezierPath(roundedRect: contentRect, xRadius: style.cornerRadius, yRadius: style.cornerRadius)
            if style.shadow > 0 {
                NSGraphicsContext.current?.saveGraphicsState()
                NSGraphicsContext.current?.shouldAntialias = true
                let shadow = NSShadow()
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.45 * style.shadow)
                shadow.shadowBlurRadius = 42 * style.shadow
                shadow.shadowOffset = CGSize(width: 0, height: -12 * style.shadow)
                shadow.set()
                NSColor.white.setFill()
                rounded.fill()
                NSGraphicsContext.current?.restoreGraphicsState()
            }

            NSGraphicsContext.current?.saveGraphicsState()
            rounded.addClip()
            document.image.draw(
                in: contentRect,
                from: .zero,
                operation: .sourceOver,
                fraction: 1,
                respectFlipped: false,
                hints: [.interpolation: NSImageInterpolation.high]
            )
            NSGraphicsContext.current?.restoreGraphicsState()

            NSGraphicsContext.current?.saveGraphicsState()
            NSGraphicsContext.current?.cgContext.translateBy(x: style.padding, y: style.padding)
            for annotation in document.annotations {
                draw(annotation: annotation, sourceImage: document.image)
            }
            NSGraphicsContext.current?.restoreGraphicsState()
        }
    }

    static func pngData(for image: NSImage) -> Data? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])
    }

    static func jpegData(for image: NSImage) -> Data? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cgImage).representation(
            using: .jpeg,
            properties: [.compressionFactor: 0.92]
        )
    }

    static func makeBitmap(width: Int, height: Int, drawing: () -> Void) -> NSImage {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return NSImage() }
        let image = NSImage(size: NSSize(width: width, height: height))
        image.addRepresentation(bitmap)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        drawing()
        NSGraphicsContext.restoreGraphicsState()
        return image
    }

    private static func draw(annotation: Annotation, sourceImage: NSImage) {
        let color = annotation.color.nsColor
        let context = NSGraphicsContext.current
        context?.saveGraphicsState()
        context?.shouldAntialias = true
        defer { context?.restoreGraphicsState() }

        switch annotation.kind {
        case .arrow:
            let path = NSBezierPath()
            path.move(to: annotation.start)
            path.line(to: annotation.end)
            path.lineWidth = annotation.lineWidth
            path.lineCapStyle = .round
            color.setStroke()
            path.stroke()
            let angle = atan2(annotation.end.y - annotation.start.y, annotation.end.x - annotation.start.x)
            let length = max(18, annotation.lineWidth * 4)
            let left = CGPoint(
                x: annotation.end.x - cos(angle - .pi / 6) * length,
                y: annotation.end.y - sin(angle - .pi / 6) * length
            )
            let right = CGPoint(
                x: annotation.end.x - cos(angle + .pi / 6) * length,
                y: annotation.end.y - sin(angle + .pi / 6) * length
            )
            let head = NSBezierPath()
            head.move(to: left)
            head.line(to: annotation.end)
            head.line(to: right)
            head.close()
            color.setFill()
            head.fill()
        case .rectangle, .highlighter:
            let rect = normalized(annotation.start, annotation.end)
            let path = NSBezierPath(rect: rect)
            path.lineWidth = annotation.lineWidth
            if annotation.kind == .highlighter {
                color.withAlphaComponent(color.alphaComponent * 0.35).setFill()
                path.fill()
            } else {
                color.setStroke()
                path.stroke()
            }
        case .ellipse:
            let path = NSBezierPath(ovalIn: normalized(annotation.start, annotation.end))
            path.lineWidth = annotation.lineWidth
            color.setStroke()
            path.stroke()
        case .text:
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.boldSystemFont(ofSize: annotation.fontSize),
                .foregroundColor: color,
                .backgroundColor: NSColor.black.withAlphaComponent(0.001)
            ]
            NSAttributedString(string: annotation.text, attributes: attributes).draw(at: annotation.start)
        case .counter:
            let radius = max(20, annotation.lineWidth * 4)
            let center = annotation.start
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.boldSystemFont(ofSize: radius * 1.05),
                .foregroundColor: NSColor.white
            ]
            let string = NSAttributedString(string: "\(annotation.number)", attributes: attributes)
            let textRect = CGRect(
                x: center.x - string.size().width / 2,
                y: center.y - string.size().height / 2,
                width: string.size().width,
                height: string.size().height
            )
            string.draw(in: textRect)
        case .pencil:
            let points = annotation.points.isEmpty ? [annotation.start, annotation.end] : annotation.points
            guard let first = points.first else { return }
            let path = NSBezierPath()
            path.move(to: first)
            for point in points.dropFirst() { path.line(to: point) }
            path.lineWidth = annotation.lineWidth
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            color.setStroke()
            path.stroke()
        case .pixelate:
            drawPixelated(rect: normalized(annotation.start, annotation.end), sourceImage: sourceImage)
        case .select, .crop:
            break
        }
    }

    private static func drawPixelated(rect: CGRect, sourceImage: NSImage) {
        guard rect.width > 2, rect.height > 2,
              let source = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let imageBounds = CGRect(origin: .zero, size: sourceImage.size)
        let clipped = rect.intersection(imageBounds)
        guard !clipped.isNull, clipped.width > 1, clipped.height > 1 else { return }
        let crop = CGRect(
            x: clipped.minX,
            y: sourceImage.size.height - clipped.maxY,
            width: clipped.width,
            height: clipped.height
        ).integral
        guard let subimage = source.cropping(to: crop) else { return }
        let ciImage = CIImage(cgImage: subimage)
        let filter = CIFilter(name: "CIPixellate")
        filter?.setValue(ciImage, forKey: kCIInputImageKey)
        filter?.setValue(CIVector(x: ciImage.extent.midX, y: ciImage.extent.midY), forKey: kCIInputCenterKey)
        filter?.setValue(max(8, min(clipped.width, clipped.height) / 9), forKey: kCIInputScaleKey)
        guard let output = filter?.outputImage else { return }
        let context = CIContext()
        guard let rendered = context.createCGImage(output, from: ciImage.extent) else { return }
        let image = NSImage(cgImage: rendered, size: clipped.size)
        image.draw(in: clipped, from: .zero, operation: .copy, fraction: 1)
    }

    private static func normalized(_ start: CGPoint, _ end: CGPoint) -> CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }
}
