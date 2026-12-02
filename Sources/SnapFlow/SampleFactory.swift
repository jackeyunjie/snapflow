import AppKit

enum SampleFactory {
    static func makeImage() -> NSImage {
        CaptureRenderer.makeBitmap(width: 1200, height: 760) {
            NSColor(calibratedRed: 0.92, green: 0.94, blue: 0.98, alpha: 1).setFill()
            NSBezierPath(rect: CGRect(x: 0, y: 0, width: 1200, height: 760)).fill()

            let window = NSBezierPath(roundedRect: CGRect(x: 90, y: 70, width: 1020, height: 620), xRadius: 24, yRadius: 24)
            NSColor.white.setFill()
            window.fill()
            NSColor(calibratedWhite: 0.82, alpha: 1).setStroke()
            window.lineWidth = 2
            window.stroke()

            NSColor(calibratedRed: 0.10, green: 0.12, blue: 0.20, alpha: 1).setFill()
            NSBezierPath(rect: CGRect(x: 90, y: 610, width: 1020, height: 80)).fill()
            draw("SnapFlow  ·  截图工作台", at: CGPoint(x: 130, y: 635), size: 28, color: .white)

            draw("把截图变成清楚、好看的沟通", at: CGPoint(x: 140, y: 510), size: 44, color: NSColor(calibratedRed: 0.08, green: 0.10, blue: 0.18, alpha: 1))
            draw("Capture. Explain. Share.", at: CGPoint(x: 140, y: 462), size: 24, color: .systemBlue)
            draw("区域截图  /  窗口截图  /  本机 OCR", at: CGPoint(x: 140, y: 410), size: 23, color: .darkGray)

            let cards = [
                ("01", "截取画面", NSColor.systemBlue),
                ("02", "标注重点", NSColor.systemPurple),
                ("03", "立即分享", NSColor.systemOrange)
            ]
            for (index, card) in cards.enumerated() {
                let x = 140 + index * 310
                let rect = CGRect(x: x, y: 200, width: 280, height: 155)
                NSColor(calibratedWhite: 0.95, alpha: 1).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 18, yRadius: 18).fill()
                draw(card.0, at: CGPoint(x: x + 24, y: 295), size: 28, color: card.2)
                draw(card.1, at: CGPoint(x: x + 24, y: 240), size: 25, color: .black)
            }

            draw("OCR 示例：订单号 SF-20261202，识别结果保留在本机。", at: CGPoint(x: 140, y: 125), size: 22, color: .darkGray)
        }
    }

    private static func draw(_ text: String, at point: CGPoint, size: CGFloat, color: NSColor) {
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .medium),
            .foregroundColor: color
        ]).draw(at: point)
    }
}
