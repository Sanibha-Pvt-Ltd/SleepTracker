import SwiftUI

struct TonightView: View {
    @Environment(AppStore.self) private var store
    #if DEBUG
    @State private var showSettings = UserDefaults.standard.bool(forKey: "showSettings")
    #else
    @State private var showSettings = false
    #endif
    @State private var showNightForm = false

    var body: some View {
        NavigationStack {
            ScreenScroll {
                ScreenHeader(title: "Tonight", subtitle: "\(greeting) · \(Fmt.longDate(store.today))") {
                    RoundIconButton(systemName: "gearshape", label: "Settings") { showSettings = true }
                }
                if store.hasSampleNights {
                    SampleNotice(actionTitle: "Manage") { showSettings = true }
                }
                // A recording in progress (or cut short) is the most urgent thing on the screen.
                let trackingFirst = store.recorder.isRecording || store.hasInterruptedSession
                if trackingFirst { SleepTrackingCard() }
                CheckInCard { showNightForm = true }
                TonightActionCard { showNightForm = true }
                if !trackingFirst { SleepTrackingCard() }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showNightForm) { NightFormView(editing: nil, defaultWakeDay: store.today) }
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: store.now) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        default: "Good evening"
        }
    }
}

// MARK: - Morning check-in

struct CheckInCard: View {
    @Environment(AppStore.self) private var store
    let onLogNight: () -> Void
    @State private var changing = false
    @State private var showReport = false

    var body: some View {
        let day = store.today
        let answer = store.checkIn(on: day)
        VStack(alignment: .leading, spacing: 16) {
            Eyebrow("Morning check-in")
            if let answer, !changing {
                answered(answer, day: day)
            } else if store.hasSkippedCheckIn(on: day) && !changing {
                HStack {
                    Label("Check-in skipped for today", systemImage: "forward.end")
                        .font(.subheadline).foregroundStyle(Palette.creamMuted)
                    Spacer()
                    Button("Answer now") { changing = true }.buttonStyle(LinkButtonStyle())
                }
            } else {
                prompt(day: day, current: answer)
            }
        }
        .card(raised: true)
        .calmAnimation(answer)
        .sensoryFeedback(.selection, trigger: answer)
    }

    private func prompt(day: Day, current: RestedLevel?) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("How rested do you feel?")
                .font(.serif(.title2)).foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { options(day: day, current: current) }
                VStack(spacing: 10) { options(day: day, current: current) }
            }
            Button("Skip for now") {
                store.skipCheckIn(on: day)
                changing = false
            }
            .buttonStyle(LinkButtonStyle())
        }
    }

    @ViewBuilder private func options(day: Day, current: RestedLevel?) -> some View {
        ForEach(RestedLevel.allCases) { level in
            Button {
                store.setCheckIn(level, on: day)
                changing = false
            } label: {
                VStack(spacing: 8) {
                    Image(systemName: level.symbol).font(.title2).symbolRenderingMode(.hierarchical)
                    Text(level.label)
                }
                .padding(.vertical, 6)
            }
            .buttonStyle(ChoiceStyle(selected: current == level))
            .accessibilityAddTraits(current == level ? .isSelected : [])
        }
    }

    private func answered(_ level: RestedLevel, day: Day) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    feelingLabel(level)
                    Spacer()
                    Button("Change") { changing = true }.buttonStyle(LinkButtonStyle())
                }
                VStack(alignment: .leading, spacing: 4) {
                    feelingLabel(level)
                    Button("Change") { changing = true }.buttonStyle(LinkButtonStyle())
                }
            }
            HairlineDivider()
            lastNight(day: day)
        }
    }

    private func feelingLabel(_ level: RestedLevel) -> some View {
        HStack(spacing: 12) {
            IconTile(systemName: level.symbol, tint: Palette.cream)
            VStack(alignment: .leading, spacing: 2) {
                Text("You feel").font(.footnote).foregroundStyle(Palette.creamMuted)
                Text(level.label).font(.serif(.title2)).foregroundStyle(Palette.cream)
            }
            .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func lastNight(day: Day) -> some View {
        if let n = store.night(wakeDay: day) {
            let avg = store.recentAverage(before: day)
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow("Last night")
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(Fmt.duration(n.durationMinutes))
                        .font(.serif(.largeTitle, weight: .semibold)).monospacedDigit().foregroundStyle(Palette.cream)
                        .accessibilityLabel(Fmt.spokenDuration(n.durationMinutes))
                    Text("\(Fmt.time(n.bedtime)) – \(Fmt.time(n.wakeTime))")
                        .font(.subheadline).monospacedDigit().foregroundStyle(Palette.creamMuted)
                }
                if let avg { ComparisonBar(value: n.durationMinutes, reference: avg.minutes) }
                Text(observation(n, day: day)).font(.body).foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
                FlowLayout {
                    SourceChip(source: n.source)
                    if n.edited { EditedMarker() }
                    if let a = n.awakenings {
                        Label(Fmt.plural(a, "awakening"), systemImage: "waveform.path.ecg")
                            .font(.caption.weight(.medium)).foregroundStyle(Palette.creamMuted)
                    }
                }
                Text(n.durationMeaning).font(.footnote).foregroundStyle(Palette.creamMuted)
                Button("See full sleep report") { showReport = true }.buttonStyle(SecondaryButtonStyle())
            }
            .sheet(isPresented: $showReport) {
                NavigationStack {
                    NightDetailView(nightID: n.id)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showReport = false } } }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow("Last night")
                Text("No night is logged for last night yet. Add it so it counts in your comparisons.")
                    .font(.body).foregroundStyle(Palette.cream)
                Button("Log last night", action: onLogNight).buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private func observation(_ n: Night, day: Day) -> String {
        guard let avg = store.recentAverage(before: day) else {
            return "Log a few more nights and Tonight will show how this one compares."
        }
        let diff = n.durationMinutes - avg.minutes
        let base = "your recent average of \(Fmt.duration(avg.minutes)) (\(Fmt.plural(avg.count, "night")))"
        if abs(diff) < 15 { return "About the same as \(base)." }
        return "\(Fmt.magnitude(diff)) \(diff > 0 ? "longer" : "shorter") than \(base)."
    }
}

