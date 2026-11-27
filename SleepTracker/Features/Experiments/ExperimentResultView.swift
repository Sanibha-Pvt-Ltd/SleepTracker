import SwiftUI

/// The comparison for one experiment: frozen for finished experiments, live ("so far") for running ones.
struct ExperimentResultView: View {
    @Environment(AppStore.self) private var store
    let id: UUID
    @State private var viewed = false

    var body: some View {
        ScreenScroll {
            if let e = store.experiment(id: id) {
                ResultContent(experiment: e)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("This experiment is no longer available")
                        .font(.serif(.title2)).foregroundStyle(Palette.cream)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text("It may have been deleted along with demo data or all data.").experimentBody()
                    Button("Back to experiments") { store.experimentsPath = [] }
                        .buttonStyle(SecondaryButtonStyle())
                }
                .padding(.top, 8)
            }
        }
        .navigationTitle("Result")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .onAppear {
            guard !viewed else { return }
            viewed = true
            store.markResultViewed(id)
        }
    }
}

private struct ResultContent: View {
    @Environment(AppStore.self) private var store
    let experiment: Experiment

    var body: some View {
        let e = experiment
        let r = store.result(for: e)
        let p = store.progress(for: e)
        let inProgress = e.status.isRunning && !p.isReady && !p.canFinishEarly

        VStack(alignment: .leading, spacing: 28) {
        ResultLead(experiment: e, result: r, progress: p, inProgress: inProgress)
        if !inProgress && (r.outcome == .insufficient || r.suggestsLongerObservation) {
            LongerObservationNote(experiment: e, result: r)
        }

        HairlineDivider()
        ResultComparisonSection(experiment: e, result: r, inProgress: inProgress)

        HairlineDivider()
        ResultRestfulnessSection(experiment: e, result: r)

        HairlineDivider()
        VStack(alignment: .leading, spacing: 24) {
            ResultAdherenceSection(result: r)
            HairlineDivider()
            ResultMissingEntriesSection(result: r)
            HairlineDivider()
            ResultTargetChangesSection(experiment: e)
            HairlineDivider()
            ResultNotesSection(notes: store.notes(for: e))
            HairlineDivider()
            ResultWhyTriedSection(reasons: e.recommendationReasons)
        }

        HairlineDivider()
        ResultLimitationsSection(experiment: e)

        if !inProgress {
            HairlineDivider()
            ResultNextSection(experiment: e)
        }
        ResultActions(experiment: e, result: r, progress: p, inProgress: inProgress)
        }
    }
}

// MARK: - Lead

/// The plain-language observation, large, with the causation caveat directly beneath it.
private struct ResultLead: View {
    let experiment: Experiment
    let result: ExperimentResult
    let progress: ExperimentProgress
    let inProgress: Bool

    private var nightLine: String {
        if let n = progress.tonightNumber { return "Night \(n) of \(progress.slots.count)" }
        return "\(progress.validCount) of \(progress.targetNights) usable nights so far"
    }

    private var status: String {
        switch experiment.status {
        case .active:
            if inProgress { return "In progress — so far" }
            return progress.isReady ? "Result ready" : "Ready to review early"
        case .paused: return inProgress ? "Paused — so far" : "Paused · ready to review"
        case .completed: return "Completed"
        case .stopped: return "Stopped early · partial comparison"
        }
    }

    var body: some View {
        let e = experiment
        VStack(alignment: .leading, spacing: 16) {
            FlowLayout(spacing: 10, lineSpacing: 6) {
                Text(status)
                    .font(.overline).textCase(.uppercase).tracking(1.1)
                    .foregroundStyle(result.category == .promising && !inProgress ? Palette.sage : Palette.creamMuted)
                    .accessibilityAddTraits(.isHeader)
                if e.includesSampleData { DemoBadge(text: "Includes demo data") }
            }

            Text(ResultEngine.headline(result))
                .font(.serif(.title)).foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
            Text(ResultEngine.causationCaveat)
                .font(.subheadline).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)

            FlowLayout(spacing: 10, lineSpacing: 4) {
                Text(e.planTitle).font(.footnote.weight(.medium)).foregroundStyle(Palette.cream)
                if !inProgress {
                    Label(result.category.title, systemImage: result.category.symbol)
                        .font(.footnote)
                        .foregroundStyle(result.category == .promising ? Palette.sage : Palette.creamMuted)
                }
            }
            .padding(.top, 2)

            if inProgress {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: nightLine)
                        .font(.headline).monospacedDigit().foregroundStyle(Palette.cream)
                    ProgressDots(slots: progress.slots)
                    Text("The comparison below is partial and will change as nights are added.")
                        .font(.footnote).foregroundStyle(Palette.creamMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 4)
            }
        }
        .padding(.top, 8)
    }
}

