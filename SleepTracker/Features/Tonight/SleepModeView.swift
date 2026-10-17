import SwiftUI

/// Full-screen, very dim view shown while the microphone is listening overnight.
struct SleepModeView: View {
    @Environment(AppStore.self) private var store
    @State private var confirmCancel = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            RadialGradient(colors: [Palette.slate.opacity(0.12), .clear], center: .top, startRadius: 0, endRadius: 420)
                .ignoresSafeArea().accessibilityHidden(true)

            VStack(spacing: 28) {
                Spacer(minLength: 20)
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    VStack(spacing: 10) {
                        Text(context.date.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 76, weight: .light, design: .serif)).monospacedDigit()
                            .minimumScaleFactor(0.5).lineLimit(1)
                            .foregroundStyle(Palette.cream.opacity(0.85))
                        if let s = store.sleepSession {
                            let elapsed = Int(context.date.timeIntervalSince(s.startedAt) / 60)
                            Text("Tracking since \(Fmt.time(s.startedAt)) · \(Fmt.duration(elapsed))")
                                .font(.subheadline).monospacedDigit().foregroundStyle(Palette.creamMuted)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }

                status

                Text("Put your iPhone near the bed, ideally plugged in. You can lock the screen; listening continues.")
                    .font(.footnote).multilineTextAlignment(.center).foregroundStyle(Palette.creamMuted)
                    .padding(.horizontal, 24)

                Spacer(minLength: 20)

                VStack(spacing: 12) {
                    Button("I'm awake: save my night") { store.stopSleepTracking() }
                        .buttonStyle(PrimaryButtonStyle())
                    Button("Hide") { store.showSleepMode = false }
                        .buttonStyle(SecondaryButtonStyle())
                    Button("Cancel recording", role: .destructive) { confirmCancel = true }
                        .buttonStyle(LinkButtonStyle()).foregroundStyle(Palette.caution)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            }
            .frame(maxWidth: 520)
        }
        .preferredColorScheme(.dark)
        .confirmationDialog("Cancel tonight's recording?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Discard recording", role: .destructive) { store.discardSleepSession() }
            Button("Keep listening", role: .cancel) {}
        } message: {
            Text("Nothing from tonight will be saved.")
        }
    }

    @ViewBuilder private var status: some View {
        if store.recorder.isInterrupted {
            Label("Paused by iOS (for example, a call). Listening resumes automatically.", systemImage: "pause.circle")
                .font(.subheadline).foregroundStyle(Palette.caution).multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        } else {
            Label("Listening · no audio is saved", systemImage: "waveform")
                .font(.subheadline.weight(.medium)).foregroundStyle(Palette.sage)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Capsule().fill(Palette.sage.opacity(0.10)))
                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: true)
        }
    }
}

/// Per-minute sound activity across a microphone night, with the estimated sleep span shaded.
struct SoundActivityChart: View {
    let night: Night

    var body: some View {
        let minutes = night.soundActivity ?? []
        let peak = max(6, minutes.max() ?? 0)
        let start = night.bedtime
        let sleepFrom = night.estimatedSleepStart.map { $0.timeIntervalSince(start) / 60 }
        let sleepTo = night.estimatedSleepEnd.map { $0.timeIntervalSince(start) / 60 }
        VStack(alignment: .leading, spacing: 6) {
            Canvas { ctx, size in
                guard !minutes.isEmpty else { return }
                let step = size.width / CGFloat(minutes.count)
                if let a = sleepFrom, let b = sleepTo {
                    let rect = CGRect(x: CGFloat(a) * step, y: 0, width: CGFloat(b - a) * step, height: size.height)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 6), with: .color(Palette.slate.opacity(0.14)))
                }
                for (i, v) in minutes.enumerated() where v > 0 {
                    let h = max(2, size.height * CGFloat(v) / CGFloat(peak))
                    ctx.fill(Path(CGRect(x: CGFloat(i) * step, y: size.height - h, width: max(1, step * 0.8), height: h)),
                             with: .color(Palette.sage.opacity(0.85)))
                }
            }
            .frame(height: 90)
            HStack {
                Text(Fmt.time(night.bedtime))
                Spacer()
                Text(Fmt.time(night.wakeTime))
            }
            .font(.caption2).monospacedDigit().foregroundStyle(Palette.creamMuted)
            HStack(spacing: 14) {
                legend(Palette.sage, "Sound events")
                legend(Palette.slate.opacity(0.5), "Estimated asleep")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sound activity through the night")
        .accessibilityValue(summary)
    }

    private var summary: String {
        var parts: [String] = []
        if let a = night.estimatedSleepStart, let b = night.estimatedSleepEnd {
            parts.append("Estimated asleep from \(Fmt.time(a)) to \(Fmt.time(b))")
        }
        if let n = night.awakenings { parts.append(Fmt.plural(n, "awake period")) }
        return parts.joined(separator: ". ")
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 10, height: 8)
            Text(t).font(.caption2).foregroundStyle(Palette.creamMuted)
        }
    }
}
