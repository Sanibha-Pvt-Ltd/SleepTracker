import SwiftUI

/// Add or correct one night. New entries become manual nights; edits to imported or demo nights become
/// labelled corrections that keep the original values.
struct JournalEntryForm: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var entry: JournalEntry
    @State private var original: JournalEntry
    @State private var saveError: NightSaveError?
    @State private var noteOpen: Bool

    static let noteLimit = 280

    init(entry: JournalEntry) {
        _entry = State(initialValue: entry)
        _original = State(initialValue: entry)
        _noteOpen = State(initialValue: !entry.note.isEmpty)
    }

    private var editedNight: Night? { entry.nightID.flatMap { store.night(id: $0) } }
    private var coveringExperiment: Experiment? { store.experimentCovering(evening: entry.wakeDay - 1) }

    private var title: String {
        guard let n = editedNight else { return "Log a night" }
        return n.source == .manual ? "Edit night" : "Correct night"
    }

    var body: some View {
        NavigationStack {
            ScreenScroll {
                if let n = editedNight { recordHeader(n) }
                VStack(alignment: .leading, spacing: 12) {
                    morningPicker
                    timePicker("Bedtime", minutes: $entry.bedMinutes)
                    timePicker("Wake time", minutes: $entry.wakeMinutes)
                    WindowSummary(entry: entry)
                }
                FormSection(title: "How rested do you feel?", footnote: "Optional. Tap your answer again to clear it.") {
                    feelingChoices
                }
                if let e = coveringExperiment {
                    FormSection(title: "Experiment · \(e.planTitle)",
                                footnote: "Saved as plan adherence. Nights still count in the comparison whatever you answer.") {
                        adherenceChoices(e)
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    Eyebrow("Optional details")
                    asleepRow
                    awakeRow
                    noteRow
                }
                if let saveError { errorCard(saveError) }
                Button("Save night", action: save).buttonStyle(PrimaryButtonStyle())
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).fontWeight(.semibold)
                }
            }
            .calmAnimation(saveError)
            .onChange(of: entry) { _, _ in
                // A stale error disappears as soon as the user changes something.
                if saveError != nil { saveError = nil }
            }
        }
        .tint(Palette.sage)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(entry != original)
    }

    // MARK: Actions

    private func save() {
        if let error = store.saveJournalEntry(entry) {
            saveError = error
        } else {
            dismiss()
        }
    }

    private func openExisting(_ id: UUID) {
        guard let n = store.night(id: id) else { return }
        let replacement = store.journalEntry(editing: n)
        entry = replacement
        original = replacement
        saveError = nil
    }

    // MARK: Sections

    private func recordHeader(_ n: Night) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            FlowLayout(spacing: 8) {
                RecordChip(n)
            }
            if n.source != .manual {
                Label {
                    Text(n.isCorrected
                         ? "This night is already Corrected. The original \(n.source.label) values stay kept, and you can restore them from the night's page."
                         : "Saving changes keeps the original \(n.source == .healthKit ? "Apple Health" : n.source.label) values and labels this night Corrected.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "info.circle").foregroundStyle(Palette.slate)
                }
                .font(.footnote).foregroundStyle(Palette.creamMuted)
            }
        }
        .padding(.top, 8)
    }

    private var morningPicker: some View {
        let binding = Binding<Date>(
            get: { entry.wakeDay.date },
            set: { entry.wakeDay = Day($0) }
        )
        return pickerRow("Morning of") {
            DatePicker("Morning of", selection: binding, in: ...store.now, displayedComponents: .date)
                .labelsHidden()
        }
    }

    private func timePicker(_ label: String, minutes: Binding<Int>) -> some View {
        let binding = Binding<Date>(
            get: { Day.today.at(minutes: minutes.wrappedValue) },
            set: { minutes.wrappedValue = NightWindow.clockMinutes($0) }
        )
        return pickerRow(label) {
            DatePicker(label, selection: binding, displayedComponents: .hourAndMinute).labelsHidden()
        }
    }

    private func pickerRow<P: View>(_ label: String, @ViewBuilder picker: () -> P) -> some View {
        let p = picker()
        return ViewThatFits(in: .horizontal) {
            HStack {
                fieldLabel(label)
                Spacer(minLength: 12)
                p
            }
            VStack(alignment: .leading, spacing: 6) {
                fieldLabel(label)
                p
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(minHeight: Metrics.controlHeight)
        .flatRow()
    }

    /// Largest value the steppers allow: the resolved window, bounded to the 16 h the store accepts.
    private var stepperMax: Int { max(5, min(entry.windowMinutes, 960)) }

    @ViewBuilder private var asleepRow: some View {
        if let asleep = entry.asleepMinutes {
            disclosedRow(caption: "Your own estimate; time in bed is always recorded and kept separate.",
                         removeLabel: "Remove time asleep") {
                entry.asleepMinutes = nil
            } content: {
                Stepper(value: Binding(get: { asleep }, set: { entry.asleepMinutes = $0 }),
                        in: 0...stepperMax, step: 5) {
                    durationValue(asleep, caption: "asleep")
                }
                .accessibilityValue(Fmt.spokenDuration(asleep))
            }
        } else {
            addRow("Add time asleep", symbol: "moon.zzz") {
                entry.asleepMinutes = Self.roundTo5(max(5, min(stepperMax, entry.windowMinutes - 20 - (entry.awakeMinutes ?? 0))))
            }
        }
    }

    @ViewBuilder private var awakeRow: some View {
        if let awake = entry.awakeMinutes {
            disclosedRow(caption: "Roughly how long you were awake after first falling asleep.",
                         removeLabel: "Remove time awake") {
                entry.awakeMinutes = nil
            } content: {
                Stepper(value: Binding(get: { awake }, set: { entry.awakeMinutes = $0 }),
                        in: 0...stepperMax, step: 5) {
                    durationValue(awake, caption: "awake")
                }
                .accessibilityValue(Fmt.spokenDuration(awake))
            }
        } else {
            addRow("Add time awake", symbol: "eye") { entry.awakeMinutes = 15 }
        }
    }

    @ViewBuilder private var noteRow: some View {
        if noteOpen {
            disclosedRow(caption: "Notes stay on this device and are never used for analytics.",
                         removeLabel: "Remove note") {
                entry.note = ""
                noteOpen = false
            } content: {
                noteField
            }
        } else {
            addRow("Add a note", symbol: "text.alignleft") { noteOpen = true }
        }
    }

    private func addRow(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(Palette.sage).accessibilityHidden(true)
                Text(title).foregroundStyle(Palette.cream)
                Spacer(minLength: 8)
                Image(systemName: "plus").font(.footnote).foregroundStyle(Palette.creamMuted)
                    .accessibilityHidden(true)
            }
            .font(.body)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: Metrics.controlHeight, alignment: .leading)
            .flatRow()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func disclosedRow<C: View>(caption: String, removeLabel: String, remove: @escaping () -> Void,
                                       @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            content()
                .padding(.horizontal, 16).padding(.vertical, 8)
                .frame(minHeight: Metrics.controlHeight)
                .flatRow()
            HStack(alignment: .top, spacing: 8) {
                Text(caption)
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(removeLabel, action: remove)
                    .buttonStyle(LinkButtonStyle())
                    .font(.footnote)
            }
            .padding(.horizontal, 4)
        }
    }

    private var feelingChoices: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { feelingButtons }
            VStack(spacing: 10) { feelingButtons }
        }
        .calmAnimation(entry.feeling)
    }

    @ViewBuilder private var feelingButtons: some View {
        ForEach(RestedLevel.allCases) { level in
            let selected = entry.feeling == level
            Button {
                entry.feeling = selected ? nil : level
            } label: {
                Label(level.label, systemImage: level.symbol).fixedSize()
            }
            .buttonStyle(ChoiceStyle(selected: selected))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint(selected ? "Double tap to clear your answer" : "")
        }
    }

    private func adherenceChoices(_ e: Experiment) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(e.kind.question(e.target))
                .font(.subheadline.weight(.medium)).foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
            Text("Evening of \(Fmt.shortDate(entry.wakeDay - 1))")
                .font(.caption).foregroundStyle(Palette.creamMuted)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { adherenceButtons }
                VStack(spacing: 10) { adherenceButtons }
            }
        }
        .calmAnimation(entry.adherence)
    }

    @ViewBuilder private var adherenceButtons: some View {
        ForEach(Adherence.allCases) { a in
            let selected = entry.adherence == a
            Button {
                entry.adherence = selected ? nil : a
            } label: {
                Label(a.label, systemImage: a.symbol).fixedSize()
            }
            .buttonStyle(ChoiceStyle(selected: selected))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint(selected ? "Double tap to clear your answer" : "")
        }
    }

    private var noteField: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Anything worth remembering about this night?", text: $entry.note, axis: .vertical)
                .lineLimit(3...6)
                .foregroundStyle(Palette.cream)
                .onChange(of: entry.note) { _, new in
                    if new.count > Self.noteLimit { entry.note = String(new.prefix(Self.noteLimit)) }
                }
            HStack {
                Spacer()
                Text("\(entry.note.count)/\(Self.noteLimit)")
                    .font(.caption).monospacedDigit()
                    .foregroundStyle(entry.note.count >= Self.noteLimit ? Palette.caution : Palette.creamMuted)
                    .accessibilityLabel("\(entry.note.count) of \(Self.noteLimit) characters")
            }
        }
    }

    private func errorCard(_ error: NightSaveError) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(error.message).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Palette.caution)
            }
            .font(.subheadline).foregroundStyle(Palette.cream)
            if case .duplicate(let existing) = error {
                Button("Open that night") { openExisting(existing) }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(Palette.caution.opacity(0.10)))
        .accessibilityElement(children: .contain)
    }

    // MARK: Small pieces

    private func fieldLabel(_ text: String) -> some View {
        Text(text).font(.body).foregroundStyle(Palette.cream)
    }

    private func durationValue(_ minutes: Int, caption: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(Fmt.duration(minutes)).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Palette.cream)
            Text(caption).font(.subheadline).foregroundStyle(Palette.creamMuted)
        }
    }

    static func roundTo5(_ m: Int) -> Int { (m / 5) * 5 }
}

