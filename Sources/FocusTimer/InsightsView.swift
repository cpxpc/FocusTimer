import Charts
import FocusCore
import SwiftUI

/// Says what the numbers mean first, then shows them.
struct InsightsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let _ = model.statsVersion
        let now = Date(), days = model.engine.series(model.range, now: now)
        let e = model.engine, todo = e.data.todo, stats = e.taskStats(model.range, now: now), ups = e.cameUp(model.range, now: now)
        let usesTasks = todo.mode == .tasks || !todo.list.isEmpty || !todo.log.isEmpty
        let focused = days.reduce(0) { $0 + $1.focus }, planned = days.reduce(0) { $0 + $1.planned }
        VStack(alignment: .leading, spacing: 44) {
            VStack(alignment: .leading, spacing: 12) {
                Text(focused > 0 ? Format.duration(focused) : "Nothing yet")
                    .font(.system(size: 56, weight: .thin)).foregroundStyle(Color.ink)
                Text(focused > 0 ? story(days, focused, planned, streak: model.engine.streak(now: now))
                     : "Your focus time will appear here, and how long your tasks take.")
                    .font(.system(size: 17)).foregroundStyle(Color.quiet).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 16) {
                Picker("Range", selection: $model.range) {
                    ForEach([7, 14, 30], id: \.self) { Text("\($0) days") }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                PlanChart(days: days)
            }
            if focused > 0 { HoursChart(average: hours(days)) }
            if usesTasks {
                LevelBlock(points: e.finishedTasks.reduce(0) { $0 + $1.points }, started: !e.finishedTasks.isEmpty,
                           shown: e.finishedTasks(model.range, now: now), today: e.finishedTasks(1, now: now).count)
            }
            if focused > 0, usesTasks { TaskTimes(stats: stats) }
            if ups.parked + ups.now > 0 { CameUpLine(parked: ups.parked, now: ups.now) }
            if days.contains(where: { $0.lent > 0 || $0.repaid > 0 }) { DebtChart(days: days) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func hours(_ days: [DayStat]) -> [Double] {
        (0..<24).map { h in days.reduce(0) { $0 + $1.hours[h] } / 60 / Double(days.count) }
    }

    private func story(_ days: [DayStat], _ focused: Double, _ planned: Double, streak: Int) -> String {
        var out = planned > 0 ? "\(Format.percent(focused, of: planned)) of what you planned in the last \(days.count) days."
            : "In the last \(days.count) days."
        let tasks = days.reduce(0) { $0 + $1.tasks }
        if tasks >= 30 { out += " \(Format.duration(tasks)) of it was on tasks." }
        let h = hours(days)
        if let best = h.indices.max(by: { h[$0] < h[$1] }) {
            out += " You focus most around \(String(format: "%02d:00", best))."
        }
        if streak > 1 { out += " \(streak) good days in a row." }
        return out
    }
}

private struct ChartBlock<Content: View>: View {
    let title: String
    /// Details for the bar under the pointer.
    let note: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title).foregroundStyle(Color.ink)
                Spacer()
                Text(note ?? "").foregroundStyle(Color.quiet).monospacedDigit().lineLimit(1)
            }
            .font(.system(size: 13, weight: .medium))
            content
        }
    }
}

private extension View {
    /// Reports the category under the pointer.
    func hover<T: Plottable>(_ selection: Binding<T?>) -> some View {
        chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(.rect).onContinuousHover { phase in
                    guard case .active(let point) = phase, let plot = proxy.plotFrame else {
                        selection.wrappedValue = nil
                        return
                    }
                    selection.wrappedValue = proxy.value(atX: point.x - geo[plot].minX, as: T.self)
                }
            }
        }
    }

    /// Dates along the bottom, thinned out when there are many. No grid: hovering gives exact values.
    func dayAxis(_ days: [DayStat]) -> some View {
        let step = days.count > 14 ? 7 : days.count > 7 ? 2 : 1
        return chartYAxis(.hidden).chartXAxis {
            AxisMarks(values: days.enumerated().filter { (days.count - 1 - $0.offset) % step == 0 }.map(\.element.id)) { v in
                AxisValueLabel { Text(days.first { $0.id == v.as(String.self) }?.label ?? "").fixedSize() }
            }
        }
    }
}

