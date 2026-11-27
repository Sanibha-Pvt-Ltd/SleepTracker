import SwiftUI
import UIKit
import Combine

enum SleepRoute: Hashable {
    case report(UUID)
    case history
}

struct SleepView: View {
    private let session = SleepSession.shared
    private let store = SleepStore.shared
    @Bindable private var settings = SleepSettings.shared

    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [SleepRoute] = []
    @State private var showSleepMode = false
    @State private var pendingRoute: SleepRoute?
    @State private var micPermission = SleepMicPermission.current
    @State private var showMicDenied = false
    @State private var reminderDenied = false
    @State private var healthNote: String?
    @State private var bootstrapped = false
    @State private var showRecovery = false

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: Metrics.gap) {
                    header
                    hero
                    if let last = store.latest { lastNightCard(last) }
                    bedtimeCard
                    let week = store.recentNights(days: 7)
                    if !week.isEmpty { weekCard(week) }
                    optionsCard
                    historySection
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, Metrics.gap)
            }
            .nightScreen()
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: SleepRoute.self) { route in
                switch route {
                case .report(let id): SleepReportView(nightID: id)
                case .history: SleepHistoryView()
                }
            }
        }
        .fullScreenCover(isPresented: $showSleepMode, onDismiss: {
            if let route = pendingRoute { path = [route]; pendingRoute = nil }
        }) {
            SleepModeView { result in
                if case .saved(let id) = result { pendingRoute = .report(id) }
            }
        }
        .confirmationDialog("Microphone access is off", isPresented: $showMicDenied, titleVisibility: .visible) {
            Button("Track Bedtime Only") { begin(audio: false) }
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Drowse needs the microphone to detect snoring and movement. You can still track your bedtime and wake time without it.")
        }
        .alert("Unfinished night found", isPresented: $showRecovery, presenting: session.pendingRecovery) { cp in
            if cp.lastUpdate.timeIntervalSince(cp.start) >= Double(SleepAnalyzer.minimumMinutes) * 60 {
                Button("Save Night") {
                    if case .saved(let id) = session.resolveRecovery(save: true) { path = [.report(id)] }
                }
            }
            Button("Discard", role: .destructive) { session.resolveRecovery(save: false) }
            Button("Decide Later", role: .cancel) {}
        } message: { cp in
            let minutes = Int(cp.lastUpdate.timeIntervalSince(cp.start) / 60)
            Text("Tracking that began at \(cp.start.formatted(date: .omitted, time: .shortened)) stopped at \(cp.lastUpdate.formatted(date: .omitted, time: .shortened)) because Drowse was no longer running (closed, ended by iOS, or crashed). \(SleepFormat.duration(minutes: minutes)) were recorded; the time after that is kept as not recorded, never as sleep.\(minutes < SleepAnalyzer.minimumMinutes ? " That is under 20 minutes, so it can only be discarded." : "")")
        }
        .alert("Reminders are off", isPresented: $reminderDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text("Allow notifications for Drowse in Settings to get a bedtime reminder.")
        }
        .onChange(of: settings.bedtimeMinutes) { _, _ in SleepReminder.sync(settings) }
        .onChange(of: settings.reminderEnabled) { _, _ in SleepReminder.sync(settings) }
        .onChange(of: settings.reminderLeadMinutes) { _, _ in SleepReminder.sync(settings) }
        .onChange(of: settings.autoStartEnabled) { _, _ in SleepAutoStart.sync(settings) }
        .onChange(of: settings.bedtimeMinutes) { _, _ in SleepAutoStart.sync(settings) }
        .onChange(of: SleepAutoStart.shared.pendingStart) { _, pending in if pending { consumePendingStart() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                micPermission = SleepMicPermission.current
                autoStartTick()
            }
        }
        .onReceive(Timer.publish(every: 15, on: .main, in: .common).autoconnect()) { _ in autoStartTick() }
        .onDisappear { if !session.isRunning { UIApplication.shared.isIdleTimerDisabled = false } }
        .task {
            guard !bootstrapped else { return }
            bootstrapped = true
            SleepReminder.sync(settings)
            SleepAutoStart.sync(settings)
            #if DEBUG
            if SleepDebug.fakeSession == 1 || SleepDebug.fakeSession == 3 {
                store.debugReplace(with: SleepDebug.seedNights())
                if SleepDebug.fakeSession == 1, let latest = store.latest { path = [.report(latest.id)] }
            } else if SleepDebug.fakeSession == 2 || SleepDebug.fakeSession == 4 {
                session.start(withAudio: SleepDebug.fakeSession == 4)
                showSleepMode = true
                // `-debugAutoStopSeconds N`: stop and save after N seconds and write the observation report to
                // Documents/DebugReports (device verification without UI automation). Debug builds only.
                if SleepDebug.autoStopSeconds > 0 {
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(SleepDebug.autoStopSeconds))
                        guard case .saved(let id) = session.finish(), let night = store.night(id) else { return }
                        SleepDebug.writeReport(night)
                        showSleepMode = false
                        path = [.report(id)]
                    }
                }
            }
            // `-fakeSession 5`: open a stored (real) night's report, for screenshots and UI tests: the latest night, or
            // the one whose id starts with `-debugNightPrefix <prefix>`.
            if SleepDebug.fakeSession == 5 {
                let prefix = UserDefaults.standard.string(forKey: "debugNightPrefix")
                if let night = prefix.flatMap({ p in store.nights.first { $0.id.uuidString.hasPrefix(p) } }) ?? store.latest { path = [.report(night.id)] }
            }
            // `-debugSaveRecovery YES`: save an unfinished night without the alert (device kill/recovery tests).
            if UserDefaults.standard.bool(forKey: "debugSaveRecovery"), session.pendingRecovery != nil,
               case .saved(let id) = session.resolveRecovery(save: true) {
                if let night = store.night(id) { SleepDebug.writeReport(night) }
                path = [.report(id)]
            }
            #endif
            if session.isRunning { showSleepMode = true } else { showRecovery = session.pendingRecovery != nil }
            if SleepAutoStart.shared.pendingStart { consumePendingStart() }
        }
    }

    // MARK: Header & hero

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day()).uppercased())
                .font(.caption.weight(.semibold)).tracking(1).foregroundStyle(Palette.textFaint)
            Text(greeting).font(.largeTitle.weight(.bold)).foregroundStyle(Palette.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        case 18..<22: "Good evening"
        default: "Time to rest"
        }
    }

    private var hero: some View {
        VStack(spacing: 14) {
            Image(systemName: "moon.stars.fill")
                .font(.system(size: 44)).foregroundStyle(Palette.accentWarm)
                .symbolRenderingMode(.hierarchical)
            if session.isRunning {
                Text("Tracking since \(session.startDate.formatted(date: .omitted, time: .shortened))")
                    .font(.headline).foregroundStyle(Palette.text)
                Button { showSleepMode = true } label: { Text("Open Sleep Mode") }
                    .buttonStyle(PrimaryButtonStyle())
            } else {
                Text("Ready when you are").font(.headline).foregroundStyle(Palette.text)
                Text("Plug in your phone and place it on the mattress near your pillow, then start tracking. Drowse listens for snoring and noise and feels movement on-device — nothing is uploaded.")
                    .font(.subheadline).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center)
                Button(action: startTapped) { Label("Start Sleep Tracking", systemImage: "moon.zzz.fill") }
                    .buttonStyle(PrimaryButtonStyle())
                micStatus
            }
        }
        .frame(maxWidth: .infinity)
        .card(padding: 20)
    }

    @ViewBuilder private var micStatus: some View {
        switch micPermission {
        case .granted:
            Label("Microphone ready", systemImage: "mic.fill").font(.caption).foregroundStyle(Palette.good)
        case .denied:
            Label("Microphone access is off — bedtime-only tracking", systemImage: "mic.slash.fill").font(.caption).foregroundStyle(Palette.warn)
        case .undetermined:
            Label("You'll be asked for microphone access", systemImage: "mic").font(.caption).foregroundStyle(Palette.textFaint)
        }
    }

    private func startTapped() {
        switch SleepMicPermission.current {
        case .granted:
            begin(audio: true)
        case .undetermined:
            Task {
                let granted = await SleepMicPermission.request()
                micPermission = SleepMicPermission.current
                begin(audio: granted)
            }
        case .denied:
            showMicDenied = true
        }
    }

    private func begin(audio: Bool) {
        session.start(withAudio: audio)
        showSleepMode = true
    }

    /// The user opened Drowse from the bedtime notification: start tracking and Sleep mode right away.
    private func consumePendingStart() {
        SleepAutoStart.shared.pendingStart = false
        guard !session.isRunning, session.pendingRecovery == nil, !showSleepMode else { return }
        startTapped()
    }

    /// Runs while the Sleep tab is on screen. Keeps the screen awake in the hour before bedtime so Drowse stays
    /// open, then starts tracking by itself once bedtime arrives.
    private func autoStartTick() {
        guard settings.autoStartEnabled, !session.isRunning else { return }
        let until = SleepAutoStart.minutesUntilBedtime(settings)
        UIApplication.shared.isIdleTimerDisabled = until <= 60 || until >= 1435
        guard scenePhase == .active, !showSleepMode, session.pendingRecovery == nil,
              SleepAutoStart.shouldStartNow(settings: settings) else { return }
        SleepAutoStart.markStarted(settings: settings)
        startTapped()
    }

    // MARK: Cards

    private func lastNightCard(_ night: SleepNight) -> some View {
        NavigationLink(value: SleepRoute.report(night.id)) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Last night").font(.headline).foregroundStyle(Palette.text)
                    Spacer()
                    Text(night.end.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())).font(.caption).foregroundStyle(Palette.textFaint)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.textFaint)
                }
                HStack(spacing: 18) {
                    SleepScoreRing(score: night.displayScore, size: 84, lineWidth: 9)
                    VStack(alignment: .leading, spacing: 6) {
                        summaryLine("bed.double.fill", night.durationSummary)
                        if night.summary.hasAudio {
                            if night.hasStageData {
                                summaryLine("gauge.with.needle", "\(SleepFormat.percent(night.summary.efficiency)) efficiency")
                            } else if night.hasBreathMeasurements {
                                let o = SleepStageRuleEngine.analyze(bins: night.bins, start: night.start)
                                summaryLine("moon.zzz", "Deep \(SleepFormat.duration(minutes: SleepStageRuleEngine.minutes(o, .deep))) · REM \(SleepFormat.duration(minutes: SleepStageRuleEngine.minutes(o, .rem)))")
                            } else {
                                summaryLine("moon.zzz", "Sleep stages unavailable")
                            }
                            summaryLine("waveform.path", night.summary.snoreMinutes == 0 ? "No snoring" : "Snoring \(SleepFormat.percent(night.summary.snoreFraction))")
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .card()
        }
        .buttonStyle(.plain)
    }

    private func summaryLine(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon).font(.subheadline).foregroundStyle(Palette.textMuted)
    }

    private var bedtimeCard: some View {
        let bedtimeBinding = Binding<Date>(
            get: { SleepFormat.clock(settings.bedtimeMinutes) },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                settings.bedtimeMinutes = (c.hour ?? 23) * 60 + (c.minute ?? 0)
            })
        let reminderBinding = Binding<Bool>(
            get: { settings.reminderEnabled },
            set: { on in
                guard on else { settings.reminderEnabled = false; return }
                Task {
                    if await SleepReminder.requestAuthorization() { settings.reminderEnabled = true } else { reminderDenied = true }
                }
            })
        let fire = ((settings.bedtimeMinutes - settings.reminderLeadMinutes) % 1440 + 1440) % 1440
        return VStack(spacing: 12) {
            DatePicker(selection: bedtimeBinding, displayedComponents: .hourAndMinute) {
                Label("Bedtime goal", systemImage: "bed.double").foregroundStyle(Palette.text)
            }
            Divider().overlay(Palette.textFaint.opacity(0.3))
            Toggle(isOn: reminderBinding) {
                Label("Bedtime reminder", systemImage: "bell").foregroundStyle(Palette.text)
            }
            .tint(Palette.accent)
            if settings.reminderEnabled {
                Picker(selection: $settings.reminderLeadMinutes) {
                    Text("At bedtime").tag(0)
                    Text("15 min before").tag(15)
                    Text("30 min before").tag(30)
                    Text("1 hour before").tag(60)
                } label: {
                    Text("Remind me").foregroundStyle(Palette.text)
                }
                .tint(Palette.accent)
                Text("Daily at \(SleepFormat.clock(fire).formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundStyle(Palette.textFaint).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider().overlay(Palette.textFaint.opacity(0.3))
            Toggle(isOn: Binding(
                get: { settings.autoStartEnabled },
                set: { on in
                    guard on else { settings.autoStartEnabled = false; return }
                    Task {
                        if await SleepReminder.requestAuthorization() { settings.autoStartEnabled = true } else { reminderDenied = true }
                    }
                })) {
                Label("Start tracking at bedtime", systemImage: "mic.badge.plus").foregroundStyle(Palette.text)
            }
            .tint(Palette.accent)
            if settings.autoStartEnabled {
                Text("If Drowse is open on this tab at \(SleepFormat.clock(settings.bedtimeMinutes).formatted(date: .omitted, time: .shortened)), tracking and Sleep mode start by themselves. If it is closed or your phone is locked, you get a notification; tap it to start. iOS does not allow an app to turn on the microphone on its own while it is closed.")
                    .font(.caption).foregroundStyle(Palette.textFaint).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .card()
    }

    private func weekCard(_ week: [SleepNight]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SleepSectionTitle(title: "This week", subtitle: "Hours asleep · number above bar is the sleep score")
            SleepWeekChart(nights: week)
        }
        .card()
    }

    private var optionsCard: some View {
        let healthBinding = Binding<Bool>(
            get: { settings.saveToHealth },
            set: { on in
                guard on else { settings.saveToHealth = false; healthNote = nil; return }
                Task {
                    let ok = await SleepHealth.requestAuthorization()
                    settings.saveToHealth = ok
                    healthNote = ok ? nil : "Allow Drowse to write Sleep in Settings › Health › Data Access & Devices."
                }
            })
        return VStack(spacing: 12) {
            Toggle(isOn: $settings.saveSnoreClips) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Save snore clips", systemImage: "waveform.badge.mic").foregroundStyle(Palette.text)
                    Text("Up to \(SleepAudioPipeline.maxClipsPerNight) short clips (10 s or less) per night, stored only on this device.")
                        .font(.caption).foregroundStyle(Palette.textFaint)
                }
            }
            .tint(Palette.accent)
            Divider().overlay(Palette.textFaint.opacity(0.3))
            Toggle(isOn: healthBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Save to Apple Health", systemImage: "heart.text.square").foregroundStyle(Palette.text)
                    Text(SleepHealth.isAvailable ? "Writes each finished night as sleep analysis." : "Apple Health isn't available on this device.")
                        .font(.caption).foregroundStyle(Palette.textFaint)
                }
            }
            .tint(Palette.accent)
            .disabled(!SleepHealth.isAvailable)
            if let healthNote {
                Text(healthNote).font(.caption).foregroundStyle(Palette.warn).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .card()
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("History").font(.headline).foregroundStyle(Palette.text)
                Spacer()
                if store.nights.count > 5 {
                    NavigationLink(value: SleepRoute.history) { Text("See all").font(.subheadline.weight(.semibold)) }
                }
            }
            if store.nights.isEmpty {
                Text("Your nights will appear here after your first tracked sleep.")
                    .font(.subheadline).foregroundStyle(Palette.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading).card()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(store.nights.prefix(5).enumerated()), id: \.element.id) { index, night in
                        if index > 0 { Divider().overlay(Palette.textFaint.opacity(0.25)) }
                        NavigationLink(value: SleepRoute.report(night.id)) { SleepNightRow(night: night).padding(.vertical, 10) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Delete Night", systemImage: "trash", role: .destructive) { store.delete(night.id) }
                            }
                    }
                }
                .padding(.horizontal, 16)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
            }
        }
    }
}
