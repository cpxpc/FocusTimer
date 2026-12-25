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
        e.toggle(at(9, 27, 40))
        XCTAssertNil(e.breakComing(at(9, 27, 45)), "paused")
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
        var late = e
        e.finishTask(at(9, 29))
        XCTAssertEqual(e.breakDue(at(9, 29))?.end, at(9, 30), "what is left of it")
        late.finishTask(at(9, 30))
        XCTAssertNil(late.breakDue(at(9, 30)), "it has passed")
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
}
