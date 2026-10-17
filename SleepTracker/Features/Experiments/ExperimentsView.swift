import SwiftUI

struct ExperimentsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $store.experimentsPath) {
            ScreenScroll {
                ScreenHeader(title: "Experiments", subtitle: "One at a time. Seven nights each.")

                if let e = store.activeExperiment {
                    RunningBanner(experiment: e)
                } else if store.needsPremiumToStart {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Your free experiment is complete", systemImage: "lock")
                            .font(.headline).foregroundStyle(Palette.cream)
                        Text("More experiments need Premium. Your nights and past results always stay available.")
                            .font(.subheadline).foregroundStyle(Palette.creamMuted)
                        Button("See Premium preview") { store.showSubscriptionPreview = true }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                    .card()
                }

                VStack(spacing: 0) {
                    ForEach(Array(ExperimentKind.allCases.enumerated()), id: \.element) { i, kind in
                        if i > 0 { HairlineDivider().padding(.leading, 68) }
                        KindRow(kind: kind)
                    }
                }
                .card(padding: 8)

                NavigationLink(value: ExperimentRoute.past) {
                    HStack {
                        Label("Past experiments", systemImage: "clock.arrow.circlepath")
                        Spacer()
                        Text("\(store.pastExperiments.count)").monospacedDigit().foregroundStyle(Palette.creamMuted)
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Palette.creamMuted)
                    }
                    .font(.body).foregroundStyle(Palette.cream)
                    .card()
                }
                .buttonStyle(.plain)

                Text("Experiments describe your own sleep. They can't prove cause, and this isn't a medical device.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: ExperimentRoute.self) { route in
                switch route {
                case .setup(let kind): ExperimentSetupView(kind: kind)
                case .progress(let id): ExperimentProgressView(experimentID: id)
                case .result(let id): ExperimentResultView(experimentID: id)
                case .past: PastExperimentsView()
                }
            }
        }
    }
}

private struct RunningBanner: View {
    let experiment: Experiment
    var body: some View {
        NavigationLink(value: ExperimentRoute.progress(experiment.id)) {
            HStack(spacing: 14) {
                IconTile(systemName: experiment.status == .paused ? "pause.fill" : experiment.kind.symbol,
                         tint: experiment.status == .paused ? Palette.caution : Palette.sage)
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow(experiment.status == .paused ? "Paused" : "Running now")
                    Text(experiment.planTitle).font(.serif(.title2, weight: .semibold)).foregroundStyle(Palette.cream)
                    Text("View progress").font(.subheadline).foregroundStyle(Palette.creamMuted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Palette.creamMuted)
                    .accessibilityHidden(true)
            }
            .heroCard()
        }
        .buttonStyle(.plain)
    }
}

private struct KindRow: View {
    @Environment(AppStore.self) private var store
    let kind: ExperimentKind

    private var running: Experiment? { store.activeExperiment }

    private var status: (text: String, symbol: String)? {
        if let r = running {
            return r.kind == kind ? ("Running", "play.circle") : ("Another is running", "lock")
        }
        return store.needsPremiumToStart ? ("Premium", "lock") : nil
    }

