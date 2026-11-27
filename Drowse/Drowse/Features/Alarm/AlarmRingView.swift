import SwiftUI

/// Full-screen ringing UI shown in its own window while an alarm is sounding.
struct AlarmRingView: View {
    private var coordinator: SmartAlarmCoordinator { SmartAlarmCoordinator.shared }
    private var player: AlarmTonePlayer { AlarmTonePlayer.shared }
    @State private var pulse = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.32, green: 0.22, blue: 0.48), Palette.night],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            RadialGradient(colors: [Palette.accentWarm.opacity(0.35), .clear], center: .top, startRadius: 20, endRadius: 420)
                .ignoresSafeArea()

            if let ring = coordinator.ringing {
                VStack(spacing: 18) {
                    Spacer()
                    ZStack {
                        Circle().fill(Palette.accentWarm.opacity(0.12)).frame(width: 210, height: 210)
                            .scaleEffect(pulse ? 1.15 : 0.85)
                        Circle().fill(Palette.accentWarm.opacity(0.2)).frame(width: 150, height: 150)
                            .scaleEffect(pulse ? 1.08 : 0.92)
                        Image(systemName: "sun.max.fill").font(.system(size: 58)).foregroundStyle(Palette.accentWarm)
                    }
                    .onAppear { withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) { pulse = true } }

                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(ctx.date.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 76, weight: .thin, design: .rounded).monospacedDigit())
                            .foregroundStyle(Palette.text)
                    }
                    Text(ring.alarm.displayLabel)
                        .font(.title2.weight(.semibold)).foregroundStyle(Palette.text)
                    Text(subtitle(for: ring))
                        .font(.callout).foregroundStyle(Palette.textMuted)
                        .multilineTextAlignment(.center).padding(.horizontal, 32)

                    HStack(spacing: 8) {
                        Image(systemName: "speaker.wave.1.fill")
                        ProgressView(value: player.level).tint(Palette.accentWarm).frame(width: 110)
                        Text("rising gently").font(.caption)
                    }
                    .foregroundStyle(Palette.textFaint)

                    Spacer()

                    VStack(spacing: 12) {
                        if ring.alarm.snoozeMinutes > 0 {
                            Button { coordinator.snooze() } label: {
                                Text("Snooze \(ring.alarm.snoozeMinutes) min")
                                    .font(.headline).foregroundStyle(Palette.text)
                                    .frame(maxWidth: .infinity, minHeight: Metrics.control)
                                    .background(Palette.cardRaised, in: Capsule())
                            }
                            .accessibilityIdentifier("ring.snooze")
                        }
                        Button("Stop") { coordinator.stopRinging() }
                            .buttonStyle(PrimaryButtonStyle())
                            .accessibilityIdentifier("ring.stop")
                    }
                    .padding(.horizontal, Metrics.margin)
                    .padding(.bottom, 24)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func subtitle(for ring: SmartAlarmCoordinator.Ring) -> String {
        switch ring.reason {
        case .scheduled: return "Good morning. It is time to wake up."
        case .lightSleep: return "You were stirring inside your wake window, so Drowse woke you a little early at a lighter moment of sleep."
        case .snoozed: return "Snooze is over. Ready to get up?"
        case .test: return "This is a test of your alarm."
        }
    }
}
