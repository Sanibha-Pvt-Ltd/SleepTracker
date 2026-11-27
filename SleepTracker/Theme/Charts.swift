import SwiftUI

// MARK: - Seven-night progress

/// Compact progress: one slim segment per planned night. Fill and outline differ per state, so colour is never the only cue.
/// - recorded: solid sage · tonight: solid ivory · missing: hollow, warm outline · upcoming: faint
struct ProgressDots: View {
    let slots: [SlotState]

    var summary: String {
        let rec = slots.filter { $0 == .recorded }.count
        let miss = slots.filter { $0 == .missing }.count
        var s = "\(rec) of \(slots.count) nights recorded"
        if miss > 0 { s += ", \(miss) missing" }
        if let t = slots.firstIndex(of: .tonight) { s += ". Tonight is night \(t + 1)" }
        return s
    }

    @ViewBuilder private func segment(_ s: SlotState) -> some View {
        let shape = Capsule()
        switch s {
        case .recorded: shape.fill(Palette.sage)
        case .tonight: shape.fill(Palette.cream)
        case .missing: shape.strokeBorder(Palette.caution.opacity(0.8), lineWidth: 1.5)
        case .upcoming: shape.fill(Palette.cream.opacity(0.14))
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(slots.enumerated()), id: \.offset) { _, s in
                segment(s).frame(height: 6).frame(maxWidth: .infinity)
            }
        }
        .frame(height: 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress")
        .accessibilityValue(summary)
    }
}

// MARK: - Duration dot strip

enum DurationScale {
    /// A whole-hour axis that fits `values` with half an hour of padding, at least 3 hours wide.
    static func fitting(_ values: [Int]) -> ClosedRange<Int> {
        guard let lo = values.min(), let hi = values.max() else { return 300...540 }
        let a = max(0, ((lo - 30) / 60) * 60)
        var b = ((hi + 30 + 59) / 60) * 60
        if b - a < 180 { b = a + 180 }
        return a...b
    }
}

/// One row of dots on a shared horizontal duration axis. Vertical jitter only reduces overlap.
struct DurationDotStrip: View {
    let values: [Int]
    var range: ClosedRange<Int> = 240...600
    var tint: Color = Palette.sage
    var showAverage = true
    var height: CGFloat = 34

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, midY = size.height / 2
            var track = Path()
            track.move(to: CGPoint(x: 0, y: midY)); track.addLine(to: CGPoint(x: w, y: midY))
            ctx.stroke(track, with: .color(Palette.divider), lineWidth: 1)
            func x(_ v: Int) -> CGFloat {
                let t = (Double(min(max(v, range.lowerBound), range.upperBound) - range.lowerBound)) / Double(range.upperBound - range.lowerBound)
                return 6 + CGFloat(t) * (w - 12)
            }
            for (i, v) in values.enumerated() {
                let y = midY + CGFloat((i % 3) - 1) * 7
                ctx.fill(Path(ellipseIn: CGRect(x: x(v) - 5, y: y - 5, width: 10, height: 10)), with: .color(tint.opacity(0.8)))
            }
            if showAverage, !values.isEmpty {
                let avg = Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
                var tick = Path()
                tick.move(to: CGPoint(x: x(avg), y: 2)); tick.addLine(to: CGPoint(x: x(avg), y: size.height - 2))
                ctx.stroke(tick, with: .color(Palette.cream), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)   // Values are announced by the surrounding row.
    }
}

/// Hour labels under a `DurationDotStrip`.
struct DurationAxis: View {
    var range: ClosedRange<Int> = 240...600
    var body: some View {
        HStack {
            Text("\(range.lowerBound / 60)h")
            if ((range.lowerBound + range.upperBound) / 2) % 60 == 0 {
                Spacer()
                Text("\((range.lowerBound + range.upperBound) / 120)h")
            }
            Spacer()
            Text("\(range.upperBound / 60)h")
        }
        .font(.caption2).monospacedDigit()
        .foregroundStyle(Palette.creamMuted)
        .accessibilityHidden(true)
    }
}

// MARK: - Check-in dots

