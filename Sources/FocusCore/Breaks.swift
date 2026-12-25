import Foundation

// Full-screen breaks. Like the clock, they follow from the time alone, so sleep, a quit or a late start
// only ever leaves the part of the break that is still to come.
extension Engine {
    /// Seconds of notice before a scheduled break.
    static let notice = 30.0

    public var fullBreaks: Bool { data.full ?? true }
    public mutating func setFullBreaks(_ on: Bool) { data.full = on }

    /// The break that covers the screen now, if any. During a task session, a scheduled one waits for the current task to end.
    public func breakDue(_ now: Date) -> DateInterval? {
        guard fullBreaks else { return nil }
        var due: DateInterval?
        if let r = data.todo.run, let until = r.until {
            if until > now { due = DateInterval(start: min(r.at, now), end: until) }
        } else if !clockSuspended, data.lend == nil, data.repay == nil {
            let p = schedule.phase(at: now)
            if comes(p) { due = DateInterval(start: p.start, end: p.end) }
        }
        // A break that waited for a task can overlap the scheduled one. Leaving it leaves both.
        if let d = due, let left = leftBreak, d.start < left { return nil }
        return due
    }

    /// When the next scheduled break starts, once that is less than 30 seconds away. Borrowed time ends in one too.
    public func breakComing(_ now: Date) -> Date? {
        guard fullBreaks, !clockSuspended, data.repay == nil else { return nil }
        let p = schedule.phase(at: now)
        guard p.kind == .focus, data.on || worked(p), p.end.timeIntervalSince(now) <= Self.notice,
              schedule.phase(at: p.end).kind == .rest else { return nil }
        return p.end
    }

    // MARK: While paused

    /// Counts work in a focus round of the clock.
    mutating func noteWork(_ p: Phase, _ sec: Double) {
        if (data.rnd?.s ?? .distantPast) < p.start { data.rnd = Round(s: p.start, sec: 0) }
        if data.rnd!.s == p.start { data.rnd!.sec += sec }
    }

    /// At least half of this focus round was worked, so its break comes even if the clock is paused.
    /// Someone who stopped earlier is left alone.
    private func worked(_ p: Phase) -> Bool {
        guard fullBreaks, p.kind == .focus, let r = data.rnd, r.s == p.start else { return false }
        return r.sec >= p.end.timeIntervalSince(p.start) / 2 - 0.5
    }

    /// Whether a scheduled break takes place.
    func comes(_ p: Phase) -> Bool {
        p.kind == .rest && (data.on || worked(schedule.phase(at: p.start - 1)))
    }

    /// Pausing in the middle of a break doesn't end it.
    mutating func keepBreak(_ now: Date) {
        let p = schedule.phase(at: now)
        guard p.kind == .rest else { return }
        let before = schedule.phase(at: p.start - 1)
        data.rnd = Round(s: before.start, sec: before.end.timeIntervalSince(before.start))
    }

    /// The clock is paused, but a break is on or still to come in this round.
    public func breakOwed(_ now: Date) -> Bool {
        guard !data.on, !clockSuspended else { return false }
        let p = schedule.phase(at: now)
        return comes(p) || worked(p) && schedule.phase(at: p.end).kind == .rest
    }

    /// The way out for emergencies: uncovers the screen for the rest of this break. The break itself goes on.
    public mutating func leaveBreak(_ now: Date) {
        if let b = breakDue(now) { leftBreak = b.end }
    }

    /// The layer of the Force Quit window, given those of loginwindow's windows on screen. A cover goes just under it.
    /// loginwindow can also have a window among the normal ones or down at the wallpaper. Going under that would hide
    /// the cover behind every app, so only layers from modal panels (8) up count: normal and floating windows stay covered.
    public static func forceQuitLayer(_ layers: [Int], cover: Int) -> Int? {
        layers.filter { $0 >= 8 && $0 < cover }.min()
    }

    public func breakStatus(_ b: DateInterval, _ now: Date) -> Status {
        let left = max(0, Int(b.end.timeIntervalSince(now).rounded(.up)))
        return Status(mode: .rest, remaining: left, fraction: min(1, Double(left) / max(1, b.duration)),
                      headline: Format.countdown(left), title: "Break", detail: "until \(days.clock(b.end))",
                      borrowLimit: 0, canRepay: false, debt: nil)
    }
}
