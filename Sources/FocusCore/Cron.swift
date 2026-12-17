import Foundation

/// A five-field cron expression: minute, hour, day of month, month, weekday.
public struct Cron: Equatable, Sendable {
    public let minutes: [Int]
    public let hours: [Int]
    let daysOfMonth: Set<Int>
    let months: Set<Int>
    let weekdays: Set<Int>
    let anyDayOfMonth: Bool
    let anyWeekday: Bool

    private static let names: [String: Int] = [
        "sun": 0, "mon": 1, "tue": 2, "wed": 3, "thu": 4, "fri": 5, "sat": 6,
        "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
        "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12,
    ]
    private static let aliases: [String: String] = [
        "@daily": "0 0 * * *", "@midnight": "0 0 * * *", "@weekly": "0 0 * * 0",
        "@monthly": "0 0 1 * *", "@yearly": "0 0 1 1 *", "@annually": "0 0 1 1 *",
        "@hourly": "0 * * * *",
    ]

    public init?(_ expression: String) {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = (Self.aliases[trimmed] ?? trimmed).split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count == 5,
              let mi = Self.field(parts[0], 0, 59), let ho = Self.field(parts[1], 0, 23),
              let dm = Self.field(parts[2], 1, 31), let mo = Self.field(parts[3], 1, 12),
              var dw = Self.field(parts[4], 0, 7) else { return nil }
        if dw.remove(7) != nil { dw.insert(0) }
        minutes = mi.sorted()
        hours = ho.sorted()
        daysOfMonth = dm
        months = mo
        weekdays = dw
        anyDayOfMonth = parts[2] == "*"
        anyWeekday = parts[4] == "*"
    }

    /// `weekday` counts from Sunday = 0.
    func matches(month: Int, day: Int, weekday: Int) -> Bool {
        guard months.contains(month) else { return false }
        let a = daysOfMonth.contains(day), b = weekdays.contains(weekday)
        // Standard cron: when both day fields are restricted, either may match.
        return anyDayOfMonth || anyWeekday ? a && b : a || b
    }

    static func field(_ text: String, _ lo: Int, _ hi: Int) -> Set<Int>? {
        func value(_ s: Substring) -> Int? {
            isNumber(s) ? Int(s) : names[s.lowercased()]
        }
        var out = Set<Int>()
        for part in text.split(separator: ",", omittingEmptySubsequences: false) {
            let pieces = part.split(separator: "/", omittingEmptySubsequences: false)
            guard !part.isEmpty, pieces.count <= 2 else { return nil }
            var step = 1
            if pieces.count == 2 {
                guard isNumber(pieces[1]), let s = Int(pieces[1]), s >= 1 else { return nil }
                step = s
            }
            let from: Int, to: Int
            if pieces[0] == "*" {
                (from, to) = (lo, hi)
            } else {
                let ends = pieces[0].split(separator: "-", omittingEmptySubsequences: false)
                guard (1...2).contains(ends.count), let a = value(ends[0]) else { return nil }
                if ends.count == 2 {
                    guard let b = value(ends[1]) else { return nil }
                    (from, to) = (a, b)
                } else {
                    (from, to) = (a, pieces.count == 2 ? hi : a)
                }
            }
            guard from >= lo, to <= hi, from <= to else { return nil }
            out.formUnion(stride(from: from, through: to, by: step))
        }
        return out.isEmpty ? nil : out
    }

    private static func isNumber(_ s: Substring) -> Bool {
        !s.isEmpty && s.allSatisfy { $0.isASCII && $0.isNumber }
    }
}
