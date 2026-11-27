import SwiftUI

struct AlarmEditorView: View {
    let isNew: Bool
    let onSave: (SmartAlarm) -> Void
    let onDelete: (() -> Void)?

    @State private var draft: SmartAlarm
    @State private var time: Date
    @Environment(\.dismiss) private var dismiss

    init(alarm: SmartAlarm, isNew: Bool, onSave: @escaping (SmartAlarm) -> Void, onDelete: (() -> Void)?) {
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
        _draft = State(initialValue: alarm)
        var c = DateComponents(); c.hour = alarm.hour; c.minute = alarm.minute
        _time = State(initialValue: Calendar.current.date(from: c) ?? .now)
    }

    private var windowText: String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        var probe = draft
        probe.hour = c.hour ?? 7; probe.minute = c.minute ?? 0
        return "\(probe.windowStartText()) to \(probe.timeText())"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Wake time", selection: $time, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                }
                .listRowBackground(Palette.card)

                Section {
                    Picker("Smart wake window", selection: $draft.windowMinutes) {
                        ForEach(SmartAlarm.windowOptions, id: \.self) { m in
                            Text(m == 0 ? "Exact" : "\(m) min").tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    Toggle(isOn: $draft.smartDetection) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Smart detection")
                            Text("Wake early at a lighter moment when movement noise is heard")
                                .font(.caption).foregroundStyle(Palette.textMuted)
                        }
                    }
                    .disabled(draft.windowMinutes == 0)
                    .tint(Palette.accent)
                } header: {
                    Text("Wake window")
                } footer: {
                    Text(draft.windowMinutes == 0
                         ? "The alarm sounds exactly at the wake time."
                         : "Window: \(windowText). Your phone always alarms at the end of the window. Smart detection can only wake you earlier if Drowse is open, or running in the background with its microphone listening (start it from the Alarm tab at bedtime). iOS does not let apps run when suspended, so it cannot work otherwise.")
                }
                .listRowBackground(Palette.card)

                Section("Repeat") {
                    weekdayRow
                    Text(draft.repeatSummary).font(.footnote).foregroundStyle(Palette.textMuted)
                }
                .listRowBackground(Palette.card)

                Section("Label") {
                    TextField("Alarm", text: $draft.label)
                        .accessibilityIdentifier("alarm.label")
                }
                .listRowBackground(Palette.card)

                Section {
                    ForEach(AlarmTone.allCases) { tone in
                        toneRow(tone)
                    }
                } header: {
                    Text("Tone")
                } footer: {
                    Text("Tones are synthesized on your device and start quietly, rising gradually. They play at your current media volume.")
                }
                .listRowBackground(Palette.card)

                Section("Snooze") {
                    Picker("Snooze", selection: $draft.snoozeMinutes) {
                        ForEach(SmartAlarm.snoozeOptions, id: \.self) { m in
                            Text(m == 0 ? "Off" : "\(m) minutes").tag(m)
                        }
                    }
                }
                .listRowBackground(Palette.card)

                if let onDelete {
                    Section {
                        Button("Delete alarm", role: .destructive) {
                            AlarmTonePlayer.shared.stop()
                            onDelete()
                            dismiss()
                        }
                    }
                    .listRowBackground(Palette.card)
                }
            }
            .scrollContentBackground(.hidden)
            .nightScreen()
            .navigationTitle(isNew ? "New alarm" : "Edit alarm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { AlarmTonePlayer.shared.stop(); dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
                        draft.hour = c.hour ?? 7
                        draft.minute = c.minute ?? 0
                        if draft.windowMinutes == 0 { draft.smartDetection = false }
                        draft.isEnabled = true
                        AlarmTonePlayer.shared.stop()
                        onSave(draft)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("alarm.save")
                }
            }
        }
        .onDisappear { AlarmTonePlayer.shared.stop() }
    }

    private var weekdayRow: some View {
        let cal = Calendar.current
        let order = (0..<7).map { (cal.firstWeekday - 1 + $0) % 7 + 1 }
        return HStack(spacing: 6) {
            ForEach(order, id: \.self) { day in
                let on = draft.repeatDays.contains(day)
                Button {
                    if on { draft.repeatDays.remove(day) } else { draft.repeatDays.insert(day) }
                } label: {
                    Text(String(cal.veryShortWeekdaySymbols[day - 1]))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(on ? Palette.night : Palette.text)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(on ? Palette.accent : Palette.cardRaised, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(cal.weekdaySymbols[day - 1])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func toneRow(_ tone: AlarmTone) -> some View {
        let player = AlarmTonePlayer.shared
        return HStack(spacing: 12) {
            Image(systemName: tone.symbol).frame(width: 28).foregroundStyle(Palette.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(tone.name)
                Text(tone.detail).font(.caption).foregroundStyle(Palette.textMuted)
            }
            Spacer()
            Button {
                if player.previewing == tone { player.stop() } else { player.preview(tone) }
            } label: {
                Image(systemName: player.previewing == tone ? "stop.circle.fill" : "play.circle")
                    .font(.title3).foregroundStyle(Palette.accent)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Preview \(tone.name)")
            Image(systemName: draft.tone == tone ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(draft.tone == tone ? Palette.accent : Palette.textFaint)
        }
        .contentShape(Rectangle())
        .onTapGesture { draft.tone = tone }
    }
}
