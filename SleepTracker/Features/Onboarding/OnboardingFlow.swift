import SwiftUI

struct OnboardingFlow: View {
    @Environment(AppStore.self) private var store
    #if DEBUG
    @State private var step = UserDefaults.standard.integer(forKey: "onboardingStep")
    #else
    @State private var step = 0
    #endif
    @State private var kind: ExperimentKind = .caffeine
    @State private var kindChosen = false
    @State private var target = ExperimentKind.caffeine.defaultTarget
    @State private var reminderOn = true
    @State private var reminderMinutes = 21 * 60 + 30
    @State private var showNightForm = false
    @State private var working = false

    private let lastStep = 6

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    switch step {
                    case 0: welcome
                    case 1: concern
                    case 2: source
                    case 3: firstLook
                    case 4: suggestions
                    case 5: plan
                    default: reminder
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .id(step)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(ScreenBackground())
        .calmAnimation(step)
        .sheet(isPresented: $showNightForm) { NightFormView(editing: nil, defaultWakeDay: store.today) }
    }

    private var header: some View {
        HStack {
            if step > 0 && step < lastStep {
                Button { step -= 1 } label: {
                    Label("Back", systemImage: "chevron.left").font(.body.weight(.medium))
                }
                .buttonStyle(LinkButtonStyle())
            } else {
                Color.clear.frame(width: 1, height: 44)
            }
            Spacer()
            Text("Step \(step + 1) of \(lastStep + 1)")
                .font(.footnote).monospacedDigit().foregroundStyle(Palette.creamMuted)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    private func title(_ s: String) -> some View {
        Text(s).font(.serif(.largeTitle)).foregroundStyle(Palette.cream)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: 1 Welcome

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 24) {
            Image(systemName: "moon.stars").font(.system(size: 44)).foregroundStyle(Palette.sage)
                .padding(.top, 40).accessibilityHidden(true)
            title("Find out what helps you sleep — starting tonight.")
            Text("Stop tracking bad sleep. Start testing what helps.")
                .font(.serif(.title3)).foregroundStyle(Palette.creamMuted)
            Text("Try one small change for seven nights, then compare your recorded sleep and morning feelings with your own baseline. No account needed.")
                .font(.body).foregroundStyle(Palette.creamMuted)
            Label("Not a medical device. All numbers are estimates.", systemImage: "info.circle")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
            Button("Get started") { step = 1 }.buttonStyle(PrimaryButtonStyle())
        }
    }

    // MARK: 2 Concern

    private var concern: some View {
        VStack(alignment: .leading, spacing: 16) {
            title("What bothers you most about your sleep?")
            Text("Optional. It only changes the order of the suggestions later.")
                .font(.subheadline).foregroundStyle(Palette.creamMuted)
            ForEach(Concern.allCases) { c in
                Button { store.setConcern(store.data.concern == c ? nil : c) } label: {
                    HStack {
                        Text(c.label).multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        Image(systemName: store.data.concern == c ? "checkmark.circle.fill" : "circle")
                    }
                }
                .buttonStyle(ChoiceStyle(selected: store.data.concern == c))
                .accessibilityAddTraits(store.data.concern == c ? .isSelected : [])
            }
            Button("Continue") { step = 2 }.buttonStyle(PrimaryButtonStyle())
            Button("Skip this question") { store.setConcern(nil); step = 2 }.buttonStyle(LinkButtonStyle())
        }
    }

    // MARK: 3 Source

    private var source: some View {
        VStack(alignment: .leading, spacing: 16) {
            title("Where should your nights come from?")
            sourceCard(symbol: "heart.text.square", title: "Apple Health",
                       text: store.healthAvailable
                           ? "Use sleep recorded by an Apple Watch or another sleep app. Tonight asks for read-only access to sleep, nothing else."
                           : "Apple Health isn't available on this device.") {
                Button(working ? "Connecting…" : "Connect Apple Health") {
                    working = true
                    Task {
                        await store.connectHealth()
                        working = false
                        step = 3
                    }
                }
                .buttonStyle(PrimaryButtonStyle()).disabled(working || !store.healthAvailable)
            }
            sourceCard(symbol: "waveform", title: "Track with your iPhone",
                       text: "No watch? Leave your phone by the bed and Tonight estimates sleep from sound. It keeps per-minute counts only and never saves audio. You start it at bedtime.") {
                Button("Use the microphone") {
                    store.chooseMicrophonePath()
                    step = 3
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            sourceCard(symbol: "pencil.line", title: "Log manually",
                       text: "Enter when you went to bed and woke up. These are logged windows, not measured sleep.") {
                Button("Log manually") {
                    store.chooseManualPath()
                    step = 3
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            Button("Just looking? Preview with sample data") {
                Task {
                    await store.loadSamplePreview()
                    step = 3
                }
            }
            .buttonStyle(LinkButtonStyle())
        }
    }

    private func sourceCard<Action: View>(symbol: String, title: String, text: String,
                                          @ViewBuilder action: () -> Action) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                IconTile(systemName: symbol)
                Text(title).font(.serif(.title3, weight: .semibold)).foregroundStyle(Palette.cream)
            }
            Text(text).font(.subheadline).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            action()
        }
        .card()
    }

    // MARK: 4 First useful screen

    private var firstLook: some View {
        let s = NightsSummary(nights: store.data.nights, today: store.today)
        return VStack(alignment: .leading, spacing: 16) {
            title(s.count == 0 ? emptyTitle : "Here's what we found")
            if s.hasSample {
                SampleBadge()
            }
            if s.count == 0 {
                if store.data.dataPath == .healthKit, let notice = store.healthNotice {
                    Label(notice, systemImage: "heart.text.square").font(.subheadline).foregroundStyle(Palette.caution)
                }
                Text(emptyBody).font(.body).foregroundStyle(Palette.creamMuted)
                Button("Log a past night") { showNightForm = true }.buttonStyle(SecondaryButtonStyle())
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    stat("Nights found", "\(s.count)", sample: s.hasSample)
                    HairlineDivider()
                    stat("Average recorded sleep", s.averageMinutes.map(Fmt.duration) ?? "–", sample: s.hasSample)
                    HairlineDivider()
                    stat("Usual bedtime range", s.bedtimeRange ?? "–", sample: s.hasSample)
                    HairlineDivider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Sources").font(.subheadline).foregroundStyle(Palette.creamMuted)
                        FlowLayout { ForEach(s.sources, id: \.self) { SourceChip(source: $0) } }
                    }
                }
                .card()
                Text(sourceNote(s))
                    .font(.footnote).foregroundStyle(s.hasSample ? Palette.caution : Palette.creamMuted)
            }
            Button("Continue") { step = 4 }.buttonStyle(PrimaryButtonStyle())
        }
    }

