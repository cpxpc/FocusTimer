import AppKit
import FocusCore
import SwiftUI

/// Clock or tasks. Hidden while a task session or its break runs, because only one counts at a time.
struct ModeSwitch: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.statsVersion
        if !model.engine.clockSuspended {
            HStack(spacing: 2) {
                side("Clock", .clock)
                side("Tasks", .tasks)
            }
            .padding(2).background(Color.ink.opacity(0.05), in: .capsule)
        }
    }

    // The system's segmented control is hard to read in a window that isn't in front.
    private func side(_ title: String, _ mode: TaskData.Mode) -> some View {
        let on = model.mode == mode
        return Button { model.setMode(mode) } label: {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(on ? Color.ink : .quiet)
                .padding(.horizontal, 14).frame(height: 24)
                .background(on ? Color.ink.opacity(0.12) : .clear, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// One arc for each task still to do. The current one is last, so the ring empties back towards 12 o'clock.
struct TaskDial: View {
    let status: TaskStatus
    let size: CGFloat

    var body: some View {
        let width = size * 0.016, s = status
        ZStack {
            Circle().stroke(Color.hairline, lineWidth: width / 2)
            switch s.state {
            case _ where s.resting: arc(0, s.fraction, .rest)
            case .timesUp: dashed(s.fraction, .ink)
            case .paused where s.arcs.isEmpty: dashed(s.fraction, .ink)
            case .noAnswer: dashed(1, .quiet)
            default:
                ForEach(Array(s.arcs.enumerated()), id: \.offset) { i, part in
                    let from = s.arcs[..<i].reduce(0, +)
                    let current = i == s.arcs.count - 1 && (s.state == .running || s.state == .paused)
                    // A small gap keeps neighbours apart; round caps need more of it.
                    let gap = s.arcs.count > 1 ? min(0.012, part / 3) : 0
                    arc(from + gap, from + part - gap, current ? .focus : .quiet.opacity(0.45))
                }
            }
            VStack(spacing: size * 0.02) {
                Text(s.headline)
                    .font(.system(size: size * (s.state == .plan ? 0.17 : 0.23), weight: .thin)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(Color.ink)
                Text(s.title).font(.system(size: max(12, size * 0.044))).foregroundStyle(Color.quiet)
                    .multilineTextAlignment(.center).lineLimit(2)
            }
            .padding(size * 0.12)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .combine)
    }

    private func arc(_ from: Double, _ to: Double, _ color: Color) -> some View {
        Circle().trim(from: from, to: max(from, to))
            .stroke(color, style: StrokeStyle(lineWidth: size * 0.016, lineCap: .round)).rotationEffect(.degrees(-90))
    }

    private func dashed(_ part: Double, _ color: Color) -> some View {
        let width = size * 0.016
        return Circle().trim(from: 0, to: part)
            .stroke(color, style: StrokeStyle(lineWidth: width, dash: [width, width * 1.5])).rotationEffect(.degrees(-90))
    }
}

/// The task view in the window: the dial and its actions stay put, the lists scroll.
struct TaskPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let state = model.tasks.state
        VStack(spacing: 20) {
            if state == .over {
                TaskSummary(size: 320, showsLevel: true)
            } else {
                TaskDial(status: model.tasks, size: state == .plan ? 200 : 320)
                TaskName(size: 19)
            }
            TaskActions(compact: false)
            TaskEntry()
            ScrollView { TaskLists().padding(.bottom, 24) }
        }
        .padding(.top, 20).padding(.horizontal, 40).frame(maxWidth: 560)
    }
}

/// The same, smaller, for the popover.
struct TaskPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.statsVersion
        let state = model.tasks.state, e = model.engine
        // A scroll view has no height of its own, so the popover needs one worked out.
        let session = e.taskSessionLive ? e.data.todo.run!.sits.count : e.data.todo.pick.count
        let rows = max(1, session) + e.later.count, headings = e.later.isEmpty ? 1 : 2
        VStack(spacing: 14) {
            if state == .over {
                TaskSummary(size: 200)
            } else {
                TaskDial(status: model.tasks, size: state == .plan ? 168 : 200)
                TaskName(size: 15)
            }
            TaskActions(compact: true)
            TaskEntry()
            ScrollView { TaskLists() }.frame(height: min(190, Double(rows * 30 + headings * 26)))
        }
    }
}

