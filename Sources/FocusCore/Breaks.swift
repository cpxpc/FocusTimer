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
        } else if !clockSuspended, data.on, data.lend == nil, data.repay == nil {
            let p = schedule.phase(at: now)
            if p.kind == .rest { due = DateInterval(start: p.start, end: p.end) }
        }
        // A break that waited for a task can overlap the scheduled one. Leaving it leaves both.
        if let d = due, let left = leftBreak, d.start < left { return nil }
        return due
    }

    /// When the next scheduled break starts, once that is less than 30 seconds away. Borrowed time ends in one too.
    public func breakComing(_ now: Date) -> Date? {
        guard fullBreaks, !clockSuspended, data.on, data.repay == nil else { return nil }
        let p = schedule.phase(at: now)
        guard p.kind == .focus, p.end.timeIntervalSince(now) <= Self.notice,
              schedule.phase(at: p.end).kind == .rest else { return nil }
        return p.end
    }

    /// The way out for emergencies: uncovers the screen for the rest of this break. The break itself goes on.
    public mutating func leaveBreak(_ now: Date) {
        if let b = breakDue(now) { leftBreak = b.end }
    }

    public func breakStatus(_ b: DateInterval, _ now: Date) -> Status {
        let left = max(0, Int(b.end.timeIntervalSince(now).rounded(.up)))
        return Status(mode: .rest, remaining: left, fraction: min(1, Double(left) / max(1, b.duration)),
                      headline: Format.countdown(left), title: "Break", detail: "until \(days.clock(b.end))",
                      borrowLimit: 0, canRepay: false, debt: nil)
    }
}
