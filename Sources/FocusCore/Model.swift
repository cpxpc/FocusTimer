import Foundation

// These types use the JSON format of the original web page's export (`v: 2`),
// including its short key names, so files move between the two in both directions.

public enum Repeat: String, Codable, Sendable {
    case daily, weekdays, weekly, monthly, cron
}

public struct Session: Codable, Equatable, Sendable {
    public var rep: Repeat
    public var start: String
    public var end: String
    public var dow: [Int]
    public var dom: String
    public var cron: String
    public var dur: Double

    public init(_ start: String, _ end: String, rep: Repeat = .weekdays, dow: [Int] = [1, 2, 3, 4, 5],
                dom: String = "1", cron: String = "0 9 * * *", dur: Double = 60) {
        (self.rep, self.start, self.end) = (rep, start, end)
        (self.dow, self.dom, self.cron, self.dur) = (dow, dom, cron, dur)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init((try? c.decode(String.self, forKey: .start)) ?? "09:00",
                  (try? c.decode(String.self, forKey: .end)) ?? "10:00",
                  rep: try c.decode(Repeat.self, forKey: .rep),
                  dow: (try? c.decode([Int].self, forKey: .dow)) ?? [],
                  dom: (try? c.decode(String.self, forKey: .dom)) ?? "1",
                  cron: (try? c.decode(String.self, forKey: .cron)) ?? "",
                  dur: (try? c.decode(Double.self, forKey: .dur)) ?? 0)
    }

    static func minutes(_ clock: String) -> Int? {
        let p = clock.split(separator: ":").map { Int($0) }
        guard p.count == 2, let h = p[0], let m = p[1], (0...23).contains(h), (0...59).contains(m) else { return nil }
        return h * 60 + m
    }

    var cronExpression: String? {
        if rep == .cron { return cron }
        guard let at = Self.minutes(start), Self.minutes(end) != nil else { return nil }
        let time = "\(at % 60) \(at / 60)"
        switch rep {
        case .daily: return "\(time) * * *"
        case .weekdays: return "\(time) * * 1-5"
        case .weekly: return dow.isEmpty ? nil : "\(time) * * \(dow.sorted().map(String.init).joined(separator: ","))"
        case .monthly: return "\(time) \(dom.filter { !$0.isWhitespace }) * *"
        case .cron: return cron
        }
    }

    /// Length in minutes. An end at or before the start runs past midnight.
    public var length: Int {
        if rep == .cron { return Int(max(1, min(1440, dur.rounded()))) }
        guard let a = Self.minutes(start), let b = Self.minutes(end) else { return 0 }
        let d = (b - a + 1440) % 1440
        return d == 0 ? 1440 : d
    }

    /// A plain-language description, or the reason the session can't be used.
    public var summary: (text: String, valid: Bool) {
        if rep != .cron, Self.minutes(start) == nil || Self.minutes(end) == nil {
            return ("Use 24-hour times like 09:00.", false)
        }
        if rep == .weekly, dow.isEmpty { return ("Pick at least one day.", false) }
        let parsed = cronExpression.flatMap { Cron($0) }
        guard parsed != nil else {
            switch rep {
            case .monthly: return ("Use days 1–31, like 1,15 or 1-7.", false)
            case .weekly: return ("Use weekdays 0 (Sunday) to 6 (Saturday).", false)
            default: return ("This cron expression is not valid. Use 5 fields: minute hour day month weekday.", false)
            }
        }
        if rep == .cron, dur <= 0 { return ("Set how many minutes each session lasts.", false) }
        let times = " \(start)–\(end)"
        switch rep {
        case .daily: return ("Every day" + times, true)
        case .weekdays: return ("Monday to Friday" + times, true)
        case .weekly:
            let days = [1, 2, 3, 4, 5, 6, 0].filter(dow.contains).map { Format.weekdays[$0] }
            return (days.joined(separator: ", ") + times, true)
        case .monthly: return ("Day \(dom.replacingOccurrences(of: ",", with: ", ")) of each month" + times, true)
        case .cron: return ("Cron \(cron) · \(Format.duration(Double(length) * 60)) each", true)
        }
    }
}

public struct Profile: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var name: String
    public var focus: Int
    public var brk: Int
    public var sess: [Session]

    public init(id: Int, name: String, focus: Int = 28, brk: Int = 2,
                sess: [Session] = [Session("09:00", "12:30"), Session("14:00", "18:30")]) {
        (self.id, self.name, self.focus, self.brk, self.sess) = (id, name, focus, brk, sess)
    }

    /// Why the profile can't be saved, if it can't.
    public var problem: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Give it a name." }
        if !(1...1440).contains(focus) || !(0...1440).contains(brk) { return "Use 1 to 1440 minutes of focus and 0 to 1440 of break." }
        if sess.isEmpty { return "Add at least one session." }
        return sess.first { !$0.summary.valid }?.summary.text
    }
}

