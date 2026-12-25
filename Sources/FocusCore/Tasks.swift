import Foundation

// Task sessions: a few registered tasks worked through one at a time, each with its own time.
// Like the clock, everything follows from saved moments, so any gap can be replayed.

/// Limits on what a file may hold. Numbers beyond them would overflow or loop for ages, and since the
/// file is read again at every launch, the app could never open.
private enum Sane {
    static let seconds = 0.0...1e7
    static func id(_ n: Int) -> Bool { (1..<(1 << 53)).contains(n) }
    /// 2000 to 2200.
    static func date(_ d: Date?) -> Bool { d.map { (946_684_800...7_258_118_400).contains($0.timeIntervalSince1970) } ?? true }
    static func plan(_ n: Int) -> Int { min(180, max(1, n)) }
}

public struct TaskItem: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var name: String
    /// Minutes first planned. Adding time doesn't change it, so estimates stay honest.
    public var plan: Int
    /// Seconds allowed so far, including time added.
    public var limit: Double
    /// Seconds counted so far, over every session.
    public var used = 0.0
    /// It came up in the middle of a session.
    public var up = false

    public var left: Double { max(0, limit - used) }

    fileprivate var checked: TaskItem? {
        guard Sane.id(id), Sane.seconds.contains(limit), Sane.seconds.contains(used) else { return nil }
        var t = self
        t.plan = Sane.plan(plan)
        return t
    }
}

/// One task's part in one session. Ended ones that were started make up the history.
public struct Sitting: Codable, Equatable, Sendable {
    public enum Outcome: String, Codable, Sendable { case done, parked, unfinished }
    public var task: Int
    public var name: String
    public var plan: Int
    public var up = false
    /// Nil until work on it starts.
    public var start: Date?
    public var end: Date?
    /// Seconds counted, and the part of them that came after time was up.
    public var sec = 0.0
    public var over = 0.0
    /// Nil while the task is still open.
    public var out: Outcome?

    fileprivate var checked: Sitting? {
        guard Sane.id(task), Sane.seconds.contains(sec), Sane.seconds.contains(over),
              Sane.date(start), Sane.date(end) else { return nil }
        var s = self
        s.plan = Sane.plan(plan)
        return s
    }
}

public struct TaskRun: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable { case running, paused, timesUp, noAnswer, between, over, rest }
    public var state: State
    /// The moment up to which running time is counted, or when the state began.
    public var at: Date
    public var start: Date
    /// In order. The first open one is the current task.
    public var sits: [Sitting]
    /// Time past the limit that has not been answered for, besides what has passed since `at`.
    public var pending: [Span] = []
    public var parked: Date?
    /// The Mac went to sleep without an answer, so time since `at` isn't work.
    public var asleep = false
    /// When a break ends. Between tasks and once the session is over, it is a scheduled one that had to wait.
    public var until: Date?
    /// Scheduled breaks up to this moment have been taken, or slept or paused through.
    public var rested: Date?

    fileprivate var checked: TaskRun? {
        var r = self
        r.sits = sits.compactMap(\.checked)
        guard r.sits.count == sits.count, [at, start, parked, until, rested].allSatisfy(Sane.date),
              pending.allSatisfy({ Sane.date($0.s) && Sane.date($0.e) && $0.e.timeIntervalSince($0.s) < 86400 }),
              // A break lasts minutes, or as long as a scheduled one, which is at most a day.
              until.map({ $0.timeIntervalSince(at) <= 86400 }) ?? true else { return nil }
        return r
    }
}

/// A small task that came up during a session.
public struct CameUp: Codable, Equatable, Sendable {
    public var task: Int
    public var name: String
    public var at: Date
    /// Done at once, not parked.
    public var now: Bool
}

/// A shortcut that works in every app, in the system's own key code and modifier bits.
public struct Shortcut: Codable, Equatable, Sendable {
    public var key: Int
    public var mods: Int
    /// How it is shown, such as ⌃⌥N.
    public var name: String

    public init(key: Int, mods: Int, name: String) { (self.key, self.mods, self.name) = (key, mods, name) }

    public static let off = Shortcut(key: -1, mods: 0, name: "")
    public var isOff: Bool { key < 0 }

    /// Off when a file holds something that can't be a shortcut, or one that plain typing would press.
    fileprivate var checked: Shortcut {
        let known = 0x100 | 0x200 | 0x800 | 0x1000, needed = 0x100 | 0x800 | 0x1000
        guard (0...127).contains(key), mods & ~known == 0, mods & needed != 0, (1...20).contains(name.count) else { return .off }
        return self
    }
}

