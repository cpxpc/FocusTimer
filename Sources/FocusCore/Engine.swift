import Foundation

public enum Tune: Sendable { case focus, rest, done, start }

public struct Alert: Equatable, Sendable {
    /// Nil makes no sound.
    public var tune: Tune?
    public var message: String
}

/// What the timer shows right now. Equal values draw the same, so views only update on change.
public struct Status: Equatable, Sendable {
    public enum Mode: Sendable { case focus, rest, off, paused, borrowed, repaying }
    public var mode: Mode
    /// Seconds left in the current phase.
    public var remaining: Int
    /// The part of the current phase that is left, or 0 when nothing is counting down.
    public var fraction: Double
    /// The one large thing to read: a countdown, the next start time, or a word.
    public var headline: String
    public var title: String
    public var detail: String
    /// The most whole minutes that can be borrowed now, or 0.
    public var borrowLimit: Int
    public var canRepay: Bool
    /// What is owed and when it can be paid back. Nil when nothing is owed.
    public var debt: String?
}

public struct DayStat: Identifiable, Equatable, Sendable {
    public var id: String
    public var label: String
    public var focus, planned, lent, repaid: Double
    /// The part of `focus` spent in task sessions.
    public var tasks: Double
    public var hours: [Double]
}

/// The timer's rules. Callers pass the time in, so any moment can be simulated.
public struct Engine {
    /// Lent focus time is owed back at this rate.
    public static let lendRate = 1.5

    public internal(set) var data: AppData
    public private(set) var schedule: Schedule
    public private(set) var days: Days
    private var lastKey: String?
    /// The end of a break that was left early.
    var leftBreak: Date?
    /// The end of the break on screen while the clock is paused.
    private var pausedBreak: Date?

    public init(data: AppData, days: Days = Days()) {
        self.data = data
        self.days = days
        schedule = Schedule(data.profs.first { $0.id == data.pid } ?? data.profs[0], days: days)
    }

    public var profile: Profile { data.profs.first { $0.id == data.pid } ?? data.profs[0] }
    public var locked: Bool { data.on || data.lend != nil || data.repay != nil }

    // MARK: Settings

    public mutating func setTask(_ s: String) { data.task = String(s.prefix(120)) }
    public mutating func setSound(_ on: Bool) { data.snd = on }
    public mutating func setRange(_ n: Int) { data.range = n }

    public mutating func setDays(_ d: Days) {
        days = d
        rebuild()
    }

    public mutating func useProfile(_ id: Int, _ now: Date) {
        guard id != data.pid, canEdit(data.pid), data.profs.contains(where: { $0.id == id }) else { return }
        settle(now)
        data.pid = id
        rebuild()
        replanToday(now)
    }

    /// The active profile can change while the timer runs, but not during a lend or payback,
    /// whose end times depend on the schedule.
    public func canEdit(_ id: Int) -> Bool { id != data.pid || data.lend == nil && data.repay == nil }
    public func canDelete(_ id: Int) -> Bool { data.profs.count > 1 && (id != data.pid || !locked) }

    /// Adds the profile if its id is new, otherwise replaces the one with that id.
    /// A new profile becomes active unless the timer is running.
    public mutating func saveProfile(_ p: Profile, _ now: Date) {
        guard p.problem == nil, canEdit(p.id) else { return }
        settle(now)
        if let i = data.profs.firstIndex(where: { $0.id == p.id }) {
            data.profs[i] = p
        } else {
            data.profs.append(p)
            if !locked { data.pid = p.id }
        }
        rebuild()
        replanToday(now)
    }

    public mutating func deleteProfile(_ id: Int, _ now: Date) {
        guard canDelete(id) else { return }
        data.profs.removeAll { $0.id == id }
        if data.pid == id { data.pid = data.profs[0].id }
        rebuild()
        replanToday(now)
    }

    public var newProfileID: Int { (data.profs.map(\.id).max() ?? 0) + 1 }

    private mutating func replanToday(_ now: Date) {
        let today = days.key(now)
        if data.days[today] != nil { data.days[today]!.s = schedule.planned(on: now) }
    }

    /// Replaces everything with imported data, paused.
    public mutating func load(_ d: AppData, now: Date) {
        // A file without tasks, such as the web page's, leaves the tasks here alone.
        let kept = d.todo == TaskData() ? data.todo : nil
        if kept != nil { dropSession() }
        let tasks = kept == nil ? d.todo : data.todo
        let full = d.full ?? data.full
        data = d
        data.todo = tasks
        data.full = full
        data.rnd = nil
        leftBreak = nil
        dropSession()
        data.on = false
        data.lend = nil
        data.repay = nil
        data.last = now
        rebuild()
    }