private struct PlanChart: View {
    let days: [DayStat]
    @State private var picked: String?

    var body: some View {
        let d = days.first { $0.id == picked }, mixed = days.contains { $0.tasks >= 30 }
        // Two points between the parts of a bar, in the chart's hours.
        let gap = (days.map { max($0.focus, $0.planned) }.max() ?? 0) / 3600 * 2 / 160
        ChartBlock(title: "Focus against plan", note: d.map(note)) {
            if mixed {
                HStack(spacing: 14) {
                    key("Clock", .focus)
                    key("Tasks", .tasks)
                }
            }
            Chart(days) { d in
                BarMark(x: .value("Day", d.id), yStart: .value("Planned", 0), yEnd: .value("Planned", d.planned / 3600), width: .ratio(0.5))
                    .foregroundStyle(Color.hairline).cornerRadius(3)
                let clock = max(0, d.focus - d.tasks) / 3600, all = d.focus / 3600
                // Covers the plan, so it doesn't show through the lighter part.
                BarMark(x: .value("Day", d.id), yStart: .value("Focus", 0), yEnd: .value("Focus", all), width: .ratio(0.5))
                    .foregroundStyle(Color.paper).cornerRadius(3)
                BarMark(x: .value("Day", d.id), yStart: .value("Clock", 0), yEnd: .value("Clock", clock), width: .ratio(0.5))
                    .foregroundStyle(Color.focus).cornerRadius(3)
                if d.tasks > 0 {
                    BarMark(x: .value("Day", d.id), yStart: .value("Tasks", clock > 0 ? min(all, clock + gap) : 0),
                            yEnd: .value("Tasks", all), width: .ratio(0.5))
                        .foregroundStyle(Color.tasks).cornerRadius(3)
                }
            }
            .dayAxis(days).hover($picked).frame(height: 180)
        }
    }

    private func note(_ d: DayStat) -> String {
        "\(d.label)  \(Format.duration(d.focus)) of \(Format.duration(d.planned))"
            + (d.tasks >= 30 ? ", \(Format.duration(d.tasks)) on tasks" : "")
    }

    private func key(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
            Text(name).font(.system(size: 12)).foregroundStyle(Color.quiet)
        }
    }
}

/// Each name with its usual time against its plan. The part past the plan is dashed, as on the dial.
private struct TaskTimes: View {
    let stats: [TaskStat]
    private let most = 8

