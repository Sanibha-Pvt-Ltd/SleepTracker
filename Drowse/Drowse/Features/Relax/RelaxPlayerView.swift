import SwiftUI
import AVFoundation

/// Gradient artwork tile used by cards and the player.
struct RelaxArtwork: View {
    let item: RelaxItem
    var cornerRadius: CGFloat = Metrics.radius
    var iconSize: CGFloat = 34
    var cornerIcon = false

    var body: some View {
        ZStack {
            LinearGradient(colors: item.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            GeometryReader { geo in
                Circle()
                    .fill(.white.opacity(0.07))
                    .frame(width: geo.size.width * 0.9)
                    .offset(x: geo.size.width * 0.35, y: -geo.size.height * 0.25)
                Circle()
                    .fill(.white.opacity(0.05))
                    .frame(width: geo.size.width * 0.6)
                    .offset(x: -geo.size.width * 0.2, y: geo.size.height * 0.55)
            }
            Image(systemName: item.symbol)
                .font(.system(size: iconSize, weight: .light))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white.opacity(0.9))
                .minimumScaleFactor(0.3)
                .padding(cornerIcon ? 20 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: cornerIcon ? .topTrailing : .center)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

struct RelaxPlayerView: View {
    let item: RelaxItem

    private var narrator: RelaxNarrator { RelaxNarrator.shared }
    private var store: RelaxStore { RelaxStore.shared }
    @Environment(\.dismiss) private var dismiss
    @State private var reading = false

    private var isCurrent: Bool { narrator.item?.id == item.id }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Group {
                if reading { reader } else { artworkPage }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeInOut(duration: 0.25), value: reading)
            controls
        }
        .nightScreen()
        .onAppear { if narrator.item?.id != item.id { narrator.play(item) } }
    }

    // MARK: Pieces

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.title3.weight(.semibold)).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close player")
            Spacer()
            Picker("Mode", selection: $reading) {
                Text("Listen").tag(false)
                Text("Read").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 180)
            Spacer()
            Menu {
                Section("Narrator voice") {
                    ForEach(RelaxVoice.allCases) { v in
                        Button {
                            narrator.setVoice(v)
                        } label: {
                            Label("\(v.name), \(v.detail)",
                                  systemImage: v == narrator.voice ? "checkmark" : "person.wave.2")
                        }
                    }
                }
            } label: {
                Image(systemName: "person.wave.2").font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Narrator voice")
        }
        .foregroundStyle(Palette.text)
        .padding(.horizontal, 12)
    }

    private var artworkPage: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 0)
            RelaxArtwork(item: item, cornerRadius: 28, iconSize: 84)
                .frame(width: 250, height: 250)
                .shadow(color: item.colors[0].opacity(0.6), radius: 30, y: 12)
            VStack(spacing: 8) {
                Text(item.title)
                    .font(.system(.title, design: .serif, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Palette.text)
                Text("\(item.category.rawValue)  \u{2022}  about \(item.minutes) min")
                    .font(.subheadline).foregroundStyle(Palette.accent)
                Text(item.blurb)
                    .font(.callout).foregroundStyle(Palette.textMuted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Metrics.margin)
            }
            if isCurrent, let remaining = narrator.timerRemaining {
                Label("Stops in \(clock(remaining)), volume fades gently", systemImage: "moon.zzz.fill")
                    .font(.footnote).foregroundStyle(Palette.accentWarm)
            } else if isCurrent, narrator.endedBySleepTimer {
                Label("Sleep timer ended the story. Sweet dreams.", systemImage: "moon.zzz.fill")
                    .font(.footnote).foregroundStyle(Palette.accentWarm)
            }
            Spacer(minLength: 0)
        }
    }

    private var reader: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    Text(item.title)
                        .font(.system(.title2, design: .serif, weight: .semibold))
                        .foregroundStyle(Palette.text)
                    ForEach(Array(item.paragraphs.enumerated()), id: \.offset) { i, text in
                        let active = isCurrent && i == narrator.paragraphIndex
                        Text(text)
                            .font(.system(.body, design: .serif))
                            .lineSpacing(6)
                            .foregroundStyle(active ? Palette.text : Palette.textFaint)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(active ? Palette.cardRaised : .clear,
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .id(i)
                            .onTapGesture { if isCurrent { narrator.jump(toParagraph: i) } }
                            .animation(.easeInOut(duration: 0.3), value: active)
                    }
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, 12)
            }
            .onChange(of: narrator.paragraphIndex) { _, new in
                withAnimation(.easeInOut(duration: 0.5)) { proxy.scrollTo(new, anchor: .center) }
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                ProgressView(value: isCurrent ? narrator.progress : 0)
                    .tint(Palette.accent)
                HStack {
                    Text("Paragraph \(isCurrent ? narrator.paragraphIndex + 1 : 1) of \(item.paragraphs.count)")
                    Spacer()
                    Text(narrator.hasFinished && isCurrent ? "The end" : "\(item.minutes) min")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Palette.textFaint)
            }

            HStack(spacing: 0) {
                Menu {
                    Picker("Speed", selection: Binding(get: { narrator.speed }, set: { narrator.setSpeed($0) })) {
                        ForEach(RelaxNarrator.speedOptions, id: \.self) { s in Text(speedLabel(s)).tag(s) }
                    }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "gauge.with.dots.needle.33percent").font(.title3)
                        Text(speedLabel(narrator.speed)).font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
                }
                .accessibilityLabel("Narration speed")

                Button { narrator.skip(by: -1) } label: {
                    Image(systemName: "backward.end.fill").font(.title2).frame(maxWidth: .infinity)
                }
                .accessibilityLabel("Previous paragraph")

                Button {
                    if isCurrent { narrator.togglePlayPause() } else { narrator.play(item) }
                } label: {
                    Image(systemName: playIcon)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Palette.night)
                        .frame(width: 72, height: 72)
                        .background(Palette.accent, in: Circle())
                }
                .frame(maxWidth: .infinity)
                .accessibilityLabel(narrator.isPlaying && isCurrent ? "Pause" : "Play")
                .accessibilityIdentifier("player.playpause")

                Button { narrator.skip(by: 1) } label: {
                    Image(systemName: "forward.end.fill").font(.title2).frame(maxWidth: .infinity)
                }
                .accessibilityLabel("Next paragraph")

                Menu {
                    Button("Off", systemImage: "xmark") { narrator.setSleepTimer(minutes: nil) }
                    ForEach(RelaxNarrator.timerOptions, id: \.self) { m in
                        Button("\(m) minutes") { narrator.setSleepTimer(minutes: m) }
                    }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: narrator.timerRemaining == nil ? "timer" : "moon.zzz.fill").font(.title3)
                            .foregroundStyle(narrator.timerRemaining == nil ? Palette.text : Palette.accentWarm)
                        Text(narrator.timerRemaining.map(clock) ?? "Timer").font(.caption2.monospacedDigit())
                    }
                    .frame(maxWidth: .infinity)
                }
                .accessibilityLabel("Sleep timer")
            }
            .foregroundStyle(Palette.text)

            HStack {
                Button {
                    store.toggleFavorite(item)
                } label: {
                    Label(store.isFavorite(item) ? "Saved" : "Save", systemImage: store.isFavorite(item) ? "heart.fill" : "heart")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(store.isFavorite(item) ? Palette.warn : Palette.textMuted)
                }
                Spacer()
                Text("Plays in the background and mixes with Sounds")
                    .font(.caption2).foregroundStyle(Palette.textFaint)
            }
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(Palette.night.opacity(0.6))
    }

    private var playIcon: String {
        guard isCurrent else { return "play.fill" }
        if narrator.hasFinished { return "arrow.counterclockwise" }
        return narrator.isPlaying ? "pause.fill" : "play.fill"
    }

    private func speedLabel(_ s: Double) -> String {
        String(format: "%gx", s)
    }

    private func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t.rounded()))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
