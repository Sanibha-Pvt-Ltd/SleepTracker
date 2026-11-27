import Charts
import SwiftUI

/// Morning report / per-night detail.
struct SleepReportView: View {
    let nightID: UUID

    private let store = SleepStore.shared
    @State private var player = SleepClipPlayer()
    @State private var confirmDelete = false
    @State private var savingToHealth = false
    @State private var healthFailed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let night = store.night(nightID) {
                content(night)
            } else {
                Text("This night was deleted.").foregroundStyle(Palette.textMuted)
            }
        }
        .nightScreen()
        .navigationTitle("Sleep Report")
        .navigationBarTitleDisplayMode(.inline)
        #if DEBUG
        .toolbar {
            if let night = store.night(nightID), night.summary.hasAudio {
                NavigationLink { SleepObservationDebugView(night: night) } label: { Image(systemName: "waveform.path.ecg") }
                    .accessibilityLabel("Observation debug report")
                    .accessibilityIdentifier("observationDebugLink")
            }
        }
        #endif
        .onDisappear { player.stop() }
    }

    private func content(_ night: SleepNight) -> some View {
        let s = night.summary
        return ScrollViewReader { proxy in ScrollView {
            VStack(spacing: Metrics.gap) {
                header(night)
                if let stop = night.recordingStop { stopNotice(stop) }
                if !s.hasAudio { timeOnlyNotice }
                if s.hasAudio {
                    if night.hasStageData { scoreCard(s) } else if let rs = night.restScore { restScoreCard(rs) }
                    statGrid(night)
                    stagesCard(night).id("stages")
                    NavigationLink { SleepReanalysisView(nightID: night.id) } label: {
                        Label("Reanalyse saved night (experimental)", systemImage: "arrow.triangle.2.circlepath")
                            .frame(maxWidth: .infinity, minHeight: Metrics.control)
                    }
                    .foregroundStyle(Palette.accent).card(padding: 0)
                    .accessibilityIdentifier("reanalyseLink")
                    snoreCard(night).id("snore")
                    clipsCard(night).id("clips")
                    eventsCard(s).id("events")
                } else {
                    statGrid(night)
                }
                healthCard(night)
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label("Delete This Night", systemImage: "trash").frame(maxWidth: .infinity, minHeight: Metrics.control)
                }
                .foregroundStyle(Palette.warn)
                .card(padding: 0)
                .confirmationDialog("Delete this night?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete Night and Clips", role: .destructive) {
                        player.stop()
                        store.delete(night.id)
                        dismiss()
                    }
                } message: {
                    Text("The report, snore clips and any Apple Health entries Drowse saved for it will be removed.")
                }
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.vertical, Metrics.gap)
        }
        .onAppear {
            #if DEBUG
            // `-fakeScroll <stages|snore|clips|events>` scrolls to a section for screenshots.
            if let target = UserDefaults.standard.string(forKey: "fakeScroll") { proxy.scrollTo(target, anchor: .top) }
            #endif
        }
        }
    }

    // MARK: Sections

    private func header(_ night: SleepNight) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(night.end.formatted(.dateTime.weekday(.wide).month().day()))
                .font(.title2.weight(.bold)).foregroundStyle(Palette.text)
            Text("\(night.start.formatted(date: .omitted, time: .shortened)) – \(night.end.formatted(date: .omitted, time: .shortened))  ·  \(SleepFormat.hoursMinutes(night.duration)) \(night.recordingStop == nil ? "in bed" : "session")")
                .font(.subheadline).foregroundStyle(Palette.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var timeOnlyNotice: some View {
        Label("This night was tracked without sound analysis, so only the time in bed is available.", systemImage: "mic.slash")
            .font(.subheadline).foregroundStyle(Palette.textMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
    }

    /// Tracking ended because Drowse stopped running. The missing interval is shown as such, never as sleep.
    private func stopNotice(_ stop: SleepRecordingStop) -> some View {
        let t = Date.FormatStyle(date: .omitted, time: .shortened)
        let gap = Int((stop.gapEnd.timeIntervalSince(stop.lastRecorded) / 60).rounded())
        return VStack(alignment: .leading, spacing: 6) {
            Label("Recording stopped early", systemImage: "exclamationmark.triangle.fill")
                .font(.headline).foregroundStyle(Palette.warn)
            Text("Drowse stopped running at \(stop.lastRecorded.formatted(t)) and was reopened at \(stop.noticedAt.formatted(t)). \(stop.lastRecorded.formatted(t))–\(stop.gapEnd.formatted(t)) (\(SleepFormat.duration(minutes: gap))) was not recorded and is shown as No data, not as sleep.")
                .font(.subheadline).foregroundStyle(Palette.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityIdentifier("recordingStopNotice")
    }

    private func scoreCard(_ s: SleepSummary) -> some View {
        HStack(spacing: 20) {
            SleepScoreRing(score: s.score)
            if let p = s.scoreParts {
                VStack(spacing: 8) {
                    scoreRow("Duration", p.duration, of: 50)
                    scoreRow("Efficiency", p.efficiency, of: 25)
                    scoreRow("Snoring", p.snoring, of: 15)
                    scoreRow("Fell asleep", p.latency, of: 10)
                }
            }
        }
        .card()
    }

    /// Score from measurements only (recorded time, calm minutes, snoring). Makes no claim about sleep stages or sleep time.
    private func restScoreCard(_ r: RestScore) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 20) {
                SleepScoreRing(score: r.total)
                VStack(spacing: 8) {
                    scoreRow("Recorded vs goal", r.duration, of: 50)
                    scoreRow("Calm minutes", r.calm, of: 30)
                    scoreRow("Snoring", r.snoring, of: 20)
                }
            }
            Text("Rest score: \(SleepFormat.duration(minutes: r.recordedMinutes)) recorded of your \(SleepFormat.duration(minutes: r.goalMinutes)) goal, \(r.activeMinutes) min with movement or speech, \(r.snoreMinutes) min of snoring. It is based on what the phone measured, not on sleep stages, and \"calm\" does not mean asleep.")
                .font(.caption2).foregroundStyle(Palette.textFaint)
        }
        .card()
        .accessibilityIdentifier("restScoreCard")
    }

    private func scoreRow(_ title: String, _ value: Double, of max: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.caption).foregroundStyle(Palette.textMuted)
                Spacer()
                Text("\(Int(value.rounded()))/\(Int(max))").font(.caption.monospacedDigit()).foregroundStyle(Palette.textFaint)
            }
            ProgressView(value: value, total: max).tint(Palette.accent)
        }
    }

    private func statGrid(_ night: SleepNight) -> some View {
        let s = night.summary
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return LazyVGrid(columns: columns, spacing: 12) {
            if !s.hasAudio {
                SleepStatTile(icon: "bed.double.fill", title: "Time in bed", value: SleepFormat.duration(minutes: s.inBedMinutes))
            } else if night.hasStageData {
                SleepStatTile(icon: "bed.double.fill", title: "Time asleep", value: SleepFormat.duration(minutes: s.asleepMinutes))
                SleepStatTile(icon: "gauge.with.needle", title: "Efficiency", value: SleepFormat.percent(s.efficiency))
                SleepStatTile(icon: "hourglass", title: "Fell asleep in", value: SleepFormat.duration(minutes: s.latencyMinutes))
                SleepStatTile(icon: "waveform.path", title: "Snoring", value: snoreValue(s))
                SleepStatTile(icon: "moon.stars.fill", title: night.stageSource == .legacyRules ? "Deep (legacy est.)" : "Deep", value: SleepFormat.duration(minutes: s.deepMinutes))
                SleepStatTile(icon: "sun.haze.fill", title: "Awakenings", value: "\(s.awakenings)")
            } else {
                // Observations only: session, recorded and estimated-sleep durations are kept apart.
                SleepStatTile(icon: "bed.double.fill", title: night.recordingStop == nil ? "Time in bed" : "Session", value: SleepFormat.duration(minutes: night.sessionMinutes))
                SleepStatTile(icon: "mic.fill", title: "Recorded", value: SleepFormat.duration(minutes: night.recordedMinutes))
                if let sleep = night.estimatedSleepMinutes {
                    SleepStatTile(icon: "moon.zzz.fill", title: "Estimated sleep", value: SleepFormat.duration(minutes: sleep))
                }
                SleepStatTile(icon: "waveform.path", title: "Snoring", value: snoreValue(s))
            }
        }
    }

    private func snoreValue(_ s: SleepSummary) -> String {
        s.snoreMinutes == 0 ? "None" : "\(SleepFormat.duration(minutes: s.snoreMinutes)) · \(SleepFormat.percent(s.snoreFraction))"
    }

    @ViewBuilder
    private func stagesCard(_ night: SleepNight) -> some View {
        let s = night.summary
        VStack(alignment: .leading, spacing: 12) {
            switch night.stageSource {
            case .legacyRules:
                SleepSectionTitle(title: "Sleep stages", subtitle: SleepAnalyzer.legacyLabel)
                SleepHypnogramChart(night: night)
                stageLegend(s, includeREM: false)
                Text("Recorded by an earlier version of Drowse. Quiet, still minutes were treated as deeper sleep, which was never checked against a sleep study, so these stages may be wrong.")
                    .font(.caption2).foregroundStyle(Palette.textFaint)
            case .provider(let provider):
                SleepSectionTitle(title: "Sleep stages", subtitle: "Estimated by \(provider.label) from sound — not a medical measurement")
                SleepHypnogramChart(night: night)
                stageLegend(s, includeREM: true)
            case .unavailable where night.hasBreathMeasurements:
                SleepStageRuleSection(night: night)
            case .unavailable(let reason):
                SleepSectionTitle(title: "Sleep stages unavailable", subtitle: reason == .pending ? "Calculating…" : nil)
                Text(reason.message + " This night was recorded before Drowse measured breathing, so stages cannot be estimated for it. Quiet minutes are not treated as sleep stages.")
                    .font(.subheadline).foregroundStyle(Palette.textMuted)
                if s.unknownMinutes > 0 { legend(.unknown, minutes: s.unknownMinutes) }
            case .notApplicable:
                EmptyView()
            }
        }
        .card()
    }

    private func stageLegend(_ s: SleepSummary, includeREM: Bool) -> some View {
        HStack(spacing: 16) {
            legend(.awake, minutes: s.awakeMinutes)
            if includeREM { legend(.rem, minutes: s.remMinutes) }
            legend(.light, minutes: s.lightMinutes)
            legend(.deep, minutes: s.deepMinutes)
            if s.unknownMinutes > 0 { legend(.unknown, minutes: s.unknownMinutes) }
        }
    }

    private func legend(_ phase: SleepPhase, minutes: Int) -> some View {
        HStack(spacing: 6) {
            Circle().fill(phase.color).frame(width: 9, height: 9)
            Text("\(phase.label) \(SleepFormat.duration(minutes: minutes))").font(.caption).foregroundStyle(Palette.textMuted)
        }
    }

    private func snoreCard(_ night: SleepNight) -> some View {
        let s = night.summary
        return VStack(alignment: .leading, spacing: 12) {
            SleepSectionTitle(title: "Snoring timeline", subtitle: s.snoreMinutes == 0 ? "No snoring detected" : "\(SleepFormat.duration(minutes: s.snoreMinutes)) of snoring (\(SleepFormat.percent(s.snoreFraction)) of \(night.hasStageData ? "your sleep" : "the recording"))")
            SleepSnoreChart(night: night)
            HStack(spacing: 16) {
                HStack(spacing: 6) { Circle().fill(Palette.warn).frame(width: 9, height: 9); Text("Snoring").font(.caption).foregroundStyle(Palette.textMuted) }
                HStack(spacing: 6) { Circle().fill(Palette.accent.opacity(0.4)).frame(width: 9, height: 9); Text("Room loudness").font(.caption).foregroundStyle(Palette.textMuted) }
            }
        }
        .card()
    }

    private func clipsCard(_ night: SleepNight) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SleepSectionTitle(title: "Snore clips", subtitle: night.clips.isEmpty ? nil : "\(night.clips.count) saved on this device")
            if night.clips.isEmpty {
                Text(night.summary.snoreMinutes == 0 ? "No snoring was detected, so no clips were recorded." : "No clips were saved for this night. Turn on “Save snore clips” on the Sleep tab to keep them.")
                    .font(.subheadline).foregroundStyle(Palette.textMuted)
            }
            ForEach(night.clips) { clip in
                let url = store.clipURL(night: night, clip: clip)
                HStack(spacing: 12) {
                    Button { player.toggle(clip: clip, url: url) } label: {
                        Image(systemName: player.playingID == clip.id ? "stop.circle.fill" : "play.circle.fill")
                            .font(.system(size: 34)).foregroundStyle(Palette.accent)
                    }
                    .accessibilityLabel(player.playingID == clip.id ? "Stop clip" : "Play clip")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(clip.date.formatted(date: .omitted, time: .shortened)).font(.subheadline.weight(.medium)).foregroundStyle(Palette.text)
                        Text("\(Int(clip.duration.rounded())) s · \(SleepFormat.percent(Double(clip.confidence))) confidence").font(.caption).foregroundStyle(Palette.textFaint)
                    }
                    Spacer()
                    Button(role: .destructive) {
                        if player.playingID == clip.id { player.stop() }
                        store.deleteClip(clip.id, in: night.id)
                    } label: { Image(systemName: "trash").foregroundStyle(Palette.textFaint) }
                    .accessibilityLabel("Delete clip")
                }
            }
            if player.failed {
                Text("That clip couldn't be played.").font(.caption).foregroundStyle(Palette.warn)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func eventsCard(_ s: SleepSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SleepSectionTitle(title: "Noise & movement")
            HStack {
                eventStat("\(s.movementEvents)", "movement / noise events")
                eventStat("\(s.coughs)", "coughs & sneezes")
                eventStat(SleepFormat.duration(minutes: s.speechMinutes), "talking")
            }
        }
        .card()
    }

    private func eventStat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.weight(.semibold)).foregroundStyle(Palette.text)
            Text(label).font(.caption2).multilineTextAlignment(.center).foregroundStyle(Palette.textFaint)
        }
        .frame(maxWidth: .infinity)
    }

    private func healthCard(_ night: SleepNight) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            healthRow(night)
            if healthFailed {
                Text("Couldn't save to Apple Health. Allow Drowse to write Sleep in Settings › Health › Data Access & Devices.")
                    .font(.caption).foregroundStyle(Palette.warn)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func healthRow(_ night: SleepNight) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "heart.fill").foregroundStyle(Palette.warn)
            if night.savedToHealth {
                Text("Saved to Apple Health").font(.subheadline).foregroundStyle(Palette.textMuted)
                Spacer()
            } else if !SleepHealth.isAvailable {
                Text("Apple Health isn't available on this device.").font(.subheadline).foregroundStyle(Palette.textMuted)
                Spacer()
            } else {
                Text("Not saved to Apple Health").font(.subheadline).foregroundStyle(Palette.textMuted)
                Spacer()
                Button(savingToHealth ? "Saving…" : "Save") {
                    savingToHealth = true
                    Task {
                        if await SleepHealth.requestAuthorization(), await SleepHealth.save(night) {
                            store.markSavedToHealth(night.id)
                            healthFailed = false
                        } else {
                            healthFailed = true
                        }
                        savingToHealth = false
                    }
                }
                .font(.subheadline.weight(.semibold))
                .disabled(savingToHealth)
            }
        }
    }
}
