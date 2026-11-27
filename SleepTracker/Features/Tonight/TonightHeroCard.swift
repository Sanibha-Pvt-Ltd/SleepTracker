import SwiftUI

/// The one panel that says what to do tonight. Picks its content from the current state.
struct TonightHeroCard: View {
    @Environment(AppStore.self) private var store
    let open: (TonightSheet) -> Void

    var body: some View {
        Group {
            if let e = store.activeExperiment {
                let p = store.progress(for: e)
                if e.status == .paused {
                    PausedPanel(experiment: e, progress: p)
                } else if p.isReady {
                    ResultReadyPanel(experiment: e, progress: p)
                } else {
                    ActivePanel(experiment: e, progress: p, open: open)
                }
            } else if let c = store.data.baselineCollection {
                BaselinePanel(collection: c, open: open)
            } else if store.needsPremiumToStart {
                PremiumNeededPanel()
            } else {
                SuggestionPanel(open: open)
            }
        }
        .heroCard()
    }
}

/// Small sage symbol with an overline label.
private struct PanelEyebrow: View {
    let symbol: String
    let text: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.footnote).foregroundStyle(Palette.sage).accessibilityHidden(true)
            Eyebrow(text)
        }
    }
}

private extension Text {
    func panelTitle() -> some View {
        font(.serif(.title2)).foregroundStyle(Palette.cream)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
    func panelBody() -> some View {
        font(.body).foregroundStyle(Palette.creamMuted)
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(2)
    }
}

// MARK: - Active experiment

private struct ActivePanel: View {
    @Environment(AppStore.self) private var store
    let experiment: Experiment
    let progress: ExperimentProgress
    let open: (TonightSheet) -> Void

    var body: some View {
        let e = experiment
        let answer = e.adherence[store.today.key]
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                PanelEyebrow(symbol: e.kind.symbol, text: "Tonight's experiment")
                Text(e.kind.tonightTitle).panelTitle()
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(e.kind.targetFieldName).font(.footnote).foregroundStyle(Palette.creamMuted)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        target
                        Spacer(minLength: 8)
                        editTarget
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        target
                        editTarget
                    }
                }
            }

            Text(e.kind.tonightNote).panelBody()

            if progress.tonight != nil {
                if let answer {
                    Button { open(.checkIn(e.id)) } label: {
                        Label("Checked in · \(answer.label)", systemImage: "checkmark")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityHint("Opens tonight's check-in so you can change your answer")
                } else {
                    Button("Check in") { open(.checkIn(e.id)) }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityHint("Answer one question about tonight's habit")
                }
            }
        }
    }

    private var target: some View {
        Text(experiment.kind.targetLabel(experiment.target))
            .font(.serif(.largeTitle)).foregroundStyle(Palette.cream)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var editTarget: some View {
        Button("Edit target") { open(.editTarget(experiment.id)) }
            .buttonStyle(LinkButtonStyle())
            .accessibilityHint("Changes are recorded and shown on your result")
    }
}

/// Tonight's one question, answered in a short sheet so the main screen stays calm.
struct CheckInSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let experimentID: UUID

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if let e = store.experiment(id: experimentID) {
                VStack(alignment: .leading, spacing: 6) {
                    Eyebrow("Tonight's check-in")
                    Text(e.kind.tonightTitle).font(.serif(.title2)).foregroundStyle(Palette.cream)
                }
                HabitQuestion(experiment: e, evening: store.today)
            }
            Spacer(minLength: 0)
            Button("Done") { dismiss() }.buttonStyle(PrimaryButtonStyle())
        }
        .padding(Metrics.margin)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ScreenBackground())
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}

