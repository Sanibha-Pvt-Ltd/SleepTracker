import SwiftUI

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDeleteAll = false
    @State private var confirmDeleteSample = false

    private var reminderTime: Binding<Date> {
        Binding(
            get: { Day.today.at(minutes: store.data.reminder.minutes) },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                let minutes = (c.hour ?? 21) * 60 + (c.minute ?? 0)
                Task { await store.setReminder(enabled: store.data.reminder.enabled, minutes: minutes) }
            })
    }

    private var reminderEnabled: Binding<Bool> {
        Binding(
            get: { store.data.reminder.enabled },
            set: { on in Task { await store.setReminder(enabled: on, minutes: store.data.reminder.minutes) } })
    }

    private var paused: Binding<Bool> {
        Binding(
            get: { store.activeExperiment?.status == .paused },
            set: { on in
                guard let e = store.activeExperiment else { return }
                on ? store.pause(e.id) : store.resume(e.id)
            })
    }

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            List {
                Section {
                    if !store.healthAvailable {
                        LabeledContent("Apple Health", value: "Not available on this device")
                    } else if store.healthConnected {
                        LabeledContent("Apple Health", value: "Connected")
                        if let last = store.data.healthLastSync {
                            LabeledContent("Last synced", value: last.formatted(date: .abbreviated, time: .shortened))
                        }
                        Button(store.isSyncingHealth ? "Syncing…" : "Sync now") { Task { await store.syncHealth() } }
                            .disabled(store.isSyncingHealth)
                        Button("Stop syncing", role: .destructive) { store.disconnectHealth() }
                    } else {
                        Button("Connect Apple Health") { Task { await store.connectHealth() } }
                    }
                    if let notice = store.healthNotice {
                        Text(notice).font(.footnote).foregroundStyle(Palette.creamMuted)
                    }
                    LabeledContent("Microphone", value: microphoneStatus)
                } header: { Text("Sleep sources") } footer: {
                    Text("Apple Health supplies recorded sleep from an Apple Watch or other sleep apps. The microphone estimates sleep from sound when you start tracking on the Tonight tab; it keeps only per-minute counts and never saves audio. Nights you enter or edit yourself are never overwritten.")
                }
                .listRowBackground(Palette.surface)

                Section {
                    Toggle("Evening reminder", isOn: reminderEnabled)
                    if store.data.reminder.enabled {
                        DatePicker("Reminder time", selection: reminderTime, displayedComponents: .hourAndMinute)
                    }
                    if let notice = store.reminderNotice {
                        Label(notice, systemImage: "bell.slash").font(.footnote).foregroundStyle(Palette.caution)
                    }
                } header: { Text("Reminders") } footer: {
                    Text("A local notification on this device. It never contains your sleep data, and it's silenced while an experiment is paused.")
                }
                .listRowBackground(Palette.surface)

                Section {
                    Toggle("Pause experiment", isOn: paused).disabled(store.activeExperiment == nil)
                } header: { Text("Pause mode") } footer: {
                    Text(store.activeExperiment == nil
                         ? "Nothing is running. Pause mode applies to an active experiment, for illness, travel, or a rough week."
                         : "Paused days don't count toward the experiment, and the plan resumes where it left off.")
                }
                .listRowBackground(Palette.surface)

                Section {
                    LabeledContent("Plan", value: store.isPremium ? "Premium (testing override)" : "Free")
                    Text("The first complete experiment is free. More experiments will need Premium. All recorded nights and past results always stay accessible.")
                        .font(.footnote).foregroundStyle(Palette.creamMuted)
                    Button("View Premium preview") { store.showSubscriptionPreview = true }
                    Toggle("Treat as Premium (testing only)", isOn: $store.data.prototypePremiumOverride)
                } header: { Text("Membership") } footer: {
                    Text("The testing switch only unlocks the experiment limit locally. It is not a purchase.")
                }
                .listRowBackground(Palette.surface)

                Section("Experiments") {
                    NavigationLink("Comparison rules") { RulesView() }
                    NavigationLink("Sample scenarios") { ScenarioPickerView(onLoaded: { dismiss() }) }
                }
                .listRowBackground(Palette.surface)

                Section("Your data") {
                    if store.hasSampleNights {
                        Button("Delete sample data") { confirmDeleteSample = true }
                    }
                    Button("Delete all my data", role: .destructive) { confirmDeleteAll = true }
                    Button("Replay onboarding") {
                        store.replayOnboarding()
                        dismiss()
                    }
                }
                .listRowBackground(Palette.surface)

                Section("About") {
                    NavigationLink("Privacy") { PrivacyView() }
                    NavigationLink("Safety note") { SafetyView() }
                    NavigationLink("Prototype status") { PrototypeStatusView() }
                }
                .listRowBackground(Palette.surface)
            }
            .scrollContentBackground(.hidden)
            .background(ScreenBackground())
            .listRowBackground(Palette.surface)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Delete all data?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("Delete everything", role: .destructive) {
                    store.deleteAllData()
                    dismiss()
                }
            } message: {
                Text("This permanently removes every night, check-in, experiment, and result from this device. It can't be undone.")
            }
            .confirmationDialog("Delete sample data?", isPresented: $confirmDeleteSample, titleVisibility: .visible) {
                Button("Delete sample data", role: .destructive) { store.deleteSampleData() }
            } message: {
                Text("Removes all nights labelled Sample data and any experiments built on them. Nights you logged yourself stay.")
            }
        }
        .listStyleDark()
    }

    private var microphoneStatus: String {
        switch store.recorder.access {
        case .allowed: "Allowed"
        case .denied: "Off (iOS Settings → Tonight)"
        case .notAsked: "Asked when you first track"
        }
    }
}

