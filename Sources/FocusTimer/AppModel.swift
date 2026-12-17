import AppKit
import FocusCore
import Observation
import UserNotifications

/// Runs the engine on a clock, saves its data and publishes what the views show.
@MainActor @Observable
final class AppModel {
    private(set) var status: Status
    private(set) var profiles: [Profile] = []
    private(set) var profileID = 0
    private(set) var running = false
    private(set) var sound = true
    /// Bumped when charts, the day's timeline and upcoming sessions need a redraw.
    private(set) var statsVersion = 0
    private(set) var loadProblem: String?
    private(set) var saveProblem: String?
    var message = ""
    enum Page: String, CaseIterable { case today = "Today", schedule = "Schedule", insights = "Insights" }
    var page = Page.today
    /// The profile open in the editor.
    var editing: Profile?

    @ObservationIgnored private(set) var engine: Engine
    @ObservationIgnored var openSettings: () -> Void = {}
    @ObservationIgnored var onStatus: ((Status) -> Void)?
    @ObservationIgnored private let store: Store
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
        status = engine.status(now)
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
        if engine.locked, now.timeIntervalSince(lastSave) > 30 { save() }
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
        onStatus?(s)

        if engine.locked, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                            reason: "Focus timer running")
        } else if !engine.locked, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }
    }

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

    // MARK: Alerts

    private func notify(_ a: Alert) {
        play(a.tune)
        Notifier.post(a.message)
        save()
    }

    private func play(_ t: Tune) {
        if engine.data.snd { chime.play(t) }
    }

    func toggleSound() {
        act { e, _ in e.setSound(!e.data.snd) }
        play(.start)
    }

    func testSound() { chime.play(.focus) }

    // MARK: Data

    var hasHistory: Bool { !engine.data.days.isEmpty }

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

    func load() -> (AppData?, problem: String?) {
        guard FileManager.default.fileExists(atPath: dataURL.path) else { return (nil, nil) }
        do {
            return (try AppData.decode(Data(contentsOf: dataURL)), nil)
        } catch {
            // Keep the unreadable file; the next save would overwrite it.
            let aside = folder.appending(path: "data-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: dataURL, to: aside)
            return (nil, "Saved data could not be read, so the app started fresh. The old file is kept as \(aside.lastPathComponent).")
        }
    }

    func save(_ d: AppData) throws { try d.encoded().write(to: dataURL, options: .atomic) }
}

enum Notifier {
    // UNUserNotificationCenter crashes outside an app bundle, such as under `swift run`.
    private static var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : .current()
    }

    static func requestPermission() {
        center?.requestAuthorization(options: [.alert]) { _, _ in }
    }

    static func post(_ message: String) {
        let c = UNMutableNotificationContent()
        c.title = "Focus"
        c.body = message
        center?.add(UNNotificationRequest(identifier: "phase", content: c, trigger: nil))
    }
}
