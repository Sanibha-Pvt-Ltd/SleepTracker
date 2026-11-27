import SwiftUI

/// Plain-text debug report of a night: measured signals, their quality, every rule decision with its reasons, and the
/// missing intervals. Contains numbers only (no audio, no personal details).
nonisolated enum SleepObservationReport {
    static func text(for night: SleepNight, config: SleepRuleConfig = SleepRuleConfig()) -> String {
        let a = SleepRuleEngine.analyze(bins: night.bins, start: night.start, config: config)
        let time = Date.FormatStyle(date: .omitted, time: .shortened)
        var out: [String] = []
        out.append("DROWSE OBSERVATION REPORT (prototype; inferred states are unvalidated)")
        out.append("Night \(night.id.uuidString.prefix(8))  \(night.start.formatted(date: .abbreviated, time: .shortened)) - \(night.end.formatted(time))")
        out.append("Rules: \(a.config.version)")
        out.append("")
        out.append("SUMMARY (minutes)")
        for s in InferredState.allCases { out.append("  \(s.label): \(a.minutes(in: s))") }
        out.append("")
        out.append("QUALITY")
        for q in [AudioQuality.ok, .partial, .clipped, .missing] {
            out.append("  audio \(q.rawValue): \(a.observations.filter { $0.audio == q }.count) min")
        }
        for q in [MotionQuality.ok, .partial, .unavailable] {
            out.append("  motion \(q.rawValue): \(a.observations.filter { $0.motion == q }.count) min")
        }
        out.append("")
        out.append("MISSING INTERVALS")
        if a.missingIntervals.isEmpty { out.append("  none") }
        for m in a.missingIntervals {
            out.append("  \(m.start.formatted(time)) - \(m.end.formatted(time)) (\(Int(m.end.timeIntervalSince(m.start) / 60)) min)")
        }
        out.append("")
        out.append("NOTES")
        for n in a.notes { out.append("  - \(n)") }
        out.append("")
        out.append("PER MINUTE")
        out.append("  time  audio   s  dBFS  motion  mov snd cgh speech snore breathing          activity   state        reasons")
        for (o, d) in zip(a.observations, a.decisions) {
            let breathing: String
            switch o.breathing {
            case .notMeasured: breathing = "-"
            case .detected(let r, let p): breathing = String(format: "%.1f/min r=%.2f", r, p)
            case .notDetected(let s): breathing = s.rawValue
            }
            let motion = o.motion == .ok ? String(format: "%.2f", o.motionFraction ?? 0) : o.motion.rawValue
            let row = String(format: "  %@ %-7@ %2@ %5@ %-7@ %3d %3d %3d %5.0f%% %-5@ %-18@ %-10@ %-12@ ",
                             o.start.formatted(time) as NSString, o.audio.rawValue as NSString,
                             (o.audioSeconds.map { "\(Int($0))" } ?? "-") as NSString,
                             (o.levelDBFS.map { String(format: "%.0f", $0) } ?? "-") as NSString, motion as NSString,
                             o.movementEvents, o.soundEvents, o.coughs, o.speech * 100, (o.snoring ? "yes" : "no") as NSString,
                             breathing as NSString, o.activity.rawValue as NSString, d.state.rawValue as NSString)
            out.append(row + d.reasons.map { "\($0.code): \($0.text)" }.joined(separator: " | "))
        }
        let stages = SleepStageRuleEngine.analyze(bins: night.bins, start: night.start)
        out.append("")
        out.append("SLEEP STAGES (\(stages.first?.engineVersion ?? SleepStageRuleConfig().version))")
        for s in RuleSleepStage.allCases { out.append("  \(s.label): \(SleepStageRuleEngine.minutes(stages, s)) min") }
        for o in stages {
            let meas = o.measurements.sorted { $0.key < $1.key }.map { "\($0.key)=\(String(format: "%.2f", $0.value))" }.joined(separator: " ")
            out.append("  \(o.start.formatted(time)) \(o.stage.label) [\(o.ruleID)] \(o.reason)"
                       + (o.missingInputs.isEmpty ? "" : " missing: \(o.missingInputs.joined(separator: ","))") + " {\(meas)}")
        }
        return out.joined(separator: "\n")
    }
}

#if DEBUG
/// DEBUG-only screen: the observation report for one night (including every stage rule output) and a share button for
/// the plain-text report. Not shown in release builds.
struct SleepObservationDebugView: View {
    let night: SleepNight
    @AppStorage(EvaluationRecorder.defaultsKey) private var recordEvaluation = false

    var body: some View {
        let report = SleepObservationReport.text(for: night)
        let a = SleepRuleEngine.analyze(bins: night.bins, start: night.start)
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Prototype rules, unvalidated. Quiet and still is not treated as sleep.")
                    .font(.caption).foregroundStyle(Palette.warn)
                Toggle("Record next night's audio for evaluation", isOn: $recordEvaluation).tint(Palette.accent)
                    .accessibilityIdentifier("recordEvaluationToggle")
                Text("Saves the whole night's microphone audio on this phone (Documents/EvaluationRecordings). Debug builds only. Delete it after evaluation.")
                    .font(.caption2).foregroundStyle(Palette.textFaint)
                stateStrip(a)
                ShareLink(item: report) { Label("Share text report", systemImage: "square.and.arrow.up") }
                Text(report).font(.system(size: 9, design: .monospaced)).foregroundStyle(Palette.text)
                    .accessibilityIdentifier("observationReportText")
                    .textSelection(.enabled)
            }
            .padding(Metrics.margin)
        }
        .nightScreen()
        .navigationTitle("Observation debug")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func stateStrip(_ a: RuleAnalysis) -> some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(a.decisions, id: \.minute) { d in
                    Rectangle().fill(color(d.state)).frame(width: geo.size.width / CGFloat(max(1, a.decisions.count)))
                }
            }
        }
        .frame(height: 18)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .accessibilityLabel("Inferred state per minute")
    }

    private func color(_ s: InferredState) -> Color {
        switch s {
        case .noData: Palette.textFaint.opacity(0.2)
        case .awake: Palette.accentWarm
        case .asleep: Palette.accent
        case .unavailable: Palette.textFaint.opacity(0.6)
        }
    }
}
#endif
