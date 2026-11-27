import StoreKit
import SwiftUI

struct ProfileView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    private let store = PremiumStore.shared

    @AppStorage(ProfileKeys.name) private var name = ""
    @AppStorage(ProfileKeys.units) private var units = "metric"
    @AppStorage(ProfileKeys.haptics) private var haptics = true
    @AppStorage(ProfileKeys.sleepGoalHours) private var goalHours = ProfileDefaults.sleepGoalHours
    @AppStorage(ProfileKeys.bedtimeMinutes) private var bedtimeMinutes = ProfileDefaults.bedtimeMinutes
    @AppStorage(ProfileKeys.reminderEnabled) private var reminderEnabled = false
    @AppStorage(ProfileKeys.reminderLeadMinutes) private var reminderLead = ProfileDefaults.reminderLeadMinutes

    @State private var permissions = ProfilePermissions()
    @State private var showOnboarding = false
    @State private var showPaywall = false
    @State private var showManage = false
    @State private var confirmDelete = false
    @State private var dataSummary = ProfileDataStore.Summary(fileCount: 0, bytes: 0)
    @State private var reminderBlocked = false
    @State private var message: ProfileMessage?
    @FocusState private var nameFocused: Bool

    private struct ProfileMessage: Identifiable {
        let id = UUID()
        let title: String
        let text: String
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Metrics.gap + 4) {
                    header
                    premiumCard
                    aboutYouSection
                    preferencesSection
                    accessSection
                    dataSection
                    helpSection
                    aboutSection
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, Metrics.gap)
            }
            .scrollDismissesKeyboard(.interactively)
            .nightScreen()
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.large)
        }
        .task {
            await permissions.refresh()
            dataSummary = ProfileDataStore.summary()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await permissions.refresh() }
            dataSummary = ProfileDataStore.summary()
        }
        .onChange(of: bedtimeMinutes) { _, _ in rescheduleReminder() }
        .onChange(of: reminderLead) { _, _ in rescheduleReminder() }
        .fullScreenCover(isPresented: $showOnboarding) { OnboardingView() }
        .fullScreenCover(isPresented: $showPaywall) { PaywallView() }
        .manageSubscriptionsSheet(isPresented: $showManage)
        .alert(item: $message) { item in
            Alert(title: Text(item.title), message: Text(item.text), dismissButton: .default(Text("OK")))
        }
        .confirmationDialog(
            "Delete all local data?",
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button("Delete Everything", role: .destructive) { deleteAllData() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes your sleep sessions, sound mixes, alarms, preferences and reminders from this device. Sleep records already saved in Apple Health are not removed. This can't be undone.")
        }
    }

    // MARK: Header

    private var initials: String {
        let letters = name.split(separator: " ").prefix(2).compactMap(\.first)
        return String(letters).uppercased()
    }

    private var header: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle().fill(Palette.cardRaised)
                if initials.isEmpty {
                    Image(systemName: "moon.zzz.fill")
                        .font(.title)
                        .foregroundStyle(Palette.accent)
                } else {
                    Text(initials)
                        .font(.title.weight(.bold))
                        .foregroundStyle(Palette.text)
                }
            }
            .frame(width: 68, height: 68)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    TextField("", text: $name, prompt: Text("Your name").foregroundStyle(Palette.textFaint))
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Palette.text)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .focused($nameFocused)
                        .onSubmit { nameFocused = false }
                    Image(systemName: "pencil")
                        .font(.footnote)
                        .foregroundStyle(Palette.textFaint)
                        .onTapGesture { nameFocused = true }
                        .accessibilityHidden(true)
                }
                Text("Goal \(goalHours.formatted(.number.precision(.fractionLength(0...1)))) h · Bedtime \(ProfileClock.label(minutes: bedtimeMinutes))")
                    .font(.footnote)
                    .foregroundStyle(Palette.textMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 18)
    }

    // MARK: Premium

    private var premiumCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let entitlement = store.entitlement {
                Label("Drowse Premium", systemImage: "crown.fill")
                    .font(.headline)
                    .foregroundStyle(Palette.accentWarm)
                Text("\(entitlement.plan.title) plan")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.text)
                Text(entitlement.summary)
                    .font(.subheadline)
                    .foregroundStyle(Palette.textMuted)
                if entitlement.plan.isSubscription {
                    Button("Manage Subscription") { showManage = true }
                        .buttonStyle(PrimaryButtonStyle())
                }
            } else {
                Label("Free plan", systemImage: "moon.stars")
                    .font(.headline)
                    .foregroundStyle(Palette.text)
                Text("Premium adds unlimited sleep history, every sound and story, the smart alarm and Apple Health sync.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Upgrade to Premium") { showPaywall = true }
                    .buttonStyle(PrimaryButtonStyle())
                Button {
                    Task { await restorePurchases() }
                } label: {
                    if store.isRestoring {
                        ProgressView().tint(Palette.accent)
                    } else {
                        Text("Restore Purchases")
                    }
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Palette.accent)
                .frame(maxWidth: .infinity, minHeight: 36)
                .disabled(store.isRestoring)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 18)
    }

    private func restorePurchases() async {
        switch await store.restore() {
        case .success:
            message = ProfileMessage(title: "Purchases restored", text: "Drowse Premium is active on this device.")
        case .failed(let text):
            message = ProfileMessage(title: "Nothing to restore", text: text)
        case .cancelled, .pending:
            break
        }
    }

    // MARK: About you

    private var aboutYouSection: some View {
        ProfileSection(title: "About you", footer: "Optional. Stays on this device.") {
            VStack(alignment: .leading, spacing: 20) {
                ProfileAboutYouFields(showName: false)
                ProfileSleepHabitFields()
            }
        }
    }

    // MARK: Preferences

    private var preferencesSection: some View {
        ProfileSection(title: "Preferences") {
            VStack(spacing: 0) {
                ProfileRow(icon: "ruler", title: "Units") {
                    Picker("Units", selection: $units) {
                        Text("Metric").tag("metric")
                        Text("Imperial").tag("imperial")
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 180)
                }
                ProfileDivider()
                ProfileRow(icon: "moon.zzz", title: "Sleep goal") {
                    Stepper(
                        "\(goalHours.formatted(.number.precision(.fractionLength(0...1)))) h",
                        value: $goalHours,
                        in: 4...12,
                        step: 0.5
                    )
                    .foregroundStyle(Palette.textMuted)
                    .fixedSize()
                }
                ProfileDivider()
                ProfileRow(icon: "bed.double", title: "Usual bedtime") {
                    DatePicker(
                        "Usual bedtime",
                        selection: Binding(
                            get: { ProfileClock.date(fromMinutes: bedtimeMinutes) },
                            set: { bedtimeMinutes = ProfileClock.minutes(from: $0) }
                        ),
                        displayedComponents: .hourAndMinute
                    )
                    .labelsHidden()
                }
                ProfileDivider()
                ProfileRow(icon: "bell", title: "Wind-down reminder") {
                    Toggle("Wind-down reminder", isOn: Binding(
                        get: { reminderEnabled },
                        set: { setReminder($0) }
                    ))
                    .labelsHidden()
                    .tint(Palette.accent)
                }
                if reminderEnabled {
                    ProfileDivider()
                    ProfileRow(icon: "clock", title: "Remind me") {
                        Picker("Remind me", selection: $reminderLead) {
                            Text("At bedtime").tag(0)
                            Text("15 min before").tag(15)
                            Text("30 min before").tag(30)
                            Text("1 hour before").tag(60)
                        }
                        .tint(Palette.accent)
                    }
                }
                if reminderBlocked {
                    Text("Notifications are turned off for Drowse. Enable them in Settings to get reminders.")
                        .font(.footnote)
                        .foregroundStyle(Palette.warn)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                }
                ProfileDivider()
                ProfileRow(icon: "hand.tap", title: "Haptics") {
                    Toggle("Haptics", isOn: $haptics)
                        .labelsHidden()
                        .tint(Palette.accent)
                }
            }
        }
    }

    private func setReminder(_ on: Bool) {
        reminderBlocked = false
        if on {
            Task {
                let ok = await ProfileReminder.enable(bedtimeMinutes: bedtimeMinutes, leadMinutes: reminderLead)
                reminderEnabled = ok
                reminderBlocked = !ok
                await permissions.refresh()
            }
        } else {
            reminderEnabled = false
            ProfileReminder.cancel()
        }
    }

    private func rescheduleReminder() {
        guard reminderEnabled else { return }
        Task { await ProfileReminder.schedule(bedtimeMinutes: bedtimeMinutes, leadMinutes: reminderLead) }
    }

    // MARK: Health & permissions

    private var accessSection: some View {
        ProfileSection(
            title: "Health & permissions",
            footer: "Drowse saves sleep sessions to Apple Health when allowed. To change access later, open Settings › Health › Data Access & Devices › Drowse."
        ) {
            VStack(spacing: 0) {
                accessRow(icon: "heart.fill", title: "Apple Health", state: permissions.health) {
                    if permissions.health == .notAsked {
                        await permissions.requestHealth()
                    } else if permissions.health != .unavailable {
                        ProfilePermissions.openSystemSettings()
                    }
                }
                ProfileDivider()
                accessRow(icon: "mic.fill", title: "Microphone", state: permissions.microphone) {
                    if permissions.microphone == .notAsked {
                        await permissions.requestMicrophone()
                    } else {
                        ProfilePermissions.openSystemSettings()
                    }
                }
                ProfileDivider()
                accessRow(icon: "bell.fill", title: "Notifications", state: permissions.notifications) {
                    if permissions.notifications == .notAsked {
                        await permissions.requestNotifications()
                    } else {
                        ProfilePermissions.openSystemSettings()
                    }
                }
            }
        }
    }

    private func accessRow(icon: String, title: String, state: ProfilePermissionState, action: @escaping () async -> Void) -> some View {
        let color: Color = switch state {
        case .allowed: Palette.good
        case .denied: Palette.warn
        case .notAsked, .unavailable: Palette.textMuted
        }
        let hint: String = switch state {
        case .notAsked: "Tap to set up"
        case .allowed, .denied: "Opens Settings"
        case .unavailable: "Not supported on this device"
        }
        return Button {
            Task { await action() }
        } label: {
            ProfileRow(icon: icon, title: title) {
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 6) {
                        Circle().fill(color).frame(width: 8, height: 8)
                        Text(state.label)
                            .font(.subheadline)
                            .foregroundStyle(color)
                    }
                    Text(hint)
                        .font(.caption2)
                        .foregroundStyle(Palette.textFaint)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(state == .unavailable)
    }

    // MARK: Data

    private var dataSummaryText: String {
        let size = ByteCountFormatter.string(fromByteCount: dataSummary.bytes, countStyle: .file)
        switch dataSummary.fileCount {
        case 0: return "Preferences only. No saved sessions yet."
        case 1: return "1 data file, \(size)"
        default: return "\(dataSummary.fileCount) data files, \(size)"
        }
    }

    private var dataSection: some View {
        ProfileSection(
            title: "Your data",
            footer: "Everything stays on this device. Export creates a single JSON file you can save or share."
        ) {
            VStack(spacing: 0) {
                ShareLink(
                    item: ProfileExportFile(),
                    preview: SharePreview("Drowse data export", image: Image(systemName: "moon.zzz.fill"))
                ) {
                    ProfileRow(icon: "square.and.arrow.up", title: "Export my data") {
                        Text(dataSummaryText)
                            .font(.footnote)
                            .foregroundStyle(Palette.textMuted)
                            .multilineTextAlignment(.trailing)
                    }
                }
                .buttonStyle(.plain)
                ProfileDivider()
                Button {
                    confirmDelete = true
                } label: {
                    ProfileRow(icon: "trash", title: "Delete all local data", tint: Palette.warn, titleColor: Palette.warn) {
                        EmptyView()
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func deleteAllData() {
        do {
            try ProfileDataStore.deleteEverything()
            ProfileHaptics.success()
            reminderEnabled = false
            message = ProfileMessage(
                title: "Local data deleted",
                text: "Drowse's files, preferences and reminders were removed. Close and reopen Drowse so every tab starts fresh."
            )
        } catch {
            message = ProfileMessage(
                title: "Some data couldn't be deleted",
                text: "\(error.localizedDescription) Close and reopen Drowse, then try again."
            )
        }
        dataSummary = ProfileDataStore.summary()
    }

    // MARK: Help

    private var helpSection: some View {
        ProfileSection(title: "Help") {
            VStack(spacing: 0) {
                Button {
                    showOnboarding = true
                } label: {
                    ProfileRow(icon: "play.circle", title: "Replay intro") { chevron }
                }
                .buttonStyle(.plain)
                ProfileDivider()
                Button {
                    sendMail(subject: "Drowse support")
                } label: {
                    ProfileRow(icon: "lifepreserver", title: "Contact support") { chevron }
                }
                .buttonStyle(.plain)
                ProfileDivider()
                Button {
                    sendMail(subject: "Drowse feedback")
                } label: {
                    ProfileRow(icon: "bubble.left.and.text.bubble.right", title: "Send feedback") { chevron }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Palette.textFaint)
    }

    private func sendMail(subject: String) {
        guard let url = ProfileAppInfo.mailURL(subject: subject) else { return }
        openURL(url) { accepted in
            if !accepted {
                message = ProfileMessage(
                    title: "No mail app available",
                    text: "Set up Mail on this device, or email us at \(ProfileAppInfo.supportEmail)."
                )
            }
        }
    }

    // MARK: About

    private var aboutSection: some View {
        ProfileSection(title: "About") {
            VStack(spacing: 0) {
                ProfileRow(icon: "info.circle", title: "Version") {
                    Text(ProfileAppInfo.version)
                        .font(.subheadline)
                        .foregroundStyle(Palette.textMuted)
                }
                ProfileDivider()
                NavigationLink {
                    ProfilePrivacyView()
                } label: {
                    ProfileRow(icon: "lock.shield", title: "Privacy statement") { chevron }
                }
                .buttonStyle(.plain)
                ProfileDivider()
                NavigationLink {
                    ProfileCreditsView()
                } label: {
                    ProfileRow(icon: "music.note.list", title: "Music & narration credits") { chevron }
                }
                .buttonStyle(.plain)
                ProfileDivider()
                Link(destination: ProfileAppInfo.termsURL) {
                    ProfileRow(icon: "doc.text", title: "Terms of Use") {
                        Image(systemName: "arrow.up.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Palette.textFaint)
                    }
                }
                ProfileDivider()
                Label {
                    Text("Drowse is not a medical device. It is for general wellness only and does not diagnose, treat or prevent any condition. Speak to a healthcare professional about any concerns with your sleep or breathing.")
                        .font(.footnote)
                        .foregroundStyle(Palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "cross.case")
                        .foregroundStyle(Palette.textFaint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 12)
            }
        }
    }
}

// MARK: - Layout helpers

private struct ProfileSection<Content: View>: View {
    let title: String
    var footer: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Palette.textMuted)
                .textCase(.uppercase)
                .padding(.leading, 4)
            content
                .card(padding: 16)
            if let footer {
                Text(footer)
                    .font(.footnote)
                    .foregroundStyle(Palette.textFaint)
                    .padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ProfileRow<Trailing: View>: View {
    let icon: String
    let title: String
    var tint: Color = Palette.accent
    var titleColor: Color = Palette.text
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(tint)
                .frame(width: 26)
            Text(title)
                .font(.body)
                .foregroundStyle(titleColor)
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}

private struct ProfileDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(height: 1)
            .padding(.leading, 38)
    }
}
