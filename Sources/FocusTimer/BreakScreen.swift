import AppKit
import Carbon.HIToolbox
import FocusCore
import Observation
import SwiftUI

/// Covers every display during a break. The panels take the keyboard without activating Focus Timer,
/// so the app underneath stays in front and gets the keyboard back when they go.
@MainActor
final class BreakScreen {
    @Observable final class Content {
        var status: Status?
        /// Whole seconds left to hold Esc. Nil when it isn't held.
        var hold: Int?
        /// Seconds until a break starts.
        var coming = 0
    }

    /// Seconds to hold Esc, long enough that it can't be a habit.
    static let holdTime = 5.0

    private let model: AppModel
    private let content = Content()
    private var covers: [Cover] = []
    private var heldSince: Date?
    private lazy var notice = NoticePanel(content: content)
    /// Called when a break takes over the screen.
    var onCover: () -> Void = {}
    /// The displays. Tests use a small area instead.
    var areas: () -> [NSRect] = { NSScreen.screens.map(\.frame) }
    /// The layers of loginwindow's windows on screen. Tests make them up.
    var loginLayers: () -> [Int] = { BreakScreen.readLoginLayers() }

    var isUp: Bool { content.status != nil }

    init(model: AppModel) { self.model = model }

    /// Runs on every tick of the clock, so whatever moved or took the keyboard is put right within a moment.
    func update(_ now: Date = Date()) {
        warn(now)
        guard let b = model.engine.breakDue(now), isUp || b.end.timeIntervalSince(now) > 2 else { return close() }
        if let h = heldSince, now.timeIntervalSince(h) >= Self.holdTime {
            heldSince = nil
            return model.leaveBreak() // Comes back here to close.
        }
        let s = model.engine.breakStatus(b, now), first = !isUp
        if s != content.status { content.status = s }
        let hold = heldSince.map { Int((Self.holdTime - now.timeIntervalSince($0)).rounded(.up)) }
        if hold != content.hold { content.hold = hold }
        if first { onCover() }
        cover(fade: first)
        keepOnTop()
    }

    private func cover(fade: Bool) {
        // A display was added, removed or rearranged.
        let wanted = areas()
        guard wanted != covers.map(\.frame) else { return }
        let old = covers
        covers = wanted.map { area in
            let c = Cover(area: area, content: content)
            c.onEsc = { [weak self] down in self?.heldSince = down ? Date() : nil }
            c.alphaValue = fade && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 1
            c.orderFrontRegardless()
            if c.alphaValue == 0 {
                NSAnimationContext.runAnimationGroup {
                    $0.duration = 0.6
                    c.animator().alphaValue = 1
                }
            }
            return c
        }
        heldSince = nil
        old.forEach { $0.orderOut(nil) }
    }

    private func keepOnTop() {
        // The lock screen has the keyboard, and must keep it.
        guard !Self.locked else { return heldSince = nil }
        // The Force Quit window opens far below a cover, so go under it while it is there.
        let forceQuit = Engine.forceQuitLayer(loginLayers(), cover: NSWindow.Level.screenSaver.rawValue)
        let level = forceQuit.map { NSWindow.Level($0 - 1) } ?? .screenSaver
        for c in covers where c.level != level {
            c.level = level
            if forceQuit == nil { c.orderFrontRegardless() }
        }
        if forceQuit == nil, !covers.contains(where: \.isKeyWindow) { covers.first?.makeKeyAndOrderFront(nil) }
    }

    private func close() {
        heldSince = nil
        guard isUp else { return }
        content.status = nil
        content.hold = nil
        // The one with the keyboard goes last, or it would hand the keyboard to another cover.
        for c in covers.sorted(by: { !$0.isKeyWindow && $1.isKeyWindow }) { c.orderOut(nil) }
        covers = []
    }

    private func warn(_ now: Date) {
        guard let start = model.engine.breakComing(now) else { return notice.orderOut(nil) }
        let left = max(1, Int(start.timeIntervalSince(now).rounded(.up)))
        if left != content.coming { content.coming = left }
        if !notice.isVisible { notice.show() }
    }

    private static var locked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    private static func readLoginLayers() -> [Int] {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return all.filter { $0[kCGWindowOwnerName as String] as? String == "loginwindow" }
            .compactMap { $0[kCGWindowLayer as String] as? Int }
    }
}

/// One display's cover. It takes every key and click and does nothing with them, except for holding Esc.
private final class Cover: NSPanel {
    var onEsc: (Bool) -> Void = { _ in }

    init(area: NSRect, content: BreakScreen.Content) {
        super.init(contentRect: area, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        canHide = false // Cmd-H must not uncover the screen.
        isReleasedWhenClosed = false
        isMovable = false
        worksWhenModal = true // An open or save panel may be up underneath.
        animationBehavior = .none
        backgroundColor = NSColor(Color.paper)
        title = "Break"
        let view = NSHostingView(rootView: BreakView(content: content, size: min(440, min(area.width, area.height) * 0.45)))
        view.sizingOptions = []
        contentView = view
        setFrame(area, display: true)
    }

    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }

    override func sendEvent(_ e: NSEvent) {
        switch e.type {
        case .keyDown:
            let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
            if !e.isARepeat { onEsc(Int(e.keyCode) == kVK_Escape && mods.isEmpty) }
        case .keyUp, .flagsChanged: onEsc(false)
        default: super.sendEvent(e)
        }
    }

    /// Otherwise Cmd-Q would quit the app and end the break. Lock Screen and Log Out are left to the system.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        let system = Int(e.keyCode) == kVK_ANSI_Q && mods.contains(.command) && mods != .command
        if !system { onEsc(false) }
        return !system
    }

    override func resignKey() {
        super.resignKey()
        onEsc(false) // The release of Esc would go elsewhere.
    }
}

private struct BreakView: View {
    let content: BreakScreen.Content
    let size: CGFloat

    var body: some View {
        VStack(spacing: size * 0.12) {
            if let s = content.status { Dial(status: s, size: size) }
            Text("Look at something far away.")
                .font(.system(size: max(15, size * 0.05))).foregroundStyle(Color.ink)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            Text(content.hold.map { "Keep holding, \($0)" } ?? "In an emergency, hold Esc for 5 seconds")
                .font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.quiet)
                .padding(.bottom, 32)
        }
        .background(Color.paper)
        .ignoresSafeArea()
    }
}

/// A line under the menu bar shortly before a break. It takes neither the keyboard nor clicks.
private final class NoticePanel: NSPanel {
    init(content: BreakScreen.Content) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 200, height: 40), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        canHide = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = "Break soon"
        contentView = NSHostingView(rootView: NoticeView(content: content))
    }

    override var canBecomeKey: Bool { false }

    func show() {
        let mouse = NSEvent.mouseLocation
        guard let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? .main)?.visibleFrame else { return }
        setFrameOrigin(NSPoint(x: area.midX - frame.width / 2, y: area.maxY - frame.height - 12))
        orderFrontRegardless()
    }
}

private struct NoticeView: View {
    let content: BreakScreen.Content

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(Color.rest).frame(width: 8, height: 8)
            Text("Break in \(content.coming) sec").font(.system(size: 13)).monospacedDigit().foregroundStyle(Color.ink)
        }
        .frame(width: 200, height: 40)
        .background(Color.paper, in: .capsule)
        .overlay(Capsule().stroke(Color.hairline))
    }
}
