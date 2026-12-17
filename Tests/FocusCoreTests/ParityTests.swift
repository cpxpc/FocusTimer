import Foundation
import JavaScriptCore
import XCTest
@testable import FocusCore

/// Runs the original page's own JavaScript next to the Swift port and compares the two.
final class ParityTests: XCTestCase {
    private let days = Days()

    private func page() throws -> JSContext {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Focus timer.html")
        guard let html = try? String(contentsOf: url, encoding: .utf8) else {
            throw XCTSkip("The original page is not in the project folder")
        }
        let from = try XCTUnwrap(html.range(of: "const pad=")), to = try XCTUnwrap(html.range(of: "/* ---------- sound"))
        let js = JSContext()!
        js.exceptionHandler = { _, e in XCTFail("JS: \(e?.toString() ?? "")") }
        js.evaluateScript("var localStorage={getItem:()=>null,setItem(){}},matchMedia=()=>({matches:true});")
        js.evaluateScript(String(html[from.lowerBound..<to.lowerBound]))
        return js
    }

    private func local(_ s: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.date(from: s)!
    }

    private let profiles = [
        Profile(id: 1, name: "default"),
        Profile(id: 1, name: "no break", focus: 25, brk: 0, sess: [Session("08:15", "09:50", rep: .daily)]),
        Profile(id: 1, name: "overnight", focus: 50, brk: 10, sess: [Session("22:00", "02:30", rep: .weekly, dow: [5, 0, 2])]),
        Profile(id: 1, name: "mixed", focus: 45, brk: 7, sess: [
            Session("10:00", "12:00", rep: .monthly, dom: "1,15-20/2"),
            Session("09:00", "10:00", rep: .cron, cron: "*/40 9-17/4 13 * mon", dur: 35),
            Session("11:30", "13:00", rep: .daily)]),
    ]

    private func load(_ p: Profile, into js: JSContext, extra: String = "") throws {
        let json = String(decoding: try JSONEncoder().encode(p), as: UTF8.self)
        js.evaluateScript("D.profs=[\(json)];D.pid=1;D.days={};D.debt=0;D.lend=null;D.repay=null;SV++;\(extra)")
    }

    func testPhasesAndPlansMatchThePage() throws {
        let js = try page()
        for p in profiles {
            try load(p, into: js)
            let schedule = Schedule(p, days: days)
            var t = local("2026-12-10 00:00:07")
            for _ in 0..<3000 {
                let ms = t.timeIntervalSince1970 * 1000
                let a = js.evaluateScript("(()=>{const p=phaseAt(\(ms));return [p.k,p.s,p.e,p.round||0,p.rounds||0].join()})()")!.toString()!
                let b = schedule.phase(at: t)
                let k = b.kind == .focus ? "f" : b.kind == .rest ? "b" : "o"
                let mine = "\(k),\(Int(b.start.timeIntervalSince1970 * 1000)),\(Int(b.end.timeIntervalSince1970 * 1000)),\(b.round),\(b.rounds)"
                XCTAssertEqual(mine, a, "\(p.name) at \(t)")
                t += 613
            }
            for d in 0..<40 {
                let day = days.add(d, to: local("2026-12-01 00:00:00"))
                XCTAssertEqual(schedule.planned(on: day), js.evaluateScript("planned('\(days.key(day))')")!.toDouble(), accuracy: 0.01)
            }
        }
    }

    func testAccountingMatchesThePage() throws {
        let js = try page()
        let from = local("2026-12-14 08:00:00"), to = local("2026-12-19 03:21:09")
        for p in profiles {
            let at = Schedule(p, days: days).nextStart(after: from)! + 300
            let span = Span(s: at, e: at + 600)
            let ms = { (d: Date) in d.timeIntervalSince1970 * 1000 }
            try load(p, into: js, extra: "D.on=true;D.lend={s:\(ms(span.s)),e:\(ms(span.e))};acct(\(ms(from)),\(ms(to)));")

            var d = AppData(since: "2026-12-14")
            d.profs = [p]
            d.on = true
            d.last = from
            d.lend = span
            var engine = Engine(data: d, days: days)
            _ = engine.tick(to)

            XCTAssertEqual(engine.data.debt, js.evaluateScript("D.debt")!.toDouble(), accuracy: 0.01)
            let json = js.evaluateScript("JSON.stringify(D.days)")!.toString()!
            let theirs = try JSONDecoder().decode([String: DayRecord].self, from: Data(json.utf8))
            XCTAssertEqual(Set(theirs.keys), Set(engine.data.days.keys))
            for (k, r) in theirs {
                let mine = engine.data.days[k]!
                XCTAssertEqual(mine.f, r.f, accuracy: 0.01)
                XCTAssertEqual(mine.l, r.l, accuracy: 0.01)
                XCTAssertEqual(mine.s!, r.s!, accuracy: 0.01)
                for h in 0..<24 { XCTAssertEqual(mine.h[h], r.h[h], accuracy: 0.01) }
            }
        }
    }

    func testCronParsingMatchesThePage() throws {
        let js = try page()
        for s in ["* * * * *", "0 9 * * 1-5", "5/10 * * * *", "0 9 * * 7", "@daily", "0 9 * jan-mar MON,fri", "60 * * * *",
                  "0 9 * *", "0 9 0 * *", "1-5-7 * * * *", "*/0 * * * *", "0 9 * * ", ", * * * *", "0 17-9 * * *", "-1 * * * *"] {
            XCTAssertEqual(Cron(s) != nil, js.evaluateScript("parseCron('\(s)')!==null")!.toBool(), s)
        }
    }

    func testPageDataImportsAndExportReturnsToThePage() throws {
        let js = try page()
        js.evaluateScript("D.on=true;D.last=0;D.debt=90;D.days['2026-12-16']=blankRec();")
        var d = try AppData.decode(Data(js.evaluateScript("JSON.stringify(D)")!.toString()!.utf8))
        XCTAssertNil(d.last)
        XCTAssertEqual(d.debt, 90)
        d.last = local("2026-12-17 09:00:00")
        XCTAssertEqual(try AppData.decode(d.encoded()), d)
        js.evaluateScript("D=\(String(decoding: try d.encoded(), as: UTF8.self));SV++;")
        XCTAssertEqual(js.evaluateScript("D.last")!.toDouble(), d.last!.timeIntervalSince1970 * 1000)
        XCTAssertEqual(js.evaluateScript("prof().name")!.toString(), "dworkmode")
    }

    func testPageTurnsUntrustedProfileIDsIntoUniqueNumbers() throws {
        let js = try page()
        js.evaluateScript(#"var d={profs:[{id:'1"><img src=x onerror=alert(1)>'},{id:'2'},{id:2},{id:null},{id:7}]};fixIds(d);"#)
        XCTAssertEqual(js.evaluateScript("JSON.stringify(d.profs.map(p=>p.id))")!.toString(), "[8,2,9,10,7]")
    }
}
