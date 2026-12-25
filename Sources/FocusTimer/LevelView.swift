import FocusCore
import SwiftUI

/// The level reached so far, then how the finished tasks of the chosen days went.
struct LevelBlock: View {
    /// All points ever earned.
    let points: Int
    /// Any task was ever finished.
    let started: Bool
    /// Finished in the chosen days, the latest first.
    let shown: [FinishedTask]
    /// How many were finished today.
    let today: Int
    private let most = 5

    var body: some View {
        let level = Level.at(points)
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Level \(level.number) of \(Level.all.count)").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.ink)
                HStack(alignment: .firstTextBaseline) {
                    Text(level.name).font(.system(size: 28, weight: .light)).foregroundStyle(Color.ink)
                    Spacer()
                    Text(ahead(points, level)).font(.system(size: 13)).monospacedDigit().foregroundStyle(Color.quiet)
                }
                GeometryReader { g in
                    let width = g.size.width * level.progress(points)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.hairline)
                        if width > 0 { Capsule().fill(Color.focus).frame(width: max(6, width)) }
                    }
                }
                .frame(height: 6).accessibilityHidden(true)
            }
            if !started {
                note("Finish a task to start. Ahead and on time earn 3 points, over earns 1.")
            } else if shown.isEmpty {
                note("No tasks finished in these days. Your points stay.")
            } else {
                HStack(alignment: .top, spacing: 0) {
                    count(shown.count, today > 0 ? "Completed, \(today) today" : "Completed", nil)
                    ForEach(TaskResult.allCases, id: \.self) { r in count(number(r, shown), r.rawValue, r) }
                }
                split(shown)
                VStack(spacing: 0) { ForEach(shown.prefix(most), content: row) }
            }
        }
    }

    private func ahead(_ points: Int, _ level: Level) -> String {
        guard let next = level.next else { return "\(points) points" }
        let left = next.from - points
        return "\(left) \(left == 1 ? "point" : "points") to \(next.name)"
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Color.quiet)
    }

    private func number(_ r: TaskResult, _ shown: [FinishedTask]) -> Int { shown.filter { $0.result == r }.count }

    private func count(_ n: Int, _ title: String, _ r: TaskResult?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(n)").font(.system(size: 28, weight: .light)).monospacedDigit().foregroundStyle(Color.ink)
            HStack(spacing: 6) {
                if let r { fill(r).frame(width: 9, height: 9).clipShape(.rect(cornerRadius: 2)) }
                Text(title).font(.system(size: 12)).foregroundStyle(Color.quiet).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    /// Ahead, on time and over in one bar. The counts above it carry the numbers.
    private func split(_ shown: [FinishedTask]) -> some View {
        let parts = TaskResult.allCases.filter { number($0, shown) > 0 }
        return GeometryReader { g in
            let width = g.size.width - 2 * CGFloat(parts.count - 1)
            HStack(spacing: 2) {
                ForEach(parts, id: \.self) { r in
                    fill(r).frame(width: width * CGFloat(number(r, shown)) / CGFloat(shown.count)).clipShape(.rect(cornerRadius: 3))
                }
            }
        }
        .frame(height: 8).accessibilityHidden(true)
    }

    /// Over is striped, like the dashes past the plan elsewhere, so it isn't told by colour alone.
    @ViewBuilder private func fill(_ r: TaskResult) -> some View {
        switch r {
        case .ahead: Color.rest
        case .onTime: Color.restSoft
        case .over:
            Canvas { g, size in
                var x = 0.0
                while x < size.width {
                    g.fill(Path(CGRect(x: x, y: 0, width: 3, height: size.height)), with: .color(.ink))
                    x += 5
                }
            }
        }
    }

    private func row(_ t: FinishedTask) -> some View {
        HStack(spacing: 14) {
            Text(t.name).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.tail).help(t.name)
            Spacer(minLength: 0)
            Text("\(Int((t.actual / 60).rounded())) of \(Int(t.planned / 60)) min").foregroundStyle(Color.ink)
            Text(t.result.rawValue).foregroundStyle(Color.quiet).frame(width: 56, alignment: .trailing)
        }
        .font(.system(size: 13)).monospacedDigit().frame(height: 30)
        .accessibilityElement(children: .combine)
    }
}