private struct TaskName: View {
    @Environment(AppModel.self) private var model
    let size: CGFloat

    var body: some View {
        if let name = model.tasks.task {
            Text(name).font(.system(size: size)).foregroundStyle(Color.ink).lineLimit(2).multilineTextAlignment(.center)
        }
    }
}

/// Only what can be done now, the main action first.
private struct TaskActions: View {
    @Environment(AppModel.self) private var model
    let compact: Bool

    var body: some View {
        let _ = model.statsVersion
        let state = model.tasks.state
        VStack(spacing: 10) {
            // Three buttons can be too wide for the popover; then the main one gets a line to itself.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: compact ? 8 : 10) { first; rest }
                VStack(spacing: 8) { first; HStack(spacing: 8) { rest } }
            }
            HStack(spacing: 18) {
                if state == .running { Button("Add 5 min") { model.addTime() } }
                if state == .running || state == .paused { Button("Park it") { model.parkTask() } }
                if [.running, .paused, .timesUp, .between].contains(state) {
                    Button("End session") { model.endSession() }
                }
            }
            .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Color.quiet)
        }
    }

    private func button(_ title: String, solid: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(QuietButton(solid: solid, compact: compact))
    }

    @ViewBuilder private var first: some View {
        switch model.tasks.state {
        case .plan:
            if !model.tasks.arcs.isEmpty {
                button("Start", solid: true) { model.startSession() }
                    .disabled(!canStart).help(canStart ? "" : "Finish borrowing or paying back first")
            }
        case .running, .timesUp, .noAnswer: button("Done", solid: true) { model.finishTask() }
        case .paused: button("Resume", solid: true) { model.resumeTask() }
        case .between: button("Start now", solid: true) { model.resumeTask() }
        case .over, .rest: button("Plan next", solid: true) { model.planNext() }
        }
    }

    @ViewBuilder private var rest: some View {
        switch model.tasks.state {
        case .plan, .rest: EmptyView()
        case .running: button("Pause") { model.pauseTask() }
        case .paused: button("Done") { model.finishTask() }
        case .timesUp:
            button("Add 5 min") { model.addTime() }
            button("Park it") { model.parkTask() }
        case .noAnswer:
            if let m = model.tasks.stillAdds { button("Still on it, +\(m) min") { model.stillOnIt() } }
            button("I wasn't") { model.parkTask() }
        case .between: button("Wait") { model.waitBetween() }
        case .over: button(breakTitle) { model.startBreak() }
        }
    }

    private var canStart: Bool {
        let _ = model.statsVersion
        return model.engine.data.lend == nil && model.engine.data.repay == nil
    }

    /// A scheduled break that waited for the session takes the place of the usual five minutes.
    private var breakTitle: String {
        model.engine.scheduledBreakEnd(Date()).map { "Break until \(model.engine.days.clock($0))" } ?? "Break 5 min"
    }
}

/// How the session went.
private struct TaskSummary: View {
    @Environment(AppModel.self) private var model
    let size: CGFloat
    /// A new level is mentioned in the window only. The popover stays small.
    var showsLevel = false

