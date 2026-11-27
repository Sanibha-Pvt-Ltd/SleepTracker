import SwiftUI

// MARK: - Styling helpers

extension SoundCategory {
    var tint: Color {
        switch self {
        case .noise: Palette.accent
        case .nature: Palette.good
        case .ambient: Palette.accentWarm
        case .music: Palette.accent.opacity(0.8)
        case .sleep: Palette.good
        case .meditation: Palette.accentWarm
        }
    }

    var symbol: String {
        switch self {
        case .noise: "waveform"
        case .nature: "leaf.fill"
        case .ambient: "sparkles"
        case .music: "music.note.list"
        case .sleep: "moon.zzz.fill"
        case .meditation: "figure.mind.and.body"
        }
    }
}

enum SoundTimeFormat {
    /// 1:05:09 or 05:09.
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }

    /// "45 min", "1 h", "1 h 30 min".
    static func duration(minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
}

// MARK: - Category chip

struct SoundChip: View {
    let title: String
    let symbol: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.footnote.weight(.semibold))
                Text(title).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(isSelected ? Palette.night : Palette.textMuted)
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(isSelected ? Palette.accent : Palette.card, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Sound tile

struct SoundTile: View {
    let kind: SoundKind
    let isActive: Bool
    let isPlaying: Bool
    let action: () -> Void

    var body: some View {
        let tint = kind.category.tint
        Button(action: action) {
            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(isActive ? tint : tint.opacity(0.16))
                        .shadow(color: isActive ? tint.opacity(0.55) : .clear, radius: 10)
                    Image(systemName: kind.symbol)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(isActive ? Palette.night : tint)
                }
                .frame(width: 54, height: 54)

                Text(kind.title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(isActive ? Palette.text : Palette.textMuted)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .frame(height: 34, alignment: .top)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 4)
            .background(isActive ? Palette.cardRaised : Palette.card,
                        in: RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
                    .strokeBorder(isActive ? tint.opacity(0.9) : Color.clear, lineWidth: 1.5)
            )
            .overlay(alignment: .topTrailing) {
                if isActive {
                    Image(systemName: "waveform")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(tint)
                        .symbolEffect(.variableColor.iterative, isActive: isPlaying)
                        .padding(10)
                        .transition(.opacity)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
        }
        .buttonStyle(SoundTilePressStyle())
        .accessibilityLabel(kind.title)
        .accessibilityValue(isActive ? "On" : "Off")
        .accessibilityHint(kind.blurb)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

private struct SoundTilePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Mix card

struct SoundMixCard: View {
    let mix: SoundMix
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: mix.iconName)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Palette.night)
                        .frame(width: 38, height: 38)
                        .background(isActive ? Palette.accentWarm : Palette.accent, in: Circle())
                    Spacer()
                    HStack(spacing: -6) {
                        ForEach(Array(mix.layers.prefix(4).enumerated()), id: \.offset) { _, layer in
                            Image(systemName: layer.kind?.symbol ?? "waveform")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Palette.textMuted)
                                .frame(width: 20, height: 20)
                                .background(Palette.night.opacity(0.85), in: Circle())
                        }
                    }
                }
                Spacer(minLength: 0)
                Text(mix.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Text(mix.subtitle)
                    .font(.caption)
                    .foregroundStyle(Palette.textFaint)
            }
            .padding(14)
            .frame(width: 168, height: 118, alignment: .leading)
            .background(
                LinearGradient(colors: [isActive ? Palette.cardRaised : Palette.card, Palette.nightHigh],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
                    .strokeBorder(isActive ? Palette.accentWarm.opacity(0.9) : Palette.cardRaised.opacity(0.6),
                                  lineWidth: isActive ? 1.5 : 1)
            )
        }
        .buttonStyle(SoundTilePressStyle())
        .accessibilityLabel("\(mix.name), \(mix.subtitle)")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

// MARK: - Mini player

struct SoundMiniPlayer: View {
    private let engine = SoundEngine.shared
    let openMixer: () -> Void
    let openTimer: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button {
                engine.togglePlayback()
            } label: {
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Palette.night)
                    .frame(width: 46, height: 46)
                    .background(Palette.accent, in: Circle())
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(engine.isPlaying ? "Pause" : "Play")

            Button(action: openMixer) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(engine.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.text)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(engine.errorMessage == nil ? Palette.textMuted : Palette.warn)
                        .lineLimit(1)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open mixer")

            Button(action: openTimer) {
                Image(systemName: engine.isTimerActive ? "timer.circle.fill" : "timer")
                    .font(.title3)
                    .foregroundStyle(engine.isTimerActive ? Palette.accentWarm : Palette.textMuted)
                    .frame(width: 40, height: 40)
            }
            .accessibilityLabel("Sleep timer")

            Button {
                withAnimation(.snappy) { engine.stopAll() }
            } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Palette.textMuted)
                    .frame(width: 36, height: 36)
                    .background(Palette.night.opacity(0.6), in: Circle())
            }
            .accessibilityLabel("Stop all sounds")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Palette.cardRaised, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private var subtitle: String {
        if let message = engine.errorMessage { return message }
        let count = engine.layers.count == 1 ? "1 sound" : "\(engine.layers.count) sounds"
        if engine.isTimerActive {
            return "\(count) · stops in \(SoundTimeFormat.clock(engine.timerSecondsRemaining))"
        }
        return engine.isPlaying ? "\(count) · no timer" : "\(count) · paused"
    }
}

// MARK: - Save mix alert

struct SoundSaveMixAlert: ViewModifier {
    @Binding var isPresented: Bool
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { _, presented in
                if presented { name = "" }
            }
            .alert("Save Mix", isPresented: $isPresented) {
                TextField("Mix name", text: $name)
                Button("Save") {
                    SoundMixLibrary.shared.save(name: name, layers: SoundEngine.shared.layers)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Give your current blend of sounds a name.")
            }
    }
}

extension View {
    func soundSaveMixAlert(isPresented: Binding<Bool>) -> some View {
        modifier(SoundSaveMixAlert(isPresented: isPresented))
    }
}