/// One symbol per morning check-in (filled = Rested, half = Okay, empty = Tired).
struct CheckInDots: View {
    let levels: [RestedLevel]
    var body: some View {
        if levels.isEmpty {
            Text("No check-ins").font(.footnote).foregroundStyle(Palette.creamMuted)
        } else {
            FlowLayout(spacing: 5, lineSpacing: 5) {
                ForEach(Array(levels.enumerated()), id: \.offset) { _, l in
                    Image(systemName: l.dotSymbol).font(.footnote).foregroundStyle(Palette.slate)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

// MARK: - 30-night trend

/// 30 columns, one per morning. Dot height = logged/recorded duration; faint tick = no night.
struct TrendChart: View {
    let nights: [Night]      // any order
    let endDay: Day
    var days = 30
    private var range: ClosedRange<Int> { DurationScale.fitting(valid.map(\.durationMinutes)) }

    private var byDay: [Day: Night] {
        Dictionary(nights.map { ($0.wakeDay, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private var valid: [Night] {
        let map = byDay
        return (0..<days).compactMap { map[endDay - $0] }
    }

    var summary: String {
        let v = valid
        guard !v.isEmpty else { return "No nights in the last \(days) days." }
        let avg = Int((Double(v.map(\.durationMinutes).reduce(0, +)) / Double(v.count)).rounded())
        return "\(v.count) nights in the last \(days) days. Average \(Fmt.spokenDuration(avg)). Shortest \(Fmt.spokenDuration(v.map(\.durationMinutes).min() ?? 0)), longest \(Fmt.spokenDuration(v.map(\.durationMinutes).max() ?? 0))."
    }

    var body: some View {
        let map = byDay
        let range = self.range
        let durations = valid.map(\.durationMinutes)
        let avg = durations.isEmpty ? nil : Int((Double(durations.reduce(0, +)) / Double(durations.count)).rounded())
        Canvas { ctx, size in
            let left: CGFloat = 26
            let plotW = size.width - left, plotH = size.height
            func y(_ m: Int) -> CGFloat {
                let t = Double(min(max(m, range.lowerBound), range.upperBound) - range.lowerBound) / Double(range.upperBound - range.lowerBound)
                return plotH - 6 - CGFloat(t) * (plotH - 12)
            }
            for hour in stride(from: (range.lowerBound + 59) / 60, through: range.upperBound / 60, by: 1) where hour % 2 == 0 {
                var line = Path()
                line.move(to: CGPoint(x: left, y: y(hour * 60))); line.addLine(to: CGPoint(x: size.width, y: y(hour * 60)))
                ctx.stroke(line, with: .color(Palette.divider), lineWidth: 1)
                ctx.draw(Text("\(hour)h").font(.caption2).foregroundStyle(Palette.creamMuted),
                         at: CGPoint(x: 0, y: y(hour * 60)), anchor: .leading)
            }
            let step = plotW / CGFloat(days)
            for i in 0..<days {
                let day = endDay - (days - 1 - i)
                let cx = left + step * (CGFloat(i) + 0.5)
                if let n = map[day] {
                    ctx.fill(Path(ellipseIn: CGRect(x: cx - 3.5, y: y(n.durationMinutes) - 3.5, width: 7, height: 7)),
                             with: .color(Palette.sage))
                } else {
                    ctx.fill(Path(ellipseIn: CGRect(x: cx - 1.5, y: plotH - 3, width: 3, height: 3)),
                             with: .color(Palette.slate.opacity(0.6)))
                }
            }
            if let avg {
                var a = Path()
                a.move(to: CGPoint(x: left, y: y(avg))); a.addLine(to: CGPoint(x: size.width, y: y(avg)))
                ctx.stroke(a, with: .color(Palette.cream.opacity(0.8)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
            }
        }
        .frame(height: 140)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("30-night duration trend")
        .accessibilityValue(summary)
    }
}

/// Last night vs. recent average on one shared track. The sentence below it carries the meaning.
struct ComparisonBar: View {
    let value: Int
    let reference: Int
    var body: some View {
        let hi = Double(max(value, reference)) * 1.12
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.cream.opacity(0.08))
                    Capsule().fill(Palette.sage)
                        .frame(width: max(8, w * Double(value) / hi))
                    Capsule().fill(Palette.cream)
                        .frame(width: 3, height: 18)
                        .offset(x: w * Double(reference) / hi - 1.5)
                }
                .frame(height: 18)
            }
            .frame(height: 18)
            HStack(spacing: 14) {
                legend(Palette.sage, "Last night")
                legend(Palette.cream, "Recent average")
            }
        }
        .accessibilityHidden(true)
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(c).frame(width: 10, height: 4)
            Text(t).font(.caption2).foregroundStyle(Palette.creamMuted)
        }
    }
}

/// Thin horizontal bar: night duration on a fixed 0–10 h scale, with an 8 h tick for orientation.
struct DurationBar: View {
    let minutes: Int
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.cream.opacity(0.07))
                Capsule().fill(Palette.sage.opacity(0.85))
                    .frame(width: max(4, w * min(Double(minutes) / 600, 1)))
                Rectangle().fill(Palette.cream.opacity(0.35)).frame(width: 1, height: 8).offset(x: w * 0.8)
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}
