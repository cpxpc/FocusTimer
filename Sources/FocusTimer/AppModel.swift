import AppKit
import FocusCore
import Observation
import UserNotifications

/// Runs the engine on a clock, saves its data and publishes what the views show.
@MainActor @Observable
final class AppModel {
    private(set) var status: Status
    private(set) var tasks: TaskStatus
    private(set) var mode = TaskData.Mode.clock
    /// The task row being edited, which Option-Up and Option-Down move.
    @ObservationIgnored var editingTask: Int?
    /// The window or popover is in front, so a notification would only repeat it.
    @ObservationIgnored var inFront: () -> Bool = { false }
    private(set) var profiles: [Profile] = []
    private(set) var profileID = 0
    private(set) var running = false
    private(set) var sound = true
    /// Bumped when charts, the day's timeline and upcoming sessions need a redraw.
    private(set) var statsVersion = 0
    private(set) var loadProblem: String?
    private(set) var saveProblem: String?
    /// Shortcuts the system refused.
    var shortcutProblem: String?
    /// A new shortcut is being typed in Settings.
    var recordingShortcut = false
    var message = ""
    enum Page: String, CaseIterable { case today = "Today", schedule = "Schedule", insights = "Insights" }
    var page = Page.today
    /// The profile open in the editor.
    var editing: Profile?

    @ObservationIgnored private(set) var engine: Engine
    @ObservationIgnored var openSettings: () -> Void = {}
    @ObservationIgnored var onStatus: ((MenuBarLabel) -> Void)?
    @ObservationIgnored private var store: Store
    @ObservationIgnored private let chime = Chime()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private var unsavedSince: Date?
    @ObservationIgnored private var lastStats = Date.distantPast

    init(store: Store = Store()) {
        self.store = store
        let now = Date()
        let (data, problem) = store.load()
        engine = Engine(data: data ?? AppData(since: Days().key(now)))
        engine.reopen(now)
        status = engine.status(now)
        tasks = engine.taskStatus(now)
        loadProblem = problem
        refresh()
    }

