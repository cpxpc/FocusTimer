import Foundation

public struct Phase: Equatable, Sendable {
    public enum Kind: Sendable { case focus, rest, off }
    public var kind: Kind
    public var start: Date
    public var end: Date
    public var window: DateInterval?
    public var round = 0
    public var rounds = 0
    /// When off: the next focus start, if there is one.
    public var next: Date?

    /// Changes whenever a new focus round, break or off period begins.
    var key: String { "\(kind):\(window?.start.timeIntervalSince1970 ?? 0):\(round)" }
}

/// Turns a profile's sessions into focus windows, and windows into focus and break phases.
public final class Schedule {
    private let rules: [(cron: Cron, length: TimeInterval)]
    private let focus: TimeInterval
    private let cycle: TimeInterval
    private let days: Days
    private var cache: [Date: [DateInterval]] = [:]
    private var nextCache: (from: Date, next: Date?)?

    public init(_ profile: Profile, days: Days) {
        self.days = days
        focus = Double(max(1, profile.focus)) * 60
        cycle = focus + Double(max(0, profile.brk)) * 60
        rules = profile.sess.compactMap { s in
            guard s.summary.valid, let cron = s.cronExpression.flatMap({ Cron($0) }) else { return nil }
            return (cron, Double(s.length) * 60)
        }
    }

    /// Merged windows that start from the day before to the day after the day holding `t`.
    public func windows(around t: Date) -> [DateInterval] {
        let today = days.start(t)
        if let hit = cache[today] { return hit }
        var all: [DateInterval] = []
        for offset in -1...1 {
            let c = days.calendar.dateComponents([.year, .month, .day, .weekday], from: days.add(offset, to: today))
            for rule in rules where rule.cron.matches(month: c.month!, day: c.day!, weekday: c.weekday! - 1) {
                for h in rule.cron.hours {
                    for m in rule.cron.minutes {
                        let parts = DateComponents(year: c.year, month: c.month, day: c.day, hour: h, minute: m)
                        all.append(DateInterval(start: days.calendar.date(from: parts)!, duration: rule.length))
                    }
                }
            }
        }
        all.sort { $0.start < $1.start }
        var merged: [DateInterval] = []
        for w in all {
            if let l = merged.last, w.start <= l.end {
                merged[merged.count - 1].end = max(l.end, w.end)
            } else {
                merged.append(w)
            }
        }
        if cache.count > 900 { cache.removeAll() }
        cache[today] = merged
        return merged
    }

    public func nextStart(after t: Date) -> Date? {
        // The status is recomputed several times a second; don't rescan 400 days each time.
        if let c = nextCache, t >= c.from {
            if let n = c.next, t < n { return n }
            if c.next == nil, days.start(t) == days.start(c.from) { return nil }
        }
        let today = days.start(t)
        var found: Date?
        for i in 0..<400 {
            found = windows(around: days.add(i, to: today)).first { $0.start > t }?.start
            if found != nil { break }
        }
        nextCache = (t, found)
        return found
    }

    public func phase(at t: Date) -> Phase {
        let ws = windows(around: t)
        if let w = ws.first(where: { $0.start <= t && t < $0.end }) {
            let n = (t.timeIntervalSince(w.start) / cycle).rounded(.down)
            let start = w.start + n * cycle
            let rounds = Int((w.duration / cycle).rounded(.up))
            let focusing = cycle == focus || t < start + focus
            return Phase(kind: focusing ? .focus : .rest,
                         start: focusing ? start : start + focus,
                         end: min(start + (focusing ? focus : cycle), w.end),
                         window: w, round: Int(n) + 1, rounds: rounds)
        }
        let next = nextStart(after: t)
        let since = ws.map(\.end).filter { $0 <= t }.max() ?? .distantPast
        return Phase(kind: .off, start: max(days.start(t), since), end: next ?? days.add(1, to: t), next: next)
    }

    /// Focus and break blocks on the day holding `t`, clipped to that day.
    public func blocks(on t: Date) -> [(focus: Bool, interval: DateInterval)] {
        let from = days.start(t), to = days.add(1, to: from)
        var out: [(Bool, DateInterval)] = []
        for w in windows(around: from) where w.end > from && w.start < to {
            var c = w.start + max(0, (from.timeIntervalSince(w.start) / cycle).rounded(.down)) * cycle
            while c < min(w.end, to) {
                let mid = min(c + focus, w.end, to), end = min(c + cycle, w.end, to)
                if mid > max(c, from) { out.append((true, DateInterval(start: max(c, from), end: mid))) }
                if end > max(mid, from) { out.append((false, DateInterval(start: max(mid, from), end: end))) }
                c += cycle
            }
        }
        return out
    }

    /// Planned focus seconds on the day holding `t`.
    public func planned(on t: Date) -> Double {
        blocks(on: t).reduce(0) { $0 + ($1.focus ? $1.interval.duration : 0) }
    }

    public func upcoming(from t: Date, limit: Int = 6) -> [DateInterval] {
        var out: [DateInterval] = []
        for i in 0..<120 where out.count < limit {
            for w in windows(around: days.add(i, to: days.start(t)))
            where w.end > t && !out.contains(where: { $0.start == w.start }) {
                out.append(w)
            }
        }
        return Array(out.sorted { $0.start < $1.start }.prefix(limit))
    }
}
