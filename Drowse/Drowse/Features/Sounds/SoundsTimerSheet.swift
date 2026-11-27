import SwiftUI

/// Sleep timer picker: presets, custom hours/minutes, and active-timer status.
struct SoundTimerSheet: View {
    private let engine = SoundEngine.shared
    @Environment(\.dismiss) private var dismiss
    @State private var hours = 0
    @State private var minutes = 20

    private var customMinutes: Int { hours * 60 + minutes }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    statusCard

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Stop playing after")
                            .font(.headline)
                            .foregroundStyle(Palette.text)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                            ForEach(SoundEngine.timerPresetMinutes, id: \.self) { minutes in
                                presetButton(minutes)
                            }
                        }
                    }

                    customPicker

                    Label("Sound fades out gently over the last \(Int(SoundEngine.fadeOutDuration)) seconds.",
                          systemImage: "moon.zzz.fill")
                        .font(.footnote)
                        .foregroundStyle(Palette.textFaint)
                }
                .padding(Metrics.margin)
            }
            .scrollIndicators(.hidden)
            .nightScreen()
            .navigationTitle("Sleep Timer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.night)
    }

    // MARK: Pieces

    @ViewBuilder
    private var statusCard: some View {
        if engine.isTimerActive {
            VStack(alignment: .leading, spacing: 12) {
                Text("Sounds stop in")
                    .font(.subheadline)
                    .foregroundStyle(Palette.textMuted)
                Text(SoundTimeFormat.clock(engine.timerSecondsRemaining))
                    .font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Palette.accentWarm)
                ProgressView(value: progress)
                    .tint(Palette.accentWarm)
                Button(role: .destructive) {
                    withAnimation { engine.cancelTimer() }
                } label: {
                    Label("Turn off timer", systemImage: "xmark.circle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.warn)
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        } else {
            HStack(spacing: 14) {
                Image(systemName: "timer")
                    .font(.title2)
                    .foregroundStyle(Palette.accent)
                Text("Pick how long the sounds should play. They fade out and stop on their own while you sleep.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.textMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }

    private var progress: Double {
        guard engine.timerTotalSeconds > 0 else { return 0 }
        return 1 - Double(engine.timerSecondsRemaining) / Double(engine.timerTotalSeconds)
    }

    private func presetButton(_ minutes: Int) -> some View {
        let selected = engine.isTimerActive && engine.timerTotalSeconds == minutes * 60
        return Button {
            engine.startTimer(minutes: minutes)
            dismiss()
        } label: {
            Text(SoundTimeFormat.duration(minutes: minutes))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? Palette.night : Palette.text)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(selected ? Palette.accent : Palette.card,
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var customPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Custom")
                .font(.headline)
                .foregroundStyle(Palette.text)
            VStack(spacing: 12) {
                HStack(spacing: 0) {
                    Picker("Hours", selection: $hours) {
                        ForEach(0..<13, id: \.self) { Text("\($0) h").tag($0) }
                    }
                    .pickerStyle(.wheel)
                    Picker("Minutes", selection: $minutes) {
                        ForEach(0..<60, id: \.self) { Text("\($0) min").tag($0) }
                    }
                    .pickerStyle(.wheel)
                }
                .frame(height: 120)
                .clipped()

                Button {
                    engine.startTimer(minutes: customMinutes)
                    dismiss()
                } label: {
                    Text(customMinutes > 0 ? "Start \(SoundTimeFormat.duration(minutes: customMinutes))" : "Choose a duration")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(customMinutes == 0)
                .opacity(customMinutes == 0 ? 0.5 : 1)
            }
            .card()
        }
    }
}
