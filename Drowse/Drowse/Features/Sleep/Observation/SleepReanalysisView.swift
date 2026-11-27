import SwiftUI

/// "Reanalyse saved night": runs the current phone-only stage rules again on a saved night's stored measurements and
/// shows the result, labelled experimental. The night and its original analysis are never changed; results are kept as
/// separate versions and never exported to Apple Health.
struct SleepReanalysisView: View {
    let nightID: UUID
    private let store = SleepStore.shared
    private let results = SleepReanalysisStore.shared
    @State private var result: SleepReanalysis?
    @State private var note: String?
    @State private var versionCount = 0
    @State private var recomputing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.gap) {
                if let night = store.night(nightID) {
                    content(night)
                } else {
                    Text("This night was deleted.").foregroundStyle(Palette.textMuted)
                }
            }
            .padding(.horizontal, Metrics.margin).padding(.vertical, Metrics.gap)
        }
        .nightScreen()
        .navigationTitle("Reanalysis")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            result = results.latest(for: nightID)
            versionCount = results.versions(for: nightID).count
        }
    }

    @ViewBuilder private func content(_ night: SleepNight) -> some View {
        Text("Experimental — unvalidated")
            .font(.caption.weight(.bold)).foregroundStyle(Palette.warn)
            .accessibilityIdentifier("reanalysisBadge")
        Button {
            let out = results.reanalyse(night)
            result = out.result
            versionCount = results.versions(for: nightID).count
            note = out.isNewVersion ? "Saved as version \(out.result.version)." : "Same result as version \(out.result.version); nothing new was saved."
        } label: {
            Label(result == nil ? "Reanalyse saved night" : "Reanalyse again", systemImage: "arrow.triangle.2.circlepath")
                .frame(maxWidth: .infinity, minHeight: Metrics.control)
        }
        .foregroundStyle(Palette.accent).card(padding: 0)
        .accessibilityIdentifier("reanalyseButton")
        if SleepReanalysisStore.rawAudioSegments(for: nightID) > 0 {
            Button {
                recomputing = true
                note = "Recomputing breathing from the saved audio…"
                let id = night.id, start = night.start, minutes = night.bins.count
                Task {
                    let out = await Task.detached(priority: .utility) { try? AudioReprocessor.recomputeBreathing(nightID: id, nightStart: start, minutes: minutes) }.value
                    recomputing = false
                    guard let out else { note = "The saved audio could not be read."; return }
                    let r = results.reanalyse(night, recomputed: out)
                    result = r.result
                    versionCount = results.versions(for: nightID).count
                    note = r.isNewVersion ? "Breathing recomputed from audio. Saved as version \(r.result.version)." : "Same result as version \(r.result.version); nothing new was saved."
                }
            } label: {
                Label(recomputing ? "Recomputing…" : "Recompute breathing from saved audio", systemImage: "waveform.badge.magnifyingglass")
                    .frame(maxWidth: .infinity, minHeight: Metrics.control)
            }
            .disabled(recomputing)
            .foregroundStyle(Palette.accent).card(padding: 0)
            .accessibilityIdentifier("recomputeBreathingButton")
        }
        if let note { Text(note).font(.caption).foregroundStyle(Palette.textMuted).accessibilityIdentifier("reanalysisNote") }

        if let r = result { resultCards(night, r) } else {
            Text("Runs the stage rules again on the measurements saved for this night. The saved night, its audio clips and its original analysis are not changed.")
                .font(.subheadline).foregroundStyle(Palette.textMuted).card()
        }
    }

    @ViewBuilder private func resultCards(_ night: SleepNight, _ r: SleepReanalysis) -> some View {
        let t = Date.FormatStyle(date: .omitted, time: .shortened)
        let cmp = ReanalysisComparison.make(night: night, reanalysis: r)
        VStack(alignment: .leading, spacing: 8) {
            SleepSectionTitle(title: "Reanalysis v\(r.version)",
                              subtitle: "Engine \(r.engineVersion) · run \(r.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(versionCount) saved version\(versionCount == 1 ? "" : "s")")
            Text("Analysed \(r.analysedStart.formatted(t))–\(r.analysedEnd.formatted(t)) (\(SleepFormat.duration(minutes: r.analysedMinutes))). Nothing after the recording ended is analysed.")
                .font(.caption).foregroundStyle(Palette.textMuted)
            SleepStageRuleChart(outputs: r.outputs, start: r.analysedStart, end: r.analysedEnd)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                ForEach(RuleSleepStage.allCases, id: \.self) { s in
                    HStack(spacing: 6) {
                        Circle().fill(ruleStageColor(s)).frame(width: 9, height: 9)
                        Text("\(s.label) \(SleepFormat.duration(minutes: r.minutes(s)))").font(.caption).foregroundStyle(Palette.textMuted)
                    }
                }
            }
            .accessibilityElement(children: .combine).accessibilityIdentifier("reanalysisTotals")
            Text("Total \(r.totalOfStages) min = analysed timeline \(r.analysedMinutes) min\(cmp.totalsMatchTimeline ? "" : " — MISMATCH").")
                .font(.caption2).foregroundStyle(Palette.textFaint)
        }
        .card()

        VStack(alignment: .leading, spacing: 6) {
            SleepSectionTitle(title: "Compared with the saved analysis", subtitle: cmp.originalSource)
            ForEach(RuleSleepStage.allCases, id: \.self) { s in
                HStack {
                    Text(s.label).font(.caption).foregroundStyle(Palette.textMuted)
                    Spacer()
                    Text("\(cmp.originalMinutes.map { "\($0[s] ?? 0)m" } ?? "—")  →  \(cmp.reanalysedMinutes[s] ?? 0)m")
                        .font(.caption.monospacedDigit()).foregroundStyle(Palette.text)
                }
            }
            Text("The reanalysis is an experimental rules-based estimate. A number here is not verified sleep, and REM and Deep are hypotheses, not measurements.")
                .font(.caption2).foregroundStyle(Palette.textFaint)
        }
        .card()

        VStack(alignment: .leading, spacing: 6) {
            SleepSectionTitle(title: "Why minutes are unavailable", subtitle: "Rule ID · reason")
            ForEach(Array(r.unavailableReasons.enumerated()), id: \.offset) { _, u in
                Text("\(u.minutes) min · \(u.ruleID) · \(u.reason)").font(.caption).foregroundStyle(Palette.textMuted)
            }
        }
        .card().accessibilityIdentifier("reanalysisReasons")

        VStack(alignment: .leading, spacing: 6) {
            SleepSectionTitle(title: "What was recorded", subtitle: nil)
            let i = r.inputs
            Text("Session \(SleepFormat.duration(minutes: night.sessionMinutes)) · recorded \(SleepFormat.duration(minutes: night.recordedMinutes)) · analysed \(SleepFormat.duration(minutes: i.analysedMinutes))")
                .font(.caption).foregroundStyle(Palette.textMuted)
            Text("Minutes with audio levels \(i.minutesWithAudioSeconds), breath events \(i.minutesWithBreathEvents), rhythm \(i.minutesWithRhythm), motion \(i.minutesWithMotion), of \(i.analysedMinutes). Raw audio segments: \(i.rawAudioSegments). Snore clips: \(i.snoreClips).")
                .font(.caption).foregroundStyle(Palette.textMuted)
            if let ext = i.breathExtractor {
                Text("Breathing recomputed from audio with \(ext): minutes flagged as breathing \(i.detectedBefore ?? 0) → \(i.detectedAfter ?? 0) of \(i.analysedMinutes). More flagged minutes is not an improvement by itself; noise can be flagged too.")
                    .font(.caption).foregroundStyle(Palette.textMuted).accessibilityIdentifier("recomputeSummary")
            }
            ForEach(i.limitations, id: \.self) { Text("• \($0)").font(.caption).foregroundStyle(Palette.warn) }
        }
        .card().accessibilityIdentifier("reanalysisInputs")
        Text("Not saved to Apple Health.").font(.caption2).foregroundStyle(Palette.textFaint)
    }
}