/// Last night vs. recent average on one shared track. The sentence below it carries the meaning.
struct ComparisonBar: View {
    let value: Int
    let reference: Int
    var body: some View {
        let hi = Double(max(value, reference)) * 1.12
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.cream.opacity(0.08))
                    Capsule().fill(LinearGradient(colors: [Palette.sage.opacity(0.55), Palette.sage],
                                                  startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(8, w * Double(value) / hi))
                    Capsule().fill(Palette.cream)
                        .frame(width: 3, height: 18)
                        .offset(x: w * Double(reference) / hi - 1.5)
                }
                .frame(height: 18)
            }
            .frame(height: 18)
            HStack(spacing: 14) {
                legend(Palette.sage, "Last night")
                legend(Palette.cream, "Recent average")
            }
        }
        .accessibilityHidden(true)
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(c).frame(width: 10, height: 4)
            Text(t).font(.caption2).foregroundStyle(Palette.creamMuted)
        }
    }
}

// MARK: - Primary action card

struct TonightActionCard: View {
    @Environment(AppStore.self) private var store
    let onLogNight: () -> Void

    var body: some View {
        if let e = store.activeExperiment {
            let p = store.progress(for: e)
            if p.isReady {
                ResultReadyCard(experiment: e, progress: p)
            } else if e.status == .paused {
                PausedCard(experiment: e, progress: p)
            } else {
                ActiveExperimentCard(experiment: e, progress: p)
            }
        } else if store.data.nights.isEmpty {
            NoNightsCard(onLogNight: onLogNight)
        } else {
            ChooseExperimentCard()
        }
    }
}

struct ActiveExperimentCard: View {
    @Environment(AppStore.self) private var store
    let experiment: Experiment
    let progress: ExperimentProgress

    var body: some View {
        let index = progress.tonightIndex ?? progress.resolved.count
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                IconTile(systemName: experiment.kind.symbol)
                Eyebrow("Tonight's experiment")
            }
            Text(experiment.planTitle)
                .font(.serif(.title, weight: .semibold)).foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Night \(index) of \(progress.slotCount)")
                        .font(.headline).monospacedDigit().foregroundStyle(Palette.cream)
                    Spacer()
                    Text("\(progress.validCount) recorded")
                        .font(.footnote).monospacedDigit().foregroundStyle(Palette.creamMuted)
                }
                ProgressDots(slots: progress.slots)
                if progress.slotCount > experiment.rules.targetValidNights {
                    Text("Extended to make up for missing nights.")
                        .font(.footnote).foregroundStyle(Palette.creamMuted)
                }
            }
            EveningQuestion(experiment: experiment, evening: store.today)
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.midnight.opacity(0.45)))
            Button {
                store.experimentsPath = [.progress(experiment.id)]
                store.selectedTab = .experiments
            } label: {
                Label("View progress", systemImage: "arrow.right").labelStyle(TrailingIconLabelStyle())
            }
            .buttonStyle(LinkButtonStyle())
        }
        .heroCard()
    }
}

