import SwiftUI

/// The "Meditation music" shelf on the Relax tab.
struct RelaxMusicSection: View {
    var onOpen: (RelaxMusicTrack) -> Void
    private var player: RelaxMusicPlayer { RelaxMusicPlayer.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Meditation music").font(.title3.weight(.semibold)).foregroundStyle(Palette.text)
                Text("Full-length tracks to play on their own. No mixing needed.")
                    .font(.footnote).foregroundStyle(Palette.textMuted)
            }
            VStack(spacing: 10) {
                ForEach(RelaxMusicLibrary.all) { track in
                    Button {
                        player.play(track)
                        onOpen(track)
                    } label: {
                        HStack(spacing: 14) {
                            ZStack {
                                LinearGradient(colors: track.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                                Image(systemName: playing(track) ? "waveform" : track.symbol)
                                    .font(.title3).foregroundStyle(.white.opacity(0.9))
                                    .symbolEffect(.variableColor.iterative, isActive: playing(track))
                            }
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title).font(.headline).foregroundStyle(Palette.text)
                                Text("\(track.minutes) min · \(track.artist)")
                                    .font(.footnote).foregroundStyle(Palette.textMuted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.textFaint)
                        }
                        .card(padding: 12)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func playing(_ track: RelaxMusicTrack) -> Bool {
        player.track?.id == track.id && player.isPlaying
    }
}

/// Full-screen player for one meditation track.
struct RelaxMusicPlayerView: View {
    let track: RelaxMusicTrack
    @Environment(\.dismiss) private var dismiss
    private var player: RelaxMusicPlayer { RelaxMusicPlayer.shared }
    @State private var scrubbing = false
    @State private var scrubTime: TimeInterval = 0

    var body: some View {
        VStack(spacing: 24) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down").font(.title3.weight(.semibold)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close")
                Spacer()
                Menu {
                    Section("Sleep timer") {
                        ForEach(RelaxMusicPlayer.timerOptions, id: \.self) { m in
                            Button("\(m) minutes") { player.setSleepTimer(minutes: m) }
                        }
                        if player.timerRemaining != nil {
                            Button("Turn off timer", role: .destructive) { player.setSleepTimer(minutes: nil) }
                        }
                    }
                } label: {
                    Image(systemName: player.timerRemaining == nil ? "moon.zzz" : "moon.zzz.fill")
                        .font(.title3).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Sleep timer")
            }
            .foregroundStyle(Palette.text)

            Spacer(minLength: 0)

            ZStack {
                LinearGradient(colors: track.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: track.symbol).font(.system(size: 80)).foregroundStyle(.white.opacity(0.85))
            }
            .frame(width: 240, height: 240)
            .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))

            VStack(spacing: 6) {
                Text(track.title).font(.title2.weight(.semibold)).foregroundStyle(Palette.text)
                Text(track.artist).font(.subheadline).foregroundStyle(Palette.textMuted)
                Text(track.blurb).font(.footnote).foregroundStyle(Palette.textFaint).multilineTextAlignment(.center)
                if let remaining = player.timerRemaining {
                    Label("Stops in \(Int(remaining / 60) + 1) min", systemImage: "moon.zzz.fill")
                        .font(.footnote).foregroundStyle(Palette.accent).padding(.top, 4)
                } else if player.endedBySleepTimer {
                    Text("Stopped by sleep timer").font(.footnote).foregroundStyle(Palette.accent).padding(.top, 4)
                }
            }
            .padding(.horizontal, Metrics.margin)

            VStack(spacing: 4) {
                Slider(value: Binding(
                    get: { scrubbing ? scrubTime : player.position },
                    set: { scrubTime = $0 }
                ), in: 0...max(1, player.duration)) { editing in
                    scrubbing = editing
                    if !editing { player.seek(to: scrubTime) }
                }
                .tint(Palette.accent)
                HStack {
                    Text(time(scrubbing ? scrubTime : player.position))
                    Spacer()
                    Text("-" + time(max(0, player.duration - (scrubbing ? scrubTime : player.position))))
                }
                .font(.caption.monospacedDigit()).foregroundStyle(Palette.textMuted)
            }
            .padding(.horizontal, Metrics.margin)

            HStack(spacing: 36) {
                Button { player.skip(by: -15) } label: {
                    Image(systemName: "gobackward.15").font(.title)
                }
                Button { player.togglePlayPause() } label: {
                    Image(systemName: player.hasFinished ? "arrow.counterclockwise.circle.fill"
                          : (player.isPlaying ? "pause.circle.fill" : "play.circle.fill"))
                        .font(.system(size: 72))
                }
                Button { player.skip(by: 15) } label: {
                    Image(systemName: "goforward.15").font(.title)
                }
            }
            .foregroundStyle(Palette.text)

            Button {
                player.repeats.toggle()
            } label: {
                Label(player.repeats ? "Repeat on" : "Repeat off", systemImage: player.repeats ? "repeat.circle.fill" : "repeat.circle")
                    .font(.subheadline)
                    .foregroundStyle(player.repeats ? Palette.accent : Palette.textMuted)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .nightScreen()
    }

    private func time(_ t: TimeInterval) -> String {
        let s = Int(max(0, t))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Compact bar shown at the bottom of the Relax tab while a track is loaded.
struct RelaxMusicMiniPlayer: View {
    var onOpen: (RelaxMusicTrack) -> Void
    private var player: RelaxMusicPlayer { RelaxMusicPlayer.shared }

    var body: some View {
        if let track = player.track {
            HStack(spacing: 12) {
                Button { onOpen(track) } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            LinearGradient(colors: track.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                            Image(systemName: track.symbol).font(.system(size: 18)).foregroundStyle(.white.opacity(0.9))
                        }
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.text).lineLimit(1)
                            Text(status).font(.caption).foregroundStyle(Palette.textMuted)
                        }
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
                Button { player.togglePlayPause() } label: {
                    Image(systemName: player.hasFinished ? "arrow.counterclockwise" : (player.isPlaying ? "pause.fill" : "play.fill"))
                        .font(.title3).foregroundStyle(Palette.text).frame(width: 40, height: 40)
                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                Button { player.stop() } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(Palette.textMuted).frame(width: 32, height: 40)
                }
                .accessibilityLabel("Stop and close")
            }
            .padding(10)
            .background(Palette.cardRaised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(alignment: .bottom) {
                ProgressView(value: min(1, player.position / max(1, player.duration)))
                    .tint(Palette.accent).padding(.horizontal, 18).offset(y: 4)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
    }

    private var status: String {
        if player.hasFinished { return "Finished" }
        if player.endedBySleepTimer { return "Stopped by sleep timer" }
        return player.isPlaying ? "Playing" : "Paused"
    }
}