private extension View {
    /// Applies the app's row styling to every List inside.
    func listStyleDark() -> some View {
        self
            .environment(\.defaultMinListRowHeight, 48)
            .tint(Palette.sage)
    }
}

// MARK: - Rules

struct RulesView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        List {
            Section {
                Text("These provisional rules decide which nights count and how results are worded. They're simple heuristics for this prototype, not validated statistics. Changes apply to experiments you start from now on. Existing experiments keep the rules they started with.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
            }
            .listRowBackground(Palette.surface)
            Section("Experiment nights") {
                Stepper("Aim for \(store.data.rules.targetValidNights) valid nights", value: $store.data.rules.targetValidNights, in: 3...14)
                Stepper("Compare with at least \(store.data.rules.minValidNights)", value: $store.data.rules.minValidNights, in: 3...store.data.rules.targetValidNights)
                Stepper("Extend by up to \(store.data.rules.maxExtensionNights) evenings", value: $store.data.rules.maxExtensionNights, in: 0...14)
            }
            .listRowBackground(Palette.surface)
            Section("Baseline") {
                Stepper("Look back \(store.data.rules.baselineWindowNights) days", value: $store.data.rules.baselineWindowNights, in: 7...30)
                Stepper("Need at least \(store.data.rules.minBaselineNights) nights", value: $store.data.rules.minBaselineNights, in: 3...14)
            }
            .listRowBackground(Palette.surface)
            Section("Wording thresholds") {
                Stepper("“Similar” within \(store.data.rules.similarMinutes) min", value: $store.data.rules.similarMinutes, in: 5...60, step: 5)
                Stepper("Feelings need \(store.data.rules.minCheckInsPerSide) check-ins per side", value: $store.data.rules.minCheckInsPerSide, in: 1...7)
                Stepper("Rested share differs by \(store.data.rules.restedSharePoints) points", value: $store.data.rules.restedSharePoints, in: 5...40, step: 5)
            }
            .listRowBackground(Palette.surface)
            Section {
                Button("Reset to defaults") { store.resetRules() }
            } footer: {
                Text("Nights shorter than \(Fmt.duration(store.data.rules.minNightMinutes)) or longer than \(Fmt.duration(store.data.rules.maxNightMinutes)) are treated as invalid.")
            }
            .listRowBackground(Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .background(ScreenBackground())
        .navigationTitle("Comparison rules")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .tint(Palette.sage)
    }
}

// MARK: - Scenarios

struct ScenarioPickerView: View {
    @Environment(AppStore.self) private var store
    let onLoaded: () -> Void
    @State private var pending: SampleScenario?