/// "Night 3 of 7" with the compact seven-night indicator and the three counts.
struct TonightProgress: View {
    @Environment(AppStore.self) private var store
    let experiment: Experiment
    let progress: ExperimentProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                if let n = progress.tonightNumber {
                    Text("Night \(n) of \(progress.targetNights)").font(.subheadline.weight(.semibold))
                } else {
                    Text("\(Fmt.plural(progress.targetNights, "night")) planned").font(.subheadline.weight(.semibold))
                }
                Spacer()
                Text(experiment.planTitle).font(.footnote).foregroundStyle(Palette.creamMuted)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Palette.cream)
            ProgressDots(slots: progress.slots)
            ProgressCounts(progress: progress)
            if progress.canFinishEarly && !progress.isReady {
                Button("Review your result so far") { store.openResult(experiment.id) }
                    .buttonStyle(LinkButtonStyle())
            }
        }
    }
}

/// Offers yesterday evening's habit question when it's part of the plan and still unanswered.
/// Stays visible for the session after answering, so a mis-tap can be changed.
struct LastNightQuestion: View {
    @Environment(AppStore.self) private var store
    let experiment: Experiment
    let progress: ExperimentProgress
    @State private var pinned = false

    var body: some View {
        let evening = store.today - 1
        let inPlan = progress.evenings.contains(evening)
        let unanswered = experiment.adherence[evening.key] == nil
        if inPlan && (unanswered || pinned) {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow("Last night · \(Fmt.shortDate(evening))")
                HabitQuestion(experiment: experiment, evening: evening, showNote: false)
            }
            .card()
            .onAppear { if unanswered { pinned = true } }
        }
    }
}

// MARK: - Result ready

private struct ResultReadyPanel: View {
    @Environment(AppStore.self) private var store
    let experiment: Experiment
    let progress: ExperimentProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                PanelEyebrow(symbol: experiment.kind.symbol, text: experiment.planTitle)
                Text("Your seven nights are in").panelTitle()
            }
            Text("\(Fmt.plural(progress.validCount, "usable night")) can now be compared with your baseline of \(Fmt.plural(experiment.baseline.nightCount, "night")).")
                .panelBody()
            Button("See your result") { store.openResult(experiment.id) }
                .buttonStyle(PrimaryButtonStyle())
        }
    }
}

// MARK: - Paused

private struct PausedPanel: View {
    @Environment(AppStore.self) private var store
    let experiment: Experiment
    let progress: ExperimentProgress
    @State private var confirmStop = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                PanelEyebrow(symbol: "pause", text: "Paused")
                Text(experiment.planTitle).panelTitle()
            }
            if let since = experiment.pauses.last?.from {
                Text("Paused since \(Fmt.shortDate(since)).").font(.subheadline).foregroundStyle(Palette.creamMuted)
            }
            Text("Everything recorded so far is kept. Paused days don't count toward your nights, so pick it up whenever suits you.")
                .panelBody()
            Button("Resume tonight") { store.resume(experiment.id) }
                .buttonStyle(PrimaryButtonStyle())
            Button("Stop experiment", role: .destructive) { confirmStop = true }
                .buttonStyle(LinkButtonStyle())
                .foregroundStyle(Palette.caution)
                .confirmationDialog("Stop this experiment?", isPresented: $confirmStop, titleVisibility: .visible) {
                    Button("Stop experiment", role: .destructive) { store.stop(experiment.id) }
                    Button("Keep paused", role: .cancel) {}
                } message: {
                    Text("The nights recorded so far are kept as a partial comparison in your past experiments.")
                }
        }
    }
}

// MARK: - Baseline collection

private struct BaselinePanel: View {
    @Environment(AppStore.self) private var store
    let collection: BaselineCollection
    let open: (TonightSheet) -> Void
    @State private var confirmCancel = false