    private mutating func rebuild() {
        schedule = Schedule(profile, days: days)
        lastKey = nil
    }

    // MARK: Controls

    public mutating func toggle(_ now: Date) {
        settle(now)
        if data.on { keepBreak(now) }
        pausedBreak = data.on ? scheduledBreakEnd(now) : nil
        data.on.toggle()
        if data.on { lastKey = schedule.phase(at: now).key } else { data.lend = nil }
    }

    @discardableResult
    public mutating func lend(minutes: Int, _ now: Date) -> Bool {
        let p = schedule.phase(at: now)
        guard canLend(p, now), minutes > 0 else { return false }
        settle(now)
        data.lend = Span(s: now, e: min(now + Double(minutes) * 60, p.end))
        return true
    }

    public mutating func endLend(_ now: Date) {
        settle(now)
        data.lend = nil
    }

    @discardableResult
    public mutating func repay(_ now: Date) -> Bool {
        let p = schedule.phase(at: now)
        guard canRepay(p), let next = p.next else { return false }
        settle(now)
        data.repay = Span(s: now, e: min(now + data.debt, next))
        return true
    }

    public mutating func stopRepay(_ now: Date) {
        settle(now)
        data.repay = nil
    }

    private func canLend(_ p: Phase, _ t: Date) -> Bool {
        !clockSuspended && data.on && p.kind == .focus && data.lend == nil && data.repay == nil && p.end.timeIntervalSince(t) >= 60
    }

    private func canRepay(_ p: Phase) -> Bool {
        !clockSuspended && data.debt >= 1 && data.repay == nil && data.lend == nil && p.kind == .off && p.next != nil
    }

    // MARK: Time

    /// Accounts for time up to `now` and reports what changed.
    public mutating func tick(_ now: Date) -> [Alert] {
        var alerts = advanceTasks(now).map { [$0] } ?? []
        settle(now)
        guard !clockSuspended else {
            lastKey = nil // The clock carries on without announcing what it missed.
            return alerts
        }
        let p = schedule.phase(at: now)
        if let l = data.lend, now >= l.e {
            data.lend = nil
            alerts.append(Alert(tune: .focus, message: "Back to focus."))
        }
        if data.lend != nil, !data.on || p.kind != .focus { data.lend = nil }
        if let r = data.repay, now >= r.e || data.debt <= 0 {
            data.repay = nil
            alerts.append(data.debt <= 0
                ? Alert(tune: .done, message: "Time debt paid back.")
                : Alert(tune: .focus, message: "Focus hours are starting, so payback stopped."))
        }
        if !data.on, lastKey != nil {
            if let b = breakDue(now) {
                if pausedBreak != b.end { alerts.append(Alert(tune: .rest, message: "Break until \(days.clock(b.end))")) }
                pausedBreak = b.end
            } else if let end = pausedBreak, now >= end {
                if end != leftBreak, now.timeIntervalSince(end) < 60 {
                    alerts.append(Alert(tune: .focus, message: "Break's over. The clock is still paused."))
                }
                pausedBreak = nil
            }
        }
        let key = data.on ? p.key : "paused"
        if let lastKey, key != lastKey, data.on {
            switch p.kind {
            case .focus: alerts.append(Alert(tune: .focus, message: "Focus · round \(p.round) of \(p.rounds)"))
            case .rest: alerts.append(Alert(tune: .rest, message: "Break until \(days.clock(p.end))"))
            case .off: alerts.append(Alert(tune: .done, message: "Focus hours over."
                + (p.next.map { " Next \(days.when($0, now: now))." } ?? "")))
            }
        }
        lastKey = key
        return alerts
    }

