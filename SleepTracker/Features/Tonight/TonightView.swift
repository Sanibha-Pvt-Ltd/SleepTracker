import SwiftUI

/// Sheets presented from the Tonight tab. One at a time.
enum TonightSheet: Identifiable {
    case journal(Day)
    case night(UUID)
    case editTarget(UUID)
    case checkIn(UUID)

    var id: String {
        switch self {
        case .journal(let d): "journal-\(d.key)"
        case .night(let id): "night-\(id.uuidString)"
        case .editTarget(let id): "target-\(id.uuidString)"
        case .checkIn(let id): "checkin-\(id.uuidString)"
        }
    }
}

struct TonightView: View {
    @Environment(AppStore.self) private var store
    @State private var sheet: TonightSheet?

    var body: some View {
        let active = store.activeExperiment
        let progress = active.map { store.progress(for: $0) }
        NavigationStack {
            ScreenScroll {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    StatusBanners()
                }
                // While listening, or after the app was closed mid-night, tracking is the most urgent thing.
                if store.sleepSession != nil { SleepTrackingCard() }

                VStack(alignment: .leading, spacing: 24) {
                    Text(heading).font(.display).foregroundStyle(Palette.cream)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    TonightHeroCard { sheet = $0 }
                }

                if let e = active, e.status == .active, let p = progress, !p.isReady {
                    TonightProgress(experiment: e, progress: p)
                }

                MorningCard { sheet = $0 }

                supporting(active: active, progress: progress)
                HealthSyncStatus()
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .journal(let day):
                JournalEntryForm(entry: store.journalEntry(for: day))
            case .night(let id):
                NavigationStack {
                    NightDetailView(nightID: id)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { sheet = nil }
                            }
                        }
                }
            case .editTarget(let id):
                if let e = store.experiment(id: id) {
                    TargetEditSheet(experiment: e)
                }
            case .checkIn(let id):
                CheckInSheet(experimentID: id)
            }
        }
    }

    /// Small date and a quiet greeting on the left, profile on the right.
    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Fmt.longDate(store.today)).font(.footnote.weight(.medium)).foregroundStyle(Palette.creamMuted)
                Text(greeting).font(.footnote).foregroundStyle(Palette.creamFaint)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            ProfileButton()
        }
    }

    private var heading: String {
        if let e = store.activeExperiment {
            if e.status == .paused { return "Paused for now." }
            if store.progress(for: e).isReady { return "Your result is ready." }
            return "A small change for tonight."
        }
        if store.data.baselineCollection != nil { return "Gathering your baseline." }
        if store.needsPremiumToStart { return "Ready for what's next?" }
        return "A small change for tonight."
    }

    /// Supporting details live below the fold: last night's habit answer, reminders, tracking, pausing.
    @ViewBuilder private func supporting(active: Experiment?, progress: ExperimentProgress?) -> some View {
        let showReminder = active != nil || store.data.baselineCollection != nil
        let showPause = active?.status == .active
        if (active != nil && progress != nil) || showReminder || store.sleepSession == nil {
            VStack(alignment: .leading, spacing: 16) {
                if let e = active, let p = progress, e.status == .active {
                    LastNightQuestion(experiment: e, progress: p)
                }
                if showReminder { ReminderCard() }
                if store.sleepSession == nil { SleepTrackingCard() }
                if showPause, let e = active {
                    Button { store.pause(e.id) } label: {
                        Label("Pause experiment", systemImage: "pause.circle")
                    }
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityHint("Your history is kept. Paused days don't count toward the seven nights.")
                }
            }
        }
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: store.now) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        default: "Good evening"
        }
    }
}

// MARK: - Reminders