// MARK: - Insufficient / mixed

private struct LongerObservationNote: View {
    @Environment(AppStore.self) private var store
    let experiment: Experiment
    let result: ExperimentResult

    private var title: String {
        switch result.outcome {
        case .insufficient: "Not enough usable nights to compare"
        case .disagreement: "Mixed: sleep time and restfulness point different ways"
        default: "Similar: no clear difference yet"
        }
    }

    private var explanation: String {
        let rules = experiment.rules
        switch result.outcome {
        case .insufficient:
            var parts: [String] = []
            if result.validNights < rules.minValidNights {
                parts.append("the experiment has \(Fmt.plural(result.validNights, "usable night")) (at least \(rules.minValidNights) needed)")
            }
            if result.baselineNights < rules.minBaselineNights {
                parts.append("the baseline has \(Fmt.plural(result.baselineNights, "usable night")) (at least \(rules.minBaselineNights) needed)")
            }
            let why = parts.isEmpty ? "There are too few usable nights" : parts.joined(separator: " and ").capitalizedFirst
            return "\(why). No comparison is made; the numbers below are for reference only."
        case .disagreement:
            return "Recorded sleep and how rested you felt don't agree here. With a week of nights, either can be noise, so neither is the “right” answer."
        default:
            return "The difference in average recorded sleep is under the \(rules.similarMinutes)-minute threshold these rules use. A smaller change could still be there, or none at all."
        }
    }

    private var canExtend: Bool {
        (experiment.status.isRunning || experiment.status == .completed) && experiment.decision == nil
            && (store.activeExperiment == nil || store.activeExperiment?.id == experiment.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.caution)
                .fixedSize(horizontal: false, vertical: true)
            Text(explanation).experimentBody()
            if canExtend {
                Text("Observing for longer adds \(Fmt.plural(experiment.rules.targetValidNights, "more night")) to the plan. Your baseline stays the same.")
                    .font(.subheadline.weight(.medium)).foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, 14)
        .overlay(alignment: .leading) {
            Rectangle().fill(Palette.caution.opacity(0.5)).frame(width: 2)
        }
        .accessibilityElement(children: .combine)
    }
}

private extension String {
    var capitalizedFirst: String {
        guard let f = first else { return self }
        return f.uppercased() + dropFirst()
    }
}

// MARK: - Actions

/// The end of the screen: exactly one primary step, everything else secondary or a link.
private struct ResultActions: View {
    @Environment(AppStore.self) private var store
    let experiment: Experiment
    let result: ExperimentResult
    let progress: ExperimentProgress
    let inProgress: Bool
    @State private var confirmStop = false

    private func stoppedLine(_ e: Experiment) -> String {
        let when = e.endedDay.map { " on \(Fmt.longDate($0))" } ?? ""
        return "Stopped\(when). The partial comparison is kept here and in past experiments."
    }

    private var showDecisions: Bool {
        guard experiment.decision == nil else { return false }
        if experiment.status.isRunning { return progress.isReady || progress.canFinishEarly }
        return experiment.status == .completed
    }

    /// Only one experiment can be active, so a finished one can't be extended while another runs.
    private var canObserveLonger: Bool {
        (experiment.status.isRunning || experiment.status == .completed)
            && (store.activeExperiment == nil || store.activeExperiment?.id == experiment.id)
    }

