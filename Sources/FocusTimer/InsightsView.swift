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
        let focused = days.reduce(0) { $0 + $1.focus }, planned = days.reduce(0) { $0 + $1.planned }
        VStack(alignment: .leading, spacing: 44) {
            VStack(alignment: .leading, spacing: 12) {
                Text(focused > 0 ? Format.duration(focused) : "Nothing yet")
                    .font(.system(size: 56, weight: .thin)).foregroundStyle(Color.ink)
                Text(focused > 0 ? story(days, focused, planned, streak: model.engine.streak(now: now))
                     : "Your focus time will appear here.")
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
        let d = days.first { $0.id == picked }
        ChartBlock(title: "Focus against plan",
                   note: d.map { "\($0.label)  \(Format.duration($0.focus)) of \(Format.duration($0.planned))" }) {
            Chart(days) { d in
                BarMark(x: .value("Day", d.id), yStart: .value("Planned", 0), yEnd: .value("Planned", d.planned / 3600), width: .ratio(0.5))
                    .foregroundStyle(Color.hairline).cornerRadius(3)
                BarMark(x: .value("Day", d.id), yStart: .value("Focus", 0), yEnd: .value("Focus", d.focus / 3600), width: .ratio(0.5))
                    .foregroundStyle(Color.focus).cornerRadius(3)
            }
            .dayAxis(days).hover($picked).frame(height: 180)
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
