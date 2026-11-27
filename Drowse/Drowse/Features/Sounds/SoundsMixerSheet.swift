import SwiftUI

/// Per-layer volume sliders, master volume, and "save as mix".
struct SoundMixerSheet: View {
    private let engine = SoundEngine.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showSave = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    masterCard

                    ForEach(engine.layers) { layer in
                        if let kind = layer.kind {
                            layerCard(kind, volume: layer.volume)
                        }
                    }

                    Text("Mix up to \(SoundEngine.maxLayers) sounds. Tap a sound on the main screen to add or remove it.")
                        .font(.footnote)
                        .foregroundStyle(Palette.textFaint)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)

                    Button {
                        showSave = true
                    } label: {
                        Label("Save as My Mix", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.top, 6)
                }
                .padding(Metrics.margin)
                .animation(.snappy, value: engine.layers)
            }
            .scrollIndicators(.hidden)
            .nightScreen()
            .navigationTitle("Mixer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .soundSaveMixAlert(isPresented: $showSave)
        .onChange(of: engine.layers.isEmpty) { _, isEmpty in
            if isEmpty { dismiss() }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.night)
    }

    private var masterCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Master volume", systemImage: "speaker.wave.2.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.text)
                Spacer()
                Text("\(Int((engine.masterVolume * 100).rounded()))%")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Palette.textMuted)
            }
            Slider(value: Binding(get: { Double(engine.masterVolume) },
                                  set: { engine.setMasterVolume(Float($0)) }),
                   in: 0.05...1)
                .tint(Palette.accentWarm)
                .accessibilityLabel("Master volume")
        }
        .card()
    }

    private func layerCard(_ kind: SoundKind, volume: Float) -> some View {
        HStack(spacing: 14) {
            Image(systemName: kind.symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(kind.category.tint)
                .frame(width: 44, height: 44)
                .background(kind.category.tint.opacity(0.16), in: Circle())

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(kind.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.text)
                    Spacer()
                    Text("\(Int((volume * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Palette.textMuted)
                }
                Slider(value: Binding(get: { Double(engine.volume(of: kind)) },
                                      set: { engine.setVolume(Float($0), for: kind) }),
                       in: 0...1)
                    .tint(kind.category.tint)
                    .accessibilityLabel("\(kind.title) volume")
            }

            Button {
                withAnimation(.snappy) { engine.remove(kind) }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Palette.textFaint)
            }
            .accessibilityLabel("Remove \(kind.title)")
        }
        .card(padding: 14)
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }
}
