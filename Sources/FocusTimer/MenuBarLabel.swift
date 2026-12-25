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
func menuBarLabel(for s: Status) -> MenuBarLabel {
    let (icon, text) = iconAndText(for: s)
    return MenuBarLabel(icon: icon, text: text, title: s.title)
}

/// A task session shows the current task only.
func menuBarLabel(for s: TaskStatus) -> MenuBarLabel {
    let steps = Int((s.fraction * Double(MenuBarIcon.steps)).rounded(.up))
    let title = [s.title, s.task].compactMap { $0 }.joined(separator: ": ")
    if s.resting { return MenuBarLabel(icon: .symbol("cup.and.saucer"), text: short(s.remaining), title: title) }
    switch s.state {
    case .plan, .over, .rest: return MenuBarLabel(icon: .ring(steps: 0, dashed: false), text: nil, title: title)
    case .running, .between: return MenuBarLabel(icon: .ring(steps: steps, dashed: false), text: short(s.remaining), title: title)
    case .timesUp:
        let over = s.over < 60 ? "+\(s.over)s" : "+\(s.over / 60)m"
        return MenuBarLabel(icon: .ring(steps: steps, dashed: true), text: over, title: title)
    case .paused, .noAnswer: return MenuBarLabel(icon: .symbol("pause"), text: nil, title: title)
    }
}

struct MenuBarLabel: Equatable {
    var icon: MenuBarIcon
    var text: String?
    var title: String
}

private func short(_ seconds: Int) -> String {
    seconds > 60 ? "\(Int((Double(seconds) / 60).rounded(.up)))m" : "\(seconds)s"
}

private func iconAndText(for s: Status) -> (icon: MenuBarIcon, text: String?) {
    let left = short(s.remaining)
    let steps = Int((s.fraction * Double(MenuBarIcon.steps)).rounded(.up))
    switch s.mode {
    case .focus, .repaying: return (.ring(steps: steps, dashed: false), left)
    case .borrowed: return (.ring(steps: steps, dashed: true), left)
    case .rest: return (.symbol("cup.and.saucer"), left)
    case .paused: return (.symbol("pause"), nil)
    case .off: return (.ring(steps: 0, dashed: false), nil)
    }
}
