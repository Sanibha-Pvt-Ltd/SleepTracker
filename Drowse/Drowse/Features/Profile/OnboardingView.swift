import SwiftUI

/// One-question-per-screen introduction: name, gender, age, height, weight, two sleep habits, sleep goal, bedtime,
/// permissions. Every answer is optional. Shown once at first launch from RootView.
/// Finishing or skipping marks `drowse.onboarded` as true.
struct OnboardingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage(ProfileKeys.onboarded) private var onboarded = false
    @AppStorage(ProfileKeys.sleepGoalHours) private var goalHours = ProfileDefaults.sleepGoalHours
    @AppStorage(ProfileKeys.bedtimeMinutes) private var bedtimeMinutes = ProfileDefaults.bedtimeMinutes
    @AppStorage(ProfileKeys.reminderEnabled) private var reminderEnabled = false
    @AppStorage(ProfileKeys.reminderLeadMinutes) private var reminderLead = ProfileDefaults.reminderLeadMinutes
    @AppStorage(ProfileKeys.gender) private var gender = ""
    @AppStorage(ProfileKeys.sleepTrouble) private var sleepTrouble = ""
    @AppStorage(ProfileKeys.windDown) private var windDown = ""

    private enum Step: Int, CaseIterable {
        case name, gender, age, height, weight, trouble, windDown, goal, bedtime, permissions
    }

    @State private var page = 0
    @State private var forward = true
    @State private var permissions = ProfilePermissions()
    @State private var reminderBlocked = false
    private let lastPage = Step.allCases.count - 1
    private let goalOptions: [Double] = [6, 6.5, 7, 7.5, 8, 8.5, 9, 9.5]

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ZStack {
                stepView
                    .id(page)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            bottomBar
        }
        .nightScreen()
        .task { await permissions.refresh() }
        .onChange(of: page) { _, _ in Self.dismissKeyboard() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await permissions.refresh() } }
        }
        .onChange(of: bedtimeMinutes) { _, _ in
            guard reminderEnabled else { return }
            Task { await ProfileReminder.schedule(bedtimeMinutes: bedtimeMinutes, leadMinutes: reminderLead) }
        }
    }

    // MARK: Chrome and navigation

    private var topBar: some View {
        HStack(spacing: 14) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.cardRaised)
                    Capsule().fill(Palette.accent)
                        .frame(width: geo.size.width * CGFloat(page + 1) / CGFloat(lastPage + 1))
                }
            }
            .frame(height: 6)
            .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.85), value: page)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(page + 1) of \(lastPage + 1)")
            Button(page == lastPage ? "Done" : "Skip") { finish() }
                .font(.body.weight(.medium))
                .foregroundStyle(Palette.accent)
                .frame(minHeight: 44)
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.top, 8)
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            if page > 0 {
                Button("Back") {
                    ProfileHaptics.tap()
                    go(to: page - 1)
                }
                .font(.headline)
                .foregroundStyle(Palette.text)
                .frame(width: 96, height: Metrics.control)
                .background(Palette.card, in: Capsule())
            }
            Button(page == lastPage ? "Get Started" : "Continue") {
                ProfileHaptics.tap()
                if page == lastPage { finish() } else { go(to: page + 1) }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.vertical, 16)
    }

    /// Moves to another step with a direction-aware slide. The direction is set first and the page changes on the
    /// next run-loop turn, so the outgoing screen leaves the correct way.
    private func go(to target: Int) {
        Self.dismissKeyboard()
        forward = target > page
        DispatchQueue.main.async {
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.86)) {
                page = target
            }
        }
    }

    @ViewBuilder
    private var stepView: some View {
        switch Step(rawValue: page) ?? .name {
        case .name: namePage
        case .gender: genderPage
        case .age: agePage
        case .height: heightPage
        case .weight: weightPage
        case .trouble: troublePage
        case .windDown: windDownPage
        case .goal: goalPage
        case .bedtime: bedtimePage
        case .permissions: permissionsPage
        }
    }

    private func finish() {
        onboarded = true
        dismiss()
    }

    private func pageLayout<Content: View>(icon: String, tint: Color = Palette.accent, title: String, subtitle: String, @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(spacing: Metrics.gap + 4) {
                OnboardingHeaderIcon(symbol: icon, tint: tint)
                    .padding(.top, 12)
                Text(title)
                    .font(.title.bold())
                    .foregroundStyle(Palette.text)
                    .multilineTextAlignment(.center)
                    .onboardingReveal(1)
                Text(subtitle)
                    .font(.body)
                    .foregroundStyle(Palette.textMuted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .onboardingReveal(2)
                content()
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    /// Closes the keyboard wherever it is open (used when changing step, so it never stays up over another screen).
    private static func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    // MARK: About you and habits, one question per screen

    private var namePage: some View {
        pageLayout(icon: "person.crop.circle.fill", title: "What should we call you?",
                   subtitle: "Optional. It stays on this phone.") {
            OnboardingNameField().onboardingReveal(3)
        }
    }

    private var genderPage: some View {
        pageLayout(icon: "figure.stand", title: "How do you identify?",
                   subtitle: "Optional. It only helps Drowse tailor sleep tips.") {
            OnboardingChoiceList(options: ProfileChoices.genders, selection: $gender)
        }
    }

    private var agePage: some View {
        pageLayout(icon: "birthday.cake.fill", title: "How old are you?",
                   subtitle: "Recommended sleep changes with age.") {
            OnboardingAgeWheel().onboardingReveal(3)
        }
    }

    private var heightPage: some View {
        pageLayout(icon: "ruler.fill", title: "How tall are you?",
                   subtitle: "Optional. Choose cm or feet and inches.") {
            OnboardingMeasureWheel(
                key: ProfileKeys.heightCm, defaultMetric: 170, metricRange: 120...220, imperialRange: 48...87,
                metricPerImperial: 2.54,
                metricLabel: { "\($0) cm" }, imperialLabel: { "\($0 / 12) ft \($0 % 12) in" }
            )
            .onboardingReveal(3)
        }
    }

    private var weightPage: some View {
        pageLayout(icon: "scalemass.fill", title: "What do you weigh?",
                   subtitle: "Optional. Choose kg or pounds.") {
            OnboardingMeasureWheel(
                key: ProfileKeys.weightKg, defaultMetric: 65, metricRange: 30...200, imperialRange: 66...440,
                metricPerImperial: 0.45359,
                metricLabel: { "\($0) kg" }, imperialLabel: { "\($0) lb" }
            )
            .onboardingReveal(3)
        }
    }

    private var troublePage: some View {
        pageLayout(icon: "moon.zzz.fill", title: "What's your biggest sleep problem?",
                   subtitle: "Pick the one that fits best, or skip.") {
            OnboardingChoiceList(options: ProfileChoices.sleepTroubles, selection: $sleepTrouble)
        }
    }

    private var windDownPage: some View {
        pageLayout(icon: "book.fill", title: "What do you do before bed?",
                   subtitle: "Your wind-down routine shapes how fast you fall asleep.") {
            OnboardingChoiceList(options: ProfileChoices.windDowns, selection: $windDown)
        }
    }

    // MARK: Goal

    private var goalPage: some View {
        pageLayout(
            icon: "moon.zzz.fill",
            title: "How much sleep do you want?",
            subtitle: "Pick a nightly goal. Adults are generally advised to aim for 7 to 9 hours. You can change this later."
        ) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(goalOptions, id: \.self) { option in
                    let selected = goalHours == option
                    Button {
                        ProfileHaptics.tap()
                        goalHours = option
                    } label: {
                        Text(option.formatted(.number.precision(.fractionLength(0...1))))
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(selected ? Palette.night : Palette.text)
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .background(selected ? Palette.accent : Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(option.formatted()) hours")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Text("hours per night")
                .font(.footnote)
                .foregroundStyle(Palette.textFaint)
        }
    }

    // MARK: Page 2 – bedtime

    private var bedtimePage: some View {
        pageLayout(
            icon: "bed.double.fill",
            title: "When do you go to bed?",
            subtitle: "Your usual bedtime helps Drowse suggest when to wind down."
        ) {
            DatePicker(
                "Bedtime",
                selection: Binding(
                    get: { ProfileClock.date(fromMinutes: bedtimeMinutes) },
                    set: { bedtimeMinutes = ProfileClock.minutes(from: $0) }
                ),
                displayedComponents: .hourAndMinute
            )
            .datePickerStyle(.wheel)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .card(padding: 4)

            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: Binding(
                    get: { reminderEnabled },
                    set: { setReminder($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Wind-down reminder")
                            .font(.body.weight(.medium))
                            .foregroundStyle(Palette.text)
                        Text("A notification \(reminderLead) minutes before bedtime")
                            .font(.footnote)
                            .foregroundStyle(Palette.textMuted)
                    }
                }
                .tint(Palette.accent)
                if reminderBlocked {
                    Text("Notifications are turned off for Drowse. You can enable them in Settings.")
                        .font(.footnote)
                        .foregroundStyle(Palette.warn)
                }
            }
            .card()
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

    // MARK: Page 3 – permissions

    private var permissionsPage: some View {
        pageLayout(
            icon: "hand.raised.fill",
            title: "Permissions, explained",
            subtitle: "Drowse asks only for what it needs. Everything is optional, and you can skip any of these now and decide later."
        ) {
            VStack(spacing: 12) {
                permissionRow(
                    icon: "mic.fill",
                    title: "Microphone",
                    reason: "Detects snoring and sounds during a sleep session. Audio is analysed on your device and never uploaded.",
                    state: permissions.microphone,
                    request: { await permissions.requestMicrophone() }
                )
                permissionRow(
                    icon: "heart.fill",
                    title: "Apple Health",
                    reason: "Saves your sleep sessions to the Health app so they sit alongside your other data.",
                    state: permissions.health,
                    request: { await permissions.requestHealth() }
                )
                permissionRow(
                    icon: "bell.fill",
                    title: "Notifications",
                    reason: "Delivers your wind-down reminder and alarms.",
                    state: permissions.notifications,
                    request: { await permissions.requestNotifications() }
                )
            }
        }
    }

    private func permissionRow(icon: String, title: String, reason: String, state: ProfilePermissionState, request: @escaping () async -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(Palette.accent)
                    .frame(width: 28)
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Palette.text)
                Spacer()
                switch state {
                case .allowed:
                    Label("Allowed", systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(Palette.good)
                case .notAsked:
                    Button("Allow") { Task { await request() } }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.night)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 36)
                        .background(Palette.accent, in: Capsule())
                case .denied:
                    Button("Open Settings") { ProfilePermissions.openSystemSettings() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                case .unavailable:
                    Text("Unavailable on this device")
                        .font(.footnote)
                        .foregroundStyle(Palette.textFaint)
                }
            }
            Text(reason)
                .font(.footnote)
                .foregroundStyle(Palette.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}
