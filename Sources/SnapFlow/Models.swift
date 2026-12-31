import AppKit

struct RGBAColor: Codable, Equatable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    static let red = RGBAColor(red: 0.98, green: 0.22, blue: 0.28, alpha: 1)
    static let yellow = RGBAColor(red: 1, green: 0.78, blue: 0.18, alpha: 1)
    static let white = RGBAColor(red: 1, green: 1, blue: 1, alpha: 1)

    var nsColor: NSColor {
        NSColor(calibratedRed: red, green: green, blue: blue, alpha: alpha)
    }

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init(_ color: NSColor) {
        let converted = color.usingColorSpace(.deviceRGB) ?? .systemRed
        red = converted.redComponent
        green = converted.greenComponent
        blue = converted.blueComponent
        alpha = converted.alphaComponent
    }
}

enum AnnotationKind: String, Codable, CaseIterable {
    case select
    case arrow
    case rectangle
    case ellipse
    case text
    case counter
    case highlighter
    case pencil
    case pixelate
    case crop

    var title: String {
        switch self {
        case .select: "选择"
        case .arrow: "箭头"
        case .rectangle: "矩形"
        case .ellipse: "椭圆"
        case .text: "文字"
        case .counter: "序号"
        case .highlighter: "高亮"
        case .pencil: "画笔"
        case .pixelate: "马赛克"
        case .crop: "裁切"
        }
    }
}

struct Annotation: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: AnnotationKind
    var start: CGPoint
    var end: CGPoint
    var color = RGBAColor.red
    var lineWidth: Double = 5
    var text = "输入文字"
    var fontSize: Double = 30
    var textWidth: Double? = nil
    var fontName: String? = nil
    var isBold: Bool? = nil
    var number = 1
    var points: [CGPoint] = []

    init(
        id: UUID = UUID(),
        kind: AnnotationKind,
        start: CGPoint,
        end: CGPoint? = nil,
        color: RGBAColor = .red,
        lineWidth: Double = 5,
        text: String = "输入文字",
        fontSize: Double = 30,
        textWidth: Double? = nil,
        fontName: String? = nil,
        isBold: Bool? = nil,
        number: Int = 1,
        points: [CGPoint] = []
    ) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end ?? start
        self.color = color
        self.lineWidth = lineWidth
        self.text = text
        self.fontSize = fontSize
        self.textWidth = textWidth
        self.fontName = fontName
        self.isBold = isBold
        self.number = number
        self.points = points
    }

    var bounds: CGRect {
        var rect: CGRect
        switch kind {
        case .text:
            rect = TextLayout.bounds(for: self)
        case .counter:
            let radius = max(20, lineWidth * 4)
            rect = CGRect(x: start.x - radius, y: start.y - radius, width: radius * 2, height: radius * 2)
        case .pencil:
            let all = points.isEmpty ? [start, end] : points
            let xs = all.map(\.x)
            let ys = all.map(\.y)
            rect = CGRect(
                x: xs.min() ?? start.x,
                y: ys.min() ?? start.y,
                width: (xs.max() ?? start.x) - (xs.min() ?? start.x),
                height: (ys.max() ?? start.y) - (ys.min() ?? start.y)
            )
        default:
            rect = CGRect(
                x: min(start.x, end.x),
                y: min(start.y, end.y),
                width: abs(end.x - start.x),
                height: abs(end.y - start.y)
            )
        }
        return rect.insetBy(dx: -max(8, lineWidth), dy: -max(8, lineWidth))
    }

    func contains(_ point: CGPoint) -> Bool {
        bounds.contains(point)
    }

    mutating func offset(by delta: CGPoint) {
        start = start.applying(CGAffineTransform(translationX: delta.x, y: delta.y))
        end = end.applying(CGAffineTransform(translationX: delta.x, y: delta.y))
        points = points.map { $0.applying(CGAffineTransform(translationX: delta.x, y: delta.y)) }
    }
}

enum BackgroundPreset: String, Codable, CaseIterable {
    case midnight
    case aurora
    case sunset
    case paper
    case transparent

    var title: String {
        switch self {
        case .midnight: "深夜蓝"
        case .aurora: "极光"
        case .sunset: "落日"
        case .paper: "纸白"
        case .transparent: "无背景"
        }
    }

    var colors: [NSColor] {
        switch self {
        case .midnight: [NSColor(calibratedRed: 0.07, green: 0.09, blue: 0.20, alpha: 1), NSColor(calibratedRed: 0.25, green: 0.17, blue: 0.52, alpha: 1)]
        case .aurora: [NSColor(calibratedRed: 0.08, green: 0.62, blue: 0.63, alpha: 1), NSColor(calibratedRed: 0.29, green: 0.23, blue: 0.64, alpha: 1)]
        case .sunset: [NSColor(calibratedRed: 1.00, green: 0.47, blue: 0.38, alpha: 1), NSColor(calibratedRed: 0.55, green: 0.20, blue: 0.52, alpha: 1)]
        case .paper: [NSColor(calibratedWhite: 0.96, alpha: 1), NSColor(calibratedWhite: 0.88, alpha: 1)]
        case .transparent: [.clear]
        }
    }
}

