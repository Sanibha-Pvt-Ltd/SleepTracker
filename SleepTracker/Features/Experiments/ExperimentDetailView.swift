import SwiftUI

/// One experiment from the library: what it explores, why it's suggested, the plan, and how to start.
struct ExperimentDetailView: View {
    @Environment(AppStore.self) private var store
    let kind: ExperimentKind
    @State private var target: Int
    @State private var loaded = false

    init(kind: ExperimentKind) {
        self.kind = kind
        _target = State(initialValue: kind.defaultTarget)
    }

    /// The running experiment, if it is this kind. Its target is edited in place (and recorded).
    private var runningThis: Experiment? {
        guard let e = store.activeExperiment, e.kind == kind else { return nil }
        return e
    }

    var body: some View {
        ScreenScroll {
            header

            HairlineDivider()

            ExperimentSection(title: "Why it may be worth observing") {
                Text(kind.whyObserve).experimentBody()
            }

            HairlineDivider()

            ExperimentSection(title: "Why it's suggested for you") {
                reasons
            }

            HairlineDivider()

            ExperimentSection(title: "Your target") {
                TargetPicker(kind: kind, target: $target)
                Text(verbatim: runningThis != nil
                     ? "This experiment is running. Changing the target is recorded with the date and shown on the result."
                     : "Pick something you can realistically do on most nights. You can adjust it later; changes are recorded.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HairlineDivider()

            ExperimentSection(title: runningThis == nil ? "Seven planned nights" : "Your planned nights") {
                plan
            }

            HairlineDivider()

            ExperimentSection(title: "Daily check-in") {
                DailyCheckInPreview(kind: kind, target: target)
            }

            HairlineDivider()

            ExperimentSection(title: "What can be compared") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(kind.comparableOutcomes, id: \.self) { outcome in
                        Label {
                            Text(outcome).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "checkmark").font(.caption.weight(.semibold)).foregroundStyle(Palette.sage)
                        }
                        .font(.subheadline).foregroundStyle(Palette.cream)
                    }
                }
                Text("Each is compared with your own baseline: usable nights from the \(store.data.rules.baselineWindowNights) mornings up to the day you start. The baseline is frozen when the experiment starts.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HairlineDivider()

            ExperimentSection(title: "Limitations") {
                Text(kind.limitations).experimentBody()
                Text("Results describe your own records. They can't show that a habit caused a change, and they aren't medical advice.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            DetailActions(kind: kind, target: target)
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            store.selectExperiment(kind)
            if let e = runningThis {
                target = e.target
            } else if let c = store.data.baselineCollection, c.plannedKind == kind {
                target = c.plannedTarget
            }
        }
        .onChange(of: target) { _, newValue in
            if let e = runningThis { store.changeTarget(e.id, to: newValue) }
        }
    }

    // MARK: Pieces

    private var header: some View {
        let isTop = store.recommendations.top?.kind == kind && runningThis == nil
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                IconTile(systemName: kind.symbol)
                FlowLayout(spacing: 8, lineSpacing: 6) {
                    if runningThis != nil { ExperimentBadge(text: "Running", symbol: "play.circle") }
                    if isTop { ExperimentBadge(text: "Suggested", symbol: "sparkle") }
                }
            }
            Text(kind.title)
                .font(.display).foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10) {
                Text(kind.exploringQuestion)
                    .font(.serif(.title3)).foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
                Text(kind.summary)
                    .font(.body).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder private var reasons: some View {
        if let e = runningThis {
            if e.recommendationReasons.isEmpty {
                Text("This experiment is running, so it isn't ranked right now. No reasons were recorded when it started.")
                    .experimentBody()
            } else {
                ReasonList(reasons: e.recommendationReasons, title: "Captured when you started")
            }
        } else {
            let list = store.recommendations.reasons(for: kind)
            if list.isEmpty {
                Text("No specific rule applied. A simple, general starting point.").experimentBody()
            } else {
                ReasonList(reasons: list, title: "The rules that applied")
            }
            if let note = store.recommendations.note {
                Text(note).font(.footnote).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var plan: some View {
        if let e = runningThis {
            let p = store.progress(for: e)
            Text("Started on the evening of \(Fmt.longDate(e.startDay)). Aiming for \(Fmt.plural(e.targetNights, "usable night")).")
                .experimentBody()
            ProgressDots(slots: p.slots)
            Text(verbatim: progressSummary(p, e))
                .font(.footnote).monospacedDigit().foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            if store.activeExperiment == nil && !store.hasEnoughBaseline && !store.needsPremiumToStart {
                Text("Dates assume you start tonight. Because a baseline is collected first, the nights will begin once it's ready.")
                    .font(.footnote).foregroundStyle(Palette.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
            PlanPreview(kind: kind, target: target, startDay: store.hasEnoughBaseline ? store.today : nil)
        }
    }

    private func progressSummary(_ p: ExperimentProgress, _ e: Experiment) -> String {
        "\(p.resolved.count) elapsed, \(p.loggedCount) logged, \(p.validCount) usable so far. Missing nights extend the plan by up to \(e.rules.maxExtensionNights) evenings."
    }
}

// MARK: - Daily check-in preview

private struct DailyCheckInPreview: View {
    let kind: ExperimentKind
    let target: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(kind.question(target))
                .font(.headline.weight(.regular)).foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(Adherence.allCases) { a in
                    Label(a.label, systemImage: a.symbol)
                        .font(.subheadline.weight(.medium)).foregroundStyle(Palette.cream)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(Palette.surfaceRaised))
                        .overlay(Capsule().strokeBorder(Palette.divider, lineWidth: 1))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Answers: Yes, No, or Not sure")
            Text("One answer each evening. It records whether you followed the plan; a “No” never removes a night from the comparison. Each morning you can also note how rested you feel.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Bottom action

private struct DetailActions: View {
    @Environment(AppStore.self) private var store
    let kind: ExperimentKind
    let target: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let running = store.activeExperiment {
                if running.kind == kind { runningThis(running) } else { otherRunning(running) }
            } else if store.needsPremiumToStart {
                premium
            } else if store.hasEnoughBaseline {
                start
            } else {
                baselineFirst
            }
        }
        .card(raised: true)
    }

    private func runningThis(_ e: Experiment) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow(ExperimentCopy.status(e))
            Text("This experiment is underway. Check-ins happen on Tonight; progress and the comparison so far are on the result.")
                .experimentBody()
            Button("See progress and result") { store.experimentsPath.append(.result(e.id)) }
                .buttonStyle(PrimaryButtonStyle())
            Button("Go to Tonight") { store.selectedTab = .tonight }
                .buttonStyle(SecondaryButtonStyle())
        }
    }

    private func otherRunning(_ e: Experiment) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("One experiment at a time")
                .font(.serif(.title3)).foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
            Text("“\(e.planTitle)” is \(e.status == .paused ? "paused" : "running"). Trying one change at a time keeps each comparison clear. You can start this one once it ends.")
                .experimentBody()
            Button("View running experiment") { store.experimentsPath.append(.result(e.id)) }
                .buttonStyle(SecondaryButtonStyle())
        }
    }

    private var premium: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your free experiment is complete")
                .font(.serif(.title3)).foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
            Text("Starting another experiment needs a plan. Your nights and past results stay available either way.")
                .experimentBody()
            Button("See plans") { store.presentPaywall() }
                .buttonStyle(PrimaryButtonStyle())
        }
    }

    private var start: some View {
        let b = store.baselinePreview()
        return VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Your baseline")
            Text(verbatim: baselineSummary(b))
                .font(.body).foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
            TraceLine(Insights.trace(nights: b.nightCount, from: b.fromDay, to: b.toDay, sources: b.sources))
            Text("It's frozen when you start, so later edits can't shift the comparison.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Start tonight") { startExperiment() }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityHint("Starts \(kind.planTitle(target)) tonight and opens Tonight")
        }
    }

    @ViewBuilder private var baselineFirst: some View {
        let progress = store.baselineCollectionProgress
        let window = store.data.rules.baselineWindowNights
        let collection = store.data.baselineCollection
        VStack(alignment: .leading, spacing: 12) {
            Text("A baseline comes first")
                .font(.serif(.title3)).foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
            Text("To compare, Tonight needs at least \(Fmt.plural(progress.need, "usable night")) from the last \(window) days before you start. You have \(progress.have).")
                .experimentBody()
            ProgressView(value: Double(min(progress.have, progress.need)), total: Double(max(progress.need, 1)))
                .tint(Palette.sage)
                .accessibilityLabel("Baseline nights")
                .accessibilityValue("\(progress.have) of \(progress.need)")
            Text("Log nights each morning in the Journal, or connect Apple Health from your profile. Once the baseline is ready, your planned experiment can start.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            if let c = collection, c.plannedKind == kind, c.plannedTarget == target {
                Label("You're collecting a baseline for this plan.", systemImage: "checkmark.circle")
                    .font(.subheadline).foregroundStyle(Palette.sage)
                Button("Go to Tonight") { store.selectedTab = .tonight }
                    .buttonStyle(SecondaryButtonStyle())
            } else {
                if let c = collection {
                    Text(verbatim: c.plannedKind == kind
                         ? "You're collecting a baseline for this experiment with a different target. Updating keeps the nights already collected."
                         : "You're collecting a baseline for \(c.plannedKind.title.lowercased()). Planning this instead keeps the nights already collected.")
                        .font(.footnote).foregroundStyle(Palette.creamMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    planBaseline(existing: collection != nil)
                } label: {
                    Text(verbatim: collection == nil ? "Start baseline collection"
                         : (collection?.plannedKind == kind ? "Update plan" : "Plan this experiment instead"))
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    private func baselineSummary(_ b: Baseline) -> String {
        let nights = Fmt.plural(b.nightCount, "usable night")
        guard let avg = b.averageMinutes else { return "\(nights)." }
        return "\(nights), averaging \(Fmt.duration(avg)) of recorded sleep."
    }

    private func startExperiment() {
        let reasons = store.recommendations.reasons(for: kind)
        guard store.startExperiment(kind: kind, target: target, reasons: reasons) != nil else { return }
        store.experimentsPath = []
        store.selectedTab = .tonight
    }

    private func planBaseline(existing: Bool) {
        if existing {
            store.updatePlannedExperiment(kind: kind, target: target)
        } else {
            store.startBaselineCollection(kind: kind, target: target, reasons: store.recommendations.reasons(for: kind))
        }
        store.experimentsPath = []
        store.selectedTab = .tonight
    }
}
