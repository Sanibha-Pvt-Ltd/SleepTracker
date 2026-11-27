import SwiftUI

/// Microphone tracking controls and outcomes on the Tonight tab.
struct SleepTrackingCard: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if store.recorder.isRecording, let s = store.sleepSession {
                recording(s)
            } else if store.hasInterruptedSession, let s = store.sleepSession {
                interrupted(s)
            } else {
                if let outcome = store.sleepTrackingOutcome { outcomeView(outcome) }
                idle
            }
        }
        .card()
    }

    private func header(_ symbol: String, _ eyebrow: String, tint: Color = Palette.sage) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.footnote).foregroundStyle(tint).accessibilityHidden(true)
            Eyebrow(eyebrow)
        }
    }

    private func recording(_ s: SleepSession) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header("waveform", "Tracking sleep")
            Text("Listening since \(Fmt.time(s.startedAt))")
                .font(.serif(.title3)).foregroundStyle(Palette.cream)
            Text("No audio is saved, only how many sounds were picked up each minute.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
            Button("Open sleep mode") { store.showSleepMode = true }.buttonStyle(SecondaryButtonStyle())
            Button("I'm awake: save my night") { store.stopSleepTracking() }.buttonStyle(PrimaryButtonStyle())
        }
    }

    private func interrupted(_ s: SleepSession) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header("exclamationmark.triangle", "Recording stopped early", tint: Palette.caution)
            Text("Tonight was closed during the night")
                .font(.serif(.title3)).foregroundStyle(Palette.cream)
            Text("\(Fmt.duration(s.minutes.count)) was recorded from \(Fmt.time(s.startedAt)). You can save an estimate from that, or discard it.")
                .font(.subheadline).foregroundStyle(Palette.creamMuted)
            Button("Save what was recorded") { store.finishInterruptedSession() }.buttonStyle(PrimaryButtonStyle())
            Button("Discard", role: .destructive) { store.discardSleepSession() }
                .buttonStyle(LinkButtonStyle()).foregroundStyle(Palette.caution)
        }
    }

    @ViewBuilder private func outcomeView(_ o: SleepTrackingOutcome) -> some View {
        switch o {
        case .saved(let n):
            VStack(alignment: .leading, spacing: 6) {
                Label("Night saved", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium)).foregroundStyle(Palette.sage)
                Text("About \(Fmt.duration(n.durationMinutes)) asleep (estimated from sound), \(Fmt.plural(n.awakenings ?? 0, "awake period")).")
                    .font(.subheadline).foregroundStyle(Palette.cream)
            }
        case .keptExisting(let n):
            VStack(alignment: .leading, spacing: 6) {
                Label("Kept your existing night", systemImage: "info.circle")
                    .font(.subheadline.weight(.medium)).foregroundStyle(Palette.cream)
                Text(n.source == .manual || n.isCorrected
                     ? "You'd already entered this night yourself, so the sound estimate wasn't used."
                     : "\(n.source.label) already has time-asleep data for this night, which is usually more accurate.")
                    .font(.subheadline).foregroundStyle(Palette.creamMuted)
            }
        case .noSleepDetected(let minutes):
            VStack(alignment: .leading, spacing: 6) {
                Label("Couldn't estimate sleep", systemImage: "questionmark.circle")
                    .font(.subheadline.weight(.medium)).foregroundStyle(Palette.caution)
                Text("\(Fmt.duration(minutes)) was recorded, but there wasn't a long enough quiet stretch to estimate sleep. Nothing was saved. You can log the night by hand.")
                    .font(.subheadline).foregroundStyle(Palette.creamMuted)
            }
        }
        HairlineDivider()
    }

    private var idle: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("waveform", "Sleep tracking")
            Text("Track tonight with your iPhone")
                .font(.serif(.title3)).foregroundStyle(Palette.cream)
            Text("Leave your phone near the bed, ideally charging. Tonight listens for sound and movement to estimate when you slept. It keeps only per-minute counts and never saves audio.")
                .font(.subheadline).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            if store.healthConnected {
                Label("Apple Health is connected. If your watch records the night, that's used instead.", systemImage: "heart.text.square")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
            }
            if let err = store.sleepTrackingError {
                Label(err, systemImage: "mic.slash").font(.footnote).foregroundStyle(Palette.caution)
            }
            Button("Start sleep tracking") { Task { await store.startSleepTracking() } }
                .buttonStyle(SecondaryButtonStyle())
        }
    }
}