    var body: some View {
        let _ = model.statsVersion
        let e = model.engine, sits = e.data.todo.run?.sits ?? []
        let planned = sits.reduce(0) { $0 + $1.plan }
        VStack(spacing: size * 0.05) {
            Text(model.tasks.headline).font(.system(size: size * 0.23, weight: .thin)).foregroundStyle(Color.ink)
            Text("Session over. You planned \(Format.duration(Double(planned) * 60)).")
                .font(.system(size: 13)).foregroundStyle(Color.quiet)
            if showsLevel, let l = e.newLevel {
                Text("Level \(l.number), \(l.name)").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.ink)
            }
            VStack(alignment: .leading, spacing: 6) {
                line("Done", sits.filter { $0.out == .done })
                line("Parked", sits.filter { $0.out == .parked })
                line("Unfinished", sits.filter { $0.out == .unfinished && $0.start != nil })
                line("Not started", sits.filter { $0.out == .unfinished && $0.start == nil })
                line("Came up", e.cameUp.map(\.name))
            }
            .font(.system(size: 13)).frame(maxWidth: 360)
        }
        .padding(.top, size * 0.06)
    }

    private func line(_ title: String, _ sits: [Sitting]) -> some View {
        line(title, sits.map { $0.start == nil ? $0.name : "\($0.name), \(Int(($0.sec / 60).rounded())) of \($0.plan) min" })
    }

    @ViewBuilder private func line(_ title: String, _ names: [String]) -> some View {
        if !names.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).foregroundStyle(Color.quiet).frame(width: 74, alignment: .leading)
                Text(names.joined(separator: "\n")).foregroundStyle(Color.ink)
                Spacer(minLength: 0)
            }
        }
    }
}

/// Adds a task, or parks what came up while a session runs.
struct TaskEntry: View {
    @Environment(AppModel.self) private var model
    /// Set in the panel over other apps: closes it, with a message if something was done.
    var quick: ((String?) -> Void)?
    @State private var text = ""
    /// Minutes chosen with the arrow keys.
    @State private var chosen: Int?
    @State private var note = ""

    var body: some View {
        let _ = model.statsVersion
        let e = model.engine, live = e.taskSessionLive, typed = parseTask(text)
        let usual = chosen == nil && typed.minutes == nil ? e.usualMinutes(typed.name) : nil
        let minutes = chosen ?? typed.minutes ?? usual ?? model.taskSettings.minutes
        if model.tasks.state != .noAnswer {
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    TaskField(text: $text, prompt: live ? "Something came up?" : "What needs doing?") {
                        add(typed.name, chosen ?? typed.minutes, live)
                    } now: {
                        doNow(typed.name, chosen ?? typed.minutes)
                    } step: { up in
                        // Steps of five: 12 goes to 15 or 10.
                        chosen = up ? min(180, (minutes / 5 + 1) * 5) : max(1, ((minutes + 4) / 5 - 1) * 5)
                    }
                    Text(usual != nil ? "usually \(minutes) min" : "\(minutes) min")
                        .font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.quiet)
                }
                .padding(.horizontal, 12).frame(height: 34)
                .background(Color.ink.opacity(0.05), in: .rect(cornerRadius: 8))
                let message = !live && e.sessionFull ? "This session is full. New tasks go to Later."
                    : live && (quick != nil || !typed.name.isEmpty) ? hint : quick != nil ? "Return adds it" : note
                if !message.isEmpty {
                    Text(message).font(.system(size: 12)).foregroundStyle(Color.quiet)
                        .lineLimit(2).multilineTextAlignment(.center)
                }
            }
            .onChange(of: text) { old, new in
                if parseTask(old).minutes != parseTask(new).minutes || new.isEmpty { chosen = nil }
                if !new.isEmpty { note = "" }
            }
            .onChange(of: model.tasks.task) { note = "" }
        }
    }

    /// What each key would do, before it is pressed.
    private var hint: String {
        let e = model.engine
        guard e.canDoNow else { return "Return parks it" }
        return "Return parks it. ⌘Return does it now" + (e.displaced.map { ", and \($0.name) moves to Later." } ?? ".")
    }

    private func doNow(_ name: String, _ minutes: Int?) {
        guard !name.isEmpty, model.engine.canDoNow else { return }
        let back = model.tasks.task
        model.doNow(name, minutes: minutes)
        text = ""
        chosen = nil
        quick?("Now: \(name)." + (back.map { " Then back to \($0)." } ?? ""))
    }

    private func add(_ name: String, _ minutes: Int?, _ live: Bool) {
        if name.isEmpty {
            if let quick { return quick(nil) }
            if model.tasks.state == .plan { model.startSession() }
            return
        }
        var message = ""
        if live {
            model.parkNew(name, minutes: minutes)
            message = "Parked." + (model.tasks.task.map { " Back to \($0)." } ?? "")
        } else {
            let full = model.engine.sessionFull
            model.addTask(name, minutes: minutes)
            if quick != nil { message = full ? "Added to Later." : "Added to your next session." }
        }
        note = message
        quick?(message)
        text = ""
        chosen = nil
    }
}

