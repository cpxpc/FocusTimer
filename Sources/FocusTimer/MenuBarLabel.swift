import AppKit
import FocusCore

enum MenuBarIcon: Equatable {
    /// A ring with the part that is left drawn solid, in steps fine enough for 16 points.
    case ring(steps: Int, dashed: Bool)
    case symbol(String)

    static let steps = 48

    var image: NSImage? {
        switch self {
        case .symbol(let name):
            return NSImage(systemSymbolName: name, accessibilityDescription: nil)
        case .ring(let steps, let dashed):
            let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
                func arc(_ turn: Double, _ alpha: Double) {
                    let path = NSBezierPath()
                    path.appendArc(withCenter: NSPoint(x: 8, y: 8), radius: 6, startAngle: 90, endAngle: 90 - 359.9 * turn, clockwise: true)
                    path.lineWidth = 2
                    if dashed { path.setLineDash([2, 1.6], count: 2, phase: 0) }
                    NSColor.black.withAlphaComponent(alpha).setStroke()
                    path.stroke()
                }
                arc(1, 0.3)
                if steps > 0 { arc(Double(steps) / Double(Self.steps), 1) }
                return true
            }
            image.isTemplate = true
            return image
        }
    }
}

/// What the menu bar shows. Minutes are enough until the last one; ticking seconds pull the eye.
func menuBarLabel(for s: Status) -> (icon: MenuBarIcon, text: String?) {
    let left = s.remaining > 60 ? "\(Int((Double(s.remaining) / 60).rounded(.up)))m" : "\(s.remaining)s"
    let steps = Int((s.fraction * Double(MenuBarIcon.steps)).rounded(.up))
    switch s.mode {
    case .focus, .repaying: return (.ring(steps: steps, dashed: false), left)
    case .borrowed: return (.ring(steps: steps, dashed: true), left)
    case .rest: return (.symbol("cup.and.saucer"), left)
    case .paused: return (.symbol("pause"), nil)
    case .off: return (.ring(steps: 0, dashed: false), nil)
    }
}