public struct TaskSettings: Codable, Equatable, Sendable {
    /// Minutes for a new task.
    public var minutes = 10
    /// Tasks in a session.
    public var most = 3
    /// Minutes over before a task is parked.
    public var over = 5
    /// Something came up.
    public var cameUp = Shortcut(key: 45, mods: 0x1800, name: "⌃⌥N")
    /// Done, or start the next task. Only while a session runs.
    public var done = Shortcut(key: 36, mods: 0x1800, name: "⌃⌥Return")
    /// Missing in files from when ⌥Space, which launchers often take, was the default for `cameUp`.
    private var keys: Int? = 2

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        minutes = try c.decodeIfPresent(Int.self, forKey: .minutes) ?? minutes
        most = try c.decodeIfPresent(Int.self, forKey: .most) ?? most
        over = try c.decodeIfPresent(Int.self, forKey: .over) ?? over
        cameUp = try c.decodeIfPresent(Shortcut.self, forKey: .cameUp)?.checked ?? cameUp
        done = try c.decodeIfPresent(Shortcut.self, forKey: .done)?.checked ?? done
        // Only the old default moves, and only once, so ⌥Space can still be chosen.
        let new = TaskSettings().cameUp
        if try c.decodeIfPresent(Int.self, forKey: .keys) == nil, cameUp.key == 49, cameUp.mods == 0x800,
           done.key != new.key || done.mods != new.mods { cameUp = new }
    }

    var clamped: TaskSettings {
        var s = self
        s.minutes = min(180, max(1, minutes))
        s.most = min(10, max(1, most))
        s.over = min(60, max(1, over))
        return s
    }
}

public struct TaskData: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, Sendable { case clock, tasks }
    public var mode = Mode.clock
    /// Every open task, in order.
    public var list: [TaskItem] = []
    /// Tasks chosen for the next session, in order.
    public var pick: [Int] = []
    public var run: TaskRun?
    public var log: [Sitting] = []
    public var ups: [CameUp] = []
    public var set = TaskSettings()

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(Mode.self, forKey: .mode) ?? .clock
        var seen = Set<Int>()
        list = try c.decodeIfPresent([TaskItem].self, forKey: .list) ?? []
        list = list.compactMap(\.checked).filter { seen.insert($0.id).inserted }
        var picked = Set<Int>()
        pick = try c.decodeIfPresent([Int].self, forKey: .pick) ?? []
        pick = pick.filter { seen.contains($0) && picked.insert($0).inserted }
        run = try c.decodeIfPresent(TaskRun.self, forKey: .run)?.checked
        log = try c.decodeIfPresent([Sitting].self, forKey: .log) ?? []
        log = log.compactMap(\.checked)
        ups = try c.decodeIfPresent([CameUp].self, forKey: .ups) ?? []
        set = (try c.decodeIfPresent(TaskSettings.self, forKey: .set) ?? TaskSettings()).clamped
        if let r = run {
            let open = r.sits.filter { $0.out == nil }
            let ended = r.state == .over || r.state == .rest
            if ended != open.isEmpty || !open.allSatisfy({ seen.contains($0.task) }) { run = nil }
        }
    }
}

/// What a task session shows right now.
public struct TaskStatus: Equatable, Sendable {
    public enum State: Sendable { case plan, running, paused, timesUp, noAnswer, between, over, rest }
    public var state: State
    public var headline: String
    public var title: String
    public var task: String?
    /// Seconds left on the current task or break.
    public var remaining = 0
    /// Seconds past the limit without an answer.
    public var over = 0
    /// The part left of the task or break, or the part of the grace time used when over.
    public var fraction = 0.0
    /// Parts of the ring from 12 o'clock on. Outside planning, the current task is the last.
    public var arcs: [Double] = []
    /// On a break, also when tasks are still to come.
    public var resting = false
    /// Whole minutes that "Still on it" would add to the total. Nil when it can't be used.
    public var stillAdds: Int?
}

/// How long tasks of one name take, averaged over the ones finished.
public struct TaskStat: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var times: Int
    /// Seconds for each, on average.
    public var planned, actual: Double
}

/// The tasks as kept in a file of their own. Version 1.0 drops tasks from the main file when it saves.
public struct TaskCopy: Codable, Equatable, Sendable {
    public var todo: TaskData
    /// Task seconds by day.
    public var days: [String: Double]

    public init(_ d: AppData) {
        todo = d.todo
        days = d.days.compactMapValues(\.k)
    }

    public static func decode(_ json: Data) throws -> TaskCopy {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        return try d.decode(TaskCopy.self, from: json)
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .millisecondsSince1970
        e.outputFormatting = [.sortedKeys]
        return try e.encode(self)
    }
}

extension AppData {
    /// Puts tasks back when this data has none. Returns whether anything changed.
    public mutating func restoreTasks(_ copy: TaskCopy) -> Bool {
        guard todo == TaskData(), copy.todo != TaskData() else { return false }
        todo = copy.todo
        for (key, sec) in copy.days { if let f = days[key]?.f { days[key]!.k = min(sec, f) } }
        return true
    }
}