/// An AppKit field, because its commands arrive only after an input method is done with the key.
/// Return and the arrows can then never cut off Chinese that is still being composed.
struct TaskField: NSViewRepresentable {
    static let id = NSUserInterfaceItemIdentifier("task-field")
    @Binding var text: String
    let prompt: String
    let submit: () -> Void
    /// Command-Return.
    let now: () -> Void
    let step: (_ up: Bool) -> Void

    static func find(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if view.identifier == id { return view as? NSTextField }
        return view.subviews.lazy.compactMap { find(in: $0) }.first
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let f = Field()
        f.now = { [weak c = context.coordinator] in c?.parent.now() }
        f.identifier = Self.id
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: 14)
        f.cell?.isScrollable = true
        f.cell?.wraps = false
        f.delegate = context.coordinator
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return f
    }

    func updateNSView(_ f: NSTextField, context: Context) {
        context.coordinator.parent = self
        f.placeholderString = prompt
        f.setAccessibilityLabel(prompt)
        // Setting the text would end composition, so leave it alone until the input method is done.
        let composing = (f.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
        if !composing, f.stringValue != text { f.stringValue = text }
    }

    /// Command-Return never reaches the delegate, so the field takes it itself.
    private final class Field: NSTextField {
        var now: () -> Void = {}

        override func performKeyEquivalent(with e: NSEvent) -> Bool {
            let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
            guard let editor = currentEditor() as? NSTextView, !editor.hasMarkedText(),
                  mods == .command, e.keyCode == 36 || e.keyCode == 76 else { return super.performKeyEquivalent(with: e) }
            now()
            return true
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: TaskField
        init(_ parent: TaskField) { self.parent = parent }

        func controlTextDidChange(_ n: Notification) {
            guard let f = n.object as? NSTextField else { return }
            parent.text = f.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            let ours = [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.moveUp(_:)),
                        #selector(NSResponder.moveDown(_:)), #selector(NSResponder.cancelOperation(_:))]
            // Swallowed while composing: left to the field, Return would end the composition.
            if textView.hasMarkedText() { return ours.contains(command) }
            switch command {
            case #selector(NSResponder.insertNewline(_:)): parent.submit()
            case #selector(NSResponder.moveUp(_:)): parent.step(true)
            case #selector(NSResponder.moveDown(_:)): parent.step(false)
            case #selector(NSResponder.cancelOperation(_:)): 
                if let panel = control.window as? QuickPanel { panel.cancelOperation(nil) } else { control.window?.makeFirstResponder(nil) }
            default: return false
            }
            return true
        }
    }
}

/// One list with a line in it: this session above, later below.
private struct TaskLists: View {
    @Environment(AppModel.self) private var model
    /// The row being dragged, how far, and where the pointer is.
    @State private var drag: (id: Int, moved: CGFloat, y: CGFloat)?

    var body: some View {
        let _ = model.statsVersion
        let e = model.engine, live = e.taskSessionLive
        let sits = live ? e.data.todo.run!.sits : []
        let picked = e.data.todo.pick.compactMap { id in e.data.todo.list.first { $0.id == id } }
        let taken = live ? sits.count : picked.count
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("This session")
                Spacer()
                Text("\(taken) of \(e.data.todo.set.most)").monospacedDigit()
            }
            .heading()
            if live {
                let current = sits.firstIndex { $0.out == nil }
                ForEach(Array(sits.enumerated()), id: \.element.task) { i, s in
                    if s.out == nil, let t = e.data.todo.list.first(where: { $0.id == s.task }) {
                        row(t, i == current ? .current : .picked, started: s.start != nil)
                    } else {
                        EndedRow(sitting: s)
                    }
                }
            } else if picked.isEmpty {
                Text("Pick up to \(e.data.todo.set.most) tasks").font(.system(size: 13)).foregroundStyle(Color.quiet)
                    .frame(height: 30)
            } else {
                ForEach(picked) { row($0, .picked) }
            }
            if !e.later.isEmpty {
                Rectangle().fill(Color.hairline).frame(height: 1)
                Text("Later").heading()
                ForEach(e.later) { row($0, .later) }
            }
        }
        .coordinateSpace(.named("tasks"))
        .overlay(alignment: .top) {
            if let d = drag, let to = target(d.id, d.y, taken) {
                Capsule().fill(Color.focus).frame(height: 2).offset(y: to.line - 1).allowsHitTesting(false)
            }
        }
    }

    private func row(_ t: TaskItem, _ dot: TaskRow.Dot, started: Bool = false) -> some View {
        let e = model.engine, dragged = drag?.id == t.id
        let taken = e.taskSessionLive ? e.data.todo.run!.sits.count : e.data.todo.pick.count
        return TaskRow(task: t, dot: dot, started: started) { v in
            drag = (t.id, v.translation.height, v.location.y)
        } dropped: { v in
            if let to = target(t.id, v.location.y, taken) { model.placeTask(t.id, inSession: to.session, at: to.index) }
            drag = nil
        }
        .offset(y: dragged ? drag!.moved : 0).opacity(dragged ? 0.7 : 1).zIndex(dragged ? 1 : 0)
    }

    /// The gap nearest the pointer, from the fixed heights of headings and rows.
    private func target(_ id: Int, _ y: CGFloat, _ taken: Int) -> (session: Bool, index: Int, line: CGFloat)? {
        let bottom = Self.heading + CGFloat(max(1, taken)) * Self.row, session = y < bottom
        let top = session ? Self.heading : bottom + 1 + Self.heading
        guard let i = model.engine.landing(id, inSession: session, at: Int(((y - top) / Self.row).rounded())) else { return nil }
        // With nothing in Later yet, its heading isn't there either.
        return (session, i, !session && model.engine.later.isEmpty ? bottom : top + CGFloat(i) * Self.row)
    }

    static let heading: CGFloat = 25, row: CGFloat = 30
}

