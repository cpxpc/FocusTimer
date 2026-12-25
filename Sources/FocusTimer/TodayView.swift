import FocusCore
import SwiftUI

struct Dial: View {
    let status: Status
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var still

    private var color: Color {
        switch status.mode {
        case .focus: .focus
        case .rest: .rest
        default: .ink
        }
    }

    var body: some View {
        let width = size * 0.016
        ZStack {
            Circle().stroke(Color.hairline, lineWidth: width / 2)
            // Borrowed time is a broken line: it isn't really yours.
            Circle().trim(from: 0, to: status.fraction)
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: status.mode == .borrowed ? .butt : .round,
                                                  dash: status.mode == .borrowed ? [width, width * 1.5] : []))
                .rotationEffect(.degrees(-90))
            VStack(spacing: size * 0.02) {
                Text(status.headline)
                    .font(.system(size: size * 0.23, weight: .thin)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(Color.ink)
                Text([status.title, status.detail].filter { !$0.isEmpty }.joined(separator: " "))
                    .font(.system(size: max(12, size * 0.044)))
                    .foregroundStyle(Color.quiet)
            }
            .padding(size * 0.12)
        }
        .frame(width: size, height: size)
        .animation(still ? nil : .easeInOut(duration: 0.6), value: status.mode)
        .accessibilityElement(children: .combine)
    }
}

/// The dial, the one thing being worked on, and only the actions that are possible now.
/// Shared by the window and the menu bar panel.
struct NowView: View {
    @Environment(AppModel.self) private var model
    let size: CGFloat

    var body: some View {
        @Bindable var model = model
        let s = model.status
        VStack(spacing: size * 0.1) {
            Dial(status: s, size: size)
            TextField("Task", text: $model.task, prompt: Text("What matters now?"))
                .textFieldStyle(.plain).labelsHidden()
                .font(.system(size: max(15, size * 0.06))).foregroundStyle(Color.ink)
                .multilineTextAlignment(.center)
            VStack(spacing: 14) {
                HStack(spacing: 10) { actions(s) }.frame(height: 36)
                Text(s.debt ?? " ").font(.system(size: 12)).foregroundStyle(Color.quiet)
                    .accessibilityHidden(s.debt == nil)
            }
        }
    }

    @ViewBuilder private func actions(_ s: Status) -> some View {
        switch s.mode {
        case .borrowed:
            Button("Back to Focus") { model.endBorrow() }.buttonStyle(QuietButton(solid: true))
        case .repaying:
            Button("Stop") { model.stopRepay() }.buttonStyle(QuietButton())
        default:
            if model.running {
                Button("Pause") { model.toggle() }.buttonStyle(QuietButton())
            } else {
                Button("Start") { model.toggle() }.buttonStyle(QuietButton(solid: true))
            }
            if s.borrowLimit > 0 { borrow(s.borrowLimit) }
            if s.canRepay { Button("Pay Back") { model.repay() }.buttonStyle(QuietButton()) }
        }
    }

    private func borrow(_ limit: Int) -> some View {
        Menu("Borrow") {
            Section("Each minute costs 1.5 later") {
                ForEach([5, 10, 15].filter { $0 < limit }, id: \.self) { m in
                    Button("\(m) minutes") { model.borrow(m) }
                }
                Button("Rest of this round, \(limit) min") { model.borrow(limit) }
            }
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(QuietButton()).fixedSize()
    }
}

/// Today's focus rounds, from the first to the last.
struct DayLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.statsVersion
        let now = Date(), e = model.engine
        let blocks = e.schedule.blocks(on: now), rounds = blocks.filter(\.focus).map(\.interval)
        if let first = blocks.first?.interval.start, let last = blocks.last?.interval.end {
            let focused = e.data.days[e.days.key(now)]?.f ?? 0
            VStack(spacing: 10) {
                Canvas { g, size in
                    let scale = (size.width - 8) / last.timeIntervalSince(first)
                    func x(_ t: Date) -> Double { 4 + t.timeIntervalSince(first) * scale }
                    for r in rounds {
                        let width = max(1, r.duration * scale - 1.5)
                        let bar = CGRect(x: x(r.start), y: size.height / 2 - 1.5, width: width, height: 3)
                        g.fill(Path(roundedRect: bar, cornerRadius: 1.5), with: .color(.ink.opacity(r.end <= now ? 0.5 : 0.14)))
                    }
                    if now >= first, now <= last {
                        g.fill(Path(ellipseIn: CGRect(x: x(now) - 4, y: size.height / 2 - 4, width: 8, height: 8)), with: .color(.focus))
                    }
                }
                .frame(height: 10).accessibilityHidden(true)
                HStack {
                    Text(e.days.clock(first))
                    Spacer()
                    Text("\(Format.duration(focused)) of \(Format.duration(e.schedule.planned(on: now)))")
                    Spacer()
                    Text(e.days.clock(last))
                }
                .font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.quiet)
            }
        } else {
            Text("Nothing planned today").font(.system(size: 12)).foregroundStyle(Color.quiet)
        }
    }
}

struct PopoverView: View {
    @Environment(AppModel.self) private var model
    let openWindow: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            ModeSwitch()
            if model.mode == .tasks { TaskPanel() } else { NowView(size: 200).padding(.top, 8) }
            HStack {
                Button("Open", action: openWindow)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Color.quiet)
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 16)
        .frame(width: 280)
    }
}
