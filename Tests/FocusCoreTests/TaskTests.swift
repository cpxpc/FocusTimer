import Foundation
import XCTest
@testable import FocusCore

final class TaskTests: XCTestCase {
    // Thursday 2026-12-17, focus hours 09:00–12:30 and 14:00–18:30, 28 + 2.
    private let days = Days(timeZone: TimeZone(identifier: "Asia/Shanghai")!)
    private let today = "2026-12-17"

    private func at(_ h: Int, _ m: Int, _ s: Int = 0, day: Int = 17) -> Date {
        days.calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m, second: s))!
    }

    /// Tasks A, B, C of 10 minutes each.
    private func engine(_ count: Int = 2, started: Date? = nil) -> Engine {
        var e = Engine(data: AppData(since: today), days: days)
        for n in ["A", "B", "C", "D"].prefix(count) { e.addTask(n) }
        if let started { XCTAssertTrue(e.startSession(started)) }
        return e
    }

    private func state(_ e: Engine) -> TaskRun.State? { e.data.todo.run?.state }
    private func focus(_ e: Engine, _ key: String? = nil) -> Double { e.data.days[key ?? today]?.f ?? 0 }
    private func names(_ e: Engine) -> [String] { e.data.todo.run?.sits.map(\.name) ?? [] }

    // MARK: Time

    func testFinishEarlyThenNextStartsAfterTheGap() {
        var e = engine(started: at(20, 0))
        XCTAssertEqual(e.taskStatus(at(20, 4)).title, "Focus until 20:10")
        e.finishTask(at(20, 4))
        XCTAssertEqual(e.taskStatus(at(20, 4)).title, "Next in 8")
        XCTAssertEqual(e.tick(at(20, 4, 7)), [])
        XCTAssertEqual(e.tick(at(20, 4, 8)), [Alert(tune: .focus, message: "Now: B")])
        e.finishTask(at(20, 5, 8))
        XCTAssertEqual(state(e), .over)
        XCTAssertEqual(focus(e), 300, accuracy: 0.01, "the gap isn't counted")
        XCTAssertEqual(e.data.days[today]!.k!, 300, accuracy: 0.01)
        XCTAssertEqual(e.taskStatus(at(20, 6)).headline, "5 min")
        XCTAssertEqual(e.data.todo.log.map(\.out), [.done, .done])
        XCTAssertTrue(e.data.todo.list.isEmpty)
    }

    func testFinishExactlyOnTime() {
        var e = engine(1, started: at(20, 0))
        e.finishTask(at(20, 10))
        XCTAssertEqual(focus(e), 600, accuracy: 0.01)
        XCTAssertEqual(e.data.todo.log[0].over, 0)
    }

    func testAnswerWithinFiveMinutesCountsTheExtraTimeForEveryButton() {
        let answers: [(inout Engine, Date) -> Void] = [
            { $0.finishTask($1) }, { $0.parkTask($1) }, { $0.addTime($1) }, { $0.endSession($1) },
        ]
        for answer in answers {
            var e = engine(started: at(20, 0))
            XCTAssertEqual(e.tick(at(20, 10)), [Alert(tune: .focus, message: "Time's up: A")])
            XCTAssertEqual(e.taskStatus(at(20, 12)).headline, "+02:00")
            XCTAssertEqual(e.taskStatus(at(20, 12)).title, "Time's up, parks at +05:00")
            _ = e.tick(at(20, 12))
            XCTAssertEqual(focus(e), 600, accuracy: 0.01, "held until there is an answer")
            answer(&e, at(20, 12))
            XCTAssertEqual(focus(e), 720, accuracy: 0.01)
            XCTAssertEqual(e.data.todo.run!.sits[0].over, 120, accuracy: 0.01)
        }
    }

    func testAddTimeKeepsThePlan() {
        var e = engine(1, started: at(20, 0))
        e.addTime(at(20, 5))
        XCTAssertEqual(e.taskStatus(at(20, 5)).title, "Focus until 20:15")
        _ = e.tick(at(20, 17))
        e.addTime(at(20, 17))
        XCTAssertEqual(e.taskStatus(at(20, 17)).title, "Focus until 20:22")
        e.finishTask(at(20, 20))
        XCTAssertEqual(e.data.todo.log[0].plan, 10)
        XCTAssertEqual(e.data.todo.log[0].sec, 1200, accuracy: 0.01)
    }

    private func unanswered() -> Engine {
        var e = engine(started: at(20, 0))
        _ = e.tick(at(20, 10))
        XCTAssertEqual(e.tick(at(20, 15)), [Alert(tune: nil, message: "No answer, so it is parked: A")])
        XCTAssertEqual(e.tick(at(20, 40)), [], "nothing else starts")
        XCTAssertEqual(state(e), .noAnswer)
        XCTAssertEqual(e.taskStatus(at(20, 40)).title, "Parked at 20:15")
        XCTAssertEqual(e.taskStatus(at(20, 40)).headline, "+05:00")
        XCTAssertEqual(focus(e), 600, accuracy: 0.01)
        return e
    }

    func testNoAnswerThenDone() {
        var e = unanswered()
        e.finishTask(at(20, 40))
        XCTAssertEqual(focus(e), 600, accuracy: 0.01)
        XCTAssertEqual(e.data.todo.log[0].out, .done)
        XCTAssertEqual(state(e), .between)
    }

    func testNoAnswerThenStillOnIt() {
        var e = unanswered()
        XCTAssertEqual(e.taskStatus(at(20, 40)).stillAdds, 30)
        e.stillOnIt(at(20, 40))
        XCTAssertEqual(focus(e), 2400, accuracy: 0.01)
        XCTAssertEqual(e.taskStatus(at(20, 40)).title, "Focus until 20:45")
    }

    func testStillOnItEndsAnHourAfterParking() {
        var e = unanswered()
        XCTAssertNotNil(e.taskStatus(at(21, 14, 59)).stillAdds)
        XCTAssertNil(e.taskStatus(at(21, 15)).stillAdds)
        e.stillOnIt(at(21, 15))
        XCTAssertEqual(state(e), .noAnswer)
        XCTAssertEqual(focus(e), 600, accuracy: 0.01)
    }

    func testNoAnswerThenIWasnt() {
        var e = unanswered()
        e.endSession(at(20, 40))
        XCTAssertEqual(state(e), .noAnswer, "it needs an answer first")
        e.parkTask(at(20, 40))
        XCTAssertEqual(focus(e), 600, accuracy: 0.01)
        XCTAssertEqual(e.later.map(\.name), ["A"])
        XCTAssertEqual(e.data.todo.log[0].out, .parked)
    }

    func testPausedTimeIsNotCounted() {
        var e = engine(1, started: at(20, 0))
        e.pauseTask(at(20, 3))
        _ = e.tick(at(20, 30))
        XCTAssertEqual(e.taskStatus(at(20, 30)).headline, "07:00")
        e.resumeTask(at(20, 30))
        e.finishTask(at(20, 31))
        XCTAssertEqual(focus(e), 240, accuracy: 0.01)
    }

    func testWaitStaysOnTheNextTask() {
        var e = engine(started: at(20, 0))
        e.finishTask(at(20, 1))
        e.waitBetween(at(20, 1, 3))
        XCTAssertEqual(e.tick(at(20, 5)), [])
        XCTAssertEqual(e.taskStatus(at(20, 5)).task, "B")
        XCTAssertEqual(state(e), .paused)
    }

    func testParkedTaskComesBackWithTheTimeItHadLeft() {
        var e = engine(1, started: at(20, 0))
        e.parkTask(at(20, 4))
        XCTAssertEqual(state(e), .over)
        e.planNext(at(20, 5))
        let id = e.later[0].id
        e.setPicked(id, true)
        XCTAssertEqual(e.taskStatus(at(20, 5)).title, "1 task, ends 20:11")
        e.startSession(at(20, 5))
        _ = e.tick(at(20, 11))
        e.parkTask(at(20, 11))
        e.planNext(at(20, 12))
        e.setPicked(id, true)
        XCTAssertEqual(e.data.todo.list[0].left, 600, accuracy: 0.01, "none was left, so the default")
        XCTAssertEqual(e.data.todo.list[0].plan, 10)
    }

    func testEndSessionMovesUnfinishedTasksToLaterInOrder() {
        var e = engine(4, started: at(20, 0))
        XCTAssertEqual(e.later.map(\.name), ["D"])
        e.finishTask(at(20, 2))
        e.endSession(at(20, 3))
        XCTAssertEqual(e.later.map(\.name), ["B", "C", "D"])
        XCTAssertEqual(e.data.todo.log.map(\.name), ["A"], "tasks never started have no history")
        XCTAssertEqual(e.data.todo.run!.sits.map(\.out), [.done, .unfinished, .unfinished])
    }

    func testAcrossMidnight() {
        var e = engine(1, started: at(23, 55))
        _ = e.tick(at(0, 7, day: 18))
        e.finishTask(at(0, 7, day: 18))
        XCTAssertEqual(focus(e), 300, accuracy: 0.01)
        XCTAssertEqual(focus(e, "2026-12-18"), 420, accuracy: 0.01)
        XCTAssertEqual(e.data.days["2026-12-18"]!.h[0], 420, accuracy: 0.01)
        XCTAssertEqual(e.series(2, now: at(1, 0, day: 18)).map(\.tasks).reduce(0, +), 720, accuracy: 0.01)
    }

    // MARK: Sleep and quitting

    func testSleepPausesARunningTaskAtThatMoment() {
        var e = engine(1, started: at(20, 0))
        e.sleep(at(20, 2))
        e.wake(at(23, 0))
        XCTAssertEqual(e.tick(at(23, 0)), [])
        XCTAssertEqual(state(e), .paused)
        XCTAssertEqual(e.taskStatus(at(23, 0)).headline, "08:00")
        XCTAssertEqual(focus(e), 120, accuracy: 0.01)
        e.resumeTask(at(23, 1))
        XCTAssertEqual(e.taskStatus(at(23, 1)).title, "Focus until 23:09")
    }

    func testSleepWhileOverTimeKeepsOnlyTheTimeAwake() {
        var e = engine(1, started: at(20, 0))
        _ = e.tick(at(20, 12))
        e.sleep(at(20, 12))
        _ = e.tick(at(22, 0))
        XCTAssertEqual(state(e), .paused)
        XCTAssertEqual(e.taskStatus(at(22, 0)).headline, "+02:00")
        var done = e
        done.finishTask(at(22, 0))
        XCTAssertEqual(focus(done), 720, accuracy: 0.01)
        e.resumeTask(at(22, 0))
        XCTAssertEqual(state(e), .timesUp)
        _ = e.tick(at(22, 3))
        XCTAssertEqual(state(e), .noAnswer, "parks after five minutes awake")
        e.finishTask(at(22, 4))
        XCTAssertEqual(focus(e), 600, accuracy: 0.01)
    }

    func testSleepBetweenTasksStartsNothing() {
        var e = engine(started: at(20, 0))
        e.finishTask(at(20, 1))
        e.sleep(at(20, 1, 2))
        XCTAssertEqual(e.tick(at(20, 1, 9)), [])
        XCTAssertEqual(state(e), .paused)
    }

    func testSleepWithNoAnswerLeavesOutTheTimeAsleep() {
        var e = unanswered()
        e.sleep(at(20, 20))
        _ = e.tick(at(20, 21))
        e.wake(at(20, 50))
        XCTAssertEqual(e.taskStatus(at(20, 52)).stillAdds, 12)
        e.stillOnIt(at(20, 52))
        XCTAssertEqual(focus(e), 600 + 12 * 60, accuracy: 0.01)
    }

    private func reopened(_ e: Engine, _ now: Date) throws -> Engine {
        var r = Engine(data: try AppData.decode(e.data.encoded()), days: days)
        r.reopen(now)
        XCTAssertEqual(r.tick(now), [])
        return r
    }

    func testQuitPausesAtTheLastSavedMoment() throws {
        var e = engine(started: at(20, 0))
        _ = e.tick(at(20, 2))
        e = try reopened(e, at(21, 0))
        XCTAssertEqual(state(e), .paused)
        XCTAssertEqual(e.taskStatus(at(21, 0)).headline, "08:00")
        XCTAssertEqual(focus(e), 120, accuracy: 0.01)

        e = engine(started: at(20, 0))
        _ = e.tick(at(20, 12))
        e = try reopened(e, at(21, 0))
        XCTAssertEqual(state(e), .paused)
        XCTAssertEqual(e.taskStatus(at(21, 0)).headline, "+02:00")

        e = engine(started: at(20, 0))
        e.finishTask(at(20, 1))
        e = try reopened(e, at(20, 1, 9))
        XCTAssertEqual(state(e), .paused, "nothing new starts")

        e = unanswered()
        e = try reopened(e, at(20, 50))
        XCTAssertEqual(e.taskStatus(at(20, 51)).stillAdds, 31, "closed from 20:40 to 20:50")
    }

    func testQuitLeavesTheClockAsItWas() throws {
        var e = engine(1)
        e.toggle(at(9, 0))
        _ = e.tick(at(9, 1))
        e = Engine(data: try AppData.decode(e.data.encoded()), days: days)
        e.reopen(at(9, 20))
        _ = e.tick(at(9, 20))
        XCTAssertEqual(focus(e), 1200, accuracy: 0.01)
    }

    func testTasksComeBackAfterVersionOneDroppedThem() throws {
        var e = engine(started: at(20, 0))
        e.finishTask(at(20, 4))
        let copy = try TaskCopy.decode(TaskCopy(e.data).encoded())
        var json = try JSONSerialization.jsonObject(with: e.data.encoded()) as! [String: Any]
        json["todo"] = nil
        json["days"] = [today: ["f": 240, "l": 0, "r": 0, "h": e.data.days[today]!.h] as [String: Any]]
        var d = try AppData.decode(JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(d.days[today]!.k)
        XCTAssertTrue(d.restoreTasks(copy))
        XCTAssertEqual(d.todo, e.data.todo)
        XCTAssertEqual(d.days[today]!.k!, 240, accuracy: 0.01)
        XCTAssertFalse(d.restoreTasks(copy), "tasks already there are never replaced")
    }

    func testImportWithoutTasksKeepsThem() {
        var e = engine(started: at(20, 0))
        _ = e.tick(at(20, 3))
        e.load(AppData(since: today), now: at(20, 5))
        XCTAssertEqual(e.later.map(\.name), ["A", "B"])
        XCTAssertNil(e.data.todo.run)
        XCTAssertEqual(e.data.todo.log.count, 1)
    }

    func testRingEmptiesBackTowardsTwelve() {
        var e = engine(3)
        XCTAssertEqual(e.taskStatus(at(20, 0)).arcs.count, 3)
        e.startSession(at(20, 0))
        XCTAssertEqual(e.taskStatus(at(20, 0)).arcs.reduce(0, +), 1, accuracy: 0.001)
        XCTAssertEqual(e.taskStatus(at(20, 5)).arcs.last!, 1 / 6.0, accuracy: 0.001)
        XCTAssertEqual(e.taskStatus(at(20, 5)).arcs.reduce(0, +), 5 / 6.0, accuracy: 0.001)
        e.finishTask(at(20, 5))
        XCTAssertEqual(e.taskStatus(at(20, 5)).arcs.reduce(0, +), 2 / 3.0, accuracy: 0.001)
    }

    func testWhatCameUpIsRecorded() {
        var e = engine(started: at(20, 0))
        e.park("Tea", at(20, 1))
        e.doNow("Call", at(20, 2))
        XCTAssertEqual(e.cameUp.map(\.name), ["Tea", "Call"])
        XCTAssertEqual(e.cameUp.map(\.now), [false, true])
    }

    // MARK: Next to the clock

    func testClockWaitsDuringASessionAndItsBreak() {
        var e = engine(1)
        e.toggle(at(9, 0))
        _ = e.tick(at(9, 20))
        e.startSession(at(9, 20))
        XCTAssertFalse(e.lend(minutes: 5, at(9, 21)))
        XCTAssertEqual(e.tick(at(9, 28)), [], "the scheduled break waits")
        e.finishTask(at(9, 29))
        XCTAssertEqual(focus(e), 29 * 60, accuracy: 0.01)
        XCTAssertEqual(e.taskStatus(at(9, 29)).title, "Break until 09:31")
        XCTAssertTrue(e.clockSuspended)
        XCTAssertEqual(e.tick(at(9, 31)), [Alert(tune: .focus, message: "Break's over.")])
        XCTAssertEqual(e.taskStatus(at(9, 31)).state, .over, "how the session went, after the break")
        XCTAssertFalse(e.clockSuspended)
        _ = e.tick(at(9, 40))
        XCTAssertEqual(focus(e), 38 * 60, accuracy: 0.01, "the clock carries on")
        XCTAssertEqual(e.data.days[today]!.k!, 9 * 60, accuracy: 0.01)
    }

    func testClockPicksUpFromTheEndOfABreakMissedWhileQuit() {
        var e = engine(1)
        e.toggle(at(9, 0))
        e.startSession(at(9, 0))
        e.finishTask(at(9, 5))
        e.startBreak(at(9, 5))
        _ = e.tick(at(9, 20))
        XCTAssertEqual(focus(e), 15 * 60, accuracy: 0.01, "09:00–09:05 on the task, 09:10–09:20 on the clock")
    }

    func testNoSessionWhileBorrowing() {
        var e = engine(1)
        e.toggle(at(9, 0))
        e.lend(minutes: 5, at(9, 1))
        XCTAssertFalse(e.startSession(at(9, 2)))
        _ = e.tick(at(9, 6))
        XCTAssertTrue(e.startSession(at(9, 6)))
    }

    // MARK: Adding and the limit

    func testLimitIsOnTasksTakenUp() {
        var e = engine(4, started: at(20, 0))
        XCTAssertEqual(names(e), ["A", "B", "C"])
        e.finishTask(at(20, 1))
        e.addTask("E")
        XCTAssertEqual(e.later.map(\.name), ["D", "E"], "a finished task keeps its place")
        XCTAssertTrue(e.setPicked(e.data.todo.run!.sits[2].task, false))
        XCTAssertTrue(e.setPicked(e.later.first { $0.name == "E" }!.id, true))
        XCTAssertEqual(names(e), ["A", "B", "E"])
    }

    func testDoNowComesBackToTheFirstTask() {
        var e = engine(started: at(20, 0))
        XCTAssertTrue(e.doNow("Quick", minutes: 2, at(20, 4)))
        XCTAssertEqual(names(e), ["Quick", "A", "B"])
        e.finishTask(at(20, 5))
        XCTAssertEqual(e.taskStatus(at(20, 5)).title, "Back in 8")
        XCTAssertEqual(e.taskStatus(at(20, 5)).headline, "06:00")
        _ = e.tick(at(20, 5, 8))
        XCTAssertEqual(e.taskStatus(at(20, 5, 8)).task, "A")
        XCTAssertEqual(focus(e), 300, accuracy: 0.01)
    }

    func testDoNowAtTheLimit() {
        var e = engine(3, started: at(20, 0))
        XCTAssertEqual(e.displaced?.name, "C")
        XCTAssertTrue(e.doNow("Quick", at(20, 1)))
        XCTAssertEqual(names(e), ["Quick", "A", "B"])
        XCTAssertEqual(e.later.map(\.name), ["C"])

        e = engine(3, started: at(20, 0))
        e.finishTask(at(20, 1))
        e.resumeTask(at(20, 1))
        e.finishTask(at(20, 2))
        e.resumeTask(at(20, 2))
        XCTAssertFalse(e.canDoNow, "every task has been started")
        XCTAssertFalse(e.doNow("Quick", at(20, 3)))
        XCTAssertNotNil(e.park("Quick", at(20, 3)))
        XCTAssertTrue(e.later[0].up)
    }

    func testDoNowWhileOverTime() {
        var e = engine(1, started: at(20, 0))
        _ = e.tick(at(20, 12))
        XCTAssertTrue(e.doNow("Quick", at(20, 12)))
        XCTAssertEqual(state(e), .running)
        XCTAssertEqual(focus(e), 720, accuracy: 0.01)
        e.finishTask(at(20, 13))
        XCTAssertEqual(e.taskStatus(at(20, 13)).headline, "05:00")
        e.resumeTask(at(20, 13))
        _ = e.tick(at(20, 23))
        XCTAssertFalse(e.canDoNow, "not without an answer")
        XCTAssertNil(e.park("Other", at(20, 23)))
    }

    func testEditingAndMoving() {
        var e = engine(4)
        let ids = e.data.todo.list.map(\.id)
        e.moveTask(ids[2], by: -1)
        XCTAssertEqual(e.data.todo.pick, [ids[0], ids[2], ids[1]])
        e.setMinutes(ids[0], 25)
        e.renameTask(ids[0], " Write ")
        e.startSession(at(20, 0))
        XCTAssertEqual(e.data.todo.run!.sits[0].plan, 25)
        XCTAssertEqual(names(e), ["Write", "C", "B"])
        e.setMinutes(ids[0], 1)
        XCTAssertEqual(e.taskStatus(at(20, 0)).headline, "25:00", "only adding time changes a started task")
        e.moveTask(ids[2], by: -1)
        e.moveTask(ids[2], by: 1)
        XCTAssertEqual(names(e), ["Write", "B", "C"])
        e.deleteTask(ids[0])
        e.deleteTask(ids[1])
        XCTAssertEqual(names(e), ["Write", "C"])
        e.addTask("E"); e.addTask("F")
        XCTAssertEqual(e.later.map(\.name), ["D", "F"])
        e.moveTask(ids[3], by: 1)
        XCTAssertEqual(e.later.map(\.name), ["F", "D"])
    }

    func testUsualMinutes() {
        var e = engine(0)
        var t = at(19, 0)
        for m in [10, 18] {
            XCTAssertNil(e.usualMinutes("Mail"))
            e.addTask("Mail", minutes: 30)
            e.startSession(t)
            e.finishTask(t + Double(m) * 60)
            e.planNext(t + 1800)
            t += 3600
        }
        XCTAssertEqual(e.usualMinutes(" mail"), 14)
        e.addTask("MAIL")
        XCTAssertEqual(e.data.todo.list[0].plan, 14)
    }

    func testParsingMinutes() {
        let cases: [(String, String, Int?)] = [
            ("Reply to Ming 10", "Reply to Ming", 10), ("Call mum 5m", "Call mum", 5), ("Call mum 5 Min", "Call mum", 5),
            ("回复小明 10分钟", "回复小明", 10), ("回复小明10分钟", "回复小明", 10), ("回复小明10", "回复小明10", nil),
            ("Version 1.2", "Version 1.2", nil), ("Fix bug #14", "Fix bug #14", nil), ("Read chapter 5 10", "Read chapter 5", 10),
            ("Watch 180", "Watch", 180), ("Call room 404", "Call room 404", nil), ("Wait 0", "Wait 0", nil),
            ("Buy AA5m", "Buy AA5m", nil), ("10", "10", nil), ("  Tidy  ", "Tidy", nil), ("", "", nil),
        ]
        for (text, name, minutes) in cases {
            let r = parseTask(text)
            XCTAssertEqual(r.name, name, text)
            XCTAssertEqual(r.minutes, minutes, text)
        }
    }

    // MARK: Files

    func testOldFileLoads() throws {
        let old = #"{"v":2,"profs":[{"id":1,"name":"Workday","focus":28,"brk":2,"sess":[]}],"days":{"2026-12-16":{"f":60,"h":[],"l":0,"r":0}}}"#
        let d = try AppData.decode(Data(old.utf8))
        XCTAssertEqual(d.todo, TaskData())
        XCTAssertFalse(d.tasksUnreadable)
        XCTAssertNil(d.days["2026-12-16"]!.k)
    }

    func testDamagedTasksLeaveTheRestReadable() throws {
        var e = engine(1)
        e.toggle(at(9, 0))
        _ = e.tick(at(9, 10))
        var json = try JSONSerialization.jsonObject(with: e.data.encoded()) as! [String: Any]
        json["todo"] = ["list": "nope"]
        let d = try AppData.decode(JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(d.tasksUnreadable)
        XCTAssertEqual(d.days[today]!.f, 600, accuracy: 0.01)
    }

    func testAbsurdNumbersInAFileAreDropped() throws {
        let sit = #""name":"x","plan":10,"up":false,"over":0,"out":"done""#
        let file = #"{"v":2,"profs":[{"id":1,"name":"W","focus":28,"brk":2,"sess":[]}],"todo":{"list":["#
            + #"{"id":1,"name":"big","plan":10,"limit":1e300,"used":0,"up":false},"#
            + #"{"id":9223372036854775807,"name":"id","plan":10,"limit":600,"used":0,"up":false},"#
            + #"{"id":2,"name":"minus","plan":10,"limit":600,"used":-1e300,"up":false},"#
            + #"{"id":3,"name":"good","plan":9223372036854775807,"limit":600,"used":0,"up":false}],"pick":[1,2,3],"#
            + #""log":[{"task":4,"sec":1e300,\#(sit)},{"task":5,"sec":1e300,\#(sit)},{"task":9223372036854775807,"sec":60,\#(sit)}]}}"#
        let d = try AppData.decode(Data(file.utf8))
        XCTAssertFalse(d.tasksUnreadable)
        XCTAssertEqual(d.todo.list.map(\.name), ["good"])
        XCTAssertEqual(d.todo.list[0].plan, 180)
        XCTAssertEqual(d.todo.pick, [3])
        XCTAssertTrue(d.todo.log.isEmpty)
        var e = Engine(data: d, days: days)
        XCTAssertNil(e.usualMinutes("x"))
        XCTAssertEqual(e.addTask("new"), 4)
        XCTAssertTrue(e.startSession(at(20, 0)))

        // The same for a saved session.
        for change: (inout TaskRun) -> Void in [
            { $0.at = Date(timeIntervalSince1970: -1e14) }, { $0.until = .init(timeIntervalSince1970: 1e14) },
            { $0.pending = [Span(s: Date(timeIntervalSince1970: 1e9), e: Date(timeIntervalSince1970: 7e9))] },
            { $0.sits[0].sec = 1e300 },
        ] {
            var bad = e.data
            change(&bad.todo.run!)
            let read = try AppData.decode(bad.encoded())
            XCTAssertNil(read.todo.run)
            XCTAssertEqual(read.todo.list.count, 2, "the tasks stay")
        }
        XCTAssertNotNil(try AppData.decode(e.data.encoded()).todo.run)
    }

    func testSettingsFromTheFirstVersionLoadAndShortcutsAreChecked() throws {
        var e = engine(1)
        var json = try JSONSerialization.jsonObject(with: e.data.encoded()) as! [String: Any]
        func read(_ set: [String: Any]) throws -> TaskSettings {
            var todo = json["todo"] as! [String: Any]
            todo["set"] = set
            json["todo"] = todo
            let d = try AppData.decode(JSONSerialization.data(withJSONObject: json))
            XCTAssertFalse(d.tasksUnreadable)
            XCTAssertEqual(d.todo.list.count, 1)
            return d.todo.set
        }
        let old = try read(["minutes": 15, "most": 4, "over": 5])
        XCTAssertEqual(old.minutes, 15)
        XCTAssertEqual(old.cameUp.name, "⌃⌥N")
        let space: [String: Any] = ["key": 49, "mods": 0x800, "name": "⌥Space"]
        XCTAssertEqual(try read(["cameUp": space]).cameUp.name, "⌃⌥N", "the old default moves to the new one")
        XCTAssertEqual(try read(["cameUp": space, "keys": 2]).cameUp.name, "⌥Space", "unless it was chosen since")
        XCTAssertEqual(try read(["cameUp": space, "done": ["key": 45, "mods": 0x1800, "name": "⌃⌥N"]]).cameUp.name, "⌥Space",
                       "or the new one is taken by the other shortcut")
        XCTAssertEqual(old.done.name, "⌃⌥Return")
        let keep: [String: Any] = ["key": 17, "mods": 0x1100, "name": "⌃⌘T"]
        XCTAssertEqual(try read(["cameUp": keep]).cameUp, Shortcut(key: 17, mods: 0x1100, name: "⌃⌘T"))
        for bad: [String: Any] in [["key": 0, "mods": 0, "name": "A"], ["key": 0, "mods": 0x200, "name": "⇧A"],
                                   ["key": 4000, "mods": 0x800, "name": "x"], ["key": 0, "mods": -1, "name": "x"]] {
            XCTAssertTrue(try read(["cameUp": bad]).cameUp.isOff, "a plain key would swallow typing")
        }
        var s = e.data.todo.set
        s.cameUp = .off
        e.setTaskSettings(s)
        XCTAssertTrue(try AppData.decode(e.data.encoded()).todo.set.cameUp.isOff, "off stays off")
    }

    func testAQuestionIsOnlyTheSameUntilItIsAnswered() {
        var e = engine(started: at(20, 0))
        XCTAssertNil(e.question)
        _ = e.tick(at(20, 10))
        let first = e.question
        XCTAssertNotNil(first)
        _ = e.tick(at(20, 12))
        XCTAssertEqual(e.question, first)
        e.addTime(at(20, 12))
        XCTAssertNil(e.question)
        _ = e.tick(at(20, 17))
        XCTAssertNotNil(e.question)
        XCTAssertNotEqual(e.question, first, "the same task, asked again")
        _ = e.tick(at(20, 30))
        let parked = e.question
        e.sleep(at(20, 31))
        e.wake(at(20, 40))
        XCTAssertEqual(e.question, parked)
    }

    func testSwapping() {
        var e = engine(4)
        let id = e.data.todo.list.map(\.id)
        XCTAssertTrue(e.swapTask(id[3], with: id[1]))
        XCTAssertEqual(e.data.todo.pick, [id[0], id[3], id[2]])
        XCTAssertEqual(e.later.map(\.name), ["B"])
        e.startSession(at(20, 0))
        XCTAssertFalse(e.swapTask(id[1], with: id[0]), "A has started")
        XCTAssertEqual(e.swappable.map(\.name), ["D", "C"])
        XCTAssertTrue(e.swapTask(id[1], with: id[2]))
        XCTAssertEqual(names(e), ["A", "D", "B"])
        e.parkTask(at(20, 1))
        XCTAssertFalse(e.swapTask(id[0], with: id[1]), "parked tasks had their turn")
    }

    func testDragging() {
        var e = engine(4)
        e.addTask("E")
        let id = e.data.todo.list.map(\.id)
        func order(_ x: Engine) -> String { (x.data.todo.pick + x.later.map(\.id)).map { i in x.data.todo.list.first { $0.id == i }!.name }.joined() }
        e.placeTask(id[0], inSession: true, at: 3)
        XCTAssertEqual(order(e), "BCADE")
        e.placeTask(id[0], inSession: true, at: 0)
        XCTAssertEqual(order(e), "ABCDE")
        e.placeTask(id[4], inSession: false, at: 0)
        XCTAssertEqual(order(e), "ABCED")
        XCTAssertNil(e.landing(id[3], inSession: true, at: 0), "full")
        e.placeTask(id[1], inSession: false, at: 1)
        XCTAssertEqual(e.later.map(\.name), ["E", "B", "D"])
        e.placeTask(id[3], inSession: true, at: 1)
        XCTAssertEqual(order(e), "ADCEB")

        e.startSession(at(20, 0))
        XCTAssertNil(e.landing(id[0], inSession: false, at: 0), "the current task stays")
        e.placeTask(id[2], inSession: true, at: 0)
        XCTAssertEqual(names(e), ["A", "C", "D"], "no further up than the current task")
        e.placeTask(id[3], inSession: false, at: 9)
        XCTAssertEqual(names(e), ["A", "C"])
        XCTAssertEqual(e.later.map(\.name), ["E", "B", "D"])
        e.placeTask(id[1], inSession: true, at: 1)
        XCTAssertEqual(names(e), ["A", "B", "C"])
    }

    func testRandomMovesKeepEveryTaskOnce() {
        var rng = Seeded(state: 3)
        for _ in 0..<300 {
            var e = engine(4)
            e.addTask("E"); e.addTask("F")
            if Bool.random(using: &rng) { e.startSession(at(20, 0)) }
            for _ in 0..<20 {
                let a = Int.random(in: 1...6, using: &rng), b = Int.random(in: 1...6, using: &rng)
                switch Int.random(in: 0...3, using: &rng) {
                case 0: e.swapTask(a, with: b)
                case 1: e.setPicked(a, Bool.random(using: &rng))
                default: e.placeTask(a, inSession: Bool.random(using: &rng), at: Int.random(in: -2...8, using: &rng))
                }
                let session = e.taskSessionLive ? e.data.todo.run!.sits.map(\.task) : e.data.todo.pick
                XCTAssertEqual((session + e.later.map(\.id)).sorted(), [1, 2, 3, 4, 5, 6])
                XCTAssertLessThanOrEqual(session.count, 3)
                if e.taskSessionLive { XCTAssertEqual(session.first, 1) }
            }
        }
    }

    func testInsightsCountAParkedTaskOnce() {
        var e = engine(0)
        e.addTask("Mail", minutes: 10)
        e.startSession(at(20, 0))
        e.park("Tea", at(20, 1))
        e.doNow("Call", minutes: 5, at(20, 2))
        e.finishTask(at(20, 6))
        e.resumeTask(at(20, 6))
        e.parkTask(at(20, 10))
        XCTAssertEqual(e.taskStats(7, now: at(21, 0)).map(\.name), ["Call"], "not finished yet")
        e.planNext(at(20, 11))
        e.setPicked(1, true)
        e.startSession(at(20, 20))
        _ = e.tick(at(20, 24))
        e.finishTask(at(20, 27))
        e.planNext(at(20, 28))
        e.addTask(" MAIL ", minutes: 20)
        e.startSession(at(20, 30))
        e.finishTask(at(20, 37))
        let s = e.taskStats(7, now: at(21, 0))
        XCTAssertEqual(s.map(\.name), ["MAIL", "Call"])
        XCTAssertEqual(s[0].times, 2)
        XCTAssertEqual(s[0].actual, (13 + 7) / 2 * 60, accuracy: 0.01)
        XCTAssertEqual(s[0].planned, 15 * 60, accuracy: 0.01)
        XCTAssertEqual(e.cameUp(7, now: at(21, 0)).parked, 1)
        XCTAssertEqual(e.cameUp(7, now: at(21, 0)).now, 1)
        XCTAssertTrue(e.taskStats(7, now: at(21, 0, day: 27)).isEmpty, "out of range")
        XCTAssertEqual(e.cameUp(7, now: at(21, 0, day: 27)).parked, 0)
    }

    func testImportEndsTheSession() throws {
        var e = engine(started: at(20, 0))
        _ = e.tick(at(20, 3))
        var other = engine(0)
        other.load(try AppData.decode(e.data.encoded()), now: at(21, 0))
        XCTAssertNil(other.data.todo.run)
        XCTAssertEqual(other.later.map(\.name), ["A", "B"])
        XCTAssertEqual(other.data.todo.log.map(\.sec), [180])
    }

    // MARK: Nothing lost, nothing twice

    /// Random actions at random moments. One copy ticks every few seconds and is saved and reloaded; the other only
    /// hears about the actions. Both must agree, and the day totals must equal the time recorded on tasks.
    func testRandomSessionsAddUp() throws {
        var rng = Seeded(state: 7)
        for round in 0..<150 {
            var often = engine(4), rarely = often, t = at(round % 4 == 0 ? 9 : 22, 0)
            let first = t
            if round % 2 == 0 { often.toggle(t); rarely.toggle(t) }
            for _ in 0..<40 {
                let next = t + Double(Int.random(in: 1...400, using: &rng))
                let action = Int.random(in: 0...13, using: &rng)
                while t + 3 < next {
                    t += 3
                    _ = often.tick(t)
                }
                t = next
                if action == 0 { often = Engine(data: try AppData.decode(often.data.encoded()), days: days) }
                // A gap between tasks ends differently when nobody ticks, so follow it closely in both.
                rarely = rarely.data.todo.run?.state == .between ? often : rarely
                for sparse in [false, true] {
                    var e = sparse ? rarely : often
                    switch action {
                    case 1: e.pauseTask(t)
                    case 2: e.resumeTask(t)
                    case 3: e.finishTask(t)
                    case 4: e.parkTask(t)
                    case 5: e.addTime(t)
                    case 6: _ = e.tick(t); e.stillOnIt(t)
                    case 7: _ = e.tick(t); e.endSession(t)
                    case 8: e.doNow("x", minutes: 3, t)
                    case 9: _ = e.tick(t); e.sleep(t)
                    case 10: e.startBreak(t)
                    case 11: _ = e.tick(t); e.planNext(t)
                    default:
                        _ = e.tick(t)
                        for i in e.later.prefix(3) { e.setPicked(i.id, true) }
                        e.startSession(t)
                    }
                    _ = e.tick(t)
                    if sparse { rarely = e } else { often = e }
                }
                let a = often.data, b = rarely.data
                XCTAssertEqual(a.todo.run?.state, b.todo.run?.state, "round \(round) action \(action)")
                let total = { (d: AppData) in d.days.values.reduce(0) { $0 + $1.f } }
                XCTAssertEqual(total(a), total(b), accuracy: 0.1, "round \(round) action \(action)")
                let onTasks = a.days.values.reduce(0) { $0 + ($1.k ?? 0) }
                let recorded = a.todo.log.reduce(0) { $0 + $1.sec }
                    + (a.todo.run?.sits.filter { $0.out == nil }.reduce(0) { $0 + $1.sec } ?? 0)
                XCTAssertEqual(onTasks, recorded, accuracy: 0.1, "round \(round) action \(action)")
                XCTAssertLessThanOrEqual(total(a), t.timeIntervalSince(first) + 0.1)
                for r in a.days.values { XCTAssertEqual(r.h.reduce(0, +), r.f, accuracy: 0.1) }
            }
        }
    }
}

private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
