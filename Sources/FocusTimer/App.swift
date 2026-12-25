import AppKit
import FocusCore
import SwiftUI
import UserNotifications

// A plain AppKit entry point: a SwiftUI App needs a scene, and macOS opens a window for it at launch.
@main
enum Main {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.mainMenu = delegate.makeMenu()
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let model = AppModel()
    private let popover = NSPopover()
    private var statusItem: NSStatusItem!
    private var window: NSWindow?
    private var settings: NSWindow?
    private var shown: MenuBarLabel?
    private var keys: Any?
    private var hotKeys: HotKeys!
    private lazy var quick = QuickPanel(model: model)
    private lazy var breaks = BreakScreen(model: model)

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "FocusTimer"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        statusItem.button?.imagePosition = .imageLeading

        popover.behavior = .transient
        popover.delegate = self

        Notifier.prepare(self)
        hotKeys = HotKeys { [weak self] action in
            switch action {
            case .cameUp: self?.quick.toggle()
            case .done: self?.model.doneKey()
            }
        }
        breaks.onCover = { [weak self] in
            self?.popover.performClose(nil)
            self?.quick.dismiss()
        }
        model.onStatus = { [weak self] in
            self?.updateStatusItem($0)
            self?.breaks.update()
            self?.updateHotKeys()
        }
        model.openSettings = { [weak self] in self?.showSettings() }
        model.inFront = { [weak self] in
            guard let self, NSApp.isActive else { return false }
            return popover.isShown || window?.isKeyWindow == true
        }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated { self?.handled(e) == true } ? nil : e
        }
        model.start()
        showWindow()
    }

    private func updateHotKeys() {
        let set = model.engine.data.todo.set
        var wanted: [HotKeys.Action: Shortcut] = [:]
        if !model.recordingShortcut, !breaks.isUp { // Nothing opens over a break.
            wanted[.cameUp] = set.cameUp
            // Only while a session runs, so other apps keep it the rest of the time.
            if model.engine.taskSessionLive { wanted[.done] = set.done }
        }
        let refused = hotKeys.set(wanted).values.map(\.name).sorted()
        let problem = refused.isEmpty ? nil : "\(refused.joined(separator: " and ")) can't be used. Choose another."
        if !model.recordingShortcut, model.shortcutProblem != problem { model.shortcutProblem = problem }
    }

    /// Keys for the task view, in the window's Today page and the popover.
    private func handled(_ e: NSEvent) -> Bool {
        let inPopover = popover.isShown && e.window === popover.contentViewController?.view.window
        guard model.mode == .tasks, let w = e.window, w.attachedSheet == nil,
              inPopover || w === window && model.page == .today else { return false }
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        if let editor = w.firstResponder as? NSTextView {
            // Option-Up and Option-Down move the row being edited, unless an input method is composing.
            guard mods == .option, !editor.hasMarkedText(), let id = model.editingTask,
                  let step = [126: -1, 125: 1][Int(e.keyCode)] else { return false }
            model.moveTask(id, by: step)
            return true
        }
        guard mods.isEmpty, let key = e.charactersIgnoringModifiers?.lowercased() else { return false }
        switch key {
        case "n":
            guard let field = TaskField.find(in: w.contentView) else { return false }
            return w.makeFirstResponder(field)
        case "\u{1B}":
            inPopover ? popover.performClose(nil) : w.performClose(nil)
            return true
        default:
            // Holding a key down must not press a button twice.
            return e.isARepeat && ["\r", " ", "a", "p"].contains(key) || model.taskKey(key)
        }
    }

    private func updateStatusItem(_ label: MenuBarLabel) {
        guard let button = statusItem.button, shown != label else { return }
        if shown?.icon != label.icon { button.image = label.icon.image }
        // Fixed-width digits keep neighbouring menu bar items still as the time changes.
        button.attributedTitle = NSAttributedString(string: label.text.map { " " + $0 } ?? "", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular),
        ])
        button.toolTip = label.title
        button.setAccessibilityLabel([label.title, label.text].compactMap { $0 }.joined(separator: ", "))
        shown = label
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            let content = NSHostingController(rootView: PopoverView(openWindow: { [weak self] in self?.showWindow() })
                .environment(model))
            content.sizingOptions = .preferredContentSize
            popover.contentViewController = content
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            // Otherwise the task field opens selected and a stray key replaces it.
            popover.contentViewController?.view.window?.makeFirstResponder(nil)
        }
    }

    @objc private func showSettings() {
        if settings == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView().environment(model)))
            w.title = "Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            settings = w
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    @objc private func showPage(_ sender: NSMenuItem) {
        model.page = AppModel.Page.allCases[sender.tag]
        showWindow()
    }

    func makeMenu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let menu = NSMenu(title: title)
            menu.items = items
            let holder = NSMenuItem()
            holder.submenu = menu
            bar.addItem(holder)
        }
        func item(_ title: String, _ action: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            return i
        }
        func mine(_ title: String, _ action: Selector, _ key: String, tag: Int = 0) -> NSMenuItem {
            let i = item(title, action, key)
            i.target = self
            i.tag = tag
            return i
        }
        add("Focus Timer", [
            item("About Focus Timer", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(),
            mine("Settings…", #selector(showSettings), ","), .separator(),
            item("Hide Focus Timer", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))), .separator(),
            item("Quit Focus Timer", #selector(NSApplication.terminate(_:)), "q"),
        ])
        // Text fields get their editing shortcuts from this menu.
        add("Edit", [
            item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        add("File", [mine("New Schedule…", #selector(newProfile), "n")])
        add("View", AppModel.Page.allCases.enumerated().map { i, p in
            mine(p.rawValue, #selector(showPage), "\(i + 1)", tag: i)
        })
        let show = mine("Show Focus Timer", #selector(showWindow), "0")
        add("Window", [
            show, item("Close", #selector(NSWindow.performClose(_:)), "w"),
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
        ])
        return bar
    }

    @objc private func newProfile() {
        model.page = .schedule
        showWindow()
        model.newProfile()
    }

    @objc func showWindow() {
        popover.performClose(nil)
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: MainView().environment(model)))
            w.title = "Focus Timer"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 720, height: 760))
            w.center()
            w.delegate = self
            w.setFrameAutosaveName("Focus")
            window = w
            // Start calm: no text selected until the task is clicked.
            DispatchQueue.main.async { w.makeFirstResponder(nil) }
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    // Views left alive after closing would keep redrawing every second.
    func popoverDidClose(_ notification: Notification) { popover.contentViewController = nil }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === window else {
            settings = nil
            return
        }
        model.editing = nil
        window = nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showWindow() }
        return true
    }

    // Closing the window leaves the timer running in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) { model.save() }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler done: @escaping () -> Void) {
        let pressed = response.actionIdentifier
        let question = response.notification.request.content.userInfo["question"] as? String
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.answered(pressed, question) }
        }
        done()
    }

    /// Shown only when neither the window nor the popover is in front, so Settings doesn't hide a question.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done(notification.request.identifier == "task" ? [.banner] : [])
    }

    func answered(_ pressed: String, _ question: String?) {
        if pressed == UNNotificationDefaultActionIdentifier {
            showWindow()
        } else if let question, let button = Notifier.Button(rawValue: pressed) {
            model.answer(button, to: question)
        }
    }
}
