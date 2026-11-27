import SwiftUI

struct ExperimentsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $store.experimentsPath) {
            ScreenScroll {
                RootHeader(title: "Experiments", subtitle: "One small change at a time")

                if let e = store.activeExperiment {
                    RunningBanner(experiment: e)
                } else if store.needsPremiumToStart {
                    FreeExperimentCompleteCard()
                } else if let c = store.data.baselineCollection {
                    BaselineCollectionBanner(collection: c)
                }

                LibrarySection()

                VStack(alignment: .leading, spacing: 0) {
                    HairlineDivider()
                    PastExperimentsLink()
                    HairlineDivider()
                }
                SuggestionRulesFooter()
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: ExperimentRoute.self) { route in
                switch route {
                case .detail(let kind): ExperimentDetailView(kind: kind)
                case .result(let id): ExperimentResultView(id: id)
                case .past: PastExperimentsView()
                }
            }
        }
    }
}

// MARK: - Running experiment

private struct RunningBanner: View {
    @Environment(AppStore.self) private var store
    let experiment: Experiment

    var body: some View {
        let p = store.progress(for: experiment)
        let paused = experiment.status == .paused
        let ready = p.isReady || p.canFinishEarly
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(paused ? "Paused" : "Running now")
                    .font(.overline).textCase(.uppercase).tracking(1.1)
                    .foregroundStyle(paused ? Palette.caution : Palette.creamMuted)
                Text(experiment.planTitle)
                    .font(.serif(.title3)).foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(statusLine(p))
                    .font(.subheadline).monospacedDigit().foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ProgressDots(slots: p.slots)
            if p.isReady {
                Text("Your planned nights are in. The comparison is ready to review.").experimentBody()
            } else if p.canFinishEarly {
                Text("You have \(Fmt.plural(p.validCount, "usable night")), enough to review now, or keep going.")
                    .experimentBody()
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { actions(ready) }
                VStack(spacing: 10) { actions(ready) }
            }
        }
        .card()
        .calmAnimation(p.slots)
    }

    private func statusLine(_ p: ExperimentProgress) -> String {
        if let n = p.tonightNumber { return "Night \(n) of \(p.slots.count)" }
        let usable = "\(p.validCount) of \(p.targetNights) usable nights so far"
        return experiment.status == .paused ? "Paused · \(usable)" : usable
    }

    @ViewBuilder private func actions(_ ready: Bool) -> some View {
        if ready {
            Button("Open result") { store.experimentsPath.append(.result(experiment.id)) }
                .buttonStyle(PrimaryButtonStyle())
        } else {
            Button("Progress so far") { store.experimentsPath.append(.result(experiment.id)) }
                .buttonStyle(SecondaryButtonStyle())
        }
        Button("Go to Tonight") { store.selectedTab = .tonight }
            .buttonStyle(SecondaryButtonStyle())
    }
}

// MARK: - Free experiment complete

private struct FreeExperimentCompleteCard: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your free experiment is complete")
                .font(.serif(.title3)).foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text("Starting another experiment needs a plan. Your nights, past results and saved observations stay available either way.")
                .experimentBody()
            Button("See plans") { store.presentPaywall() }
                .buttonStyle(SecondaryButtonStyle())
        }
        .card()
    }
}

// MARK: - Baseline collection

private struct BaselineCollectionBanner: View {
    @Environment(AppStore.self) private var store
    let collection: BaselineCollection

    var body: some View {
        let progress = store.baselineCollectionProgress
        let window = store.data.rules.baselineWindowNights
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Eyebrow("Collecting your baseline")
                Text(collection.plannedKind.planTitle(collection.plannedTarget))
                    .font(.serif(.title3)).foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ProgressView(value: Double(min(progress.have, progress.need)), total: Double(max(progress.need, 1)))
                .tint(Palette.sage)
                .accessibilityLabel("Baseline nights")
                .accessibilityValue("\(progress.have) of \(progress.need)")
            Text(verbatim: store.hasEnoughBaseline
                 ? "\(progress.have) usable nights in the last \(window) days. Your baseline is ready."
                 : "\(progress.have) of \(progress.need) usable nights in the last \(window) days. The experiment can start once there are \(progress.need).")
                .experimentBody()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { actions }
                VStack(spacing: 10) { actions }
            }
        }
        .card()
    }

    @ViewBuilder private var actions: some View {
        if store.hasEnoughBaseline {
            Button("Start tonight") {
                if store.startPlannedExperiment() != nil { store.selectedTab = .tonight }
            }
            .buttonStyle(PrimaryButtonStyle())
        } else {
            Button("Go to Tonight") { store.selectedTab = .tonight }
                .buttonStyle(SecondaryButtonStyle())
        }
        Button("View plan") { store.experimentsPath.append(.detail(collection.plannedKind)) }
            .buttonStyle(SecondaryButtonStyle())
    }
}

// MARK: - Library

