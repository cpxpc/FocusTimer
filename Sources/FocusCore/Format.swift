import Foundation

/// Calendar helpers for local days, keyed as `yyyy-MM-dd`.
public struct Days: Sendable {
    public let calendar: Calendar

    public init(timeZone: TimeZone = .current) {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        calendar = c
    }

    public func start(_ t: Date) -> Date { calendar.startOfDay(for: t) }
    public func add(_ n: Int, to t: Date) -> Date { calendar.date(byAdding: .day, value: n, to: t)! }

    public func key(_ t: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: t)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    public func date(key: String) -> Date? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    public func clock(_ t: Date) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: t)
        return String(format: "%02d:%02d", c.hour!, c.minute!)
    }

    /// "14:00", "tomorrow 09:00" or "Mon 21 09:00".
    public func when(_ t: Date, now: Date) -> String {
        if key(t) == key(now) { return clock(t) }
        if key(t) == key(add(1, to: start(now))) { return "tomorrow \(clock(t))" }
        let c = calendar.dateComponents([.weekday, .day], from: t)
        return "\(Format.weekdays[c.weekday! - 1]) \(c.day!) \(clock(t))"
    }
}

public enum Format {
    static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    public static func countdown(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
    }

    public static func duration(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded())
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m"
    }

    public static func debt(_ seconds: Double) -> String {
        if seconds <= 0 { return "0 min" }
        return seconds < 60 ? "\(Int(seconds.rounded(.up))) s" : "\(Int((seconds / 60).rounded(.up))) min"
    }

    public static func percent(_ a: Double, of b: Double) -> String {
        b > 0 ? "\(Int((a / b * 100).rounded()))%" : "–"
    }
}
