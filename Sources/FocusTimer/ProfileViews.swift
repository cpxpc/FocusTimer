import FocusCore
import SwiftUI

/// Every schedule, the one in use, and what comes next.
struct ScheduleView: View {
    @Environment(AppModel.self) private var model
    @State private var deleting: Profile?

    var body: some View {
        let _ = model.statsVersion // What can be edited or deleted changes with the timer.
        VStack(alignment: .leading, spacing: 48) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(model.profiles) { p in
                    row(p)
                    Rectangle().fill(Color.hairline).frame(height: 1)
                }
                Button { model.newProfile() } label: { Label("New Schedule", systemImage: "plus") }
                    .buttonStyle(QuietButton()).padding(.top, 20)
            }
            comingUp
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { p in
            Button("Delete", role: .destructive) { model.deleteProfile(p.id) }
        } message: { _ in
            Text("Your focus history stays.")
        }
    }

    private func row(_ p: Profile) -> some View {
        let active = p.id == model.profileID
        return HStack(alignment: .firstTextBaseline, spacing: 14) {
            Button { model.useProfile(p.id) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Circle().fill(active ? Color.focus : .clear)
                        .overlay(Circle().stroke(active ? Color.clear : .quiet.opacity(0.5)))
                        .frame(width: 9, height: 9)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(p.name).font(.system(size: 20, weight: active ? .regular : .light)).foregroundStyle(Color.ink)
                        ForEach(Array(p.sess.enumerated()), id: \.offset) { _, s in
                            Text(s.summary.text).foregroundStyle(s.summary.valid ? Color.quiet : .red)
                        }
                        Text(p.brk > 0 ? "\(p.focus) min focus, \(p.brk) min break" : "\(p.focus) min rounds, no breaks")
                            .foregroundStyle(Color.quiet)
                    }
                    Spacer()
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!active && !model.engine.canEdit(model.profileID))
            .accessibilityAddTraits(active ? .isSelected : [])
            .help(active ? "In use" : "Use \(p.name)")
            Button("Edit") { model.editing = p }
                .buttonStyle(QuietButton()).disabled(!model.engine.canEdit(p.id)).accessibilityLabel("Edit \(p.name)")
        }
        .font(.system(size: 13)).padding(.vertical, 18)
        .contextMenu {
            Button("Edit…") { model.editing = p }.disabled(!model.engine.canEdit(p.id))
            Button("Duplicate…") { model.duplicate(p) }
            Divider()
            Button("Delete…", role: .destructive) { deleting = p }.disabled(!model.engine.canDelete(p.id))
        }
    }

    private var comingUp: some View {
        let now = Date(), e = model.engine
        return VStack(alignment: .leading, spacing: 14) {
            Text("Coming up").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.ink)
            ForEach(e.schedule.upcoming(from: now, limit: 4), id: \.start) { w in
                HStack {
                    Text("\(w.start <= now ? "Now" : e.days.when(w.start, now: now)) – \(e.days.clock(w.end))")
                    Spacer()
                    Text(Format.duration(w.duration))
                }
                .font(.system(size: 13)).monospacedDigit().foregroundStyle(Color.quiet)
            }
        }
    }
}

/// Edits a copy; nothing changes until Save.
struct ProfileEditor: View {
    private struct Row: Identifiable {
        let id = UUID()
        var session: Session
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    private let id: Int
    @State private var name: String
    @State private var focus: Int
    @State private var rest: Int
    @State private var rows: [Row]
    @State private var confirmDelete = false

    init(original p: Profile) {
        id = p.id
        _name = State(initialValue: p.name)
        _focus = State(initialValue: p.focus)
        _rest = State(initialValue: p.brk)
        _rows = State(initialValue: p.sess.map { Row(session: $0) })
    }

    private var draft: Profile {
        Profile(id: id, name: String(name.trimmingCharacters(in: .whitespaces).prefix(40)),
                focus: focus, brk: rest, sess: rows.map(\.session))
    }