    private var emptyTitle: String {
        switch store.data.dataPath {
        case .microphone: "Your first night starts tonight"
        case .healthKit: "No sleep found yet"
        default: "Let's log your first night"
        }
    }

    private var emptyBody: String {
        switch store.data.dataPath {
        case .microphone:
            "At bedtime, tap Start sleep tracking on the Tonight tab. Experiments compare against your own baseline, so logging a few recent nights by hand now lets you start sooner."
        case .healthKit:
            "You can still track with the microphone or log nights by hand. Health will be checked again each time you open Tonight."
        default:
            "Log last night to begin. The more recent nights you add, the better your baseline."
        }
    }

    private func sourceNote(_ s: NightsSummary) -> String {
        if s.hasSample { return "Every value above is Sample data, made up for this preview. Nothing was read from Apple Health." }
        if s.sources.contains(.healthKit) {
            return "From Apple Health. Where Health has time-asleep data it's used; otherwise the time in bed is shown."
        }
        return "Manual nights are logged windows from bed to wake, not measured sleep."
    }

    private func stat(_ label: String, _ value: String, sample: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline).foregroundStyle(Palette.creamMuted)
            Text(value).font(.serif(.title)).monospacedDigit().foregroundStyle(Palette.cream)
            if sample { Text("Sample data").font(.caption.weight(.semibold)).foregroundStyle(Palette.caution) }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: 5 Suggestions

    private var suggestions: some View {
        let order = (store.data.concern ?? .notSure).suggestedOrder
        return VStack(alignment: .leading, spacing: 16) {
            title("Choose one thing to test")
            if !store.canStartExperiment {
                Text(store.activeExperiment != nil
                     ? "You already have an experiment running."
                     : "Your free experiment is complete. Starting another needs Premium.")
                    .font(.body).foregroundStyle(Palette.creamMuted)
                Button("Continue") { step = lastStep }.buttonStyle(PrimaryButtonStyle())
            } else {
                Text(store.data.concern == nil
                     ? "One experiment at a time. Pick the change that feels easiest to keep for a week."
                     : "Ordered for “\(store.data.concern!.label.lowercased())”. That's only an ordering. It doesn't predict what will work for you.")
                    .font(.subheadline).foregroundStyle(Palette.creamMuted)
                ForEach(order) { k in suggestionRow(k) }
                Button("Review the plan") { step = 5 }.buttonStyle(PrimaryButtonStyle()).disabled(!kindChosen)
                if store.baselinePreview().nightCount < store.data.rules.minBaselineNights {
                    Button("Skip for now: record a few nights first") { step = lastStep }
                        .buttonStyle(LinkButtonStyle())
                    Text("With fewer than \(store.data.rules.minBaselineNights) recent nights there's no baseline yet, so a result would say “Not enough nights to tell”.")
                        .font(.footnote).foregroundStyle(Palette.creamMuted)
                }
            }
        }
    }