/// Evening reminder for the habit question. Only shown while an experiment or baseline collection exists.
private struct ReminderCard: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let r = store.data.reminder
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: enabledBinding) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Evening reminder").font(.body.weight(.medium)).foregroundStyle(Palette.cream)
                        Text("A gentle nudge to answer tonight's question.")
                            .font(.footnote).foregroundStyle(Palette.creamMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } icon: {
                    Image(systemName: "bell").foregroundStyle(Palette.sage)
                }
            }
            .tint(Palette.sage)
            .frame(minHeight: 44)

            if r.enabled {
                DatePicker("Reminder time", selection: timeBinding, displayedComponents: .hourAndMinute)
                    .font(.subheadline)
                    .foregroundStyle(Palette.cream)
                    .tint(Palette.sage)
                    .environment(\.colorScheme, .dark)
                    .frame(minHeight: 44)

                Toggle(isOn: pausedBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pause reminders").font(.subheadline).foregroundStyle(Palette.cream)
                        Text("Your time is kept. Turn this off to hear from Tonight again.")
                            .font(.footnote).foregroundStyle(Palette.creamMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Palette.sage)
                .frame(minHeight: 44)

                if store.activeExperiment?.status == .paused {
                    Text("Reminders stay quiet while your experiment is paused.")
                        .font(.footnote).foregroundStyle(Palette.creamMuted)
                }
            }

            if let notice = store.reminderNotice {
                Label(notice, systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(Palette.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card(padding: 18)
        .calmAnimation(r)
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { store.data.reminder.enabled },
            set: { value in
                let minutes = store.data.reminder.minutes
                Task { await store.setReminder(enabled: value, minutes: minutes) }
            })
    }

    private var timeBinding: Binding<Date> {
        Binding(
            get: { store.today.at(minutes: store.data.reminder.minutes) },
            set: { date in
                let enabled = store.data.reminder.enabled
                let minutes = NightWindow.clockMinutes(date)
                Task { await store.setReminder(enabled: enabled, minutes: minutes) }
            })
    }

    private var pausedBinding: Binding<Bool> {
        Binding(
            get: { store.data.reminder.paused },
            set: { value in Task { await store.setRemindersPaused(value) } })
    }
}

// MARK: - Apple Health status

private struct HealthSyncStatus: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.healthConnected && store.isSyncingHealth {
                HStack(spacing: 10) {
                    ProgressView().tint(Palette.sage)
                    Text("Syncing Apple Health…").font(.footnote).foregroundStyle(Palette.creamMuted)
                }
                .accessibilityElement(children: .combine)
            }
            if let error = store.healthError {
                VStack(alignment: .leading, spacing: 4) {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(Palette.caution)
                        .fixedSize(horizontal: false, vertical: true)
                    if store.healthConnected && !store.isSyncingHealth {
                        Button("Try again") { Task { await store.syncHealth() } }
                            .buttonStyle(LinkButtonStyle())
                    }
                }
            }
        }
        .calmAnimation(store.isSyncingHealth)
    }
}

// MARK: - Target edit

/// Changing the target mid-experiment. The change is recorded and shown on the result.
struct TargetEditSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let experiment: Experiment
    @State private var target: Int

    init(experiment: Experiment) {
        self.experiment = experiment
        _target = State(initialValue: experiment.target)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Eyebrow(experiment.kind.title)
                        Text(experiment.kind.planTitle(target))
                            .font(.serif(.title2)).foregroundStyle(Palette.cream)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text(experiment.kind.targetFieldName)
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.creamMuted)
                        TargetPicker(kind: experiment.kind, target: $target)
                    }
                    .card()
                    Label("The change is recorded from today and shown on your result, so you can see when the plan changed.",
                          systemImage: "doc.text.magnifyingglass")
                        .font(.footnote).foregroundStyle(Palette.creamMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    if !experiment.targetChanges.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Earlier changes").font(.footnote.weight(.semibold)).foregroundStyle(Palette.sage)
                            ForEach(Array(experiment.targetChanges.enumerated()), id: \.offset) { _, c in
                                Text("\(Fmt.shortDate(c.day)): \(experiment.kind.targetLabel(c.from)) → \(experiment.kind.targetLabel(c.to))")
                                    .font(.footnote).foregroundStyle(Palette.creamMuted)
                            }
                        }
                    }
                }
                .padding(20)
            }
            .background(ScreenBackground())
            .navigationTitle("Edit target")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.changeTarget(experiment.id, to: target)
                        dismiss()
                    }
                    .disabled(target == experiment.target)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
