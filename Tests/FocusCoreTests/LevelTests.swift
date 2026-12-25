import Foundation
import XCTest
@testable import FocusCore

final class LevelTests: XCTestCase {
    private let days = Days(timeZone: TimeZone(identifier: "Asia/Shanghai")!)

    private func at(_ h: Int, _ m: Int, _ s: Int = 0, day: Int = 17) -> Date {
        days.calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m, second: s))!
    }

    private func engine(_ names: String..., minutes: Int = 10) -> Engine {
        var e = Engine(data: AppData(since: "2026-12-01"), days: days)
        for n in names { e.addTask(n, minutes: minutes) }
        return e
    }

    /// A history of `n` tasks finished on time.
    private func history(_ n: Int) -> Engine {
        var e = engine()
        for i in 0..<n {
            e.data.todo.log.append(Sitting(task: i + 1, name: "t", plan: 10, start: at(8, 0), end: at(8, 10), sec: 600, out: .done))
        }
        return e
    }

    private func points(_ e: Engine) -> Int { e.finishedTasks.reduce(0) { $0 + $1.points } }

    func testResultsAtTheirEdges() {
        let cases: [(Double, Double, TaskResult)] = [
            (10, 539, .ahead), (10, 540, .ahead), (10, 542, .onTime), (10, 600, .onTime), (10, 605, .onTime),
            (10, 660, .onTime), (10, 662, .over),
            // A tenth is more than a minute from 10 minutes up, and less below.
            (30, 1620, .ahead), (30, 1622, .onTime), (30, 1980, .onTime), (30, 1982, .over),
            (5, 270, .ahead), (5, 272, .onTime), (5, 360, .onTime), (5, 362, .over),
        ]
        for (plan, actual, result) in cases {
            XCTAssertEqual(TaskResult(planned: plan * 60, actual: actual), result, "\(actual) s of \(plan) min")
        }
    }

    func testASessionGivesResultsAndPoints() {
        var e = engine("A", "B", "C")
        e.startSession(at(20, 0))
        e.finishTask(at(20, 8))
        e.resumeTask(at(20, 8))
        _ = e.tick(at(20, 18))
        e.finishTask(at(20, 18, 5))
        e.resumeTask(at(20, 19))
        _ = e.tick(at(20, 29))
        e.finishTask(at(20, 32))
        XCTAssertEqual(e.finishedTasks.map(\.name), ["C", "B", "A"], "the latest first")
        XCTAssertEqual(e.finishedTasks.map(\.result), [.over, .onTime, .ahead])
        XCTAssertEqual(e.finishedTasks.map(\.points), [1, 3, 3])
    }

    func testAddingTimeDoesNotChangeThePlan() {
        var e = engine("A")
        e.startSession(at(20, 0))
        e.addTime(at(20, 1))
        e.finishTask(at(20, 14))
        XCTAssertEqual(e.finishedTasks[0].planned, 600)
        XCTAssertEqual(e.finishedTasks[0].result, .over)
    }

    func testAParkedTaskCountsOnceItIsDoneWithAllItsTime() {
        var e = engine("A")
        e.startSession(at(20, 0))
        e.pauseTask(at(20, 7))
        e.resumeTask(at(20, 30))
        e.parkTask(at(20, 31))
        XCTAssertEqual(e.finishedTasks, [], "parked earns nothing yet")
        e.planNext(at(20, 32))
        let id = e.later[0].id
        e.setPicked(id, true)
        e.startSession(at(21, 0))
        _ = e.tick(at(21, 1))
        e.endSession(at(21, 1))
        XCTAssertEqual(e.finishedTasks, [], "nor does unfinished")
        e.planNext(at(21, 2))
        e.setPicked(id, true)
        e.startSession(at(22, 0))
        _ = e.tick(at(22, 1))
        _ = e.tick(at(22, 4))
        e.finishTask(at(22, 4))
        XCTAssertEqual(e.finishedTasks.count, 1)
        XCTAssertEqual(e.finishedTasks[0].actual, 13 * 60, accuracy: 0.01, "8, 1 and 4 minutes, without the pause")
        XCTAssertEqual(e.finishedTasks[0].result, .over)
    }

    func testUnderAMinuteEarnsNothingButIsCompleted() {
        for (sec, earned) in [(20, 0), (59, 0), (60, 3)] {
            var e = engine("A")
            e.startSession(at(20, 0))
            e.finishTask(at(20, 0, 0) + Double(sec))
            XCTAssertEqual(e.finishedTasks.map(\.points), [earned])
        }
    }

    func testRemovingATaskOrEndingTheSessionTakesNothingAway() {
        var e = history(3)
        e.addTask("A")
        e.startSession(at(20, 0))
        e.endSession(at(20, 5))
        e.deleteTask(e.later[0].id)
        XCTAssertEqual(points(e), 9)
    }

    func testLevels() {
        let names = [0: "Starter", 49: "Starter", 50: "Steady", 149: "Steady", 150: "Focused", 399: "Focused",
                     400: "Deep", 999: "Deep", 1000: "Master", 90_000: "Master"]
        for (points, name) in names { XCTAssertEqual(Level.at(points).name, name, "\(points)") }
        XCTAssertEqual(Level.at(100).progress(100), 0.5)
        XCTAssertEqual(Level.at(50).progress(50), 0)
        XCTAssertEqual(Level.at(1000).progress(5000), 1)
        XCTAssertNil(Level.at(1000).next)
        XCTAssertEqual(Level.at(139).next?.name, "Focused")
    }

    func testANewLevelIsMentionedOnlyAfterTheSessionThatReachedIt() {
        for (before, level) in [(16, "Steady"), (15, nil), (17, nil)] {
            var e = history(before) // 48, 45 or 51 points
            e.addTask("A")
            e.startSession(at(20, 0))
            XCTAssertNil(e.newLevel)
            e.finishTask(at(20, 9))
            XCTAssertEqual(e.newLevel?.name, level)
            e.planNext(at(20, 10))
            XCTAssertNil(e.newLevel)
        }
    }

    func testATaskOverMidnightCountsOnTheDayItIsFinished() {
        var e = engine("A")
        e.startSession(at(23, 55))
        _ = e.tick(at(0, 3, day: 18))
        e.finishTask(at(0, 3, day: 18))
        XCTAssertEqual(days.key(e.finishedTasks[0].end), "2026-12-18")
        XCTAssertEqual(e.finishedTasks[0].actual, 480, accuracy: 0.01)
        XCTAssertEqual(e.finishedTasks(1, now: at(12, 0, day: 18)).count, 1)
        XCTAssertEqual(e.finishedTasks(1, now: at(0, 0, day: 19)).count, 0)
        XCTAssertEqual(e.finishedTasks(7, now: at(23, 59, day: 24)).count, 1, "the seventh day")
        XCTAssertEqual(e.finishedTasks(7, now: at(0, 0, day: 25)).count, 0)
    }

    func testOldDataLoadsAndNothingNewIsStored() throws {
        var e = history(17)
        let json = try e.data.encoded()
        let back = Engine(data: try AppData.decode(json), days: days)
        XCTAssertEqual(points(back), 51, "tasks finished before levels existed count")
        XCTAssertFalse(String(decoding: json, as: UTF8.self).lowercased().contains("level"))
        // A web page export has no tasks, and leaves the points alone.
        e.load(AppData(since: "2026-12-01"), now: at(20, 0))
        XCTAssertEqual(points(e), 51)
        XCTAssertEqual(points(Engine(data: AppData(since: "2026-12-01"), days: days)), 0)
    }
}