    /// Credits the time since the last call to focus, lent or repaid totals.
    /// Splits at every phase change and hour, so long gaps (sleep, a quit app) land in the right place.
    mutating func settle(_ now: Date) {
        var t = data.last ?? now
        data.last = now
        guard !clockSuspended, now > t, data.on || data.repay != nil else { return }
        t = max(t, now - 40 * 86400)
        var touched: [String: Date] = [:]
        while t < now {
            let p = schedule.phase(at: t)
            let hour = days.calendar.dateInterval(of: .hour, for: t)!
            var end = min(now, p.end, hour.end)
            if let l = data.lend, t < l.e { end = min(end, l.e) }
            if let r = data.repay, t < r.e { end = min(end, r.e) }
            if end <= t { end = min(now, t + 1) }
            let sec = end.timeIntervalSince(t)
            let key = days.key(t)
            var rec = data.days[key] ?? DayRecord()
            var used = data.on
            if data.on, p.kind == .focus {
                if let l = data.lend, t >= l.s, t < l.e {
                    rec.l += sec
                    data.debt += Self.lendRate * sec
                } else {
                    rec.f += sec
                    noteWork(p, sec)
                    rec.h[days.calendar.component(.hour, from: t)] += sec
                }
            }
            if let r = data.repay, t >= r.s, t < r.e, p.kind == .off, data.debt > 0 {
                let paid = min(sec, data.debt)
                rec.r += paid
                data.debt -= paid
                used = true
            }
            if used {
                data.days[key] = rec
                touched[key] = t
            }
            t = end
        }
        for (key, t) in touched { data.days[key]!.s = schedule.planned(on: t) }
        if data.debt < 0.5 { data.debt = 0 }
    }

    // MARK: Reading

    public func status(_ now: Date) -> Status {
        let p = schedule.phase(at: now)
        var s = Status(mode: .off, remaining: 0, fraction: 0, headline: "", title: "", detail: "",
                       borrowLimit: canLend(p, now) ? Int(p.end.timeIntervalSince(now) / 60) : 0,
                       canRepay: canRepay(p), debt: nil)
        func count(_ mode: Status.Mode, _ title: String, from: Date, to: Date) {
            s.mode = mode
            s.remaining = max(0, Int(to.timeIntervalSince(now).rounded(.up)))
            s.fraction = min(1, Double(s.remaining) / max(1, to.timeIntervalSince(from)))
            s.headline = Format.countdown(s.remaining)
            s.title = title
            s.detail = "until \(days.clock(to))"
        }
        if let r = data.repay {
            count(.repaying, "Paying back", from: r.s, to: r.e)
        } else if let l = data.lend {
            count(.borrowed, "Borrowed", from: l.s, to: l.e)
        } else if !data.on {
            // Time passes whether or not the timer runs, so a paused timer shows no countdown.
            s.mode = .paused
            s.headline = data.days.isEmpty ? "Ready" : "Paused"
            s.title = p.window.map { "Focus hours until \(days.clock($0.end))" }
                ?? p.next.map { "Next focus \(days.when($0, now: now))" } ?? "No focus hours"
            if p.kind == .focus, breakOwed(now) { s.title = "Break still at \(days.clock(p.end))" }
        } else if p.kind == .focus {
            count(.focus, "Focus", from: p.start, to: p.end)
        } else if p.kind == .rest {
            count(.rest, "Break", from: p.start, to: p.end)
        } else if let next = p.next {
            s.headline = days.clock(next)
            s.title = "Next focus"
            s.detail = days.key(next) == days.key(now) ? ""
                : days.when(next, now: now).replacingOccurrences(of: " " + days.clock(next), with: "")
        } else {
            s.headline = "Free"
            s.title = "No focus hours"
        }
        if data.debt >= 1, data.repay == nil {
            let owed = "\(Format.debt(data.debt)) to pay back"
            s.debt = p.window.map { "\(owed) after \(days.clock($0.end))" } ?? owed
        }
        return s
    }

    private func plan(_ key: String, _ date: Date) -> Double {
        data.days[key]?.s ?? (key >= data.since ? schedule.planned(on: date) : 0)
    }

    public func series(_ n: Int, now: Date) -> [DayStat] {
        (0..<n).reversed().map { back in
            let date = days.add(-back, to: days.start(now)), key = days.key(date)
            let r = data.days[key] ?? DayRecord()
            let c = days.calendar.dateComponents([.month, .day], from: date)
            return DayStat(id: key, label: back == 0 ? "Today" : "\(c.month!)/\(c.day!)",
                           focus: r.f, planned: plan(key, date), lent: r.l, repaid: r.r, tasks: r.k ?? 0, hours: r.h)
        }
    }

    /// Days in a row at 80% of plan or more. Days with no plan don't break it, and today only adds.
    public func streak(now: Date) -> Int {
        var n = 0
        for back in 0..<400 {
            let date = days.add(-back, to: days.start(now)), key = days.key(date)
            if back > 0, key < data.since { break }
            let planned = back == 0 ? schedule.planned(on: date) : plan(key, date)
            guard planned > 0 else { continue }
            if (data.days[key]?.f ?? 0) >= 0.8 * planned { n += 1 } else if back > 0 { break }
        }
        return n
    }
}
