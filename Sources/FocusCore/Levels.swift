import Foundation

// Results, points and levels. All of it is worked out from the task history, which is never trimmed,
// so nothing more is stored and points can't go down.

/// A finished task against the minutes first planned for it.
public enum TaskResult: String, CaseIterable, Sendable {
    case ahead = "Ahead", onTime = "On time", over = "Over"

    /// Ahead leaves at least a tenth of the plan. Over passes it by more than a tenth, and by more than a minute.
    init(planned: Double, actual: Double) {
        // Half a second of slack, since time is counted in fractions.
        if actual <= planned * 0.9 + 0.5 {
            self = .ahead
        } else {
            self = actual > planned + max(60, planned * 0.1) + 0.5 ? .over : .onTime
        }
    }

    /// Ahead earns no more than on time, so there is nothing to gain from padding a plan.
    var points: Int { self == .over ? 1 : 3 }
}

public struct FinishedTask: Identifiable, Equatable, Sendable {
    public var id: Int
    public var name: String
    /// Seconds: first planned, and counted over every sitting.
    public var planned, actual: Double
    public var end: Date
    public var result: TaskResult
    public var points: Int
}

public struct Level: Equatable, Sendable {
    public var number: Int
    public var name: String
    /// Points it starts at.
    public var from: Int

    public static let all = [("Starter", 0), ("Steady", 50), ("Focused", 150), ("Deep", 400), ("Master", 1000)]
        .enumerated().map { Level(number: $0.offset + 1, name: $0.element.0, from: $0.element.1) }

    public static func at(_ points: Int) -> Level { all.last { points >= $0.from } ?? all[0] }

    public var next: Level? { number < Self.all.count ? Self.all[number] : nil }

    /// The part of the way to the next level.
    public func progress(_ points: Int) -> Double {
        next.map { Double(points - from) / Double($0.from - from) } ?? 1
    }
}

extension Engine {
    /// Every finished task, the latest first. One parked and finished later counts once, with all its time.
    public var finishedTasks: [FinishedTask] {
        Dictionary(grouping: data.todo.log, by: \.task).compactMap { id, sits in
            guard let done = sits.last(where: { $0.out == .done }) else { return nil }
            let planned = Double(sits[0].plan) * 60, actual = sits.reduce(0) { $0 + $1.sec }
            let result = TaskResult(planned: planned, actual: actual)
            // Under a minute is more likely a test than a task.
            return FinishedTask(id: id, name: done.name, planned: planned, actual: actual, end: done.end ?? .distantPast,
                                result: result, points: actual < 60 ? 0 : result.points)
        }
        .sorted { ($0.end, $0.id) > ($1.end, $1.id) }
    }

    /// Tasks finished in the last `n` days, today included.
    public func finishedTasks(_ n: Int, now: Date) -> [FinishedTask] {
        let from = days.add(1 - n, to: days.start(now))
        return finishedTasks.filter { $0.end >= from }
    }

    /// The level that the session on screen reached, if it reached a new one.
    public var newLevel: Level? {
        guard let r = data.todo.run, r.state == .over else { return nil }
        let mine = Set(r.sits.filter { $0.out == .done }.map(\.task)), all = finishedTasks
        let after = Level.at(all.reduce(0) { $0 + $1.points })
        let before = Level.at(all.filter { !mine.contains($0.id) }.reduce(0) { $0 + $1.points })
        return after.number > before.number ? after : nil
    }
}