/// Reads the minutes at the end of a typed task: "Reply to Ming 10", "Call mum 5m", "回复小明10分钟".
public func parseTask(_ text: String) -> (name: String, minutes: Int?) {
    let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
    // Without a space, the number must follow a non-Latin letter, so "v5m" stays a name.
    let forms = [
        /^(.*\S)\s+([0-9]{1,3})(?:\s*(?:m|mins?|minutes?|分钟|分鐘))?$/.ignoresCase(),
        /^(.*[^\x00-\x7F0-9])([0-9]{1,3})\s*(?:m|mins?|minutes?|分钟|分鐘)$/.ignoresCase(),
    ]
    for form in forms {
        if let m = s.wholeMatch(of: form), let n = Int(m.2), (1...180).contains(n) {
            return (String(m.1.prefix(120)), n)
        }
    }
    return (String(s.prefix(120)), nil)
}

extension Engine {
    /// Seconds between one task and the next.
    static let gap = 8.0
    /// "Still on it" is offered this long after a task is parked.
    static let stillFor = 3600.0
    static let added = 300.0

    // MARK: The list

    private var run: TaskRun? { data.todo.run }
    private var current: Int? { run?.sits.firstIndex { $0.out == nil } }
    private func item(_ id: Int) -> Int? { data.todo.list.firstIndex { $0.id == id } }
    private var currentItem: Int? { current.flatMap { item(run!.sits[$0].task) } }

    /// A session is under way, so the switch between clock and tasks is hidden.
    public var taskSessionLive: Bool { run.map { $0.state != .over && $0.state != .rest } ?? false }

    /// The clock earns nothing during a session or its break, or minutes would count twice.
    public var clockSuspended: Bool { run.map { $0.state != .over || $0.until != nil } ?? false }

    /// Time is passing in a session or its break, so the app should keep awake and save.
    public var taskTicking: Bool {
        run.map { [.running, .timesUp, .between, .rest].contains($0.state) || $0.until != nil } ?? false
    }

    /// Small tasks that came up in the session on screen.
    public var cameUp: [CameUp] { run.map { r in data.todo.ups.filter { $0.at >= r.start } } ?? [] }

    /// Tasks that are neither chosen for the next session nor open in this one.
    public var later: [TaskItem] {
        let taken = data.todo.pick + (run?.sits.filter { $0.out == nil }.map(\.task) ?? [])
        return data.todo.list.filter { !taken.contains($0.id) }
    }

    public var sessionFull: Bool {
        (taskSessionLive ? run!.sits.count : data.todo.pick.count) >= data.todo.set.most
    }

    public mutating func setMode(_ m: TaskData.Mode) {
        guard !clockSuspended else { return }
        data.todo.mode = m
    }

    public mutating func setTaskSettings(_ s: TaskSettings) {
        data.todo.set = s.clamped
        data.todo.pick = Array(data.todo.pick.prefix(data.todo.set.most))
    }

