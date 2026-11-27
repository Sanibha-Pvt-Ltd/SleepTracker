import SwiftUI

/// Profile sheet: membership, sleep sources, reminders, experiment pause, rules, data, demo scenarios,
/// product measurement and the privacy / safety / platform notes.
struct ProfileView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var showPlans = false
    @State private var showManage = false
    @State private var exportURL: URL?
    @State private var exportError: String?
    @State private var confirmDeleteDemo = false
    @State private var confirmDeleteAll = false
    @State private var pendingScenario: DemoScenario?

    var body: some View {
        NavigationStack {
            List {
                membershipSection
                sourcesSection
                remindersSection
                experimentSection
                rulesSection
                dataSection
                scenariosSection
                aboutSection
            }
            .scrollContentBackground(.hidden)
            .background(ScreenBackground())
            .environment(\.defaultMinListRowHeight, 48)
            .tint(Palette.sage)
            .listSectionSpacing(24)
            .listRowSeparatorTint(Palette.divider)
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: close)
                }
            }
        }
        .sheet(isPresented: $showPlans) { PaywallView() }
        .tonightManageSubscriptionsSheet(isPresented: $showManage)
        .confirmationDialog("Delete demo data?", isPresented: $confirmDeleteDemo, titleVisibility: .visible) {
            Button("Delete demo data", role: .destructive) { store.deleteDemoData() }
        } message: {
            Text("Removes every night labelled Demo data and any experiments and observations built on them. Nights you logged or imported yourself stay.")
        }
        .confirmationDialog("Delete all your data?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Delete everything", role: .destructive) {
                store.deleteAllData()
                close()
            }
        } message: {
            Text("This permanently removes every night, check-in, experiment, result, observation and usage count from this device. It can't be undone. Records in Apple Health aren't touched.")
        }
        .confirmationDialog("Replace your data with a demo?",
                            isPresented: Binding(get: { pendingScenario != nil }, set: { if !$0 { pendingScenario = nil } }),
                            titleVisibility: .visible, presenting: pendingScenario) { s in
            Button("Load “\(s.title)”", role: .destructive) {
                store.loadScenario(s)
                close()
            }
        } message: { _ in
            Text("Your current nights, check-ins, experiments and observations on this device are replaced with labelled demo data. Export first if you want to keep them.")
        }
    }

    private func close() {
        store.showProfile = false
        dismiss()
    }

    // MARK: Membership

    private var membershipSection: some View {
        Section {
            if let e = store.entitlement {
                LabeledContent("Plan", value: e.planName)
                if let expiry = e.expiryText {
                    Text(expiry).font(.footnote).foregroundStyle(Palette.creamMuted)
                }
                if e.isTestEnvironment {
                    Label("Test environment", systemImage: "hammer")
                        .font(.footnote).foregroundStyle(Palette.caution)
                }
                if e.isSubscription {
                    Button("Manage subscription") { showManage = true }
                }
            } else {
                LabeledContent("Plan", value: "Free")
                Text("Free includes your sleep history, manual logging, baseline observations and your first complete experiment.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
                Button("See plans") { showPlans = true }
            }
            Button {
                Task { await store.restorePurchases() }
            } label: {
                HStack {
                    Text(store.isRestoring ? "Restoring…" : "Restore purchases")
                    if store.isRestoring {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(store.isRestoring)
            if let message = store.purchaseMessage {
                Label(message, systemImage: "checkmark.circle").font(.footnote).foregroundStyle(Palette.cream)
            }
            if let error = store.purchaseError {
                Label(error, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(Palette.caution)
            }
        } header: {
            Text("Membership").font(.footnote).foregroundStyle(Palette.creamMuted)
        } footer: {
            Text("Your recorded nights and past results always stay available, whatever your plan.")
        }
        .listRowBackground(Palette.surface)
    }

    // MARK: Sleep sources

    private var sourcesSection: some View {
        Section {
            if !store.healthAvailable {
                LabeledContent("Apple Health", value: "Not available")
                Text("Apple Health isn't available on this device. You can keep logging nights in the Journal.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
            } else if store.healthConnected {
                LabeledContent("Apple Health", value: "Connected")
                if let last = store.data.healthLastSync {
                    LabeledContent("Last synced", value: last.formatted(date: .abbreviated, time: .shortened))
                }
                Button {
                    Task { await store.syncHealth() }
                } label: {
                    HStack {
                        Text(store.isSyncingHealth ? "Syncing…" : "Sync now")
                        if store.isSyncingHealth {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(store.isSyncingHealth)
                Button("Stop syncing", role: .destructive) { store.disconnectHealth() }.foregroundStyle(Palette.caution)
            } else {
                Button {
                    Task { await store.connectHealth() }
                } label: {
                    HStack {
                        Label(store.isSyncingHealth ? "Connecting…" : "Connect Apple Health", systemImage: "heart.text.square")
                        if store.isSyncingHealth {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(store.isSyncingHealth)
            }
            if let notice = store.healthNotice {
                Text(notice).font(.footnote).foregroundStyle(Palette.creamMuted)
            }
            if let error = store.healthError {
                Label(error, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(Palette.caution)
            }
            LabeledContent("Microphone", value: store.recorder.access.label)
            LabeledContent("Manual journal", value: "Always available")
        } header: {
            Text("Sleep sources").font(.footnote).foregroundStyle(Palette.creamMuted)
        } footer: {
            Text("Tonight only reads sleep from Apple Health and never writes to it. The microphone estimates sleep from sound when you start tracking on the Tonight tab; it keeps only per-minute counts and never saves audio. Nights you enter or correct yourself are never overwritten.")
        }
        .listRowBackground(Palette.surface)
    }

    // MARK: Reminders

    private var reminderEnabled: Binding<Bool> {
        Binding(get: { store.data.reminder.enabled },
                set: { on in Task { await store.setReminder(enabled: on, minutes: store.data.reminder.minutes) } })
    }

    private var reminderTime: Binding<Date> {
        Binding(get: { store.today.at(minutes: store.data.reminder.minutes) },
                set: { d in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                    let minutes = (c.hour ?? 21) * 60 + (c.minute ?? 0)
                    Task { await store.setReminder(enabled: store.data.reminder.enabled, minutes: minutes) }
                })
    }

    private var remindersPaused: Binding<Bool> {
        Binding(get: { store.data.reminder.paused },
                set: { on in Task { await store.setRemindersPaused(on) } })
    }

    private var remindersSection: some View {
        Section {
            Toggle("Evening reminder", isOn: reminderEnabled)
            if store.data.reminder.enabled {
                DatePicker("Time", selection: reminderTime, displayedComponents: .hourAndMinute)
                Toggle("Pause reminders", isOn: remindersPaused)
            }
            if let notice = store.reminderNotice {
                Label(notice, systemImage: "bell.slash").font(.footnote).foregroundStyle(Palette.caution)
            }
        } header: {
            Text("Reminders").font(.footnote).foregroundStyle(Palette.creamMuted)
        } footer: {
            Text("A local notification on this device. It never includes sleep data, and it's silent while reminders or your experiment are paused.")
        }
        .listRowBackground(Palette.surface)
    }

    // MARK: Experiment

    private var experimentSection: some View {
        Section {
            if let e = store.activeExperiment {
                LabeledContent("Running", value: e.planTitle)
                if e.status == .paused {
                    Button("Resume experiment") { store.resume(e.id) }
                } else {
                    Button("Pause experiment") { store.pause(e.id) }
                }
            } else {
                Text("No experiment is running.").foregroundStyle(Palette.creamMuted)
            }
        } header: {
            Text("Experiment").font(.footnote).foregroundStyle(Palette.creamMuted)
        } footer: {
            Text("Pause for illness, travel or a rough week. Paused evenings don't count, and the plan picks up where it left off.")
        }
        .listRowBackground(Palette.surface)
    }

    // MARK: Rules

    private var rulesSection: some View {
        Section {
            NavigationLink("Comparison rules") { ComparisonRulesView() }
            NavigationLink("Product measurement") { ProductMeasurementView() }
        } header: {
            Text("How results are worked out").font(.footnote).foregroundStyle(Palette.creamMuted)
        }
        .listRowBackground(Palette.surface)
    }

    // MARK: Your data

    private var dataSection: some View {
        Section {
            if let exportURL {
                ShareLink(item: exportURL) {
                    Label("Share export file", systemImage: "square.and.arrow.up")
                }
            } else {
                Button {
                    prepareExport()
                } label: {
                    Label("Export my data", systemImage: "doc.badge.arrow.up")
                }
            }
            if let exportError {
                Label(exportError, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(Palette.caution)
            }
            if store.isDemo {
                Button("Delete demo data", role: .destructive) { confirmDeleteDemo = true }.foregroundStyle(Palette.caution)
            }
            Button("Delete all my data", role: .destructive) { confirmDeleteAll = true }.foregroundStyle(Palette.caution)
        } header: {
            Text("Your data").font(.footnote).foregroundStyle(Palette.creamMuted)
        } footer: {
            Text("The export is a readable JSON file with every night (and its source), check-in, experiment, result, saved observation, reminder setting and comparison rule stored on this device.")
        }
        .listRowBackground(Palette.surface)
    }

    private func prepareExport() {
        exportError = nil
        do {
            exportURL = try store.exportData()
        } catch {
            exportError = "Couldn't create the export file: \(error.localizedDescription)"
        }
    }

    // MARK: Demo scenarios

    private var scenariosSection: some View {
        Section {
            ForEach(DemoScenario.allCases) { s in
                Button { pendingScenario = s } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(s.title).foregroundStyle(Palette.cream)
                        Text(s.detail).font(.footnote).foregroundStyle(Palette.creamMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                }
                .accessibilityHint("Replaces your current data with demo data")
            }
        } header: {
            Text("Demo scenarios").font(.footnote).foregroundStyle(Palette.creamMuted)
        } footer: {
            Text("Demo nights are labelled Demo data everywhere they appear.")
        }
        .listRowBackground(Palette.surface)
    }

    // MARK: About

    private var aboutSection: some View {
        Section {
            NavigationLink("Privacy") { ProfileInfoPage.privacy }
            NavigationLink("Safety & guidance") { ProfileInfoPage.safety }
            NavigationLink("Platform notes & limitations") { ProfileInfoPage.platform }
            Button("Replay onboarding") {
                store.replayOnboarding()
                close()
            }
        } header: {
            Text("About").font(.footnote).foregroundStyle(Palette.creamMuted)
        }
        .listRowBackground(Palette.surface)
    }
}