    var body: some View {
        let isNew = !model.profiles.contains { $0.id == id }
        VStack(spacing: 0) {
            Form {
                Section(isNew ? "New schedule" : "Edit schedule") {
                    TextField("Name", text: $name, prompt: Text("Deep work"))
                    minutes("Focus", $focus, 1...1440)
                    minutes("Break", $rest, 0...1440)
                }
                Section("Focus hours") {
                    ForEach($rows) { $row in
                        SessionEditor(session: $row.session) { rows.removeAll { $0.id == row.id } }
                    }
                    Button { rows.append(Row(session: nextSession)) } label: { Label("Add session", systemImage: "plus") }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if !isNew {
                    Button("Delete…", role: .destructive) { confirmDelete = true }.disabled(!model.engine.canDelete(id))
                }
                // Invalid sessions explain themselves in place.
                if rows.allSatisfy(\.session.summary.valid), let problem = draft.problem {
                    Text(problem).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") {
                    model.saveProfile(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).disabled(draft.problem != nil)
            }
            .padding(16)
        }
        .frame(width: 500, height: 540)
        .confirmationDialog("Delete “\(name)”?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                model.deleteProfile(id)
                dismiss()
            }
        } message: {
            Text("Your focus history stays.")
        }
    }

    /// Starts from the last session's repeat rule, in the afternoon if that one is in the morning.
    private var nextSession: Session {
        var s = rows.last?.session ?? Session("09:00", "12:00")
        if s.rep != .cron { (s.start, s.end) = s.start < "12:00" ? ("14:00", "18:00") : ("09:00", "12:00") }
        return s
    }

    private func minutes(_ title: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        LabeledContent(title) {
            HStack {
                NumberField(title: title, value: value)
                Stepper(title, value: value, in: range).labelsHidden()
                Text("min").foregroundStyle(.secondary)
            }
        }
    }
}

/// Updates its value on every keystroke. A formatted TextField waits for Return,
/// so clicking Save would drop what was just typed.
private struct NumberField: View {
    let title: String
    @Binding var value: Int
    @State private var text = ""

    var body: some View {
        TextField(title, text: $text).labelsHidden().frame(width: 60).multilineTextAlignment(.trailing)
            .onAppear { text = String(value) }
            .onChange(of: text) { value = Int(text) ?? 0 }
            .onChange(of: value) { if (Int(text) ?? 0) != value { text = String(value) } }
    }
}

private struct SessionEditor: View {
    @Binding var session: Session
    let remove: () -> Void

    var body: some View {
        let summary = session.summary
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Repeats", selection: $session.rep) {
                    Text("Every day").tag(Repeat.daily)
                    Text("Weekdays").tag(Repeat.weekdays)
                    Text("Weekly").tag(Repeat.weekly)
                    Text("Monthly").tag(Repeat.monthly)
                    Text("Custom (cron)").tag(Repeat.cron)
                }
                .labelsHidden().fixedSize()
                Spacer()
                if session.rep == .cron {
                    NumberField(title: "Minutes", value: Binding(get: { Int(session.dur) }, set: { session.dur = Double($0) }))
                    Text("min each").foregroundStyle(.secondary)
                } else {
                    time("Start", $session.start)
                    Text("to").foregroundStyle(.secondary)
                    time("End", $session.end)
                }
                Button(action: remove) { Image(systemName: "trash") }
                    .buttonStyle(.borderless).help("Remove session").accessibilityLabel("Remove session")
            }
            switch session.rep {
            case .weekly:
                HStack(spacing: 4) {
                    ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { d in
                        Toggle(["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][d], isOn: Binding(
                            get: { session.dow.contains(d) },
                            set: { on in
                                session.dow.removeAll { $0 == d }
                                if on { session.dow.append(d) }
                            }))
                    }
                }
                .toggleStyle(.button)
            case .monthly:
                TextField("Days of the month", text: $session.dom, prompt: Text("1,15 or 1-7"))
            case .cron:
                TextField("Cron", text: $session.cron, prompt: Text("0 9 * * 1-5")).font(.body.monospaced())
            case .daily, .weekdays:
                EmptyView()
            }
            Text(summary.text + (summary.valid ? " · \(Format.duration(Double(session.length) * 60))" : ""))
                .font(.callout).foregroundStyle(summary.valid ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
        }
        .padding(.vertical, 4)
    }

    private func time(_ title: String, _ value: Binding<String>) -> some View {
        let calendar = Calendar.current
        return DatePicker(title, selection: Binding(
            get: {
                let p = value.wrappedValue.split(separator: ":").compactMap { Int($0) }
                return calendar.date(bySettingHour: p.first ?? 9, minute: p.last ?? 0, second: 0, of: Date()) ?? Date()
            },
            set: {
                let c = calendar.dateComponents([.hour, .minute], from: $0)
                value.wrappedValue = String(format: "%02d:%02d", c.hour!, c.minute!)
            }), displayedComponents: .hourAndMinute)
            .labelsHidden()
            .environment(\.locale, Locale(identifier: "en_GB")) // 24-hour, like the rest of the app
    }
}
