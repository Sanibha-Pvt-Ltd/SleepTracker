import SwiftUI

/// The morning report for one night: totals, timeline, stages (only if recorded), and a comparison with
/// the user's own recent nights. Shows only what the source supplied. No score.
struct SleepReportSections: View {
    @Environment(AppStore.self) private var store
    let night: Night

    var body: some View {
        summary
        timeline
        if let stages = night.stages { StagesCard(stages: stages) }
        comparison
        readingNote
    }

    // MARK: Summary

    private var summary: some View {
        let asleepLabel = night.source == .microphone ? "Estimated asleep" : "Asleep"
        return VStack(alignment: .leading, spacing: 14) {
            Eyebrow("Sleep report")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], alignment: .leading, spacing: 12) {
                if night.hasAsleepData {
                    ReportTile(title: asleepLabel, value: Fmt.duration(night.durationMinutes), symbol: "moon.zzz")
                    ReportTile(title: night.source == .microphone ? "Recorded" : "In bed",
                               value: Fmt.duration(night.windowMinutes), symbol: "bed.double")
                } else {
                    ReportTile(title: night.source == .healthKit ? "In bed" : "Logged window",
                               value: Fmt.duration(night.windowMinutes), symbol: "bed.double")
                }
                if let minutes = fellAsleepAfter {
                    ReportTile(title: "Fell asleep after", value: Fmt.duration(minutes), symbol: "hourglass")
                }
                if let a = night.awakenings {
                    ReportTile(title: "Awakenings", value: "\(a)", symbol: "eye")
                }
                if let share = asleepShare {
                    ReportTile(title: night.source == .microphone ? "Asleep of recording" : "Asleep of time in bed",
                               value: "\(share)%", symbol: "percent")
                }
                if let feeling = store.checkIn(on: night.wakeDay) {
                    ReportTile(title: "Morning feeling", value: feeling.label, symbol: feeling.symbol)
                }
            }
        }
        .card()
    }

    /// Microphone only: time from starting the recording to the estimated sleep start.
    private var fellAsleepAfter: Int? {
        guard night.source == .microphone, let start = night.estimatedSleepStart else { return nil }
        return max(0, Int(start.timeIntervalSince(night.bedtime) / 60))
    }

    private var asleepShare: Int? {
        guard night.hasAsleepData, night.windowMinutes > 0 else { return nil }
        return min(100, Int((Double(night.durationMinutes) / Double(night.windowMinutes) * 100).rounded()))
    }

    // MARK: Timeline

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Your night")
            NightTimeline(night: night)
            Text(timelineCaption).font(.footnote).foregroundStyle(Palette.creamMuted)
        }
        .card()
    }

    private var timelineCaption: String {
        switch night.source {
        case .microphone: "The shaded part is when the sound pattern suggests you were asleep."
        case .healthKit where night.hasAsleepData: "Time in bed, with time asleep as recorded in Apple Health."
        case .healthKit: "Time in bed from Apple Health. No time-asleep data was recorded."
        case .manual: "The window you logged. Time asleep isn't measured for manual nights."
        case .sample: "Sample data. Not a real recording."
        }
    }

    // MARK: Comparison

    @ViewBuilder private var comparison: some View {
        if let avg = store.recentAverage(before: night.wakeDay) {
            let diff = night.durationMinutes - avg.minutes
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow("Compared with your recent nights")
                ComparisonBar(value: night.durationMinutes, reference: avg.minutes)
                Text(sentence(diff: diff, avg: avg)).font(.body).foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .card()
        }
    }

    private func sentence(diff: Int, avg: (minutes: Int, count: Int)) -> String {
        let base = "your average of \(Fmt.duration(avg.minutes)) over the last \(Fmt.plural(avg.count, "night"))"
        if abs(diff) < 15 { return "About the same as \(base)." }
        return "\(Fmt.duration(abs(diff))) \(diff > 0 ? "longer" : "shorter") than \(base)."
    }

    // MARK: Reading note

    private var readingNote: some View {
        Text(night.source == .microphone
             ? "Sleep from sound is a rough estimate. It can't see stages, and noise in the room can look like waking. Use it to compare your own nights, not as a measurement."
             : "Numbers are estimates and describe only this night. Other things can change how you sleep. This is not medical advice.")
            .font(.footnote).foregroundStyle(Palette.creamMuted)
    }
}

// MARK: - Pieces

private struct ReportTile: View {
    let title: String
    let value: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).font(.subheadline).foregroundStyle(Palette.sage)
                .accessibilityHidden(true)
            Text(value).font(.serif(.title2, weight: .semibold)).monospacedDigit().foregroundStyle(Palette.cream)
                .minimumScaleFactor(0.7)
            Text(title).font(.footnote).foregroundStyle(Palette.creamMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Palette.midnightHigh.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Bed-to-wake bar. For microphone nights the estimated sleep span is filled; otherwise the whole window is
/// shown as one bar (no sleep span is claimed when none was recorded).
private struct NightTimeline: View {
    let night: Night

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let total = max(1, night.wakeTime.timeIntervalSince(night.bedtime))
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.slate.opacity(0.28))
                    if night.source == .microphone, let a = night.estimatedSleepStart, let b = night.estimatedSleepEnd {
                        let x = geo.size.width * CGFloat(max(0, a.timeIntervalSince(night.bedtime)) / total)
                        let w = geo.size.width * CGFloat(max(0, b.timeIntervalSince(a)) / total)
                        Capsule().fill(Palette.sage).frame(width: max(6, min(w, geo.size.width - x))).offset(x: x)
                    } else if night.hasAsleepData {
                        let w = geo.size.width * CGFloat(min(1, Double(night.durationMinutes) / Double(max(1, night.windowMinutes))))
                        Capsule().fill(Palette.sage).frame(width: max(6, w))
                    }
                }
            }
            .frame(height: 14)
            HStack {
                Text(Fmt.time(night.bedtime))
                Spacer()
                Text(Fmt.time(night.wakeTime))
            }
            .font(.caption).monospacedDigit().foregroundStyle(Palette.creamMuted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("From \(Fmt.time(night.bedtime)) to \(Fmt.time(night.wakeTime)), \(Fmt.spokenDuration(night.windowMinutes))")
    }
}

/// Only built when the source recorded stages.
private struct StagesCard: View {
    let stages: SleepStages

    private var rows: [(String, Int, Color)] {
        [("Core", stages.coreMinutes, Palette.slate),
         ("Deep", stages.deepMinutes, Palette.sage),
         ("REM", stages.remMinutes, Palette.cream),
         ("Awake", stages.awakeMinutes, Palette.caution)]
    }

    var body: some View {
        let total = max(1, rows.map(\.1).reduce(0, +))
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Sleep stages")
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(rows, id: \.0) { row in
                        Rectangle().fill(row.2)
                            .frame(width: max(0, geo.size.width * CGFloat(row.1) / CGFloat(total) - 2))
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 14)
            .accessibilityHidden(true)
            ForEach(rows, id: \.0) { row in
                HStack(spacing: 10) {
                    Circle().fill(row.2).frame(width: 10, height: 10).accessibilityHidden(true)
                    Text(row.0).foregroundStyle(Palette.cream)
                    Spacer()
                    Text("\(Fmt.duration(row.1)) · \(Int((Double(row.1) / Double(total) * 100).rounded()))%")
                        .monospacedDigit().foregroundStyle(Palette.creamMuted)
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
            Text("Recorded by the device or app that supplied this night.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
        }
        .card()
    }
}