    func start() {
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common) // Keeps counting while a menu is open.
        timer = t
        NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                NSTimeZone.resetSystemTimeZone()
                self?.act { e, _ in e.setDays(Days()) }
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.act { $0.sleep($1) } }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.act { $0.wake($1) } }
        }
        tick()
    }

    private func tick() {
        let now = Date()
        let alerts = engine.tick(now)
        for a in alerts { notify(a) }
        if !alerts.isEmpty { statsVersion += 1 }
        // Totals are shown in whole minutes.
        if now.timeIntervalSince(lastStats) > 60 || engine.days.key(now) != engine.days.key(lastStats) {
                lastStats = now
            statsVersion += 1
        }
        // Time since the last save is recounted on launch, so saving often isn't needed.
        if busy, now.timeIntervalSince(lastSave) > 30 { save() }
        if let u = unsavedSince, now.timeIntervalSince(u) > 1 { save() }
        refresh(now)
    }

    private func refresh(_ now: Date = Date()) {
        // Assign only on change: every assignment redraws the views that read the value.
        let s = engine.status(now)
        if s != status { status = s }
        if engine.data.profs != profiles { profiles = engine.data.profs }
        if engine.data.pid != profileID { profileID = engine.data.pid }
        if engine.data.on != running { running = engine.data.on }
        if engine.data.snd != sound { sound = engine.data.snd }
        let t = engine.taskStatus(now)
        if t != tasks { tasks = t }
        if engine.data.todo.mode != mode { mode = engine.data.todo.mode }
        Notifier.settle(engine.question)
        // The menu bar follows whatever is counting.
        onStatus?(engine.clockSuspended || mode == .tasks && !running && s.mode == .paused
            ? menuBarLabel(for: t) : menuBarLabel(for: s))

        if busy, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                            reason: "Focus timer running")
        } else if !busy, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }
    }

    private var busy: Bool { engine.locked || engine.taskTicking || engine.breakOwed(Date()) }

    /// Applies a change, then saves and redraws.
    private func act(_ change: (inout Engine, Date) -> Void) {
        change(&engine, Date())
        save()
        statsVersion += 1
        refresh()
    }

    func save() {
        lastSave = Date()
        unsavedSince = nil
        do {
            try store.save(engine.data)
            if saveProblem != nil { saveProblem = nil }
        } catch {
            saveProblem = "Could not save: \(error.localizedDescription)"
        }
    }

    // MARK: Timer

    func toggle() {
        act { $0.toggle($1) }
        if running {
            play(.start)
            Notifier.requestPermission()
        }
    }

    func borrow(_ minutes: Int) {
        act { $0.lend(minutes: minutes, $1) }
        if engine.data.lend != nil { play(.start) }
    }

    func endBorrow() {
        act { $0.endLend($1) }
        play(.focus)
    }

    func repay() {
        act { $0.repay($1) }
        if engine.data.repay != nil { play(.start) }
    }

    func stopRepay() { act { $0.stopRepay($1) } }
    func useProfile(_ id: Int) { act { $0.useProfile(id, $1) } }

    var task: String {
        get { access(keyPath: \.task); return engine.data.task }
        set {
            withMutation(keyPath: \.task) { engine.setTask(newValue) }
            unsavedSince = Date() // Saved once typing stops.
            refresh()
        }
    }

    var range: Int {
        get { _ = statsVersion; return engine.data.range }
        set { act { e, _ in e.setRange(newValue) } }
    }

    // MARK: Tasks

    func setMode(_ m: TaskData.Mode) { act { e, _ in e.setMode(m) } }

    func startSession() {
        act { $0.startSession($1) }
        guard engine.taskSessionLive else { return }
        play(.start)
        Notifier.requestPermission()
    }

    func resumeTask() {
        let next = tasks.state == .between
        act { $0.resumeTask($1) }
        play(next ? .focus : .start)
    }

    func pauseTask() { act { $0.pauseTask($1) } }
    func waitBetween() { act { $0.waitBetween($1) } }
    func finishTask() { ending { $0.finishTask($1) } }
    func parkTask() { ending { $0.parkTask($1) } }
    func addTime() { act { $0.addTime($1) } }
    func stillOnIt() { act { $0.stillOnIt($1) } }
    func endSession() { ending { $0.endSession($1) } }

    private func ending(_ change: (inout Engine, Date) -> Void) {
        act(change)
        if tasks.resting { play(.rest) } else if tasks.state == .over { play(.done) }
        if engine.breakDue(Date()) != nil { return } // The screen says so.
        // Pressed from another app: the next task is about to start.
        if tasks.state == .between, !inFront() { ask("\(tasks.title)\(tasks.resting ? ". Next" : ""): \(tasks.task ?? "")") }
    }

    private func ask(_ message: String) {
        Notifier.post(message, kind: Notifier.Kind(tasks.state), question: engine.question)
    }

    /// The shortcut for done, which starts the next task when one is waiting.
    func doneKey() {
        switch tasks.state {
        case .between: resumeTask()
        case .running, .paused, .timesUp, .noAnswer: finishTask()
        case .plan, .over, .rest: break
        }
    }

    /// A notification button. One pressed after things moved on does nothing.
    func answer(_ button: Notifier.Button, to question: String) {
        guard engine.question == question else { return }
        switch button {
        case .done: finishTask()
        case .add: addTime()
        case .park, .wasnt: parkTask()
        case .still: stillOnIt()
        case .start: resumeTask()
        case .wait: waitBetween()
        }
    }

    func doNow(_ name: String, minutes: Int?) {
        act { $0.doNow(name, minutes: minutes, $1) }
        play(.start)
    }

    func startBreak() {
        act { $0.startBreak($1) }
        play(.rest)
    }

    /// The emergency way out of a full-screen break.
    func leaveBreak() { act { $0.leaveBreak($1) } }

    var fullBreaks: Bool {
        get { _ = statsVersion; return engine.fullBreaks }
        set { act { e, _ in e.setFullBreaks(newValue) } }
    }

    func planNext() { act { $0.planNext($1) } }

    func addTask(_ name: String, minutes: Int?) { act { e, _ in e.addTask(name, minutes: minutes) } }
    func parkNew(_ name: String, minutes: Int?) { act { $0.park(name, minutes: minutes, $1) } }
    func setPicked(_ id: Int, _ on: Bool) { act { e, _ in e.setPicked(id, on) } }
    func renameTask(_ id: Int, _ name: String) { act { e, _ in e.renameTask(id, name) } }
    func setMinutes(_ id: Int, _ m: Int) { act { e, _ in e.setMinutes(id, m) } }
    func deleteTask(_ id: Int) { act { e, _ in e.deleteTask(id) } }
    func swapTask(_ id: Int, with other: Int) { act { e, _ in e.swapTask(id, with: other) } }
    func placeTask(_ id: Int, inSession: Bool, at i: Int) { act { e, _ in e.placeTask(id, inSession: inSession, at: i) } }
    func moveTask(_ id: Int, by step: Int) { act { e, _ in e.moveTask(id, by: step) } }

    var taskSettings: TaskSettings {
        get { _ = statsVersion; return engine.data.todo.set }
        set { act { e, _ in e.setTaskSettings(newValue) } }
    }

    /// The action keys, for when no text is being edited. Returns whether the key was used.
    func taskKey(_ key: String) -> Bool {
        let s = tasks.state
        switch (key, s) {
        case ("\r", .plan): startSession()
        case ("\r", .running), ("\r", .timesUp), ("\r", .noAnswer): finishTask()
        case ("\r", .paused), ("\r", .between), (" ", .paused): resumeTask()
        case ("\r", .over), ("\r", .rest): planNext()
        case (" ", .running): pauseTask()
        case ("a", .running), ("a", .timesUp): addTime()
        case ("a", .noAnswer): stillOnIt()
        case ("p", .running), ("p", .paused), ("p", .timesUp), ("p", .noAnswer): parkTask()
        default: return false
        }
        return true
    }

    // MARK: Alerts

    private func notify(_ a: Alert) {
        play(a.tune)
        refresh()
        if a.tune == .rest, engine.breakDue(Date()) != nil {
            // The screen already says so.
        } else if engine.clockSuspended || mode == .tasks {
            if !inFront() { ask(a.message) }
        } else {
            Notifier.post(a.message)
        }
        save()
    }

    private func play(_ t: Tune?) {
        if engine.data.snd, let t { chime.play(t) }
    }

    func toggleSound() {
        act { e, _ in e.setSound(!e.data.snd) }
        play(.start)
    }

    func testSound() { chime.play(.focus) }

    // MARK: Data

    var hasHistory: Bool { !engine.data.days.isEmpty || !engine.data.todo.list.isEmpty || !engine.data.todo.log.isEmpty }

    /// Reads a Focus export without applying it, so the app can ask before replacing history.
    func readExport(_ json: Data) -> AppData? {
        let d = try? AppData.decode(json)
        message = d == nil ? "That is not a Focus export." : ""
        return d
    }

    func replaceData(with d: AppData) {
        act { $0.load(d, now: $1) }
        withMutation(keyPath: \.task) {}
        message = "Imported."
    }

    func exportData() -> Data? {
        save()
        return try? engine.data.encoded()
    }

    // MARK: Profiles

    func newProfile() {
        editing = Profile(id: engine.newProfileID, name: "", sess: [Session("09:00", "12:00")])
    }

    func duplicate(_ p: Profile) {
        editing = Profile(id: engine.newProfileID, name: "\(p.name) copy", focus: p.focus, brk: p.brk, sess: p.sess)
    }

    func saveProfile(_ p: Profile) { act { $0.saveProfile(p, $1) } }
    func deleteProfile(_ id: Int) { act { $0.deleteProfile(id, $1) } }
}

