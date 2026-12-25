import AppKit
import FocusCore
import SwiftUI

// Ink, one warm accent for focus, one cool tone for rest. Everything else is a tint of ink.
extension Color {
    private init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { look in
            let v = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double(v >> 16) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, alpha: 1)
        })
    }

    static let paper = Color(light: 0xFBFBFA, dark: 0x161617)
    static let ink = Color(light: 0x1D1D1F, dark: 0xF5F5F7)
    static let quiet = Color(light: 0x6E6E73, dark: 0x98989D)
    static let focus = Color(light: 0xF2590D, dark: 0xFF6B21)
    static let rest = Color(light: 0x2A9D8F, dark: 0x4DB6A9)
    static let restSoft = rest.opacity(0.65)
    static let hairline = ink.opacity(0.1)
    /// Time on tasks in Insights, next to the clock's full accent.
    static let tasks = focus.opacity(0.56)
}

/// The main action is solid ink; everything else is plain text until the pointer is over it.
struct QuietButton: ButtonStyle {
    var solid = false
    /// Narrower, so three fit side by side in the popover.
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration, solid: solid, compact: compact)
    }

    private struct Label: View {
        let configuration: Configuration
        let solid: Bool
        let compact: Bool
        @State private var over = false

        var body: some View {
            configuration.label
                .font(.system(size: compact ? 13 : 14, weight: .medium)).lineLimit(1).fixedSize()
                .foregroundStyle(solid ? Color.paper : .ink)
                .padding(.horizontal, compact ? (solid ? 16 : 10) : solid ? 28 : 16).frame(height: compact ? 32 : 36)
                .background(solid ? Color.ink : .ink.opacity(over ? 0.1 : 0.05), in: .capsule)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(.capsule)
                .onHover { over = $0 }
        }
    }
}