    var body: some View {
        let shown = stats.prefix(most), longest = shown.map { max($0.planned, $0.actual) }.max() ?? 1
        ChartBlock(title: "How long tasks take", note: nil) {
            if stats.isEmpty {
                Text("Nothing yet. Finish a task to see how its time compares with your plan.")
                    .font(.system(size: 13)).foregroundStyle(Color.quiet)
            } else {
                Text(summary).font(.system(size: 13)).foregroundStyle(Color.quiet)
                VStack(spacing: 0) {
                    ForEach(shown) { s in
                        HStack(spacing: 14) {
                            Text(s.name).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.tail).help(s.name)
                                .frame(width: 170, alignment: .leading)
                            GeometryReader { g in bar(s, g.size.width / longest) }.frame(height: 8)
                            Text("\(minutes(s.actual)) of \(minutes(s.planned)) min").foregroundStyle(Color.ink)
                                .frame(width: 104, alignment: .trailing)
                            Text(s.times == 1 ? "once" : "\(s.times) times").foregroundStyle(Color.quiet)
                                .frame(width: 56, alignment: .trailing)
                        }
                        .font(.system(size: 13)).monospacedDigit().frame(height: 30)
                        .accessibilityElement(children: .combine)
                    }
                }
                if stats.count > most {
                    Text("And \(stats.count - most) more").font(.system(size: 12)).foregroundStyle(Color.quiet)
                }
            }
        }
    }

    private func bar(_ s: TaskStat, _ scale: CGFloat) -> some View {
        let planned = s.planned * scale, actual = s.actual * scale
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 3).fill(Color.hairline).frame(width: planned)
            RoundedRectangle(cornerRadius: 3).fill(Color.paper).frame(width: min(planned, actual))
            RoundedRectangle(cornerRadius: 3).fill(Color.tasks).frame(width: min(planned, actual))
            if actual > planned + 1 {
                Path { p in
                    p.move(to: CGPoint(x: planned + 2, y: 4))
                    p.addLine(to: CGPoint(x: actual, y: 4))
                }
                .stroke(Color.ink, style: StrokeStyle(lineWidth: 4, dash: [4, 3]))
            }
        }
    }

    private func minutes(_ s: Double) -> Int { Int((s / 60).rounded()) }

    private var summary: String {
        let planned = stats.reduce(0) { $0 + $1.planned * Double($1.times) }
        let ratio = stats.reduce(0) { $0 + $1.actual * Double($1.times) } / max(1, planned)
        let text = String(format: "%.1f", ratio)
        return text == "1.0" ? "About as long as you plan." : "\(text) times what you plan."
    }
}

private struct CameUpLine: View {
    let parked, now: Int

    var body: some View {
        let all = parked + now
        let parts = [parked > 0 ? "\(parked) parked" : nil, now > 0 ? "\(now) done at once" : nil].compactMap { $0 }
        ChartBlock(title: "What came up", note: nil) {
            Text("\(all) small \(all == 1 ? "thing" : "things"): \(parts.joined(separator: ", ")).")
                .font(.system(size: 13)).foregroundStyle(Color.quiet)
        }
    }
}

private struct HoursChart: View {
    /// Minutes per day, by hour.
    let average: [Double]
    @State private var picked: Double?

    var body: some View {
        let hour = picked.map { Int($0) }.flatMap { average.indices.contains($0) ? $0 : nil }
        ChartBlock(title: "Hours of the day", note: hour.map { "\($0):00  \(Int(average[$0].rounded())) min a day" }) {
            Chart(0..<24, id: \.self) { h in
                RectangleMark(xStart: .value("Hour", Double(h) + 0.2), xEnd: .value("Hour", Double(h) + 0.8),
                              yStart: .value("Minutes", 0), yEnd: .value("Minutes", average[h]))
                    .foregroundStyle(Color.ink.opacity(0.75)).cornerRadius(2)
            }
            .chartXScale(domain: 0...24).chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18]) { v in
                    AxisValueLabel { Text("\(v.as(Int.self) ?? 0):00").fixedSize() }
                }
            }
            .hover($picked).frame(height: 110)
        }
    }
}

private struct DebtChart: View {
    let days: [DayStat]
    @State private var picked: String?

    var body: some View {
        let d = days.first { $0.id == picked }
        ChartBlock(title: "Owed and paid back",
                   note: d.map { "\($0.label)  owed \(Format.duration($0.lent * Engine.lendRate)), paid back \(Format.duration($0.repaid))" }) {
            // Owed goes up, paid back goes down, so the two need no legend or extra colour.
            Chart(days) { d in
                BarMark(x: .value("Day", d.id), yStart: .value("Owed", 0), yEnd: .value("Owed", d.lent * Engine.lendRate / 60), width: .ratio(0.5))
                    .foregroundStyle(Color.ink.opacity(0.75)).cornerRadius(2)
                BarMark(x: .value("Day", d.id), yStart: .value("Paid back", 0), yEnd: .value("Paid back", -d.repaid / 60), width: .ratio(0.5))
                    .foregroundStyle(Color.ink.opacity(0.25)).cornerRadius(2)
            }
            .dayAxis(days).hover($picked).frame(height: 110)
        }
    }
}