/// The resolved bed → wake window, so a night across midnight is visible before saving.
private struct WindowSummary: View {
    let entry: JournalEntry

    private func stamp(_ d: Date) -> String {
        "\(Fmt.time(d)) \(d.formatted(.dateTime.weekday(.abbreviated)))"
    }

    var body: some View {
        let w = entry.window
        let minutes = entry.windowMinutes
        let valid = minutes > 0 && minutes <= 960
        VStack(alignment: .leading, spacing: 4) {
            Text("\(stamp(w.bedtime)) → \(stamp(w.wakeTime))")
                .font(.subheadline.weight(.medium)).monospacedDigit()
                .foregroundStyle(Palette.cream)
            Text(valid ? "\(Fmt.duration(minutes)) in bed" : "Check the times: this window isn't between a few minutes and 16 hours.")
                .font(.footnote)
                .foregroundStyle(valid ? Palette.creamMuted : Palette.caution)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(valid
            ? "In bed from \(Fmt.time(w.bedtime)), \(w.bedtime.formatted(.dateTime.weekday(.wide))), to \(Fmt.time(w.wakeTime)), \(w.wakeTime.formatted(.dateTime.weekday(.wide))). \(Fmt.spokenDuration(minutes)) in bed."
            : "The bedtime and wake time don't make a valid night.")
        .calmAnimation(minutes)
    }
}

/// A titled group of fields with an optional footnote underneath. No container, just spacing.
private struct FormSection<Content: View>: View {
    let title: String
    var footnote: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow(title)
            content
            if let footnote {
                Text(footnote)
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

private extension View {
    /// Flat input row: raised fill, 14 pt corners, no border or shadow.
    func flatRow() -> some View {
        background(RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous).fill(Palette.surfaceRaised))
    }
}