private extension View {
    func heading() -> some View {
        font(.system(size: 12, weight: .medium)).foregroundStyle(Color.quiet).frame(height: TaskLists.heading)
    }
}

/// A finished or parked task keeps its place until the session ends.
private struct EndedRow: View {
    let sitting: Sitting

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: sitting.out == .done ? "checkmark" : "arrow.turn.right.down")
                .font(.system(size: 9, weight: .semibold)).frame(width: 12)
            Text(sitting.name).strikethrough(sitting.out == .done).lineLimit(1)
            Spacer()
            Text("\(Int((sitting.sec / 60).rounded())) min").font(.system(size: 12)).monospacedDigit()
                .padding(.trailing, 24) // In line with the rows that can be dragged.
        }
        .font(.system(size: 13)).foregroundStyle(Color.quiet).frame(height: 30)
        .accessibilityElement(children: .combine)
        .accessibilityValue(sitting.out == .done ? "Done" : "Parked")
    }
}

private struct TaskRow: View {
    enum Dot { case current, picked, later }
    private enum Part { case name, minutes }

    @Environment(AppModel.self) private var model
    let task: TaskItem
    let dot: Dot
    let started: Bool
    let dragged: (DragGesture.Value) -> Void
    let dropped: (DragGesture.Value) -> Void
    @State private var over = false
    @State private var name = ""
    @State private var minutes = ""
    @FocusState private var focus: Part?

