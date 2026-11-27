import Charts
import SwiftUI

/// The stage rules' actual output for a night, drawn minute by minute inside the report's stages card. Stage unavailable
/// and No data are drawn as rows of their own, so gaps stay visible; nothing is smoothed or filled.
struct SleepStageRuleSection: View {
    let night: SleepNight

    var body: some View {
        let outputs = SleepStageRuleEngine.analyze(bins: night.bins, start: night.start)
        return VStack(alignment: .leading, spacing: 12) {
            SleepSectionTitle(title: "Sleep stages",
                              subtitle: "Estimated from your breathing sounds and movement — not a medical measurement")
            SleepStageRuleChart(outputs: outputs, start: night.start, end: night.end)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                ForEach(RuleSleepStage.allCases, id: \.self) { s in
                    HStack(spacing: 6) {
                        Circle().fill(ruleStageColor(s)).frame(width: 9, height: 9)
                        Text("\(s.label) \(SleepFormat.duration(minutes: SleepStageRuleEngine.minutes(outputs, s)))")
                            .font(.caption).foregroundStyle(Palette.textMuted)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ruleStageTotals")
            let unheard = SleepStageRuleEngine.unheardBreathingMinutes(outputs)
            if unheard * 2 >= max(1, outputs.count - SleepStageRuleEngine.minutes(outputs, .noData)) {
                Label("Your breathing could not be detected in \(unheard) of \(outputs.count) minutes, so those minutes have no stage. Drowse listens for breathing and also feels it through the bed, which a fan cannot mask: put the phone flat on the mattress next to your pillow, about an arm's length from your head, microphone toward you. Stages are never guessed to fill the gap.", systemImage: "ear.trianglebadge.exclamationmark")
                    .font(.caption).foregroundStyle(Palette.warn)
                    .accessibilityIdentifier("breathingNotHeardNote")
            }
            if unheard * 2 >= max(1, outputs.count - SleepStageRuleEngine.minutes(outputs, .noData)) {
                MeasuredInsteadView(night: night, awakeMinutes: SleepStageRuleEngine.minutes(outputs, .awake))
            }
            Text("Deep: long stretches of very regular breathing. REM: clearly heard but variable breathing after earlier sleep. Light: moderately regular breathing. When breathing can't be heard clearly the minute stays \"Stage unavailable\". A fan or machine, a partner's breathing or lying awake very still can affect these stages.")
                .font(.caption2).foregroundStyle(Palette.textFaint)
        }
        .onAppear { SleepStageRuleEngine.logOutputs(outputs) }
    }
}

/// What the phone actually measured when breathing could not be heard: activity, the longest stretch without any
/// movement, snoring and room loudness. Measurements only; none of it is a sleep stage, and quiet or still is not
/// presented as sleep.
struct MeasuredInsteadView: View {
    let night: SleepNight
    let awakeMinutes: Int

    var body: some View {
        let bins = night.bins
        let still: (Bool, SleepMinute) -> Bool = { _, b in b.covered && b.movement == 0 && (b.motion ?? 0) < 0.1 }
        var best = (start: 0, length: 0), run = (start: 0, length: 0)
        for (i, b) in bins.enumerated() {
            if still(true, b) { if run.length == 0 { run.start = i }; run.length += 1; if run.length > best.length { best = run } } else { run.length = 0 }
        }
        let moving = bins.filter { $0.covered && ($0.movement > 0 || ($0.motion ?? 0) >= 0.1) }.count
        let snoring = bins.filter(\.isSnoring).count
        let levels = bins.filter(\.covered).map { $0.level * 60 - 80 }.sorted()
        let t = Date.FormatStyle(date: .omitted, time: .shortened)
        return VStack(alignment: .leading, spacing: 4) {
            Text("What was measured instead").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.text)
            Text("Activity (speech, movement sounds or phone motion) in \(SleepFormat.duration(minutes: awakeMinutes)) — likely awake. Some movement or phone motion in \(SleepFormat.duration(minutes: moving)) of the night.")
            if best.length > 0 {
                Text("Longest stretch with no movement: \(night.date(atMinute: best.start).formatted(t))–\(night.date(atMinute: best.start + best.length).formatted(t)) (\(SleepFormat.duration(minutes: best.length))). Lying still is not the same as sleeping.")
            }
            Text("Snoring: \(snoring == 0 ? "none detected" : SleepFormat.duration(minutes: snoring)).\(levels.isEmpty ? "" : " Typical room loudness \(Int(levels[levels.count / 2].rounded())) dBFS.")")
        }
        .font(.caption).foregroundStyle(Palette.textMuted)
        .accessibilityIdentifier("measuredInstead")
    }
}

struct SleepStageRuleChart: View {
    let outputs: [StageOutput]
    let start: Date
    let end: Date

    var body: some View {
        Chart {
            ForEach(segments, id: \.start) { seg in
                RectangleMark(xStart: .value("From", seg.start), xEnd: .value("To", seg.end),
                              yStart: .value("Row", seg.stage.row - 0.36), yEnd: .value("Row", seg.stage.row + 0.36))
                    .foregroundStyle(ruleStageColor(seg.stage))
            }
        }
        .chartYScale(domain: -0.5...5.5)
        .chartXScale(domain: start...end)
        .chartYAxis {
            AxisMarks(values: RuleSleepStage.allCases.map(\.row)) { value in
                AxisGridLine().foregroundStyle(Palette.textFaint.opacity(0.25))
                AxisValueLabel {
                    if let v = value.as(Double.self), let s = RuleSleepStage.allCases.first(where: { $0.row == v }) {
                        Text(s.label).font(.caption2).foregroundStyle(Palette.textMuted)
                    }
                }
            }
        }
        .chartXAxis { SleepTimeAxis.marks }
        .frame(height: 190)
        .accessibilityLabel("Sleep stage chart")
    }

    private var segments: [(stage: RuleSleepStage, start: Date, end: Date)] {
        var out: [(RuleSleepStage, Date, Date)] = []
        for o in outputs {
            if let last = out.last, last.0 == o.stage, last.2 == o.start { out[out.count - 1].2 = o.end } else { out.append((o.stage, o.start, o.end)) }
        }
        return out.map { ($0.0, $0.1, min($0.2, end)) }
    }
}

func ruleStageColor(_ s: RuleSleepStage) -> Color {
    switch s {
    case .awake: Palette.accentWarm
    case .rem: Palette.accentWarm.opacity(0.55)
    case .light: Palette.accent.opacity(0.55)
    case .deep: Palette.accent
    case .unavailable: Palette.textFaint.opacity(0.6)
    case .noData: Palette.textFaint.opacity(0.25)
    }
}