/// Files in ~/Library/Application Support/FocusTimer.
struct Store {
    let folder: URL

    /// FOCUS_TIMER_HOME points the app at another folder, for trying things without touching real data.
    init(folder: URL = ProcessInfo.processInfo.environment["FOCUS_TIMER_HOME"].map { URL(fileURLWithPath: $0) }
        ?? URL.applicationSupportDirectory.appending(path: "FocusTimer")) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private var dataURL: URL { folder.appending(path: "data.json") }
    /// Tasks again, in a file version 1.0 never touches. It drops them from data.json.
    private var tasksURL: URL { folder.appending(path: "tasks.json") }
    private var savedCopy: TaskCopy?

    func load() -> (AppData?, problem: String?) {
        var data: AppData?, problems: [String] = []
        if FileManager.default.fileExists(atPath: dataURL.path) {
            data = try? AppData.decode(Data(contentsOf: dataURL))
            if data == nil {
                let name = setAside(dataURL)
                problems.append("Saved data could not be read, so the app started fresh. The old file is kept as \(name).")
            } else if data!.tasksUnreadable {
                problems.append("Saved tasks could not be read. The old file is kept as \(setAside(dataURL)).")
            }
        }
        if FileManager.default.fileExists(atPath: tasksURL.path) {
            if let copy = try? TaskCopy.decode(Data(contentsOf: tasksURL)) {
                var d = data ?? AppData(since: copy.days.keys.min() ?? Days().key(Date()))
                if d.restoreTasks(copy) {
                    data = d
                    problems.append("Your tasks were missing from the saved data and were restored from their copy.")
                }
            } else {
                _ = setAside(tasksURL)
            }
        }
        return (data, problems.isEmpty ? nil : problems.joined(separator: " "))
    }

