import AppKit
import SwiftUI

struct AnnotationCanvasRepresentable: NSViewRepresentable {
    let document: CaptureDocument
    let tool: AnnotationKind
    let color: NSColor
    let lineWidth: Double
    let onEditText: (UUID) -> Void

    func makeNSView(context: Context) -> AnnotationCanvas {
        let view = AnnotationCanvas(document: document)
        view.onEditText = onEditText
        return view
    }

    func updateNSView(_ view: AnnotationCanvas, context: Context) {
        view.tool = tool
        view.color = color
        view.lineWidth = lineWidth
        view.onEditText = onEditText
        view.needsDisplay = true
    }
}

final class AnnotationCanvas: NSView {
    let document: CaptureDocument
    var tool: AnnotationKind = .arrow
    var color = NSColor.systemRed
    var lineWidth = 5.0
    var onEditText: ((UUID) -> Void)?

    private var dragStart = CGPoint.zero
    private var activeID: UUID?
    private var originalAnnotation: Annotation?
    private var isMoving = false

    init(document: CaptureDocument) {
        self.document = document
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.13, alpha: 1).cgColor
        setAccessibilityEnabled(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("截图标注画布")
        setAccessibilityHelp("先通过工具栏选择工具。选中标注后可用方向键移动，Shift 加速，Delete 删除")
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        layer?.backgroundColor = NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.13, alpha: 1).cgColor
        let output = CaptureRenderer.render(document: document)
        let fit = fittedRect(for: output.size)
        NSGraphicsContext.current?.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.shadowBlurRadius = 18
        shadow.shadowOffset = CGSize(width: 0, height: -5)
        shadow.set()
        NSColor.white.setFill()
        NSBezierPath(rect: fit).fill()
        NSGraphicsContext.current?.restoreGraphicsState()
        output.draw(in: fit, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: [.interpolation: NSImageInterpolation.high])

        if let selectedID = document.selectedAnnotationID,
           let annotation = document.annotations.first(where: { $0.id == selectedID }) {
            let rect = viewRect(for: annotation.bounds, fit: fit, padding: document.style.padding)
            NSColor.systemBlue.setStroke()
            let path = NSBezierPath(rect: rect)
            path.lineWidth = 1.5
            path.setLineDash([5, 4], count: 2, phase: 0)
            path.stroke()
        }

        if let crop = document.pendingCrop {
            let rect = viewRect(for: crop, fit: fit, padding: document.style.padding)
            NSColor.systemYellow.withAlphaComponent(0.12).setFill()
            NSBezierPath(rect: rect).fill()
            NSColor.systemYellow.setStroke()
            let path = NSBezierPath(rect: rect)
            path.lineWidth = 2
            path.setLineDash([6, 4], count: 2, phase: 0)
            path.stroke()
        }
        updateAccessibility()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        let fit = fittedRect(for: CaptureRenderer.outputSize(for: document))
        guard let sourcePoint = sourcePoint(from: point, fit: fit, padding: document.style.padding) else { return }
        dragStart = sourcePoint
        isMoving = false

