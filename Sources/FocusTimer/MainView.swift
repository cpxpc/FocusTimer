import AppKit
import FocusCore
import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            header
            ForEach([model.loadProblem, model.saveProblem].compactMap { $0 }, id: \.self) {
                Text($0).font(.system(size: 12)).foregroundStyle(.red).padding(.horizontal, 40).padding(.top, 8)
            }
            switch model.page {
            case .today:
                ModeSwitch().padding(.top, 8)
                if model.mode == .tasks { TaskPage() } else { VStack(spacing: 0) {
                    Spacer(minLength: 16)
                    NowView(size: 320).frame(maxWidth: 420)
                    Spacer(minLength: 16)
                    DayLine().frame(maxWidth: 480).padding(.bottom, 32)
                }
                .padding(.horizontal, 40) }
            case .schedule: page { ScheduleView() }
            case .insights: page { InsightsView() }
            }
        }
        .frame(minWidth: 620, maxWidth: .infinity, minHeight: 640, maxHeight: .infinity)
        .background(Color.paper)
        .tint(.focus)
        .sheet(item: $model.editing) { ProfileEditor(original: $0).id($0.id) }
    }

    private var header: some View {
        HStack(spacing: 28) {
            ForEach(AppModel.Page.allCases, id: \.self) { p in
                Button(p.rawValue) { model.page = p }
                    .foregroundStyle(model.page == p ? Color.ink : .quiet)
                    .accessibilityAddTraits(model.page == p ? .isSelected : [])
            }
        }
        .font(.system(size: 13, weight: .medium))
        .frame(maxWidth: .infinity)
        .overlay(alignment: .trailing) {
            Button { model.openSettings() } label: { Image(systemName: "gearshape") }
                .foregroundStyle(Color.quiet).help("Settings").accessibilityLabel("Settings")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20).padding(.vertical, 10)
    }

    private func page(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView {
            content()
                .padding(.horizontal, 40).padding(.top, 40).padding(.bottom, 48)
                .frame(maxWidth: 680, alignment: .leading).frame(maxWidth: .infinity)
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var pending: AppData?

    var body: some View {
        Form {
            Section {
                Toggle("Sound", isOn: Binding(get: { model.sound }, set: { _ in model.toggleSound() }))
                Toggle(isOn: Binding(get: { model.fullBreaks }, set: { model.fullBreaks = $0 })) {
                    Text("Full-screen breaks")
                    Text("Cover every screen until the break is over.")
                }
            }
            Section("Tasks") {
                stepper("Time for a new task", \.minutes, 1...180, "min", step: 5)
                stepper("Tasks in a session", \.most, 1...10, "")
                stepper("Park a task after", \.over, 1...60, "min over")
            }
            Section {
                let set = model.taskSettings
                LabeledContent("Something came up") { ShortcutButton(shortcut: shortcut(\.cameUp), other: set.done) }
                LabeledContent("Done, during a session") { ShortcutButton(shortcut: shortcut(\.done), other: set.cameUp) }
            } header: {
                Text("Shortcuts in every app")
            } footer: {
                Text(model.shortcutProblem ?? "If another app uses the same keys, choose different ones here.")
                    .foregroundStyle(model.shortcutProblem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
            }
            Section {
                LabeledContent("Your data") {
                    Button("Export…", action: export)
                    Button("Import…", action: importFile)
                    Button("Paste", action: paste).help("Import data copied from the web page")
                }
            } footer: {
                Text(model.message).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 530)
        .confirmationDialog("Replace your data?",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            presenting: pending) { d in
            Button("Replace", role: .destructive) { model.replaceData(with: d) }
        } message: { d in
            Text("The import has \(d.days.count) saved \(d.days.count == 1 ? "day" : "days"). \(d.todo == TaskData() ? "It replaces your schedules and history. Your tasks stay." : "It replaces your schedules, history and tasks.")")
        }
    }

    private func shortcut(_ key: WritableKeyPath<TaskSettings, Shortcut>) -> Binding<Shortcut> {
        Binding(get: { model.taskSettings[keyPath: key] }, set: { model.taskSettings[keyPath: key] = $0 })
    }

    private func stepper(_ title: String, _ key: WritableKeyPath<TaskSettings, Int>, _ range: ClosedRange<Int>,
                         _ unit: String, step: Int = 1) -> some View {
        let value = model.taskSettings[keyPath: key]
        return Stepper {
            LabeledContent(title) { Text("\(value) \(unit)").monospacedDigit() }
        } onIncrement: {
            // Whole steps: 1, 5, 10.
            model.taskSettings[keyPath: key] = min(range.upperBound, (value / step + 1) * step)
        } onDecrement: {
            model.taskSettings[keyPath: key] = max(range.lowerBound, ((value + step - 1) / step - 1) * step)
        }
    }

    private func receive(_ json: Data) {
        guard let d = model.readExport(json) else { return }
        if model.hasHistory { pending = d } else { model.replaceData(with: d) }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { receive(try Data(contentsOf: url)) } catch { model.message = error.localizedDescription }
    }

    private func paste() { receive(Data((NSPasteboard.general.string(forType: .string) ?? "").utf8)) }

    private func export() {
        guard let json = model.exportData() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "focus-data-\(model.engine.days.key(Date())).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try json.write(to: url, options: .atomic)
            model.message = "Exported."
        } catch { model.message = error.localizedDescription }
    }
}