    var body: some View {
        List {
            Section {
                Label("Loading a scenario replaces your nights, check-ins, and experiments with labelled sample data.", systemImage: "testtube.2")
                    .font(.footnote).foregroundStyle(Palette.caution)
            }
            .listRowBackground(Palette.surface)
            Section {
                ForEach(SampleScenario.allCases) { s in
                    Button { pending = s } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.title).foregroundStyle(Palette.cream)
                            Text(s.detail).font(.footnote).foregroundStyle(Palette.creamMuted)
                        }
                    }
                }
            }
            .listRowBackground(Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .background(ScreenBackground())
        .navigationTitle("Sample scenarios")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .confirmationDialog("Replace your data with sample data?",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible) {
            Button("Replace with “\(pending?.title ?? "")”", role: .destructive) {
                if let s = pending {
                    store.loadScenario(s)
                    store.selectedTab = .tonight
                    onLoaded()
                }
            }
        } message: {
            Text("Everything you logged will be removed from this device.")
        }
    }
}

// MARK: - Info pages

struct InfoPage: View {
    let title: String
    let sections: [(heading: String, body: String)]

    var body: some View {
        ScreenScroll {
            Text(title).font(.serif(.largeTitle)).foregroundStyle(Palette.cream).accessibilityAddTraits(.isHeader)
            ForEach(sections, id: \.heading) { s in
                VStack(alignment: .leading, spacing: 6) {
                    Text(s.heading).font(.headline).foregroundStyle(Palette.cream)
                    Text(s.body).font(.subheadline).foregroundStyle(Palette.creamMuted)
                }
                .card()
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

struct PrivacyView: View {
    var body: some View {
        InfoPage(title: "Privacy", sections: [
            ("Stays on your device", "Your nights, check-ins, and experiments are stored locally in this app. There is no account, no server, no analytics, and no advertising."),
            ("Microphone", "Only when you start sleep tracking. The audio is turned into a loudness number many times a second and immediately thrown away. Tonight keeps just a count of sounds per minute. Nothing is recorded, saved, or sent anywhere."),
            ("Apple Health", "Read-only, and only sleep data, after you allow it. Tonight never writes to Health. Change access any time in the Health app → your profile → Apps → Tonight."),
            ("What isn't collected", "No location, no contacts, no audio recordings."),
            ("Reminders", "Reminders are local notifications you control. They don't contain sleep data."),
            ("Deleting your data", "Settings → Delete all my data removes everything from this device.")
        ])
    }
}

struct SafetyView: View {
    var body: some View {
        InfoPage(title: "Safety note", sections: [
            ("Not a medical device", "Tonight doesn't diagnose, treat, or screen for any condition, including snoring or sleep apnea. All numbers are estimates. Logged bed and wake times describe a window, not measured sleep, and microphone nights are estimated from sound."),
            ("Experiments are small", "Experiments describe your own history and can't show cause. Other changes could also explain a difference."),
            ("When to get help", "If you often feel unrefreshed, struggle to stay awake during the day, snore loudly, stop breathing in your sleep, or sleep trouble affects your mood or safety, talk to a clinician. Don't drive if you're drowsy.")
        ])
    }
}

struct PrototypeStatusView: View {
    var body: some View {
        InfoPage(title: "Prototype status", sections: [
            ("Working", "Manual night logging and editing, morning check-ins, experiment setup/progress/stop/result, past results, local persistence, local reminders, Apple Health sleep import, and microphone sleep estimates."),
            ("Provisional: sound estimate", "Sleep from sound uses simple, untested thresholds (Core/SleepImport.swift → SoundEstimatorRules). Treat it as a rough guide, not a measurement."),
            ("Not connected: Premium", "No StoreKit products, prices, or purchases exist. The subscription screen is a preview only."),
            ("Provisional rules", "Result wording uses configurable heuristic thresholds (Settings → Comparison rules), not validated statistics.")
        ])
    }
}
