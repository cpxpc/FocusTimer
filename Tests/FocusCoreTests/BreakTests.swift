import Foundation
import XCTest
@testable import FocusCore

final class BreakTests: XCTestCase {
    // Thursday 2026-12-17, focus hours 09:00–12:30 and 14:00–18:30, 28 + 2.
    private let days = Days(timeZone: TimeZone(identifier: "Asia/Shanghai")!)
    private let today = "2026-12-17"

    private func at(_ h: Int, _ m: Int, _ s: Int = 0) -> Date {
        days.calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: h, minute: m, second: s))!
    }

    private func engine(_ start: Date? = nil, tasks: Int = 0) -> Engine {
        var e = Engine(data: AppData(since: today), days: days)
        for n in ["A", "B"].prefix(tasks) { e.addTask(n) }
        if let start { e.toggle(start) }
        return e
    }

    private func reopened(_ e: Engine, _ now: Date) throws -> Engine {
        var r = Engine(data: try AppData.decode(e.data.encoded()), days: days)
        r.reopen(now)
        return r
    }

    func testShowsForExactlyTheScheduledBreak() {
        let e = engine(at(9, 0))
        XCTAssertNil(e.breakDue(at(9, 27, 59)))
        XCTAssertEqual(e.breakDue(at(9, 28)), DateInterval(start: at(9, 28), end: at(9, 30)))
        XCTAssertNotNil(e.breakDue(at(9, 29, 59)))
        XCTAssertNil(e.breakDue(at(9, 30)))
        let s = e.breakStatus(e.breakDue(at(9, 29))!, at(9, 29))
        XCTAssertEqual([s.headline, s.title, s.detail], ["01:00", "Break", "until 09:30"])
        XCTAssertEqual(s.fraction, 0.5)
    }

    func testNothingWhenPausedOffHoursOrSwitchedOff() throws {
        XCTAssertNil(engine().breakDue(at(9, 29)), "paused")
        var e = engine(at(9, 0))
        XCTAssertNil(e.breakDue(at(13, 0)), "off hours")
        e.setFullBreaks(false)
        XCTAssertNil(e.breakDue(at(9, 29)))
        XCTAssertNil(e.breakComing(at(9, 27, 45)))
        XCTAssertFalse(try reopened(e, at(9, 29)).fullBreaks, "the switch is saved")
        e.load(AppData(since: today), now: at(9, 29))
        XCTAssertFalse(e.fullBreaks, "a file without the setting leaves it alone")
    }

    func testBorrowedTimeIsNotABreakButEndsInOne() {
        var e = engine(at(9, 0))
        XCTAssertTrue(e.lend(minutes: 18, at(9, 10)))
        XCTAssertNil(e.breakDue(at(9, 20)))
        XCTAssertEqual(e.breakComing(at(9, 27, 40)), at(9, 28))
        _ = e.tick(at(9, 28))
        XCTAssertNotNil(e.breakDue(at(9, 28)))
    }

    func testNoticeComesThirtySecondsBeforeAScheduledBreakOnly() {
        var e = engine(at(9, 0))
        XCTAssertNil(e.breakComing(at(9, 27, 29)))
        XCTAssertEqual(e.breakComing(at(9, 27, 30)), at(9, 28))
        XCTAssertNil(e.breakComing(at(9, 28)))
        XCTAssertNil(e.breakComing(at(12, 29, 45)), "already in the last break")
        e.toggle(at(9, 5))
        XCTAssertNil(e.breakComing(at(9, 27, 45)), "paused early in the round")
        // 25 minutes and no break: one round runs into the next.
        var d = AppData(since: today)
        d.profs[0].brk = 0
        e = Engine(data: d, days: days)
        e.toggle(at(9, 0))
        XCTAssertNil(e.breakComing(at(9, 27, 45)))
        XCTAssertNil(e.breakDue(at(9, 28, 30)))
    }

    func testAScheduledBreakWaitsForTheTaskSession() {
        var e = engine(at(9, 0), tasks: 1)
        XCTAssertTrue(e.startSession(at(9, 20)))
        XCTAssertNil(e.breakComing(at(9, 27, 45)))
        XCTAssertNil(e.breakDue(at(9, 28, 30)))
        var paused = e
        paused.pauseTask(at(9, 28))
        XCTAssertNil(paused.breakDue(at(9, 28, 30)), "a paused session is still a session")
        _ = e.tick(at(9, 29))
        e.finishTask(at(9, 29))
        XCTAssertEqual(e.breakDue(at(9, 29)), DateInterval(start: at(9, 29), end: at(9, 31)), "all of it, after the last task too")
        XCTAssertEqual(e.tick(at(9, 31)), [Alert(tune: .focus, message: "Break's over.")])
        XCTAssertNil(e.breakDue(at(9, 31)))
        XCTAssertNotNil(e.breakDue(at(9, 58)), "the next one is on time")
    }

    /// A and B of 10 minutes, with A started at 09:20 and the scheduled break at 09:28.
    private func session() -> Engine {
        var e = engine(at(9, 0), tasks: 2)
        XCTAssertTrue(e.startSession(at(9, 20)))
        return e
    }

    private func focused(_ e: Engine) -> Double { e.data.days[today]?.f ?? 0 }

    func testADueBreakComesBetweenTasksAndTheSessionGoesOn() {
        for park in [false, true] {
            var e = session()
            _ = e.tick(at(9, 29))
            if park { e.parkTask(at(9, 29)) } else { e.finishTask(at(9, 29)) }
            XCTAssertEqual(e.breakDue(at(9, 29)), DateInterval(start: at(9, 29), end: at(9, 31)))
            let s = e.taskStatus(at(9, 30))
            XCTAssertEqual([s.headline, s.title, s.task], ["01:00", "Break until 09:31", "B"])
            XCTAssertTrue(s.resting && e.taskSessionLive && e.taskTicking)
            XCTAssertEqual(e.tick(at(9, 30)), [])
            XCTAssertEqual(e.tick(at(9, 31)), [Alert(tune: .focus, message: "Break's over. Next: B")])
            XCTAssertNil(e.breakDue(at(9, 31)))
            XCTAssertEqual(e.taskStatus(at(9, 31)).title, "Next in 8")
            XCTAssertEqual(e.tick(at(9, 31, 8)), [Alert(tune: .focus, message: "Now: B")])
            XCTAssertEqual(focused(e), 29 * 60, accuracy: 0.01, "neither the break nor the gap counts")
            XCTAssertEqual(e.taskStatus(at(9, 31, 8)).headline, "10:00")
            e.finishTask(at(9, 35))
            XCTAssertNil(e.breakDue(at(9, 35)), "it has been taken")
            XCTAssertEqual(e.taskStatus(at(9, 35)).state, .over)
        }
    }

    func testNoBreakBetweenTasksUnlessOneIsDue() {
        var e = session()
        e.finishTask(at(9, 27))
        XCTAssertNil(e.breakDue(at(9, 27)))
        XCTAssertEqual(e.taskStatus(at(9, 27)).title, "Next in 8")
        e = engine(tasks: 2)
        XCTAssertTrue(e.startSession(at(9, 20)))
        e.finishTask(at(9, 29))
        XCTAssertNil(e.breakDue(at(9, 29)), "the clock is off")
    }

    func testABreakThatComesDueInTheGapIsTakenThere() {
        var e = session()
        _ = e.tick(at(9, 27, 55))
        e.finishTask(at(9, 27, 55))
        XCTAssertEqual(e.tick(at(9, 28, 1)), [])
        XCTAssertEqual(e.tick(at(9, 28, 3)), [Alert(tune: .rest, message: "Break until 09:30")])
        XCTAssertEqual(e.breakDue(at(9, 28, 3))?.end, at(9, 30, 3))
        XCTAssertEqual(e.tick(at(9, 30, 3)), [Alert(tune: .focus, message: "Break's over. Next: B")])
        XCTAssertEqual(e.tick(at(9, 30, 11)), [Alert(tune: .focus, message: "Now: B")])
        // A break that ends seconds before the next one runs on into it.
        e = session()
        for _ in 0..<12 { e.addTime(at(9, 21)) }
        e.finishTask(at(9, 55, 55))
        XCTAssertEqual(e.breakDue(at(9, 55, 55))?.end, at(10, 0))
    }

    func testOneBreakHoweverManyWereMissed() {
        var e = session()
        for _ in 0..<12 { e.addTime(at(9, 21)) }
        e.finishTask(at(10, 10))
        XCTAssertEqual(e.breakDue(at(10, 10))?.end, at(10, 12))
        _ = e.tick(at(10, 12))
        _ = e.tick(at(10, 12, 8))
        e.finishTask(at(10, 15))
        XCTAssertNil(e.breakDue(at(10, 15)))
    }

    func testABreakThatMeetsTheNextOneCoversBoth() {
        var e = session()
        for _ in 0..<12 { e.addTime(at(9, 21)) }
        e.finishTask(at(9, 57))
        XCTAssertEqual(e.breakDue(at(9, 57))?.end, at(10, 0))
        _ = e.tick(at(10, 0))
        _ = e.tick(at(10, 0, 8))
        e.finishTask(at(10, 5))
        XCTAssertNil(e.breakDue(at(10, 5)))
    }

    func testTheBreakWaitsForAnAnswer() {
        var e = session()
        _ = e.tick(at(9, 31))
        XCTAssertNil(e.breakDue(at(9, 31)), "time is up, but the task hasn't ended")
        _ = e.tick(at(9, 36))
        XCTAssertEqual(e.taskStatus(at(9, 36)).state, .noAnswer)
        XCTAssertNil(e.breakDue(at(9, 36)), "it would hide the question")
        var on = e
        on.stillOnIt(at(9, 37))
        XCTAssertNil(on.breakDue(at(9, 37)))
        XCTAssertEqual(focused(on), 37 * 60, accuracy: 0.01)
        e.parkTask(at(9, 37))
        XCTAssertEqual(e.breakDue(at(9, 37))?.end, at(9, 39))
    }

    func testALongEnoughPauseIsTheBreak() {
        for (minutes, due) in [(1, true), (2, false)] {
            var e = session()
            e.pauseTask(at(9, 28, 30))
            e.resumeTask(at(9, 28 + minutes, 30))
            e.finishTask(at(9, 33))
            XCTAssertEqual(e.breakDue(at(9, 33)) != nil, due)
            e = session()
            e.pauseTask(at(9, 28, 30))
            e.finishTask(at(9, 28 + minutes, 30))
            XCTAssertEqual(e.breakDue(at(9, 28 + minutes, 30)) != nil, due)
        }
    }

    func testDoingSomethingNowDoesNotStartTheBreak() {
        var e = session()
        XCTAssertTrue(e.doNow("Call", minutes: 5, at(9, 29)))
        XCTAssertNil(e.breakDue(at(9, 29)))
        e.finishTask(at(9, 31))
        XCTAssertEqual(e.breakDue(at(9, 31))?.end, at(9, 33))
        XCTAssertEqual(e.taskStatus(at(9, 31)).task, "A")
    }

    func testEndingTheSessionGivesTheBreakThatIsDue() {
        var e = session()
        e.endSession(at(9, 29))
        XCTAssertEqual(e.breakDue(at(9, 29))?.end, at(9, 31))
        e.leaveBreak(at(9, 29, 10))
        e.planNext(at(9, 29, 20))
        XCTAssertNil(e.breakDue(at(9, 29, 20)), "the scheduled one it overlaps was left with it")
        XCTAssertNotNil(e.breakDue(at(9, 58)))
    }

    func testLeavingABreakBetweenTasksKeepsTheSession() {
        var e = session()
        e.finishTask(at(9, 29))
        e.leaveBreak(at(9, 29, 5))
        XCTAssertNil(e.breakDue(at(9, 29, 6)))
        XCTAssertTrue(e.taskStatus(at(9, 29, 6)).resting)
        e.resumeTask(at(9, 30))
        XCTAssertEqual(e.taskStatus(at(9, 30)).title, "Focus until 09:40")
        e.finishTask(at(9, 35))
        XCTAssertNil(e.breakDue(at(9, 35)))
    }

    func testTheSwitchOnlyUncoversTheScreen() {
        var e = session()
        e.setFullBreaks(false)
        e.finishTask(at(9, 29))
        XCTAssertNil(e.breakDue(at(9, 29)))
        XCTAssertEqual(e.taskStatus(at(9, 29)).title, "Break until 09:31")
    }

    func testSleepAndRelaunchInABreakBetweenTasks() throws {
        var e = session()
        e.finishTask(at(9, 29))
        _ = e.tick(at(9, 29, 10))
        for asleep in [true, false] {
            func back(_ t: Date) throws -> Engine {
                var r = asleep ? e : try reopened(e, t)
                if asleep {
                    r.sleep(at(9, 29, 10))
                    r.wake(t)
                }
                _ = r.tick(t)
                return r
            }
            XCTAssertEqual(try back(at(9, 30)).breakDue(at(9, 30))?.end, at(9, 31))
            let late = try back(at(9, 50))
            XCTAssertNil(late.breakDue(at(9, 50)))
            XCTAssertEqual(late.taskStatus(at(9, 50)).state, .paused, "nothing starts with nobody there")
        }
    }

    func testTheBreakAfterASession() {
        var e = engine(tasks: 1)
        XCTAssertTrue(e.startSession(at(20, 0)))
        e.finishTask(at(20, 4))
        XCTAssertNil(e.breakDue(at(20, 4)), "only once it is started")
        e.startBreak(at(20, 5))
        XCTAssertEqual(e.breakDue(at(20, 5)), DateInterval(start: at(20, 5), end: at(20, 10)))
        XCTAssertNil(e.breakComing(at(20, 9, 45)))
        _ = e.tick(at(20, 10))
        XCTAssertNil(e.breakDue(at(20, 10)))
    }

    func testABreakThatRunsIntoAScheduledOneIsOneBreak() {
        var e = engine(at(9, 0), tasks: 1)
        XCTAssertTrue(e.startSession(at(9, 10)))
        e.finishTask(at(9, 24))
        e.startBreak(at(9, 24))
        XCTAssertEqual(e.breakDue(at(9, 24))?.end, at(9, 30))
        XCTAssertEqual(e.tick(at(9, 29)), [], "not announced as over halfway")
        XCTAssertEqual(e.tick(at(9, 30)), [Alert(tune: .focus, message: "Break's over.")])
        XCTAssertNil(e.breakDue(at(9, 30)))
    }

    func testOnlyTheForceQuitWindowLowersACover() {
        func layer(_ l: [Int]) -> Int? { Engine.forceQuitLayer(l, cover: 1000) }
        XCTAssertNil(layer([]))
        XCTAssertNil(layer([0]), "loginwindow's own window among the normal ones")
        XCTAssertNil(layer([-2_147_483_625]), "its window at the wallpaper, seen on a real Mac")
        XCTAssertNil(layer([-2_147_483_628, -1, 0, 3]))
        XCTAssertNil(layer([1000, 2_147_483_628]), "the lock screen is above")
        XCTAssertEqual(layer([996]), 996)
        XCTAssertEqual(layer([0, 996, 996]), 996, "both at once")
        XCTAssertEqual(layer([8]), 8)
    }

    func testAMinuteOfFocusAndAMinuteOfBreak() {
        var e = engine()
        e.saveProfile(Profile(id: e.newProfileID, name: "Short", focus: 1, brk: 1, sess: [Session("09:00", "12:00")]), at(8, 50))
        e.toggle(at(9, 0))
        XCTAssertEqual(e.breakComing(at(9, 0, 30)), at(9, 1))
        XCTAssertEqual(e.breakDue(at(9, 1)), DateInterval(start: at(9, 1), end: at(9, 2)))
        XCTAssertNil(e.breakDue(at(9, 2)))
        XCTAssertNotNil(e.breakDue(at(9, 3)))
    }

    func testLeavingIsForOneBreakOnly() {
        var e = engine(at(9, 0))
        e.leaveBreak(at(9, 20))
        XCTAssertNotNil(e.breakDue(at(9, 28)), "nothing to leave yet")
        e.leaveBreak(at(9, 28, 5))
        XCTAssertNil(e.breakDue(at(9, 28, 6)))
        XCTAssertEqual(e.status(at(9, 28, 6)).mode, .rest, "still a break, and earns nothing")
        XCTAssertNotNil(e.breakDue(at(9, 58)))
    }

    func testSleepAndRelaunchLeaveOnlyTheRest() throws {
        for asleep in [true, false] {
            for clock in [true, false] {
                var e = engine(clock ? at(9, 0) : nil, tasks: 1)
                if !clock {
                    XCTAssertTrue(e.startSession(at(9, 20)))
                    e.finishTask(at(9, 25))
                    e.startBreak(at(9, 25))
                }
                _ = e.tick(at(9, 27))
                func back(_ t: Date) throws -> Engine {
                    var r = asleep ? e : try reopened(e, t)
                    if asleep {
                        r.sleep(at(9, 27))
                        r.wake(t)
                    }
                    _ = r.tick(t)
                    return r
                }
                let during = try back(at(9, 29)).breakDue(at(9, 29))
                XCTAssertEqual(during?.end, at(9, 30))
                XCTAssertNil(try back(at(9, 31)).breakDue(at(9, 31)))
            }
        }
    }

    // MARK: While paused

    /// Runs the clock from 09:00, pausing or resuming at each moment.
    private func clock(_ toggles: Date...) -> Engine {
        var e = engine(at(9, 0))
        _ = e.tick(at(9, 0, 1))
        for t in toggles { e.toggle(t); _ = e.tick(t) }
        return e
    }

    func testPausingJustBeforeABreakDoesNotAvoidIt() {
        var e = clock(at(9, 27))
        XCTAssertEqual(e.status(at(9, 27)).title, "Break still at 09:28")
        XCTAssertTrue(e.breakOwed(at(9, 27)))
        XCTAssertEqual(e.breakComing(at(9, 27, 30)), at(9, 28))
        XCTAssertNil(e.breakDue(at(9, 27, 59)))
        XCTAssertEqual(e.tick(at(9, 28)), [Alert(tune: .rest, message: "Break until 09:30")])
        XCTAssertEqual(e.breakDue(at(9, 28)), DateInterval(start: at(9, 28), end: at(9, 30)))
        XCTAssertEqual(e.tick(at(9, 29)), [])
        XCTAssertEqual(e.tick(at(9, 30)), [Alert(tune: .focus, message: "Break's over. The clock is still paused.")])
        XCTAssertNil(e.breakDue(at(9, 30)))
        XCTAssertEqual(e.status(at(9, 30)).mode, .paused)
        XCTAssertFalse(e.breakOwed(at(9, 30)))
        _ = e.tick(at(9, 59))
        XCTAssertNil(e.breakDue(at(9, 59)), "nothing was worked in the next round")
        XCTAssertEqual(focused(e), 27 * 60, accuracy: 0.01)
    }

    func testHalfTheRoundDecides() {
        for (minute, comes) in [(5, false), (13, false), (14, true), (20, true)] {
            let e = clock(at(9, minute))
            XCTAssertEqual(e.breakDue(at(9, 28)) != nil, comes, "paused at 09:\(minute)")
            XCTAssertEqual(e.breakComing(at(9, 27, 45)) != nil, comes)
            XCTAssertEqual(e.breakOwed(at(9, minute)), comes)
        }
        XCTAssertNil(engine().breakDue(at(9, 28)), "paused all day")
        XCTAssertNil(clock(at(9, 20)).breakDue(at(9, 58)), "only the break of that round")
    }

    func testShortPausesAddUp() {
        // Worked 09:00–09:05, 09:10–09:15 and 09:20–09:24, or two minutes less.
        XCTAssertNotNil(clock(at(9, 5), at(9, 10), at(9, 15), at(9, 20), at(9, 24)).breakDue(at(9, 28)))
        XCTAssertNil(clock(at(9, 5), at(9, 10), at(9, 15), at(9, 20), at(9, 22)).breakDue(at(9, 28)))
    }

    func testPausingOrResumingDuringABreakKeepsIt() {
        var e = clock(at(9, 28, 30))
        XCTAssertEqual(e.breakDue(at(9, 29))?.end, at(9, 30))
        XCTAssertEqual(e.tick(at(9, 29)), [], "not announced again")
        XCTAssertEqual(e.tick(at(9, 30)), [Alert(tune: .focus, message: "Break's over. The clock is still paused.")])
        e = clock(at(9, 27))
        _ = e.tick(at(9, 28))
        e.toggle(at(9, 29))
        XCTAssertEqual(e.breakDue(at(9, 29))?.end, at(9, 30))
        XCTAssertEqual(e.tick(at(9, 30)), [Alert(tune: .focus, message: "Focus · round 2 of 7")])
        _ = e.tick(at(9, 35))
        XCTAssertEqual(focused(e), 32 * 60, accuracy: 0.01)
        // Started late in the round, so the clock was on when the break began, and paused in it.
        e = engine(at(9, 25))
        e.toggle(at(9, 28, 30))
        XCTAssertNotNil(e.breakDue(at(9, 29)))
    }

    func testEscAndTheSwitchStillWorkWhilePaused() {
        var e = clock(at(9, 27))
        _ = e.tick(at(9, 28))
        e.leaveBreak(at(9, 28, 10))
        XCTAssertNil(e.breakDue(at(9, 28, 11)))
        XCTAssertEqual(e.tick(at(9, 28, 11)), [])
        XCTAssertEqual(e.tick(at(9, 30)), [])
        e = clock(at(9, 27))
        e.setFullBreaks(false)
        XCTAssertNil(e.breakDue(at(9, 28)))
        XCTAssertFalse(e.breakOwed(at(9, 27)))
        XCTAssertEqual(e.tick(at(9, 28)), [])
    }

    func testSleepAndRelaunchWhilePaused() throws {
        for asleep in [true, false] {
            func back(_ t: Date) throws -> Engine {
                var e = clock(at(9, 27))
                e = asleep ? e : try reopened(e, t)
                if asleep {
                    e.sleep(at(9, 27, 10))
                    e.wake(t)
                }
                _ = e.tick(t)
                return e
            }
            XCTAssertEqual(try back(at(9, 29)).breakDue(at(9, 29))?.end, at(9, 30))
            XCTAssertNil(try back(at(9, 31)).breakDue(at(9, 31)))
            XCTAssertNil(try back(at(9, 58)).breakDue(at(9, 58)))
        }
    }

    func testAPausedClockOwesTheBreakToATaskSessionToo() {
        // The session began after the pause, and before the break.
        var e = engine(at(9, 0), tasks: 2)
        e.toggle(at(9, 26))
        XCTAssertTrue(e.startSession(at(9, 27)))
        e.finishTask(at(9, 32))
        XCTAssertEqual(e.breakDue(at(9, 32))?.end, at(9, 34))
        // Work in a session counts towards the round when the clock was on.
        e = engine(at(9, 0), tasks: 1)
        XCTAssertTrue(e.startSession(at(9, 1)))
        for _ in 0..<3 { e.addTime(at(9, 2)) }
        e.finishTask(at(9, 20))
        e.toggle(at(9, 21))
        XCTAssertNotNil(e.breakDue(at(9, 28)))
        // With the clock off all along, tasks owe nothing.
        e = engine(tasks: 1)
        XCTAssertTrue(e.startSession(at(9, 1)))
        for _ in 0..<3 { e.addTime(at(9, 2)) }
        e.finishTask(at(9, 25))
        XCTAssertNil(e.breakDue(at(9, 28)))
    }
}