        if tool == .select {
            if let hit = document.annotations.last(where: { $0.contains(sourcePoint) }) {
                document.selectedAnnotationID = hit.id
                activeID = hit.id
                originalAnnotation = hit
                isMoving = true
                document.checkpoint()
                if event.clickCount == 2, hit.kind == .text {
                    onEditText?(hit.id)
                }
            } else {
                document.selectedAnnotationID = nil
                activeID = nil
            }
        } else if tool == .crop {
            document.pendingCrop = CGRect(origin: sourcePoint, size: .zero)
            document.selectedAnnotationID = nil
        } else if tool == .text {
            document.checkpoint()
            let annotation = Annotation(
                kind: .text,
                start: sourcePoint,
                end: sourcePoint,
                color: RGBAColor(color),
                lineWidth: lineWidth,
                text: "双击编辑文字",
                fontSize: max(18, lineWidth * 6)
            )
            document.annotations.append(annotation)
            document.selectedAnnotationID = annotation.id
            activeID = annotation.id
            onEditText?(annotation.id)
        } else if tool == .counter {
            document.checkpoint()
            let annotation = Annotation(
                kind: .counter,
                start: sourcePoint,
                end: sourcePoint,
                color: RGBAColor(color),
                lineWidth: lineWidth,
                number: document.nextCounter
            )
            document.annotations.append(annotation)
            document.nextCounter += 1
            document.selectedAnnotationID = annotation.id
            activeID = annotation.id
        } else {
            document.checkpoint()
            let annotation = Annotation(
                kind: tool,
                start: sourcePoint,
                end: sourcePoint,
                color: RGBAColor(color),
                lineWidth: lineWidth,
                points: tool == .pencil ? [sourcePoint] : []
            )
            document.annotations.append(annotation)
            document.selectedAnnotationID = annotation.id
            activeID = annotation.id
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let fit = fittedRect(for: CaptureRenderer.outputSize(for: document))
        guard let sourcePoint = sourcePoint(from: convert(event.locationInWindow, from: nil), fit: fit, padding: document.style.padding) else { return }
        if tool == .crop {
            document.pendingCrop = rect(from: dragStart, to: sourcePoint)
        } else if let activeID, let index = document.annotations.firstIndex(where: { $0.id == activeID }) {
            if isMoving, var original = originalAnnotation {
                let delta = CGPoint(x: sourcePoint.x - dragStart.x, y: sourcePoint.y - dragStart.y)
                original.offset(by: delta)
                document.annotations[index] = original
            } else {
                var annotation = document.annotations[index]
                annotation.end = sourcePoint
                if annotation.kind == .pencil { annotation.points.append(sourcePoint) }
                document.annotations[index] = annotation
            }
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if let activeID, let index = document.annotations.firstIndex(where: { $0.id == activeID }) {
            let annotation = document.annotations[index]
            if ![.text, .counter, .pencil].contains(annotation.kind), abs(annotation.end.x - annotation.start.x) < 3, abs(annotation.end.y - annotation.start.y) < 3 {
                document.annotations.remove(at: index)
                document.selectedAnnotationID = nil
            }
        }
        activeID = nil
        originalAnnotation = nil
        isMoving = false
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        switch tool {
        case .select: NSCursor.arrow.set()
        case .counter, .text: NSCursor.pointingHand.set()
        default: NSCursor.crosshair.set()
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51:
            document.deleteSelected()
        case 36, 76:
            if let crop = document.pendingCrop {
                document.checkpoint()
                document.crop(to: crop)
                document.status = "已裁切"
            }
        case 53:
            document.pendingCrop = nil
            document.selectedAnnotationID = nil
        case 123, 124, 125, 126:
            moveSelected(event.keyCode, step: event.modifierFlags.contains(.shift) ? 10 : 1)
        default:
            super.keyDown(with: event)
        }
        needsDisplay = true
    }

    private func updateAccessibility() {
        var value = "共 \(document.annotations.count) 个标注"
        if let selectedID = document.selectedAnnotationID,
           let selected = document.annotations.first(where: { $0.id == selectedID }) {
            value += "；已选\(selected.kind.title)"
        } else {
            value += "；当前未选中标注"
        }
        setAccessibilityValue(value)
    }

    private func moveSelected(_ keyCode: UInt16, step: Double) {
        guard document.selectedAnnotationID != nil else {
            NSSound.beep()
            return
        }
        let delta: CGPoint
        switch keyCode {
        case 123: delta = CGPoint(x: -step, y: 0)
        case 124: delta = CGPoint(x: step, y: 0)
        case 125: delta = CGPoint(x: 0, y: -step)
        case 126: delta = CGPoint(x: 0, y: step)
        default: return
        }
        document.moveSelected(by: delta)
        needsDisplay = true
    }

    private func fittedRect(for outputSize: CGSize) -> CGRect {
        let available = bounds.insetBy(dx: 24, dy: 24)
        guard outputSize.width > 0, outputSize.height > 0 else { return available }
        let scale = min(available.width / outputSize.width, available.height / outputSize.height)
        let size = CGSize(width: outputSize.width * scale, height: outputSize.height * scale)
        return CGRect(
            x: available.midX - size.width / 2,
            y: available.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    private func sourcePoint(from point: CGPoint, fit: CGRect, padding: Double) -> CGPoint? {
        guard fit.width > 0, fit.height > 0 else { return nil }
        let output = CaptureRenderer.outputSize(for: document)
        let scale = fit.width / output.width
        return CGPoint(
            x: (point.x - fit.minX) / scale - padding,
            y: (point.y - fit.minY) / scale - padding
        )
    }

    private func viewRect(for sourceRect: CGRect, fit: CGRect, padding: Double) -> CGRect {
        let output = CaptureRenderer.outputSize(for: document)
        let scale = fit.width / output.width
        return CGRect(
            x: fit.minX + (sourceRect.minX + padding) * scale,
            y: fit.minY + (sourceRect.minY + padding) * scale,
            width: sourceRect.width * scale,
            height: sourceRect.height * scale
        )
    }

    private func rect(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
    }
}