    var body: some View {
        NavigationLink(value: running?.kind == kind ? ExperimentRoute.progress(running!.id) : .setup(kind)) {
            HStack(alignment: .top, spacing: 14) {
                IconTile(systemName: kind.symbol)
                VStack(alignment: .leading, spacing: 4) {
                    Text(kind.title).font(.serif(.headline)).foregroundStyle(Palette.cream)
                    Text(kind.summary).font(.footnote).foregroundStyle(Palette.creamMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    if let s = status {
                        Label(s.text, systemImage: s.symbol).font(.caption.weight(.medium)).foregroundStyle(Palette.slate)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Palette.creamMuted)
                    .padding(.top, 4).accessibilityHidden(true)
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Shared setup pieces (also used by onboarding)

struct TargetPicker: View {
    let kind: ExperimentKind
    @Binding var target: Int

    var body: some View {
        HStack {
            Text(kind.targetFieldName).font(.body).foregroundStyle(Palette.cream)
            Spacer()
            Picker(kind.targetFieldName, selection: $target) {
                ForEach(kind.targetOptions, id: \.self) { Text(kind.targetLabel($0)).tag($0) }
            }
            .pickerStyle(.menu)
            .tint(Palette.sage)
        }
    }
}

struct ExperimentExplainer: View {
    let kind: ExperimentKind
    @Binding var target: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(kind.summary).font(.body).foregroundStyle(Palette.cream)
            }
            .card()
            VStack(alignment: .leading, spacing: 8) {
                Label("What this can't tell you", systemImage: "exclamationmark.circle")
                    .font(.headline).foregroundStyle(Palette.cream)
                Text(kind.limitations).font(.subheadline).foregroundStyle(Palette.creamMuted)
            }
            .card()
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow("Your target")
                TargetPicker(kind: kind, target: $target)
                HairlineDivider()
                Eyebrow("Daily question")
                Text(kind.question(target)).font(.body).foregroundStyle(Palette.cream)
                Text("One yes/no answer each evening. It records whether you followed the plan; it never removes a night.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
            }
            .card()
        }
    }
}

struct BaselineNotice: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let b = store.baselinePreview()
        let rules = store.data.rules
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow("Your baseline")
            if let avg = b.averageMinutes {
                Text("\(Fmt.plural(b.nightCount, "night")) in the last \(rules.baselineWindowNights) days, averaging \(Fmt.duration(avg)).")
                    .font(.body).foregroundStyle(Palette.cream)
            } else {
                Text("No nights in the last \(rules.baselineWindowNights) days.").font(.body).foregroundStyle(Palette.cream)
            }
            Text("This is frozen when you start, so the comparison can't drift.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
            if b.nightCount < rules.minBaselineNights {
                Label("With fewer than \(rules.minBaselineNights) baseline nights the result will say “Not enough nights to tell”. Log past nights in the Nights tab first if you can.",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Palette.caution)
            }
        }
        .card()
    }
}

struct PlanRulesNote: View {
    @Environment(AppStore.self) private var store
    var body: some View {
        let r = store.data.rules
        Text("We aim for \(r.targetValidNights) valid nights and extend by up to \(r.maxExtensionNights) more evenings if nights are missing. Fewer than \(r.minValidNights) valid nights means “Not enough nights to tell”.")
            .font(.footnote).foregroundStyle(Palette.creamMuted)
    }
}

// MARK: - Setup

struct ExperimentSetupView: View {
    @Environment(AppStore.self) private var store
    let kind: ExperimentKind
    @State private var target: Int

    init(kind: ExperimentKind) {
        self.kind = kind
        _target = State(initialValue: kind.defaultTarget)
    }

