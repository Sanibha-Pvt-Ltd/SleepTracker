import SwiftUI
import UserNotifications

struct AlarmView: View {
    private var store: SmartAlarmStore { SmartAlarmStore.shared }
    private var coordinator: SmartAlarmCoordinator { SmartAlarmCoordinator.shared }
    private var listener: AlarmListener { AlarmListener.shared }

    private enum Editing: Identifiable {
        case new(SmartAlarm)
        case existing(SmartAlarm)
        var id: UUID {
            switch self { case .new(let a), .existing(let a): return a.id }
        }
    }

    @State private var editing: Editing?
    @State private var showHow = false
    @Environment(\.openURL) private var openURL

    init() {
        // Starts the notification delegate and wake loop at launch, regardless of the selected tab.
        SmartAlarmCoordinator.shared.start()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Metrics.gap) {
                    nextAlarmCard
                    permissionCard
                    alarmsSection
                    smartDetectionCard
                    honestyCard
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .navigationTitle("Alarm")
            .nightScreen()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editing = .new(SmartAlarm()) } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add alarm")
                        .accessibilityIdentifier("alarm.add")
                }
            }
            .sheet(item: $editing) { e in
                switch e {
                case .new(let a):
                    AlarmEditorView(alarm: a, isNew: true, onSave: saved, onDelete: nil)
                case .existing(let a):
                    AlarmEditorView(alarm: a, isNew: false, onSave: saved, onDelete: { store.delete(a.id) })
                }
            }
            .task { await coordinator.refreshAuthorization() }
        }
    }

    private func saved(_ alarm: SmartAlarm) {
        store.save(alarm)
        if coordinator.authorization == .notDetermined {
            Task { await coordinator.requestPermission() }
        }
    }

    // MARK: Next alarm

    private var nextAlarmCard: some View {
        TimelineView(.periodic(from: .now, by: 15)) { ctx in
            VStack(alignment: .leading, spacing: 6) {
                if let next = store.nextAlarm(after: ctx.date) {
                    Text("NEXT ALARM").font(.caption2.weight(.bold)).tracking(1.2).foregroundStyle(Palette.accentWarm)
                    Text(countdown(to: next.fire, from: ctx.date))
                        .font(.system(size: 34, weight: .semibold, design: .rounded)).foregroundStyle(Palette.text)
                    Text(nextDetail(next.alarm, fire: next.fire))
                        .font(.subheadline).foregroundStyle(Palette.textMuted)
                } else {
                    Label("No alarm is set", systemImage: "alarm")
                        .font(.headline).foregroundStyle(Palette.text)
                    Text("Add an alarm to wake up gently inside a smart window.")
                        .font(.subheadline).foregroundStyle(Palette.textMuted)
                }
                if let (alarm, until) = coordinator.snoozedUntil.compactMap({ id, d in
                    store.alarms.first(where: { $0.id == id }).map { ($0, d) }
                }).first {
                    Label("\(alarm.displayLabel) snoozed until \(until.formatted(date: .omitted, time: .shortened))",
                          systemImage: "zzz")
                        .font(.footnote).foregroundStyle(Palette.accent).padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(padding: 18)
        }
    }

    private func countdown(to fire: Date, from now: Date) -> String {
        let mins = max(0, Int((fire.timeIntervalSince(now) / 60).rounded(.up)))
        let d = mins / 1440, h = (mins % 1440) / 60, m = mins % 60
        if d > 0 { return "in \(d)d \(h)h" }
        if h > 0 { return "in \(h) h \(m) min" }
        return "in \(m) min"
    }

    private func nextDetail(_ a: SmartAlarm, fire: Date) -> String {
        let day = fire.formatted(.dateTime.weekday(.wide))
        if a.windowMinutes > 0 {
            return "\(day) \(a.timeText()). Window opens at \(a.windowStartText())."
        }
        return "\(day) \(a.timeText())"
    }

    // MARK: Permission

    @ViewBuilder private var permissionCard: some View {
        switch coordinator.authorization {
        case .notDetermined:
            notice(icon: "bell.badge", tint: Palette.accent, title: "Allow notifications",
                   text: "iOS delivers Drowse alarms as time-sensitive notifications so they can sound with the app closed. Without permission they only work while Drowse is open.",
                   button: "Allow notifications") { Task { await coordinator.requestPermission() } }
        case .denied:
            notice(icon: "bell.slash.fill", tint: Palette.warn, title: "Notifications are off",
                   text: "Alarms will only ring while Drowse is open. Turn on notifications and sounds for Drowse in Settings.",
                   button: "Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        default:
            if coordinator.timeSensitiveSetting == .disabled {
                notice(icon: "exclamationmark.triangle.fill", tint: Palette.accentWarm, title: "Time Sensitive is off",
                       text: "Turn on Time Sensitive Notifications for Drowse in Settings so alarms can break through a Focus.",
                       button: "Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
        }
    }

    private func notice(icon: String, tint: Color, title: String, text: String, button: String,
                        action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(tint)
            Text(text).font(.footnote).foregroundStyle(Palette.textMuted)
            Button(button, action: action).buttonStyle(PrimaryButtonStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    // MARK: Smart detection

    @ViewBuilder private var smartDetectionCard: some View {
        if store.alarms.contains(where: { $0.isEnabled && $0.smartDetection && $0.windowMinutes > 0 }) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Smart detection", systemImage: "waveform.badge.mic")
                    .font(.headline).foregroundStyle(Palette.text)
                switch listener.state {
                case .listening:
                    HStack(spacing: 10) {
                        Image(systemName: "mic.fill").foregroundStyle(Palette.good)
                        ProgressView(value: listener.level).tint(Palette.good)
                    }
                    Text(listener.isCalibrated
                         ? "Listening for movement noise. Inside your wake window, Drowse will wake you early if it hears you stir."
                         : "Learning the room's quiet level for about two minutes before it can detect anything.")
                        .font(.footnote).foregroundStyle(Palette.textMuted)
                    Button("Stop listening") { listener.stop() }
                        .buttonStyle(.bordered).tint(Palette.accent)
                case .starting:
                    ProgressView().tint(Palette.accent)
                case .denied:
                    Text("Microphone access is off. Enable it for Drowse in Settings to use smart detection. Your alarm still sounds at the end of the window.")
                        .font(.footnote).foregroundStyle(Palette.warn)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }.buttonStyle(.bordered).tint(Palette.accent)
                case .failed(let message):
                    Text(message).font(.footnote).foregroundStyle(Palette.warn)
                    Button("Try again") { Task { await listener.start() } }.buttonStyle(.bordered).tint(Palette.accent)
                case .idle:
                    Text("Off right now. Start it when you go to bed and leave Drowse open or in the background. It uses the microphone (you will see the orange dot), keeps nothing, and only measures loudness. Snoring or noise from others can trigger it too.")
                        .font(.footnote).foregroundStyle(Palette.textMuted)
                    Button("Start listening") { Task { await listener.start() } }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("alarm.listen")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }

    // MARK: Alarm list

    @ViewBuilder private var alarmsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Alarms").font(.title3.weight(.semibold)).foregroundStyle(Palette.text)
            if store.alarms.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "alarm.waves.left.and.right.fill").font(.largeTitle).foregroundStyle(Palette.accent)
                    Text("No alarms yet").font(.headline).foregroundStyle(Palette.text)
                    Button("Add an alarm") { editing = .new(SmartAlarm()) }.buttonStyle(PrimaryButtonStyle())
                }
                .frame(maxWidth: .infinity)
                .card(padding: 24)
            } else {
                ForEach(store.sortedAlarms) { alarm in row(alarm) }
            }
        }
    }

    private func row(_ alarm: SmartAlarm) -> some View {
        HStack(spacing: 12) {
            Button { editing = .existing(alarm) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(alarm.timeText())
                        .font(.system(size: 36, weight: .light, design: .rounded))
                        .foregroundStyle(alarm.isEnabled ? Palette.text : Palette.textFaint)
                    Text("\(alarm.displayLabel), \(alarm.repeatSummary)")
                        .font(.subheadline).foregroundStyle(alarm.isEnabled ? Palette.textMuted : Palette.textFaint)
                    HStack(spacing: 6) {
                        Image(systemName: alarm.tone.symbol)
                        Text(alarm.windowMinutes > 0 ? "\(alarm.windowStartText()) to \(alarm.timeText())" : "Exact time")
                        if alarm.smartDetection { Image(systemName: "waveform.badge.mic") }
                    }
                    .font(.caption).foregroundStyle(Palette.textFaint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Toggle("Enabled", isOn: Binding(get: { alarm.isEnabled }, set: { store.setEnabled(alarm.id, $0) }))
                .labelsHidden()
                .tint(Palette.accent)
                .accessibilityIdentifier("alarm.toggle")
        }
        .card()
        .contextMenu {
            Button("Edit", systemImage: "pencil") { editing = .existing(alarm) }
            Button("Test ringing", systemImage: "bell.and.waves.left.and.right") { coordinator.test(alarm) }
            Button("Delete", systemImage: "trash", role: .destructive) { store.delete(alarm.id) }
        }
    }

    // MARK: Honest copy

    private var honestyCard: some View {
        DisclosureGroup(isExpanded: $showHow) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Your alarm is a time-sensitive notification scheduled with iOS for the end of the wake window. It sounds even if Drowse is closed or your phone is locked.")
                Text("iOS does not let apps run while they are suspended, so the early wake inside the window only happens when Drowse is open, or running in the background with the microphone listening. If you force-quit the app, only the wake-time notification remains.")
                Text("iOS limits notification sounds to 30 seconds, so a closed-app alarm rings once and then stays on your lock screen with Snooze and Stop. Open Drowse to get the full rising tone.")
                Text("Keep the ringer or media volume up and Focus modes set to allow Drowse. For anything critical, add a second alarm as a backup.")
            }
            .font(.footnote)
            .foregroundStyle(Palette.textMuted)
            .padding(.top, 8)
        } label: {
            Label("How alarms work, honestly", systemImage: "info.circle").font(.subheadline.weight(.medium)).foregroundStyle(Palette.text)
        }
        .tint(Palette.accent)
        .card()
    }
}