    var body: some View {
        let e = experiment
        let saved = store.isObservationSaved(experimentID: e.id)
        VStack(alignment: .leading, spacing: 12) {
            if let d = e.decision {
                Eyebrow("Your decision")
                Label(d.label, systemImage: d == .continueRoutine ? "arrow.triangle.2.circlepath" : "arrow.right.circle")
                    .font(.headline).foregroundStyle(Palette.cream)
                if let end = e.endedDay {
                    Text("Result saved on \(Fmt.longDate(end)). Later edits to your nights won't change it.")
                        .font(.footnote).foregroundStyle(Palette.creamMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if showDecisions {
                decisions
            } else if e.status == .stopped {
                Eyebrow("Stopped early")
                Text(verbatim: stoppedLine(e))
                    .experimentBody()
                Button("Choose another experiment") { store.experimentsPath = [] }
                    .buttonStyle(SecondaryButtonStyle())
            }

            if inProgress {
                inProgressActions
            } else {
                saveButton(saved: saved, primary: !showDecisions)
            }
        }
        .padding(.top, 4)
        .calmAnimation(saved)
        .confirmationDialog("Stop this experiment?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Stop and keep what was recorded", role: .destructive) { store.stop(e.id) }
            Button("Keep going", role: .cancel) {}
        } message: {
            Text("The nights so far stay in your Journal, and this partial comparison is kept under Past experiments.")
        }
    }

    @ViewBuilder private func saveButton(saved: Bool, primary: Bool) -> some View {
        let button = Button {
            store.saveObservation(for: experiment.id)
        } label: {
            Label {
                Text(verbatim: saved ? "Saved to Insights" : "Save this observation")
            } icon: {
                Image(systemName: saved ? "checkmark" : "bookmark")
            }
        }
        .disabled(saved)
        .accessibilityHint(saved ? "" : "Keeps this result, with its dates and sources, in Insights")
        if saved {
            button.buttonStyle(SecondaryButtonStyle())
        } else if primary {
            button.buttonStyle(PrimaryButtonStyle())
        } else {
            button.buttonStyle(LinkButtonStyle())
        }
    }

    @ViewBuilder private var decisions: some View {
        let e = experiment
        let highlightLonger = result.suggestsLongerObservation && canObserveLonger
        Eyebrow("What next?")
        if e.status.isRunning && !progress.isReady && progress.canFinishEarly {
            Text("You have \(Fmt.plural(progress.validCount, "usable night")): enough to decide now, or keep going until \(progress.targetNights).")
                .experimentBody()
        }
        if highlightLonger {
            observeButton(primary: true)
            continueButton(primary: false)
        } else {
            continueButton(primary: true)
            if canObserveLonger { observeButton(primary: false) }
        }
        Button("Choose another experiment") {
            store.decide(e.id, .chooseAnother)
            store.experimentsPath = []
        }
        .buttonStyle(SecondaryButtonStyle())
        if !canObserveLonger {
            Text("Another experiment is running, so this one can't be extended right now.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        Text("Continuing or choosing another saves this result as it is now. Observing for longer adds \(e.rules.targetValidNights) more nights with the same baseline.")
            .font(.footnote).foregroundStyle(Palette.creamMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func continueButton(primary: Bool) -> some View {
        let button = Button {
            store.decide(experiment.id, .continueRoutine)
        } label: {
            Label("Continue this routine", systemImage: "arrow.triangle.2.circlepath")
        }
        if primary { button.buttonStyle(PrimaryButtonStyle()) } else { button.buttonStyle(SecondaryButtonStyle()) }
    }

    @ViewBuilder private func observeButton(primary: Bool) -> some View {
        let button = Button {
            store.observeLonger(experiment.id)
        } label: {
            Label("Observe for longer", systemImage: "calendar.badge.plus")
        }
        if primary {
            button.buttonStyle(PrimaryButtonStyle()).accessibilityHint("Suggested for this result")
        } else {
            button.buttonStyle(SecondaryButtonStyle())
        }
    }

    @ViewBuilder private var inProgressActions: some View {
        Button("Go to Tonight") { store.selectedTab = .tonight }
            .buttonStyle(PrimaryButtonStyle())
        Button("Stop experiment", role: .destructive) { confirmStop = true }
            .buttonStyle(LinkButtonStyle())
            .accessibilityHint("Asks for confirmation first")
    }
}