    var body: some View {
        ScreenScroll {
            HStack(spacing: 12) {
                IconTile(systemName: kind.symbol)
                Text(kind.title).font(.serif(.largeTitle)).foregroundStyle(Palette.cream)
                    .accessibilityAddTraits(.isHeader)
            }
            ExperimentExplainer(kind: kind, target: $target)
            BaselineNotice()
            PlanRulesNote()
            startControls
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    @ViewBuilder private var startControls: some View {
        if let running = store.activeExperiment {
            VStack(alignment: .leading, spacing: 8) {
                Text("Only one experiment can run at a time. “\(running.planTitle)” is \(running.status == .paused ? "paused" : "running").")
                    .font(.subheadline).foregroundStyle(Palette.creamMuted)
                Button("Start this experiment") {}.buttonStyle(PrimaryButtonStyle()).disabled(true)
                Button("View running experiment") { store.experimentsPath = [.progress(running.id)] }
                    .buttonStyle(LinkButtonStyle())
            }
        } else if store.needsPremiumToStart {
            VStack(alignment: .leading, spacing: 8) {
                Text("Your first complete experiment was free. Starting another needs Premium.")
                    .font(.subheadline).foregroundStyle(Palette.creamMuted)
                Button("See Premium preview") { store.showSubscriptionPreview = true }.buttonStyle(PrimaryButtonStyle())
            }
        } else {
            Button("Start \(store.data.rules.targetValidNights)-night experiment") {
                if let e = store.startExperiment(kind: kind, target: target) {
                    store.experimentsPath = [.progress(e.id)]
                }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }
}

// MARK: - Progress

struct ExperimentProgressView: View {
    @Environment(AppStore.self) private var store
    let experimentID: UUID
    @State private var confirmStop = false

    var body: some View {
        ScreenScroll {
            if let e = store.experiment(id: experimentID) {
                content(e)
            } else {
                Text("This experiment no longer exists.").foregroundStyle(Palette.creamMuted)
            }
        }
        .navigationTitle("Progress")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    @ViewBuilder private func content(_ e: Experiment) -> some View {
        let p = store.progress(for: e)
        let index = p.tonightIndex ?? p.resolved.count
        VStack(alignment: .leading, spacing: 6) {
            Eyebrow(e.status == .paused ? "Paused" : (e.status.isRunning ? "In progress" : "Finished"))
            Text(e.planTitle).font(.serif(.largeTitle)).foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
            Text(e.kind.title).font(.subheadline).foregroundStyle(Palette.creamMuted)
        }

        if !e.status.isRunning {
            Button("See result") { store.experimentsPath = [.result(e.id)] }.buttonStyle(PrimaryButtonStyle())
        }

        VStack(alignment: .leading, spacing: 14) {
            Text(p.isReady ? "Result ready" : "Night \(index) of \(p.slotCount)")
                .font(.headline).monospacedDigit().foregroundStyle(Palette.cream)
            ProgressDots(slots: p.slots)
            Text("\(p.validCount) valid \(p.validCount == 1 ? "night" : "nights") so far. Need \(e.rules.targetValidNights); at least \(e.rules.minValidNights) to compare.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
            if p.slotCount > e.rules.targetValidNights {
                Text("Extended to make up for missing nights.").font(.footnote).foregroundStyle(Palette.creamMuted)
            }
            if e.status == .paused {
                Label("Paused days don't count. The plan resumes where you left off.", systemImage: "pause.circle")
                    .font(.footnote).foregroundStyle(Palette.caution)
            }
        }
        .card(raised: true)

        if p.isReady && e.status.isRunning {
            Button("See result") { store.experimentsPath = [.result(e.id)] }.buttonStyle(PrimaryButtonStyle())
        } else if p.canFinishEarly && e.status.isRunning {
            VStack(alignment: .leading, spacing: 8) {
                Text("You have \(p.validCount) valid nights. You can wait for more, or finish now.")
                    .font(.subheadline).foregroundStyle(Palette.creamMuted)
                Button("Finish now with \(p.validCount) nights") {
                    store.finish(e.id)
                    store.experimentsPath = [.result(e.id)]
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }

        if e.status == .active, let t = p.tonight {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow("Tonight")
                EveningQuestion(experiment: e, evening: t)
            }
            .card()
        }

        nightsList(e, p)

        VStack(alignment: .leading, spacing: 8) {
            Eyebrow("Plan and baseline")
            ValueRow(label: e.kind.targetFieldName, value: e.kind.targetLabel(e.target))
            ValueRow(label: "Baseline nights", value: "\(e.baseline.nightCount)")
            ValueRow(label: "Baseline average", value: e.baseline.averageMinutes.map(Fmt.duration) ?? "–")
            Text("The target and baseline are locked while the experiment runs, so the comparison stays fair.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
        }
        .card()

        if e.status.isRunning {
            VStack(spacing: 10) {
                if e.status == .paused {
                    Button("Resume experiment") { store.resume(e.id) }.buttonStyle(PrimaryButtonStyle())
                } else {
                    Button("Pause experiment") { store.pause(e.id) }.buttonStyle(SecondaryButtonStyle())
                }
                Button("Stop experiment", role: .destructive) { confirmStop = true }
                    .buttonStyle(LinkButtonStyle())
                    .foregroundStyle(Palette.caution)
            }
            .confirmationDialog("Stop this experiment?", isPresented: $confirmStop, titleVisibility: .visible) {
                Button("Stop and keep what was recorded", role: .destructive) {
                    store.stop(e.id)
                    store.experimentsPath = [.result(e.id)]
                }
                Button("Keep going", role: .cancel) {}
            } message: {
                Text("Stopping can't be undone. The nights so far stay in your history, and the partial comparison is saved under Past experiments.")
            }
        }
    }

    private func nightsList(_ e: Experiment, _ p: ExperimentProgress) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow("Nights").padding(.bottom, 10)
            ForEach(Array(p.evenings.enumerated()), id: \.offset) { i, evening in
                if i > 0 { HairlineDivider() }
                nightRow(e, evening: evening, number: i + 1)
            }
            if p.evenings.isEmpty {
                Text("No nights yet.").font(.subheadline).foregroundStyle(Palette.creamMuted)
            }
        }
        .card()
    }

    private func nightRow(_ e: Experiment, evening: Day, number: Int) -> some View {
        let isTonight = evening == store.today && e.status == .active
        let night = ResultEngine.validNight(wakeDay: evening + 1, nights: store.data.nights, rules: e.rules)
        let plan: String = switch e.adherence[evening.key] {
        case .some(true): "Plan followed"
        case .some(false): "Plan not followed"
        case .none: "Plan not answered"
        }
        let sleep = isTonight ? "Recorded tomorrow morning" : (night.map { Fmt.duration($0.durationMinutes) } ?? "No valid night recorded")
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Night \(number) · \(Fmt.shortDate(evening))").font(.subheadline.weight(.medium)).foregroundStyle(Palette.cream)
                Spacer()
                Text(sleep).font(.subheadline).monospacedDigit()
                    .foregroundStyle(night == nil ? Palette.caution : Palette.cream)
            }
            Text(plan).font(.footnote).foregroundStyle(Palette.creamMuted)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Past experiments

struct PastExperimentsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        ScreenScroll {
            Text("Past experiments").font(.serif(.largeTitle)).foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
            if store.pastExperiments.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Nothing here yet", systemImage: "tray").font(.headline).foregroundStyle(Palette.cream)
                    Text("Finished and stopped experiments appear here, and stay available.")
                        .font(.subheadline).foregroundStyle(Palette.creamMuted)
                }
                .card()
            }
            ForEach(store.pastExperiments) { e in
                NavigationLink(value: ExperimentRoute.result(e.id)) {
                    PastRow(experiment: e)
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle("Past experiments")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

private struct PastRow: View {
    @Environment(AppStore.self) private var store
    let experiment: Experiment

    var body: some View {
        let r = store.result(for: experiment)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(experiment.planTitle).font(.serif(.title3)).foregroundStyle(Palette.cream)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Palette.creamMuted)
            }
            Text(r.outcome.shortLabel(stopped: experiment.status == .stopped))
                .font(.subheadline.weight(.medium)).foregroundStyle(Palette.sage)
            FlowLayout {
                Text("\(Fmt.shortDate(experiment.startDay)) · \(Fmt.plural(r.validNights, "valid night"))")
                if experiment.includesSampleData { SampleBadge() }
            }
            .font(.footnote).foregroundStyle(Palette.creamMuted).monospacedDigit()
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}

extension Outcome {
    func shortLabel(stopped: Bool) -> String {
        let base: String
        switch self {
        case .longer: base = "Recorded sleep was longer"
        case .shorter: base = "Recorded sleep was shorter"
        case .similar: base = "Recorded sleep was similar"
        case .disagreement: base = "Sleep and feelings disagreed"
        case .insufficient: base = "Not enough nights to tell"
        }
        return stopped ? "Stopped early · \(base)" : base
    }
}
