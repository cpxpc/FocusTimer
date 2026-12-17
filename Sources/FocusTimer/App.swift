import AppKit
import FocusCore
import SwiftUI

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
    private var shown: (icon: MenuBarIcon, text: String?, title: String)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "FocusTimer"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        statusItem.button?.imagePosition = .imageLeading

        popover.behavior = .transient
        popover.delegate = self

        model.onStatus = { [weak self] in self?.updateStatusItem($0) }
        model.openSettings = { [weak self] in self?.showSettings() }
        model.start()
        showWindow()
    }

    private func updateStatusItem(_ status: Status) {
        let label = menuBarLabel(for: status)
        guard let button = statusItem.button, shown == nil || shown! != (label.icon, label.text, status.title) else { return }
        if shown?.icon != label.icon { button.image = label.icon.image }
        // Fixed-width digits keep neighbouring menu bar items still as the time changes.
        button.attributedTitle = NSAttributedString(string: label.text.map { " " + $0 } ?? "", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular),
        ])
        button.toolTip = status.title
        button.setAccessibilityLabel([status.title, label.text].compactMap { $0 }.joined(separator: ", "))
        shown = (label.icon, label.text, status.title)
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