    private static func same(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// Average minutes for a task done more than once before.
    public func usualMinutes(_ name: String) -> Int? {
        let key = Self.same(name)
        guard !key.isEmpty else { return nil }
        let tasks = Dictionary(grouping: data.todo.log.filter { Self.same($0.name) == key }, by: \.task)
            .values.filter { $0.contains { $0.out == .done } }
        guard tasks.count > 1 else { return nil }
        let total = tasks.joined().reduce(0) { $0 + $1.sec }
        return Int(min(180, max(1, (total / Double(tasks.count) / 60).rounded())))
    }

    private func newTask(_ name: String, _ minutes: Int?, up: Bool) -> TaskItem? {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        guard !name.isEmpty else { return nil }
        // Never reuse an id: the history is grouped by it.
        let used = data.todo.list.map(\.id) + data.todo.log.map(\.task) + (run?.sits.map(\.task) ?? [])
        let m = min(180, max(1, minutes ?? usualMinutes(name) ?? data.todo.set.minutes))
        return TaskItem(id: (used.max() ?? 0) + 1, name: name, plan: m, limit: Double(m) * 60, up: up)
    }

    private func sitting(_ t: TaskItem) -> Sitting { Sitting(task: t.id, name: t.name, plan: t.plan, up: t.up) }

    /// Adds to this session, or to Later when it is full.
    @discardableResult
    public mutating func addTask(_ name: String, minutes: Int? = nil) -> Int? {
        guard let t = newTask(name, minutes, up: false) else { return nil }
        data.todo.list.append(t)
        setPicked(t.id, true)
        return t.id
    }

    /// Moves a task between Later and this session. A task already started stays where it is.
    @discardableResult
    public mutating func setPicked(_ id: Int, _ on: Bool) -> Bool {
        guard let i = item(id) else { return false }
        if taskSessionLive {
            let open = run!.sits.firstIndex { $0.task == id && $0.out == nil }
            if on {
                guard open == nil, !sessionFull, !run!.sits.contains(where: { $0.task == id }) else { return false }
                refill(i)
                data.todo.run!.sits.append(sitting(data.todo.list[i]))
            } else {
                guard let open, open != current, run!.sits[open].start == nil else { return false }
                data.todo.run!.sits.remove(at: open)
            }
        } else if on {
            guard !data.todo.pick.contains(id), !sessionFull else { return false }
            refill(i)
            data.todo.pick.append(id)
        } else {
            data.todo.pick.removeAll { $0 == id }
        }
        return true
    }

    /// A task that used up its time comes back with the usual amount for a new one.
    private mutating func refill(_ i: Int) {
        if data.todo.list[i].left < 1 {
            data.todo.list[i].limit = data.todo.list[i].used + Double(data.todo.set.minutes) * 60
        }
    }

    public mutating func renameTask(_ id: Int, _ name: String) {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        guard !name.isEmpty, let i = item(id) else { return }
        data.todo.list[i].name = name
        if let s = run?.sits.firstIndex(where: { $0.task == id && $0.out == nil }) { data.todo.run!.sits[s].name = name }
    }

    /// Sets the minutes left. Once work has started, only adding time changes them.
    public mutating func setMinutes(_ id: Int, _ minutes: Int) {
        guard let i = item(id) else { return }
        let s = run?.sits.firstIndex { $0.task == id && $0.out == nil }
        if let s, run!.sits[s].start != nil { return }
        let m = min(180, max(1, minutes))
        data.todo.list[i].limit = data.todo.list[i].used + Double(m) * 60
        if data.todo.list[i].used == 0 {
            data.todo.list[i].plan = m
            if let s { data.todo.run!.sits[s].plan = m }
        }
    }

    public mutating func deleteTask(_ id: Int) {
        if taskSessionLive, run!.sits.contains(where: { $0.task == id && $0.out == nil }), !setPicked(id, false) { return }
        data.todo.pick.removeAll { $0 == id }
        data.todo.list.removeAll { $0.id == id }
    }

    /// Moves a task up or down within its own group. The current task keeps its place.
    public mutating func moveTask(_ id: Int, by step: Int) {
        if let i = data.todo.pick.firstIndex(of: id) {
            let to = i + step
            if data.todo.pick.indices.contains(to) { data.todo.pick.insert(data.todo.pick.remove(at: i), at: to) }
        } else if let i = run?.sits.firstIndex(where: { $0.task == id && $0.out == nil }) {
            let to = i + step
            if i > current!, to > current!, to < run!.sits.count {
                data.todo.run!.sits.insert(data.todo.run!.sits.remove(at: i), at: to)
            }
        } else {
            let ids = later.map(\.id)
            guard let i = ids.firstIndex(of: id), ids.indices.contains(i + step), let from = item(id) else { return }
            let t = data.todo.list.remove(at: from)
            data.todo.list.insert(t, at: item(ids[i + step])! + (step > 0 ? 1 : 0))
        }
    }

    /// Session tasks a Later one can take the place of. Started ones stay.
    public var swappable: [TaskItem] {
        let ids = taskSessionLive ? run!.sits.filter { $0.out == nil && $0.start == nil }.map(\.task) : data.todo.pick
        return ids.compactMap { id in data.todo.list.first { $0.id == id } }
    }

    /// Puts a Later task in the place of one in this session, which moves to the top of Later.
    @discardableResult
    public mutating func swapTask(_ id: Int, with other: Int) -> Bool {
        guard later.contains(where: { $0.id == id }), swappable.contains(where: { $0.id == other }), let i = item(id) else { return false }
        if taskSessionLive {
            // A task parked earlier in this session has had its turn.
            guard !run!.sits.contains(where: { $0.task == id }) else { return false }
            refill(i)
            data.todo.run!.sits[run!.sits.firstIndex { $0.task == other && $0.out == nil }!] = sitting(data.todo.list[i])
        } else {
            refill(i)
            data.todo.pick[data.todo.pick.firstIndex(of: other)!] = id
        }
        toTop([other])
        return true
    }

    /// Where a dragged task would land. Nil when it can't go there. `index` counts the rows above it.
    public func landing(_ id: Int, inSession: Bool, at index: Int) -> Int? {
        guard inSession else {
            let free = later.contains { $0.id == id } || swappable.contains { $0.id == id }
            return free ? min(max(0, index), later.count) : nil
        }
        if taskSessionLive {
            let sits = run!.sits
            if let s = sits.first(where: { $0.task == id }) {
                guard s.out == nil, s.start == nil, sits[current!].task != id else { return nil }
            } else if sessionFull { return nil }
            return min(max(current! + 1, index), sits.count)
        }
        guard data.todo.pick.contains(id) || !sessionFull else { return nil }
        return min(max(0, index), data.todo.pick.count)
    }

    /// Drops a dragged task, within its group or across the line.
    public mutating func placeTask(_ id: Int, inSession: Bool, at index: Int) {
        guard item(id) != nil, let to = landing(id, inSession: inSession, at: index) else { return }
        if inSession {
            setPicked(id, true)
            if taskSessionLive {
                guard let from = run!.sits.firstIndex(where: { $0.task == id }) else { return }
                let s = data.todo.run!.sits.remove(at: from)
                data.todo.run!.sits.insert(s, at: min(from < to ? to - 1 : to, run!.sits.count))
            } else if let from = data.todo.pick.firstIndex(of: id) {
                data.todo.pick.remove(at: from)
                data.todo.pick.insert(id, at: min(from < to ? to - 1 : to, data.todo.pick.count))
            }
        } else {
            let ids = later.map(\.id), next = to < ids.count ? ids[to] : nil
            guard next != id, ids.contains(id) || setPicked(id, false), let from = item(id) else { return }
            let t = data.todo.list.remove(at: from)
            data.todo.list.insert(t, at: next.flatMap { item($0) } ?? data.todo.list.count)
        }
    }

    /// Puts tasks at the top of Later, keeping their order.
    private mutating func toTop(_ ids: [Int]) {
        let moved = ids.compactMap { id in data.todo.list.first { $0.id == id } }
        data.todo.list.removeAll { ids.contains($0.id) }
        data.todo.list.insert(contentsOf: moved, at: 0)
    }

    // MARK: Session controls

    @discardableResult
    public mutating func startSession(_ now: Date) -> Bool {
        _ = advanceTasks(now)
        guard !taskSessionLive, !data.todo.pick.isEmpty, data.lend == nil, data.repay == nil else { return false }
        settle(now)
        let tasks = data.todo.pick.compactMap { id in data.todo.list.first { $0.id == id } }
        data.todo.pick = []
        data.todo.run = TaskRun(state: .running, at: now, start: now, sits: tasks.map(sitting))
        begin(now)
        return true
    }

    public mutating func pauseTask(_ now: Date) {
        _ = advanceTasks(now)
        guard run?.state == .running else { return }
        enter(.paused, now)
    }

    /// Stay on the next task without starting it.
    public mutating func waitBetween(_ now: Date) {
        guard run?.state == .between else { return }
        enter(.paused, now)
    }

    /// Resumes after a pause, or starts the next task early.
    public mutating func resumeTask(_ now: Date) {
        guard run?.state == .paused || run?.state == .between else { return }
        begin(now)
    }

    public mutating func finishTask(_ now: Date) { close(.done, now) }

    /// Parks the current task. With no answer given, this is "I wasn't".
    public mutating func parkTask(_ now: Date) { close(.parked, now) }

    /// Adds five minutes. When over time, they start from the time already used.
    public mutating func addTime(_ now: Date) {
        _ = advanceTasks(now)
        guard let i = currentItem else { return }
        switch run!.state {
        case .running: data.todo.list[i].limit += Self.added
        case .timesUp: carryOn(i, now)
        default: break
        }
    }

    /// The answer that the time since the limit was work.
    public mutating func stillOnIt(_ now: Date) {
        guard let i = currentItem, canSayStill(now) else { return }
        carryOn(i, now)
    }

    private mutating func carryOn(_ i: Int, _ now: Date) {
        countPending(now)
        data.todo.list[i].limit = data.todo.list[i].used + Self.added
        begin(now)
    }

    private func canSayStill(_ now: Date) -> Bool {
        guard let r = run, r.state == .noAnswer, let parked = r.parked else { return false }
        return now < parked + Self.stillFor
    }

    /// Moves what is unfinished to Later. An unanswered task needs its answer first.
    public mutating func endSession(_ now: Date) {
        _ = advanceTasks(now)
        guard taskSessionLive, run!.state != .noAnswer else { return }
        restedInPause(now)
        countPending(now)
        let open = run!.sits.indices.filter { run!.sits[$0].out == nil }
        for i in open { log(i, .unfinished, now) }
        toTop(open.map { run!.sits[$0].task })
        sessionOver(now)
    }

    /// When the clock's schedule is in a break, its end. A break after a session then lasts until it.
    public func scheduledBreakEnd(_ now: Date) -> Date? {
        let p = schedule.phase(at: now)
        return comes(p) ? p.end : nil
    }

    /// The last scheduled break that began during this session and hasn't been taken.
    private func missedBreak(_ now: Date) -> Phase? {
        guard let r = run else { return nil }
        let from = max(r.start, r.rested ?? r.start)
        var t = max(from, now - 86400), missed: Phase?
        while t <= now {
            let p = schedule.phase(at: t)
            if comes(p), p.start >= r.start, p.start > r.rested ?? .distantPast { missed = p }
            t = max(p.end, t + 1)
        }
        return missed
    }

    /// A pause at least as long as the break that was due did its job.
    private mutating func restedInPause(_ now: Date) {
        guard let r = run, r.state == .paused, let p = missedBreak(now),
              now.timeIntervalSince(r.at) >= p.end.timeIntervalSince(p.start) else { return }
        data.todo.run!.rested = now
    }

    /// Gives a break that came due while a task ran: its full length from now, and one for any number missed.
    /// It lasts longer if it would end inside the next scheduled one, or right before it.
    private mutating func takeBreak(_ now: Date) {
        guard let p = missedBreak(now) else { return }
        let end = now + p.end.timeIntervalSince(p.start)
        data.todo.run!.until = scheduledBreakEnd(end) ?? scheduledBreakEnd(end + Self.gap) ?? end
        data.todo.run!.rested = run!.until
    }

    public mutating func startBreak(_ now: Date) {
        guard run?.state == .over, run!.until == nil else { return }
        settle(now)
        enter(.rest, now)
        // One that would end inside a scheduled break lasts until that is over, too.
        data.todo.run!.until = scheduledBreakEnd(now) ?? scheduledBreakEnd(now + 300) ?? now + 300
    }

    public mutating func planNext(_ now: Date) {
        guard run?.state == .over || run?.state == .rest else { return }
        settle(now)
        data.todo.run = nil
    }

    // MARK: Something came up

    /// Keeps a small task for later. With no session running it is simply added.
    @discardableResult
    public mutating func park(_ name: String, minutes: Int? = nil, _ now: Date) -> Int? {
        _ = advanceTasks(now)
        guard taskSessionLive else { return addTask(name, minutes: minutes) }
        guard run!.state != .noAnswer, let t = newTask(name, minutes, up: true) else { return nil }
        data.todo.list.insert(t, at: 0)
        data.todo.ups.append(CameUp(task: t.id, name: t.name, at: now, now: false))
        return t.id
    }

    /// The task that doing something now would push out of a full session.
    public var displaced: Sitting? {
        guard taskSessionLive, sessionFull else { return nil }
        return run!.sits.last { $0.out == nil && $0.start == nil }
    }

    public var canDoNow: Bool {
        taskSessionLive && run!.state != .noAnswer && (!sessionFull || displaced != nil)
    }

    /// Runs a small task at once. The current one keeps its time and comes next.
    @discardableResult
    public mutating func doNow(_ name: String, minutes: Int? = nil, _ now: Date) -> Bool {
        _ = advanceTasks(now)
        guard canDoNow, let t = newTask(name, minutes, up: true) else { return false }
        countPending(now)
        if let i = currentItem, data.todo.list[i].left < 1 {
            data.todo.list[i].limit = data.todo.list[i].used + Self.added
        }
        let place = current!
        if let out = displaced {
            data.todo.run!.sits.removeAll { $0.task == out.task }
            toTop([out.task])
        }
        data.todo.list.append(t)
        data.todo.ups.append(CameUp(task: t.id, name: t.name, at: now, now: true))
        data.todo.run!.sits.insert(sitting(t), at: place)
        begin(now)
        return true
    }

    // MARK: Sleep

    /// Pauses at the moment the Mac goes to sleep, so time asleep never counts.
    public mutating func sleep(_ now: Date) {
        _ = advanceTasks(now)
        guard let r = run else { return }
        switch r.state {
        case .running: enter(.paused, now)
        case .between where r.until == nil: enter(.paused, now)
        case .timesUp:
            data.todo.run!.pending.append(Span(s: r.at, e: now))
            enter(.paused, now)
        case .noAnswer where !r.asleep:
            data.todo.run!.pending.append(Span(s: r.at, e: max(r.at, now)))
            data.todo.run!.asleep = true
        default: break
        }
    }

    public mutating func wake(_ now: Date) {
        guard run?.state == .noAnswer, run!.asleep else { return }
        data.todo.run!.asleep = false
        data.todo.run!.at = now
    }

    /// Picks a saved session up after the app was closed. Time since the last save never counts.
    public mutating func reopen(_ now: Date) {
        guard let r = run else { return }
        sleep(min(now, max(r.at, data.last ?? r.at)))
        wake(now)
    }

    // MARK: Moving on

    private mutating func enter(_ s: TaskRun.State, _ now: Date) {
        data.todo.run!.state = s
        data.todo.run!.at = now
        data.todo.run!.until = nil
    }

    /// Runs the current task. One paused while over time is still over time.
    private mutating func begin(_ now: Date) {
        guard let i = current else { return }
        restedInPause(now)
        if run!.sits[i].start == nil { data.todo.run!.sits[i].start = now }
        data.todo.run!.parked = nil
        data.todo.run!.asleep = false
        enter(run!.pending.isEmpty ? .running : .timesUp, now)
    }

    /// Ends the current task's sitting and offers the next one.
    private mutating func close(_ out: Sitting.Outcome, _ now: Date) {
        _ = advanceTasks(now)
        guard let i = current, let state = run?.state, state != .between else { return }
        restedInPause(now)
        // Without an answer, the time since the limit was not confirmed as work.
        if state == .noAnswer { data.todo.run!.pending = [] } else { countPending(now) }
        let id = run!.sits[i].task
        log(i, out, now)
        if out == .done { data.todo.list.removeAll { $0.id == id } } else { toTop([id]) }
        data.todo.run!.parked = nil
        data.todo.run!.asleep = false
        guard current != nil else { return sessionOver(now) }
        enter(.between, now)
        takeBreak(now)
    }

    private mutating func log(_ i: Int, _ out: Sitting.Outcome, _ now: Date) {
        data.todo.run!.sits[i].out = out
        data.todo.run!.sits[i].end = now
        if run!.sits[i].start != nil { data.todo.log.append(run!.sits[i]) }
    }

    private mutating func sessionOver(_ now: Date) {
        enter(.over, now)
        takeBreak(now)
        data.last = now // The clock picks up from here, or from the end of the break.
    }

    /// Ends a session that came with imported data. Its tasks are still in the list.
    mutating func dropSession() {
        for i in run?.sits.indices ?? 0..<0 where run!.sits[i].out == nil {
            log(i, .unfinished, run!.at)
        }
        data.todo.run = nil
    }

    /// Follows the session up to `now`. After a gap only the last change is worth an alert.
    mutating func advanceTasks(_ now: Date) -> Alert? {
        var alert: Alert?
        while let r = run {
            if now < r.at { data.todo.run!.at = now } // The system clock was set back.
            let at = min(r.at, now)
            if r.state != .rest, let until = r.until {
                guard now >= until else { return alert }
                data.todo.run!.until = nil
                data.todo.run!.at = until // The next task starts after the usual gap.
                let next = currentItem.map { " Next: \(data.todo.list[$0].name)" } ?? ""
                alert = Alert(tune: .focus, message: "Break's over." + next)
                if r.state == .over { data.last = until }
                continue
            }
            switch r.state {
            case .running:
                guard let i = currentItem else { return alert }
                let end = at + data.todo.list[i].left
                count(from: at, to: min(now, end), over: false)
                guard now >= end else {
                    data.todo.run!.at = now
                    return alert
                }
                enter(.timesUp, end)
                alert = Alert(tune: .focus, message: "Time's up: \(data.todo.list[i].name)")
            case .timesUp:
                let due = max(at, at + Double(data.todo.set.over) * 60 - waited(r))
                guard now >= due, let i = currentItem else { return alert }
                data.todo.run!.pending.append(Span(s: at, e: due))
                data.todo.run!.parked = due
                enter(.noAnswer, due)
                alert = Alert(tune: nil, message: "No answer, so it is parked: \(data.todo.list[i].name)")
            case .between:
                let due = at + Self.gap
                guard now >= due else { return alert }
                // Nothing starts with nobody there, such as after a quit.
                guard now - 5 <= due else {
                    enter(.paused, now)
                    return alert
                }
                enter(.between, due)
                takeBreak(due) // One may have come due in the gap.
                if let until = run!.until {
                    alert = Alert(tune: .rest, message: "Break until \(days.clock(until))")
                    continue
                }
                begin(due)
                if let i = currentItem { alert = Alert(tune: .focus, message: "Now: \(data.todo.list[i].name)") }
            case .rest:
                guard let until = r.until, now >= until else { return alert }
                data.todo.run = nil
                data.last = until // The clock picks up from here.
                return Alert(tune: .focus, message: "Break's over.")
            case .paused, .noAnswer, .over:
                return alert
            }
        }
        return alert
    }

    // MARK: Counting

    private func waited(_ r: TaskRun) -> Double { r.pending.reduce(0) { $0 + $1.e.timeIntervalSince($1.s) } }

    /// Time past the limit that isn't counted yet.
    private func unanswered(_ now: Date) -> [Span] {
        guard let r = run else { return [] }
        let open = r.state == .timesUp || r.state == .noAnswer && !r.asleep
        return r.pending + (open && now > r.at ? [Span(s: r.at, e: now)] : [])
    }

    private mutating func countPending(_ now: Date) {
        for s in unanswered(now) { count(from: s.s, to: s.e, over: true) }
        data.todo.run!.pending = []
    }

    /// Credits work on the current task to the hours and days it happened in.
    private mutating func count(from: Date, to: Date, over: Bool) {
        guard to > from, let s = current, let i = currentItem else { return }
        let sec = to.timeIntervalSince(from)
        data.todo.list[i].used += sec
        data.todo.run!.sits[s].sec += sec
        if over { data.todo.run!.sits[s].over += sec }
        var t = from
        // The clock's own round goes on during a session.
        while data.on, t < to {
            let p = schedule.phase(at: t), end = max(t + 0.001, min(to, p.end))
            if p.kind == .focus { noteWork(p, end.timeIntervalSince(t)) }
            t = end
        }
        t = from
        while t < to {
            let end = min(to, days.calendar.dateInterval(of: .hour, for: t)!.end)
            let part = end.timeIntervalSince(t), key = days.key(t)
            var rec = data.days[key] ?? DayRecord()
            rec.f += part
            rec.k = (rec.k ?? 0) + part
            rec.h[days.calendar.component(.hour, from: t)] += part
            rec.s = schedule.planned(on: t)
            data.days[key] = rec
            t = end
        }
    }

    // MARK: Reading

    /// Tasks finished in the last `n` days, by name, the most time first. A task parked and finished later counts
    /// once, with all its time.
    public func taskStats(_ n: Int, now: Date) -> [TaskStat] {
        let from = days.add(1 - n, to: days.start(now))
        let done = Dictionary(grouping: data.todo.log, by: \.task).values.filter { sits in
            sits.contains { $0.out == .done && ($0.end ?? .distantPast) >= from }
        }
        return Dictionary(grouping: done) { Self.same($0.last!.name) }.map { key, tasks in
            let latest = tasks.map { $0.last! }.max { ($0.end ?? .distantPast) < ($1.end ?? .distantPast) }!
            let count = Double(tasks.count)
            return TaskStat(id: key, name: latest.name, times: tasks.count,
                            planned: tasks.reduce(0) { $0 + Double($1.last!.plan) * 60 } / count,
                            actual: tasks.joined().reduce(0) { $0 + $1.sec } / count)
        }
        .sorted { ($0.actual * Double($0.times), $1.id) > ($1.actual * Double($1.times), $0.id) }
    }

    /// Small tasks that came up in the last `n` days.
    public func cameUp(_ n: Int, now: Date) -> (parked: Int, now: Int) {
        let recent = data.todo.ups.filter { $0.at >= days.add(1 - n, to: days.start(now)) }
        let atOnce = recent.filter(\.now).count
        return (recent.count - atOnce, atOnce)
    }

    /// Names the question being asked, so a notification button pressed late can be told apart.
    /// Nil when nothing is asked.
    public var question: String? {
        guard let r = run, let i = current else { return nil }
        switch r.state {
        case .timesUp, .between: return "\(r.state.rawValue) \(r.sits[i].task) \(r.at.timeIntervalSince1970)"
        case .noAnswer: return "\(r.state.rawValue) \(r.sits[i].task) \((r.parked ?? r.at).timeIntervalSince1970)"
        default: return nil
        }
    }

    public func taskStatus(_ now: Date) -> TaskStatus {
        guard let r = run else {
            let tasks = data.todo.pick.compactMap { id in data.todo.list.first { $0.id == id } }
            let total = tasks.reduce(0) { $0 + $1.left }
            guard !tasks.isEmpty else { return TaskStatus(state: .plan, headline: "Ready", title: "No tasks picked") }
            return TaskStatus(state: .plan, headline: Format.duration(total),
                              title: "\(tasks.count) \(tasks.count == 1 ? "task" : "tasks"), ends \(days.clock(now + total))",
                              arcs: tasks.map { $0.left / max(1, total) })
        }
        let t = currentItem.map { data.todo.list[$0] }
        let end = r.at + (t?.left ?? 0)
        var s = TaskStatus(state: .paused, headline: "", title: "Paused", task: t?.name)
        func left(_ seconds: Double, of whole: Double) {
            s.remaining = max(0, Int(seconds.rounded(.up)))
            s.fraction = min(1, Double(s.remaining) / max(1, whole))
            s.headline = Format.countdown(s.remaining)
        }
        func late() {
            let grace = Double(data.todo.set.over) * 60
            let sec = r.state == .noAnswer ? grace : min(grace, unanswered(now).reduce(0) { $0 + $1.e.timeIntervalSince($1.s) })
            s.over = Int(sec)
            s.fraction = sec / grace
            s.headline = "+" + Format.countdown(s.over)
        }
        switch r.state {
        case .running:
            s.state = .running
            left(end.timeIntervalSince(now), of: t?.limit ?? 0)
            s.title = "Focus until \(days.clock(end))"
        case .paused:
            if r.pending.isEmpty { left(t?.left ?? 0, of: t?.limit ?? 0) } else { late() }
        case .timesUp:
            s.state = .timesUp
            late()
            s.title = "Time's up, parks at +\(Format.countdown(data.todo.set.over * 60))"
        case .noAnswer:
            s.state = .noAnswer
            late()
            s.title = "Parked at \(days.clock(r.parked ?? r.at))"
            if canSayStill(now) {
                s.stillAdds = Int((unanswered(now).reduce(0) { $0 + $1.e.timeIntervalSince($1.s) } / 60).rounded())
            }
        case .between:
            s.state = .between
            left(t?.left ?? 0, of: t?.limit ?? 0)
            let wait = max(0, Int((r.at + Self.gap).timeIntervalSince(now).rounded(.up)))
            if r.until != nil { break }
            s.title = "\(r.sits[current!].start == nil ? "Next" : "Back") in \(wait)"
        case .over:
            s.state = .over
            s.headline = Format.duration(r.sits.reduce(0) { $0 + $1.sec })
            s.title = "Session over"
        case .rest:
            s.state = .rest
        }
        if r.state == .rest || r.until != nil {
            // How the session went is shown after the break.
            if r.state == .over { s.state = .rest }
            let until = r.until ?? r.at
            s.resting = true
            left(until.timeIntervalSince(now), of: until.timeIntervalSince(r.at))
            s.title = "Break until \(days.clock(until))"
            return s
        }
        if let i = current, r.pending.isEmpty, [.running, .paused, .between].contains(r.state) {
            // Later tasks lie nearest 12 o'clock, so the ring empties back towards them.
            let ended = r.sits[..<i].reduce(0) { $0 + Double($1.plan) * 60 }
            let ahead = r.sits[(i + 1)...].compactMap { s in item(s.task).map { data.todo.list[$0].left } }
            let whole = ended + ahead.reduce(0, +) + (t?.left ?? 0) + r.sits[i].sec
            s.arcs = (ahead.reversed() + [Double(s.remaining)]).map { min(1, $0 / max(1, whole)) }
        }
        return s
    }
}