    var body: some View {
        let _ = model.statsVersion
        let left = Int((task.left / 60).rounded(.up)), full = model.engine.sessionFull
        HStack(spacing: 10) {
            if dot == .later, full {
                Menu {
                    Section("Swap with") {
                        ForEach(model.engine.swappable) { t in
                            Button(t.name) { model.swapTask(task.id, with: t.id) }
                        }
                    }
                } label: { circle }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .allowsHitTesting(!model.engine.swappable.isEmpty)
                .help("This session is full. Swap with one of its tasks.")
                .accessibilityLabel("Swap \(task.name) into this session")
            } else {
                Button { model.setPicked(task.id, dot == .later) } label: { circle }
                    // Not `disabled`, which would fade the current task's dot.
                    .buttonStyle(.plain).allowsHitTesting(!started)
                    .help(started ? "" : dot == .later ? "Move to this session" : "Move to Later")
                    .accessibilityLabel(dot == .later ? "Move \(task.name) to this session" : "Move \(task.name) to Later")
            }
            TextField("Name", text: $name).focused($focus, equals: .name)
                .foregroundStyle(dot == .later ? Color.quiet : .ink).fontWeight(dot == .current ? .medium : .regular)
            if started {
                Text("\(task.plan) min").font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.quiet)
            } else {
                TextField("Minutes", text: $minutes).focused($focus, equals: .minutes)
                    .multilineTextAlignment(.trailing).frame(width: 30)
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.quiet)
                Text("min").font(.system(size: 12)).foregroundStyle(Color.quiet).padding(.leading, -6)
            }
            // The rest of the row is text to click into, so dragging needs a place of its own.
            Image(systemName: "line.3.horizontal").font(.system(size: 10)).foregroundStyle(Color.quiet)
                .frame(width: 14, height: 30).contentShape(.rect)
                .opacity(movable ? (over ? 1 : 0.35) : 0).allowsHitTesting(movable)
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("tasks")).onChanged(dragged).onEnded(dropped))
                .help("Drag to move").accessibilityHidden(true)
        }
        .onHover { over = $0 }
        .textFieldStyle(.plain).labelsHidden().font(.system(size: 13)).frame(height: 30)
        .onAppear { reset(left) }
        .onChange(of: task) { if focus == nil { reset(left) } }
        .onChange(of: focus) { old, new in
            if let old { commit(old, left) }
            if new != nil { model.editingTask = task.id } else if model.editingTask == task.id { model.editingTask = nil }
        }
        .onSubmit { focus = nil }
        .onExitCommand {
            reset(left)
            focus = nil
        }
        .contextMenu {
            Button("Move Up") { model.moveTask(task.id, by: -1) }
            Button("Move Down") { model.moveTask(task.id, by: 1) }
            Divider()
            Button("Delete", role: .destructive) { model.deleteTask(task.id) }.disabled(started)
        }
    }

    private var movable: Bool { !started && dot != .current }

    private var circle: some View {
        Circle().fill(dot == .later ? .clear : Color.focus)
            .overlay(Circle().stroke(dot == .later ? Color.quiet.opacity(0.5) : .clear))
            .frame(width: 9, height: 9).frame(width: 12, height: 24).contentShape(.rect)
    }

    private func reset(_ left: Int) {
        name = task.name
        minutes = String(left)
    }

    private func commit(_ part: Part, _ left: Int) {
        switch part {
        case .name:
            if name != task.name { model.renameTask(task.id, name) }
            if name.trimmingCharacters(in: .whitespaces).isEmpty { name = task.name }
        case .minutes:
            if let m = Int(minutes), m != left, (1...180).contains(m) { model.setMinutes(task.id, m) } else { minutes = String(left) }
        }
    }
}
