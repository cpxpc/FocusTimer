import Foundation
import XCTest
@testable import FocusCore

final class EngineTests: XCTestCase {
    // Thursday 2026-12-17, 09:00–12:30 and 14:00–18:30, 28 + 2.
    private let days = Days(timeZone: TimeZone(identifier: "Asia/Shanghai")!)

    private func at(_ h: Int, _ m: Int, _ s: Int = 0) -> Date {
        days.calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: h, minute: m, second: s))!
    }

    private func engine() -> Engine { Engine(data: AppData(since: "2026-12-17"), days: days) }

    func testFocusThenBreakThenOff() {
        var e = engine()
        e.toggle(at(9, 0))
        XCTAssertEqual(e.status(at(9, 0)).remaining, 28 * 60)
        XCTAssertEqual(e.status(at(9, 0)).headline, "28:00")
        XCTAssertEqual(e.tick(at(9, 10)), [])
        XCTAssertEqual(e.tick(at(9, 28)), [Alert(tune: .rest, message: "Break until 09:30")])
        XCTAssertEqual(e.tick(at(9, 30)), [Alert(tune: .focus, message: "Focus · round 2 of 7")])
        XCTAssertEqual(e.tick(at(12, 30)), [Alert(tune: .done, message: "Focus hours over. Next 14:00.")])
        XCTAssertEqual(e.status(at(12, 30)).mode, .off)
        XCTAssertEqual(e.data.days["2026-12-17"]!.f, 7 * 28 * 60, accuracy: 0.01)
    }

    func testLendCostsMoreAndIsPaidBack() {
        var e = engine()
        XCTAssertFalse(e.lend(minutes: 5, at(9, 0)), "paused")
        e.toggle(at(9, 0))
        XCTAssertTrue(e.lend(minutes: 10, at(9, 5)))
        XCTAssertEqual(e.status(at(9, 6)).mode, .borrowed)
        XCTAssertEqual(e.tick(at(9, 15)), [Alert(tune: .focus, message: "Back to focus.")])
        XCTAssertEqual(e.data.debt, 900, accuracy: 0.01)
        XCTAssertFalse(e.repay(at(9, 16)), "still in focus hours")
        _ = e.tick(at(12, 40))
        XCTAssertTrue(e.repay(at(12, 40)))
        XCTAssertEqual(e.tick(at(12, 55)), [Alert(tune: .done, message: "Time debt paid back.")])
        XCTAssertEqual(e.data.debt, 0)
        XCTAssertEqual(e.data.days["2026-12-17"]!.r, 900, accuracy: 0.01)
    }

    func testLendStopsAtTheEndOfTheRound() {
        var e = engine()
        e.toggle(at(9, 0))
        XCTAssertTrue(e.lend(minutes: 60, at(9, 20)))
        XCTAssertEqual(e.data.lend!.e, at(9, 28))
    }

    func testStatusShowsOneThing() {
        var e = engine()
        XCTAssertEqual(e.status(at(9, 5)).headline, "Ready")
        e.toggle(at(9, 5))
        _ = e.tick(at(9, 6))
        e.toggle(at(9, 6))
        XCTAssertEqual(e.status(at(9, 7)), e.status(at(9, 8)), "nothing moves while paused")
        XCTAssertEqual(e.status(at(9, 7)).title, "Focus hours until 12:30")
        e.toggle(at(9, 8))
        XCTAssertEqual(e.status(at(13, 0)).headline, "14:00")
        XCTAssertEqual(e.status(at(13, 0)).detail, "")
        XCTAssertEqual(e.status(at(19, 0)).headline, "09:00")
        XCTAssertEqual(e.status(at(19, 0)).detail, "tomorrow")
        XCTAssertNil(e.status(at(9, 10)).debt)
        e.lend(minutes: 10, at(9, 10))
        _ = e.tick(at(9, 20))
        XCTAssertEqual(e.status(at(9, 20)).debt, "15 min to pay back after 12:30")
        XCTAssertEqual(e.status(at(13, 0)).debt, "15 min to pay back")
    }

    func testProfileCanBeSwitchedWhileRunning() {
        var e = engine()
        e.toggle(at(9, 0))
        e.saveProfile(Profile(id: 2, name: "deep", focus: 50, brk: 10), at(9, 10))
        e.useProfile(2, at(9, 10))
        XCTAssertEqual(e.data.days["2026-12-17"]!.f, 600, accuracy: 0.01)
        XCTAssertEqual(e.status(at(9, 10)).headline, "40:00")
        e.lend(minutes: 5, at(9, 10))
        e.useProfile(1, at(9, 11))
        XCTAssertEqual(e.data.pid, 2, "a borrow is tied to its schedule")
    }

    func testPausedTimeIsNotCounted() {
        var e = engine()
        e.toggle(at(9, 0))
        e.toggle(at(9, 5))
        _ = e.tick(at(9, 20))
        e.toggle(at(9, 20))
        _ = e.tick(at(9, 21))
        XCTAssertEqual(e.data.days["2026-12-17"]!.f, 360, accuracy: 0.01)
    }

    func testProfilesCanBeAddedEditedAndDeleted() {
        var e = engine()
        e.saveProfile(Profile(id: e.newProfileID, name: "deep", focus: 50, brk: 10, sess: [Session("09:00", "12:00")]), at(9, 0))
        XCTAssertEqual(e.profile.name, "deep", "a new profile becomes active while paused")
        e.toggle(at(9, 0))
        e.saveProfile(Profile(id: e.newProfileID, name: "other"), at(9, 10))
        XCTAssertEqual(e.profile.name, "deep", "but not while running")
        XCTAssertFalse(e.canDelete(e.profile.id))

        var p = e.profile
        p.focus = 20
        e.saveProfile(p, at(9, 10))
        XCTAssertEqual(e.data.days["2026-12-17"]!.f, 600, accuracy: 0.01, "time before the edit is kept")
        XCTAssertEqual(e.tick(at(9, 11)), [], "editing is not a phase change")
        XCTAssertEqual(e.status(at(9, 11)).remaining, 9 * 60)

        e.lend(minutes: 2, at(9, 11))
        p.focus = 5
        e.saveProfile(p, at(9, 12))
        XCTAssertEqual(e.profile.focus, 20, "no edits to the active profile during a lend")

        e.toggle(at(9, 12))
        e.deleteProfile(p.id, at(9, 12))
        XCTAssertEqual(e.data.profs.map(\.name), ["Workday", "other"])
        XCTAssertEqual(e.profile.name, "Workday")
        e.deleteProfile(1, at(9, 12))
        e.deleteProfile(e.profile.id, at(9, 12))
        XCTAssertEqual(e.data.profs.count, 1, "the last profile stays")
    }

    func testInvalidProfilesAreNotSaved() {
        var e = engine()
        for p in [Profile(id: 9, name: " "), Profile(id: 9, name: "x", sess: []), Profile(id: 9, name: "x", focus: 0),
                  Profile(id: 9, name: "x", sess: [Session("09:00", "10:00", rep: .cron, cron: "nope")])] {
            XCTAssertNotNil(p.problem)
            e.saveProfile(p, at(9, 0))
        }
        XCTAssertEqual(e.data.profs.count, 1)
    }

    func testBadTimesAreReportedNotCrashed() {
        for s in [Session("9am", "10:00"), Session("09:00", "25:00"), Session("09:00", "10:00", rep: .weekly, dow: [9])] {
            XCTAssertFalse(s.summary.valid)
            XCTAssertNil(Schedule(Profile(id: 1, name: "x", sess: [s]), days: days).nextStart(after: at(9, 0)))
        }
    }
}