    /// Keeps a file that the next save would overwrite. Returns its new name.
    private func setAside(_ url: URL) -> String {
        let name = "\(url.deletingPathExtension().lastPathComponent)-unreadable-\(Int(Date().timeIntervalSince1970)).json"
        try? FileManager.default.copyItem(at: url, to: folder.appending(path: name))
        return name
    }

    mutating func save(_ d: AppData) throws {
        try d.encoded().write(to: dataURL, options: .atomic)
        let copy = TaskCopy(d)
        guard copy != savedCopy, d.todo != TaskData() || FileManager.default.fileExists(atPath: tasksURL.path) else { return }
        try copy.encoded().write(to: tasksURL, options: .atomic)
        savedCopy = copy
    }
}

enum Notifier {
    // UNUserNotificationCenter crashes outside an app bundle, such as under `swift run`.
    private static var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : .current()
    }

    /// What a notification asks, which decides its buttons.
    enum Kind: String, CaseIterable {
        case timesUp, noAnswer, between

        init?(_ s: TaskStatus.State) {
            switch s {
            case .timesUp: self = .timesUp
            case .noAnswer: self = .noAnswer
            case .between: self = .between
            default: return nil
            }
        }

        /// In the order of the buttons in the window.
        var buttons: [Button] {
            switch self {
            case .timesUp: [.done, .add, .park]
            case .noAnswer: [.done, .still, .wasnt]
            case .between: [.start, .wait]
            }
        }
    }

    enum Button: String {
        case done = "Done", add = "Add 5 min", park = "Park it", still = "Still on it", wasnt = "I wasn't"
        case start = "Start now", wait = "Wait"
    }

    /// The question on screen, taken away once it is answered.
    @MainActor private static var asked: String?

    static func prepare(_ delegate: UNUserNotificationCenterDelegate) {
        center?.delegate = delegate
        center?.setNotificationCategories(Set(Kind.allCases.map { k in
            UNNotificationCategory(identifier: k.rawValue, actions: k.buttons.map {
                UNNotificationAction(identifier: $0.rawValue, title: $0.rawValue)
            }, intentIdentifiers: [])
        }))
    }

    @MainActor static func settle(_ question: String?) {
        guard let a = asked, a != question else { return }
        asked = nil
        center?.removePendingNotificationRequests(withIdentifiers: ["task"])
        center?.removeDeliveredNotifications(withIdentifiers: ["task"])
    }

    static func requestPermission() {
        center?.requestAuthorization(options: [.alert]) { _, _ in }
    }

    @MainActor static func post(_ message: String, kind: Kind? = nil, question: String? = nil) {
        let c = UNMutableNotificationContent()
        c.title = "Focus"
        c.body = message
        if let kind, let question {
            c.categoryIdentifier = kind.rawValue
            c.userInfo = ["question": question]
            asked = question
        }
        center?.add(UNNotificationRequest(identifier: kind == nil ? "phase" : "task", content: c, trigger: nil))
    }
}
