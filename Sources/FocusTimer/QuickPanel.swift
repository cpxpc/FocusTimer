import AppKit
import FocusCore
import Observation
import SwiftUI

/// One line over whatever app is in front. It takes the keyboard without activating Focus Timer,
/// so the app underneath stays in front and gets the keyboard back as soon as the panel lets go.
@MainActor
final class QuickPanel: NSPanel, NSWindowDelegate {
    @Observable final class Content {
        var message: String?
        /// New for every opening, so the field starts empty.
        var opening = 0
    }

    private let content = Content()
    private let model: AppModel
    private var takesKeys = true

    init(model: AppModel) {
        self.model = model
        super.init(contentRect: NSRect(x: 0, y: 0, width: 480, height: 84), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = "Something came up"
        delegate = self
        contentView = NSHostingView(rootView: QuickView(content: content) { [weak self] in self?.finish($0) }.environment(model))
    }

    override var canBecomeKey: Bool { takesKeys }

    func toggle() {
        if isVisible, isKeyWindow { return finish(nil) }
        content.opening += 1
        content.message = nil
        place()
        // Without an answer there is no current task to come back to.
        if model.tasks.state == .noAnswer {
            return finish("Answer for \(model.tasks.task ?? "your task") first.")
        }
        takesKeys = true
        ignoresMouseEvents = false
        makeKeyAndOrderFront(nil)
        let opening = content.opening
        DispatchQueue.main.async { [weak self] in
            guard let self, content.opening == opening, let field = TaskField.find(in: contentView) else { return }
            makeFirstResponder(field)
        }
    }

    func dismiss() {
        if isVisible { finish(nil) }
    }

    private func place() {
        let mouse = NSEvent.mouseLocation
        guard let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? .main)?.visibleFrame else { return }
        setFrameOrigin(NSPoint(x: area.midX - frame.width / 2, y: area.minY + area.height * 0.72))
    }

    /// Gives the keyboard back at once. A message stays a moment longer, out of the way.
    private func finish(_ message: String?) {
        takesKeys = false
        orderOut(nil)
        guard let message else { return }
        content.message = message
        ignoresMouseEvents = true
        orderFrontRegardless()
        let opening = content.opening
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard let self, content.opening == opening else { return }
            orderOut(nil)
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if takesKeys, isVisible { finish(nil) } // Clicked elsewhere.
    }

    override func cancelOperation(_ sender: Any?) { finish(nil) }
}

private struct QuickView: View {
    let content: QuickPanel.Content
    let finish: (String?) -> Void

    var body: some View {
        Group {
            if let message = content.message {
                Text(message).font(.system(size: 14)).foregroundStyle(Color.ink).lineLimit(2).multilineTextAlignment(.center)
            } else {
                TaskEntry(quick: finish).id(content.opening)
            }
        }
        .padding(.horizontal, 12).frame(width: 480, height: 84)
        .background(Color.paper, in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.hairline))
        .tint(.focus)
    }
}
