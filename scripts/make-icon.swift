// Draws the app icon and writes it as an .iconset folder: swift make-icon.swift <folder>
import AppKit

let folder = CommandLine.arguments[1]
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = points * scale, s = Double(px)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let tile = NSRect(x: 0, y: 0, width: s, height: s).insetBy(dx: s * 0.1, dy: s * 0.1)
        NSColor(white: 0.985, alpha: 1).setFill()
        NSBezierPath(roundedRect: tile, xRadius: s * 0.18, yRadius: s * 0.18).fill()
        func arc(_ end: Double, _ width: Double, _ color: NSColor) {
            let p = NSBezierPath()
            p.appendArc(withCenter: NSPoint(x: s / 2, y: s / 2), radius: s * 0.24, startAngle: 90, endAngle: end, clockwise: true)
            p.lineWidth = s * width
            p.lineCapStyle = .round
            color.setStroke()
            p.stroke()
        }
        arc(-269.9, 0.012, NSColor(white: 0.1, alpha: 0.25))
        arc(-170, 0.035, NSColor(srgbRed: 0.95, green: 0.35, blue: 0.05, alpha: 1))
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
    }
}
