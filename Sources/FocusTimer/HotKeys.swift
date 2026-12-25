import AppKit
import Carbon.HIToolbox
import FocusCore
import SwiftUI

/// Shortcuts that work in every app. The system's hot-key call needs no Accessibility permission.
@MainActor
final class HotKeys {
    enum Action: UInt32, CaseIterable { case cameUp = 1, done }

    private var active: [Action: (shortcut: Shortcut, ref: EventHotKeyRef)] = [:]
    private var failed: [Action: Shortcut] = [:]
    private var handler: EventHandlerRef?
    private let pressed: (Action) -> Void

    init(pressed: @escaping (Action) -> Void) {
        self.pressed = pressed
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, me in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard let me, let action = Action(rawValue: id.id) else { return OSStatus(eventNotHandledErr) }
            let keys = Unmanaged<HotKeys>.fromOpaque(me).takeUnretainedValue()
            MainActor.assumeIsolated { keys.pressed(action) }
            return noErr
        }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// Turns shortcuts on and off to match. Nil or an empty shortcut is off. Returns the ones the system refused.
    func set(_ wanted: [Action: Shortcut]) -> [Action: Shortcut] {
        for action in Action.allCases {
            let want = wanted[action].flatMap { $0.isOff ? nil : $0 }
            if want == nil { failed[action] = nil }
            guard active[action]?.shortcut != want else { continue }
            if let old = active.removeValue(forKey: action) { UnregisterEventHotKey(old.ref) }
            guard let want, failed[action] != want else { continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x4643_5553, id: action.rawValue) // "FCUS"
            let status = RegisterEventHotKey(UInt32(want.key), UInt32(want.mods), id, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                active[action] = (want, ref)
                failed[action] = nil
            } else {
                failed[action] = want
            }
        }
        return failed
    }
}

extension Shortcut {
    /// Nil unless the key comes with Command, Option or Control, so plain typing can't become a shortcut.
    init?(_ e: NSEvent) {
        var mods = 0, text = ""
        for (flag, carbon, symbol) in [(NSEvent.ModifierFlags.control, controlKey, "⌃"), (.option, optionKey, "⌥"),
                                       (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")] where e.modifierFlags.contains(flag) {
            mods |= carbon
            text += symbol
        }
        guard mods & ~shiftKey != 0 else { return nil }
        let names: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "Return", kVK_ANSI_KeypadEnter: "Enter", kVK_Tab: "Tab", kVK_Delete: "Delete",
            kVK_Escape: "Esc", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        let key = names[Int(e.keyCode)] ?? e.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        guard !key.isEmpty else { return nil }
        self.init(key: Int(e.keyCode), mods: mods, name: text + key)
    }
}

/// Click, then press the new shortcut. Esc cancels and Delete turns it off.
struct ShortcutButton: View {
    @Environment(AppModel.self) private var model
    @Binding var shortcut: Shortcut
    let other: Shortcut
    @State private var monitor: Any?
    @State private var problem = ""

    var body: some View {
        HStack(spacing: 8) {
            if !problem.isEmpty { Text(problem).font(.caption).foregroundStyle(.red) }
            Button(monitor != nil ? "Press keys…" : shortcut.isOff ? "Off" : shortcut.name) {
                monitor == nil ? record() : stop()
            }
            .help("Click, then press a shortcut. Delete turns it off.")
        }
        .onDisappear(perform: stop)
    }

    private func record() {
        guard !model.recordingShortcut else { return }
        problem = ""
        model.recordingShortcut = true // The current shortcuts must not fire meanwhile.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            MainActor.assumeIsolated { take(e) }
            return nil
        }
    }

    private func take(_ e: NSEvent) {
        let plain = e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        if plain, Int(e.keyCode) == kVK_Escape { return stop() }
        if plain, Int(e.keyCode) == kVK_Delete {
            shortcut = .off
            return stop()
        }
        guard let new = Shortcut(e) else {
            problem = "Add ⌘, ⌥ or ⌃"
            return
        }
        guard new.key != other.key || new.mods != other.mods else {
            problem = "Already in use"
            return
        }
        problem = ""
        shortcut = new
        stop()
    }

    private func stop() {
        guard let m = monitor else { return }
        NSEvent.removeMonitor(m)
        monitor = nil
        model.recordingShortcut = false
    }
}