/// A running lend or payback.
public struct Span: Codable, Equatable, Sendable {
    public var s: Date
    public var e: Date
}

/// The clock's latest focus round, and how much of it was worked. It decides whether a break still comes when paused.
public struct Round: Codable, Equatable, Sendable {
    public var s: Date
    public var sec: Double
}

/// One day's totals, in seconds.
public struct DayRecord: Codable, Equatable, Sendable {
    /// Focused.
    public var f = 0.0
    /// Planned, frozen so later schedule changes don't rewrite history.
    public var s: Double?
    /// Lent.
    public var l = 0.0
    /// Paid back.
    public var r = 0.0
    /// Focused, by hour of day.
    public var h = [Double](repeating: 0, count: 24)
    /// The part of `f` that was spent in task sessions.
    public var k: Double?

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        f = try c.decodeIfPresent(Double.self, forKey: .f) ?? 0
        s = try c.decodeIfPresent(Double.self, forKey: .s)
        l = try c.decodeIfPresent(Double.self, forKey: .l) ?? 0
        r = try c.decodeIfPresent(Double.self, forKey: .r) ?? 0
        if let hours = try? c.decode([Double].self, forKey: .h), hours.count == 24 { h = hours }
        k = try? c.decodeIfPresent(Double.self, forKey: .k)
    }
}

public struct AppData: Codable, Equatable, Sendable {
    public var v = 2
    public var profs = [Profile(id: 1, name: "Workday")]
    public var pid = 1
    public var on = false
    /// The moment up to which time has been accounted for.
    public var last: Date?
    public var lend: Span?
    public var repay: Span?
    /// Seconds owed.
    public var debt = 0.0
    public var days: [String: DayRecord] = [:]
    public var task = ""
    public var snd = true
    public var range = 7
    public var since: String
    public var todo = TaskData()
    /// Breaks cover the screen. Nil, as in files from before this setting, means yes.
    public var full: Bool?
    public var rnd: Round?
    /// Set when the file held task data that could not be read. The rest of the file is still used.
    public private(set) var tasksUnreadable = false

    // The page keeps keys it doesn't know, so `todo` survives a trip through it.
    private enum CodingKeys: String, CodingKey {
        case v, profs, pid, on, last, lend, repay, debt, days, task, snd, range, since, todo, full, rnd
    }

    public init(since: String) { self.since = since }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decode(Int.self, forKey: .v)
        profs = try c.decode([Profile].self, forKey: .profs)
        guard v == 2, !profs.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .v, in: c, debugDescription: "Not a Focus export")
        }
        let chosen = try c.decodeIfPresent(Int.self, forKey: .pid)
        pid = profs.map(\.id).contains(chosen ?? -1) ? chosen! : profs[0].id
        on = try c.decodeIfPresent(Bool.self, forKey: .on) ?? false
        last = try c.decodeIfPresent(Date.self, forKey: .last)
        if let l = last, l.timeIntervalSince1970 <= 0 { last = nil }
        lend = try c.decodeIfPresent(Span.self, forKey: .lend)
        repay = try c.decodeIfPresent(Span.self, forKey: .repay)
        debt = max(0, try c.decodeIfPresent(Double.self, forKey: .debt) ?? 0)
        days = try c.decodeIfPresent([String: DayRecord].self, forKey: .days) ?? [:]
        task = try c.decodeIfPresent(String.self, forKey: .task) ?? ""
        snd = try c.decodeIfPresent(Bool.self, forKey: .snd) ?? true
        range = try c.decodeIfPresent(Int.self, forKey: .range) ?? 7
        if ![7, 14, 30].contains(range) { range = 7 }
        since = try c.decodeIfPresent(String.self, forKey: .since) ?? days.keys.min() ?? Days().key(Date())
        full = try? c.decodeIfPresent(Bool.self, forKey: .full)
        rnd = try? c.decodeIfPresent(Round.self, forKey: .rnd)
        do {
            todo = try c.decodeIfPresent(TaskData.self, forKey: .todo) ?? TaskData()
        } catch {
            tasksUnreadable = true
        }
    }

    public static func decode(_ json: Data) throws -> AppData {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        return try d.decode(AppData.self, from: json)
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .millisecondsSince1970
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }
}