    var body: some View {
        let progress = store.baselineCollectionProgress
        let planTitle = collection.plannedKind.planTitle(collection.plannedTarget)
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                PanelEyebrow(symbol: collection.plannedKind.symbol, text: "Before your experiment")
                Text("Collecting your baseline").panelTitle()
            }
            Text("A few ordinary nights first, so there's something to compare with. Sleep as you normally would.")
                .panelBody()

            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: Double(min(progress.have, progress.need)), total: Double(max(progress.need, 1)))
                    .tint(Palette.sage)
                    .accessibilityHidden(true)
                Text("\(progress.have) of \(progress.need) usable nights recorded")
                    .font(.footnote).foregroundStyle(Palette.creamMuted).monospacedDigit()
            }

            ValueRow(label: "Planned next", value: planTitle)
            if !collection.reasons.isEmpty { ReasonList(reasons: collection.reasons) }

            if store.hasEnoughBaseline {
                if store.needsPremiumToStart {
                    Text("Your baseline is ready. Your free experiment has been used, so starting another needs Premium.")
                        .font(.footnote).foregroundStyle(Palette.creamMuted).fixedSize(horizontal: false, vertical: true)
                    Button("See plans") { store.presentPaywall() }.buttonStyle(PrimaryButtonStyle())
                } else {
                    Button("Start \(planTitle) tonight") { _ = store.startPlannedExperiment() }
                        .buttonStyle(PrimaryButtonStyle())
                }
                Button("Log last night") { open(.journal(store.today)) }.buttonStyle(SecondaryButtonStyle())
            } else {
                Button("Log last night") { open(.journal(store.today)) }.buttonStyle(PrimaryButtonStyle())
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { secondaryActions }
                VStack(alignment: .leading, spacing: 0) { secondaryActions }
            }
        }
        .calmAnimation(progress.have)
        .confirmationDialog("Stop collecting a baseline?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Stop collecting", role: .destructive) { store.cancelBaselineCollection() }
            Button("Keep collecting", role: .cancel) {}
        } message: {
            Text("Nights you've logged stay in your Journal. Only the planned experiment is cleared.")
        }
    }

    @ViewBuilder private var secondaryActions: some View {
        Button("Change plan") { store.openLibrary(collection.plannedKind) }.buttonStyle(LinkButtonStyle())
        Button("Cancel") { confirmCancel = true }
            .buttonStyle(LinkButtonStyle())
            .accessibilityLabel("Stop collecting a baseline")
    }
}

// MARK: - No experiment

private struct PremiumNeededPanel: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                PanelEyebrow(symbol: "arrow.right", text: "What's next")
                Text("Ready for your next experiment?").panelTitle()
            }
            Text("Your first experiment was free. Starting another one is part of Premium. Your journal, past results and insights stay available either way.")
                .panelBody()
            Button("See plans") { store.presentPaywall() }.buttonStyle(PrimaryButtonStyle())
            Button("Browse experiments") { store.openLibrary() }.buttonStyle(LinkButtonStyle())
        }
    }
}

private struct SuggestionPanel: View {
    @Environment(AppStore.self) private var store
    let open: (TonightSheet) -> Void

    var body: some View {
        let recs = store.recommendations
        VStack(alignment: .leading, spacing: 20) {
            if let top = recs.top {
                VStack(alignment: .leading, spacing: 10) {
                    PanelEyebrow(symbol: top.kind.symbol, text: "Suggested for you")
                    Text(top.kind.tonightTitle).panelTitle()
                }
                Text(top.kind.exploringQuestion).panelBody()
                if !top.reasons.isEmpty { ReasonList(reasons: top.reasons) }
                if let note = recs.note {
                    Text(note).font(.footnote).foregroundStyle(Palette.creamMuted).fixedSize(horizontal: false, vertical: true)
                }
                Button("Plan this experiment") { store.openLibrary(top.kind) }.buttonStyle(PrimaryButtonStyle())
            } else {
                Text("Choose one small change").panelTitle()
                Text("Pick one habit to observe for seven nights.").panelBody()
                Button("Browse experiments") { store.openLibrary() }.buttonStyle(PrimaryButtonStyle())
            }
            if store.data.nights.isEmpty {
                HairlineDivider()
                Text("No nights recorded yet. Logging last night is a good first step toward a baseline.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted).fixedSize(horizontal: false, vertical: true)
                Button("Log last night") { open(.journal(store.today)) }.buttonStyle(SecondaryButtonStyle())
            }
        }
    }
}