    private func suggestionRow(_ k: ExperimentKind) -> some View {
        let selected = kindChosen && kind == k
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                kind = k
                kindChosen = true
                target = k.defaultTarget
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: k.symbol).font(.title3).frame(width: 28)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(k.title).font(.serif(.headline))
                        Text(k.summary).font(.footnote).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                }
            }
            .buttonStyle(ChoiceStyle(selected: selected))
            .accessibilityAddTraits(selected ? .isSelected : [])
            if selected {
                TargetPicker(kind: k, target: $target).padding(.horizontal, 6)
            }
        }
    }

    // MARK: 6 Plan

    private var plan: some View {
        VStack(alignment: .leading, spacing: 16) {
            title("Your seven-night plan")
            Text(kind.planTitle(target)).font(.serif(.title2)).foregroundStyle(Palette.sage)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    if i > 0 { HairlineDivider() }
                    HStack {
                        Text("Night \(i + 1)").font(.subheadline.weight(.medium)).foregroundStyle(Palette.cream)
                        Spacer()
                        Text(i == 0 ? "Tonight" : Fmt.shortDate(store.today + i))
                            .font(.subheadline).foregroundStyle(Palette.creamMuted)
                    }
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                }
            }
            .card()
            VStack(alignment: .leading, spacing: 6) {
                Eyebrow("Each evening")
                Text(kind.question(target)).font(.body).foregroundStyle(Palette.cream)
            }
            .card()
            VStack(alignment: .leading, spacing: 6) {
                Label("What this can't tell you", systemImage: "exclamationmark.circle").font(.headline).foregroundStyle(Palette.cream)
                Text(kind.limitations).font(.subheadline).foregroundStyle(Palette.creamMuted)
            }
            .card()
            BaselineNotice()
            PlanRulesNote()
            Button("Start tonight") {
                if store.startExperiment(kind: kind, target: target) != nil { step = lastStep }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }

    // MARK: 7 Reminder

    private var reminder: some View {
        VStack(alignment: .leading, spacing: 16) {
            title("Want an evening nudge?")
            Text(store.activeExperiment != nil
                 ? "A gentle reminder at a time you choose, so tonight's question doesn't slip by."
                 : "A gentle reminder at a time you choose.")
                .font(.body).foregroundStyle(Palette.creamMuted)
            DatePicker("Reminder time",
                       selection: Binding(
                        get: { Day.today.at(minutes: reminderMinutes) },
                        set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
                               reminderMinutes = (c.hour ?? 21) * 60 + (c.minute ?? 0) }),
                       displayedComponents: .hourAndMinute)
                .foregroundStyle(Palette.cream)
                .card()
            Text("iOS will ask for notification permission when you turn this on. You can change it any time in Settings.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
            Button("Remind me") {
                Task {
                    await store.setReminder(enabled: true, minutes: reminderMinutes)
                    finish()
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            Button("Not now") { finish() }.buttonStyle(SecondaryButtonStyle())
        }
    }

    private func finish() {
        store.selectedTab = .tonight
        store.completeOnboarding()
    }
}

/// What the "first useful screen" shows. Pure function of stored nights.
struct NightsSummary {
    let count: Int
    let averageMinutes: Int?
    let bedtimeRange: String?
    let sources: [SleepSource]
    let hasSample: Bool

    init(nights: [Night], today: Day) {
        count = nights.count
        let durations = nights.map(\.durationMinutes).filter { $0 >= 120 && $0 <= 960 }
        averageMinutes = durations.isEmpty ? nil : Int((Double(durations.reduce(0, +)) / Double(durations.count)).rounded())
        // Bedtimes after midnight sort after evening ones: shift anything before noon by a day.
        let beds = nights.map { n -> Int in
            let c = Calendar.current.dateComponents([.hour, .minute], from: n.bedtime)
            let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            return m < 12 * 60 ? m + 1440 : m
        }.sorted()
        if beds.count >= 3 {
            let lo = beds[beds.count / 4], hi = beds[(beds.count * 3) / 4]
            bedtimeRange = "\(Fmt.clock(lo % 1440)) – \(Fmt.clock(hi % 1440))"
        } else {
            bedtimeRange = nil
        }
        var seen: [SleepSource] = []
        for n in nights where !seen.contains(n.source) { seen.append(n.source) }
        sources = seen
        hasSample = seen.contains(.sample)
    }
}
