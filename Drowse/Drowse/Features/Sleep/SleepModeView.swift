import SwiftUI

/// Full-screen dark clock shown while tracking. Screen stays awake, brightness is dimmed, one big Stop button.
struct SleepModeView: View {
    let onFinish: (SleepFinishResult) -> Void

    private let session = SleepSession.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmShort = false
    @State private var confirmStop = false
    @State private var brightTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 28) {
                Spacer(minLength: 20)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(spacing: 6) {
                        Text(context.date.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 78, weight: .thin, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Palette.textMuted)
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                        Text(context.date.formatted(.dateTime.weekday(.wide).month().day()))
                            .font(.subheadline).foregroundStyle(Palette.textFaint)
                    }
                }
                trackingStatus
                Spacer()
                if let notice = session.notice {
                    Label(notice, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(Palette.accentWarm.opacity(0.8))
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, Metrics.margin)
                }
                Text("Tap the screen to brighten it briefly.")
                    .font(.caption).foregroundStyle(Palette.textFaint.opacity(0.7))
                Button(action: stopTapped) {
                    Label("Stop", systemImage: "stop.fill")
                        .font(.title3.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .foregroundStyle(Palette.text)
                        .background(Palette.cardRaised.opacity(0.8), in: Capsule())
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.bottom, 24)
                .accessibilityHint("Ends sleep tracking and shows your report")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { brighten() }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear { SleepScreen.dim() }
        .onDisappear { brightTask?.cancel(); SleepScreen.restore() }
        .onChange(of: scenePhase) { _, phase in
            // Hand brightness back to the system while the app is not on screen; re-dim when it returns.
            if phase == .active, session.isRunning { SleepScreen.dim() } else if phase != .active { SleepScreen.restore() }
        }
        .confirmationDialog("Under 20 minutes", isPresented: $confirmShort, titleVisibility: .visible) {
            Button("Discard Session", role: .destructive) { finish(discard: true) }
            Button("Keep Tracking", role: .cancel) {}
        } message: {
            Text("That's too short to produce a reliable sleep report, so it won't be saved.")
        }
        .confirmationDialog("Stop sleep tracking?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Stop and Save Night", role: .destructive) { finish(discard: false) }
            Button("Keep Tracking", role: .cancel) {}
        } message: {
            Text("This ends tonight's tracking. Tap Keep Tracking if the screen was touched by accident.")
        }
    }

    private var trackingStatus: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(session.mode == .audio ? Palette.good : Palette.accentWarm).frame(width: 8, height: 8)
                Text(session.mode == .audio ? "Listening for snoring and movement" : "Tracking bedtime only")
                    .font(.subheadline).foregroundStyle(Palette.textMuted)
            }
            Text("In bed \(SleepFormat.hoursMinutes(session.elapsed))")
                .font(.subheadline.monospacedDigit()).foregroundStyle(Palette.textFaint)
            if session.mode == .audio {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.cardRaised.opacity(0.5))
                        Capsule().fill(session.isSnoringNow ? Palette.warn.opacity(0.8) : Palette.accent.opacity(0.6))
                            .frame(width: max(6, geo.size.width * CGFloat(session.liveLevel)))
                            .animation(.easeOut(duration: 0.4), value: session.liveLevel)
                    }
                }
                .frame(width: 180, height: 6)
                HStack(spacing: 14) {
                    if session.isSnoringNow { Label("Snoring", systemImage: "waveform").foregroundStyle(Palette.warn.opacity(0.9)) }
                    if session.snoreClipCount > 0 { Label("\(session.snoreClipCount) clips", systemImage: "record.circle").foregroundStyle(Palette.textFaint) }
                }
                .font(.caption)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func brighten() {
        SleepScreen.raise()
        brightTask?.cancel()
        brightTask = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { SleepScreen.dim() }
        }
    }

    private func stopTapped() {
        if session.isTooShortToSave { confirmShort = true } else { confirmStop = true }
    }

    private func finish(discard: Bool) {
        let result = session.finish(discard: discard)
        onFinish(result)
        dismiss()
    }
}