struct CanvasStyle: Codable, Equatable {
    var background: BackgroundPreset = .midnight
    var padding: Double = 0
    var cornerRadius: Double = 0
    var shadow: Double = 0
}

struct CaptureItem: Identifiable, Equatable {
    var id: String
    var url: URL
    var createdAt: Date
    var pixelSize: CGSize
    var source: CaptureSource = .imported
}

enum CaptureSource: String, Codable {
    case area
    case fullscreen
    case window
    case clipboard
    case imported
    case sample
    case scrolling
}

enum AreaActionKind: String, Codable {
    case copyImage
    case annotate
    case ocrText
}

struct CaptureResult {
    let image: NSImage
    let source: CaptureSource
    let region: CGRect?
    let displayID: UInt32?
    let actionKind: AreaActionKind

    init(image: NSImage, source: CaptureSource, region: CGRect? = nil, displayID: UInt32? = nil, actionKind: AreaActionKind = .copyImage) {
        self.image = image
        self.source = source
        self.region = region
        self.displayID = displayID
        self.actionKind = actionKind
    }
}

enum CaptureError: LocalizedError, Equatable {
    case displayUnavailable
    case windowUnavailable
    case invalidSelection
    case permissionRequired
    case captureFailed(String)

    var errorDescription: String? {
        switch self {
        case .displayUnavailable: "找不到当前显示器。"
        case .windowUnavailable: "这个窗口已经关闭或不再可截取。"
        case .invalidSelection: "框选区域太小，请重新拖拽。"
        case .permissionRequired: "需要屏幕录制权限。请在系统设置 › 隐私与安全性 › 屏幕录制与系统音频中允许瞬图。"
        case .captureFailed(let message): message
        }
    }
}

final class CaptureDocument: ObservableObject {
    @Published private(set) var image: NSImage
    @Published var annotations: [Annotation] = []
    @Published var style = CanvasStyle()
    @Published var nextCounter = 1
    @Published var pendingCrop: CGRect?
    @Published var selectedAnnotationID: UUID?
    @Published var status = ""

    private struct Snapshot {
        let image: NSImage
        let annotations: [Annotation]
        let style: CanvasStyle
        let nextCounter: Int

        var estimatedBytes: Int {
            Int(image.size.width * image.size.height * 4)
        }
    }

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []

    init(image: NSImage) {
        self.image = image
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    private var snapshot: Snapshot {
        Snapshot(image: image, annotations: annotations, style: style, nextCounter: nextCounter)
    }

    func checkpoint() {
        undoStack.append(snapshot)
        if undoStack.count > 60 { undoStack.removeFirst() }
        redoStack.removeAll()
        trimHistory()
        objectWillChange.send()
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(snapshot)
        trimHistory()
        restore(previous)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(snapshot)
        trimHistory()
        restore(next)
    }

    private func trimHistory() {
        let maximumBytes = 256 * 1024 * 1024
        while undoStack.count > 1 && undoStack.reduce(0, { $0 + $1.estimatedBytes }) > maximumBytes {
            undoStack.removeFirst()
        }
        while redoStack.count > 1 && redoStack.reduce(0, { $0 + $1.estimatedBytes }) > maximumBytes {
            redoStack.removeFirst()
        }
    }

    private func restore(_ snapshot: Snapshot) {
        image = snapshot.image
        annotations = snapshot.annotations
        style = snapshot.style
        nextCounter = snapshot.nextCounter
        pendingCrop = nil
        objectWillChange.send()
    }

    func deleteSelected() {
        guard let selectedAnnotationID, annotations.contains(where: { $0.id == selectedAnnotationID }) else { return }
        checkpoint()
        annotations.removeAll { $0.id == selectedAnnotationID }
        self.selectedAnnotationID = nil
    }

    @discardableResult
    func moveSelected(by delta: CGPoint) -> Bool {
        guard let selectedAnnotationID,
              let index = annotations.firstIndex(where: { $0.id == selectedAnnotationID }) else { return false }
        checkpoint()
        annotations[index].offset(by: delta)
        return true
    }

    @discardableResult
    func crop(to requestedRect: CGRect) -> Bool {
        let bounds = CGRect(origin: .zero, size: image.size)
        let rect = requestedRect.standardized.intersection(bounds)
        guard rect.width >= 2, rect.height >= 2,
              let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        let topLeftRect = CGRect(
            x: rect.minX,
            y: bounds.height - rect.maxY,
            width: rect.width,
            height: rect.height
        ).integral
        guard let cropped = source.cropping(to: topLeftRect) else { return false }
        image = NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
        let delta = CGPoint(x: -rect.minX, y: -rect.minY)
        annotations = annotations.map { annotation in
            var moved = annotation
            moved.offset(by: delta)
            return moved
        }
        pendingCrop = nil
        return true
    }
}