private struct LibrarySection: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let recs = store.recommendations
        let ranked = recs.ranked
        let unranked = ExperimentKind.allCases.filter { k in !ranked.contains { $0.kind == k } }
        let others: [ExperimentKind] = ranked.dropFirst().map(\.kind) + unranked
        VStack(alignment: .leading, spacing: Metrics.section - 8) {
            SectionTitle("Five small changes to observe",
                         detail: "Each one is a single habit, tried for seven nights and compared with your own recent nights.")
            if let note = recs.note {
                Label {
                    Text(note).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "info.circle").foregroundStyle(Palette.slate)
                }
                .font(.footnote).foregroundStyle(Palette.creamMuted)
            }
            if let top = ranked.first {
                SuggestedCard(kind: top.kind, recommendation: top)
            }
            VStack(alignment: .leading, spacing: 4) {
                if ranked.first != nil {
                    Eyebrow("Other experiments").padding(.bottom, 8)
                }
                HairlineDivider()
                ForEach(others) { kind in
                    LibraryRow(kind: kind)
                    HairlineDivider()
                }
            }
        }
    }
}

private func reasonLine(_ rec: Recommendation?) -> String? {
    guard let rec, let first = rec.reasons.first else { return nil }
    return rec.score > 0 ? "Suggested because \(ExperimentCopy.lowercasingFirst(first))" : first
}

/// The one emphasised library entry: a raised card with the reason and a clear way in.
private struct SuggestedCard: View {
    @Environment(AppStore.self) private var store
    let kind: ExperimentKind
    let recommendation: Recommendation

    private var isPlanned: Bool { store.activeExperiment == nil && store.data.baselineCollection?.plannedKind == kind }

    var body: some View {
        NavigationLink(value: ExperimentRoute.detail(kind)) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    IconTile(systemName: kind.symbol)
                    Text("Suggested for you")
                        .font(.overline).textCase(.uppercase).tracking(1.1)
                        .foregroundStyle(Palette.sage)
                    if isPlanned {
                        Spacer(minLength: 0)
                        ExperimentBadge(text: "Planned", tint: Palette.slate)
                    }
                }
                Text(kind.title)
                    .font(.serif(.title2)).foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
                Text(kind.exploringQuestion)
                    .font(.body).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if let line = reasonLine(recommendation) {
                    Text(line)
                        .font(.subheadline).foregroundStyle(Palette.cream)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    Text("See the plan")
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.sage)
                .frame(minHeight: 44, alignment: .leading)
            }
            .card(raised: true, padding: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the experiment details")
    }
}

private struct LibraryRow: View {
    @Environment(AppStore.self) private var store
    let kind: ExperimentKind

    private var isRunning: Bool { store.activeExperiment?.kind == kind }
    private var isPlanned: Bool { store.activeExperiment == nil && store.data.baselineCollection?.plannedKind == kind }

    var body: some View {
        NavigationLink(value: ExperimentRoute.detail(kind)) {
            HStack(alignment: .top, spacing: 14) {
                IconTile(systemName: kind.symbol)
                VStack(alignment: .leading, spacing: 6) {
                    FlowLayout(spacing: 8, lineSpacing: 6) {
                        Text(kind.title).font(.serif(.title3)).foregroundStyle(Palette.cream)
                        if isRunning {
                            ExperimentBadge(text: "Running", symbol: "play.circle")
                        }
                        if isPlanned {
                            ExperimentBadge(text: "Planned", tint: Palette.slate)
                        }
                    }
                    Text(kind.summary)
                        .font(.subheadline).foregroundStyle(Palette.creamMuted)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if isRunning {
                        Text("Running now, so it isn't ranked with the others.")
                            .font(.footnote).foregroundStyle(Palette.creamFaint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Palette.creamFaint)
                    .padding(.top, 10).accessibilityHidden(true)
            }
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the experiment details")
    }
}

// MARK: - Past + footer

private struct PastExperimentsLink: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let count = store.pastExperiments.count
        NavigationLink(value: ExperimentRoute.past) {
            HStack(spacing: 12) {
                Text("Past experiments").foregroundStyle(Palette.cream)
                Spacer(minLength: 8)
                Text("\(count)").monospacedDigit().foregroundStyle(Palette.creamMuted)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Palette.creamFaint)
                    .accessibilityHidden(true)
            }
            .font(.body)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Past experiments, \(count)")
    }
}

private struct SuggestionRulesFooter: View {
    @Environment(AppStore.self) private var store
    @State private var open = false

    var body: some View {
        let rules = store.data.rules
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 10) {
                rule(1, "Your stated goal: experiments often linked to what you said bothers you most move up.")
                rule(2, "Your recent history: with at least \(rules.minBaselineNights) usable nights in the last two weeks, very varied bedtimes favour bedtime consistency, and late bedtimes favour the evening screen routine.")
                rule(3, "Previous experiments: ones you've already tried move down, and routines you're continuing move further down.")
                Text("There's no hidden model. Ties keep the library order. Experiments describe your own records; they can't show cause and aren't medical advice.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 10)
        } label: {
            Text("How suggestions are chosen")
                .font(.footnote.weight(.medium)).foregroundStyle(Palette.creamMuted)
                .accessibilityAddTraits(.isHeader)
        }
        .tint(Palette.creamMuted)
    }

    private func rule(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n).").monospacedDigit().foregroundStyle(Palette.sage)
            Text(text).foregroundStyle(Palette.creamMuted).fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .accessibilityElement(children: .combine)
    }
}