/// Title then icon ("View progress →").
struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) { configuration.title; configuration.icon.font(.footnote) }
    }
}

struct PausedCard: View {
    @Environment(AppStore.self) private var store
    let experiment: Experiment
    let progress: ExperimentProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                IconTile(systemName: "pause.fill", tint: Palette.caution)
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow("Paused")
                    Text(experiment.planTitle).font(.serif(.title, weight: .semibold)).foregroundStyle(Palette.cream)
                }
            }
            ProgressDots(slots: progress.slots)
            Text("Paused days don't count. The plan picks up where you left off, and your baseline stays frozen.")
                .font(.subheadline).foregroundStyle(Palette.creamMuted)
            Button("Resume experiment") { store.resume(experiment.id) }.buttonStyle(PrimaryButtonStyle())
        }
        .heroCard()
    }
}

struct ResultReadyCard: View {
    @Environment(AppStore.self) private var store
    let experiment: Experiment
    let progress: ExperimentProgress

    var body: some View {
        let enough = progress.validCount >= experiment.rules.minValidNights
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                IconTile(systemName: enough ? "sparkles" : "hourglass.bottomhalf.filled", tint: enough ? Palette.sage : Palette.caution)
                Eyebrow(enough ? "Result ready" : "Window ended").padding(.top, 12)
            }
            Text(enough ? "Your \(experiment.kind.title.lowercased()) result is ready" : "Your experiment window has ended")
                .font(.serif(.title, weight: .semibold)).foregroundStyle(Palette.cream)
            ProgressDots(slots: progress.slots)
            Text(enough
                 ? "\(Fmt.plural(progress.validCount, "valid night")) recorded. See how they compare with your baseline."
                 : "Only \(Fmt.plural(progress.validCount, "valid night")) were recorded. See what can and can't be said.")
                .font(.subheadline).foregroundStyle(Palette.creamMuted)
            Button("See result") {
                store.experimentsPath = [.result(experiment.id)]
                store.selectedTab = .experiments
            }
            .buttonStyle(PrimaryButtonStyle())
        }
        .heroCard()
    }
}

struct NoNightsCard: View {
    @Environment(AppStore.self) private var store
    let onLogNight: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            IconTile(systemName: "moon.stars")
            Eyebrow("Start here")
            Text("No nights yet").font(.serif(.title, weight: .semibold)).foregroundStyle(Palette.cream)
            Text("Log last night's bedtime and wake time to start your baseline. Experiments compare against your own history.")
                .font(.body).foregroundStyle(Palette.creamMuted)
            Button("Log last night", action: onLogNight).buttonStyle(PrimaryButtonStyle())
            Button("Preview with sample data") { Task { await store.loadSamplePreview() } }
                .buttonStyle(SecondaryButtonStyle())
            Text("Sample data is made up and clearly labelled. You can delete it in Settings.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
        }
        .heroCard()
    }
}

struct ChooseExperimentCard: View {
    @Environment(AppStore.self) private var store

    private var lastResult: Experiment? { store.pastExperiments.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            IconTile(systemName: "flask")
            Eyebrow("One small change")
            Text("Choose something to test tonight")
                .font(.serif(.title, weight: .semibold)).foregroundStyle(Palette.cream)
            if store.needsPremiumToStart {
                Text("Your free experiment is complete. Running another one needs Premium. All your nights and results stay available.")
                    .font(.body).foregroundStyle(Palette.creamMuted)
                Button("See Premium preview") { store.showSubscriptionPreview = true }
                    .buttonStyle(PrimaryButtonStyle())
            } else {
                Text("Pick one change, follow it for seven nights, and compare with your own baseline. Your first full experiment is free.")
                    .font(.body).foregroundStyle(Palette.creamMuted)
                Button("Choose an experiment") { store.selectedTab = .experiments }
                    .buttonStyle(PrimaryButtonStyle())
            }
            if let last = lastResult {
                Button("See last result: \(last.kind.title)") {
                    store.experimentsPath = [.result(last.id)]
                    store.selectedTab = .experiments
                }
                .buttonStyle(LinkButtonStyle())
            }
        }
        .heroCard()
    }
}
