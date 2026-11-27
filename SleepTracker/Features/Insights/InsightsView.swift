import SwiftUI

/// Insights tab: finished experiments grouped by what the records show, simple trends, saved observations,
/// and calm guidance when recorded sleep has been difficult for a while. Everything shown is traceable.
struct InsightsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        NavigationStack {
            ScreenScroll {
                RootHeader(title: "Insights", subtitle: "What your records show")
                if store.data.nights.isEmpty && store.data.experiments.isEmpty {
                    InsightsEmptyState()
                } else {
                    ExperimentFindingsSection()
                    SleepTrendsSection()
                    SavedObservationsSection()
                    if let difficulty = store.persistentDifficulty {
                        GuidanceCard(reason: difficulty.reason)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

// MARK: - Section header

struct InsightsSectionHeader: View {
    let eyebrow: String
    let title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Eyebrow(eyebrow)
            Text(title)
                .font(.serif(.title2))
                .foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 12)
    }
}

/// Small capsule naming an insight category. Icon + words, never colour alone.
struct InsightCategoryChip: View {
    let category: InsightCategory
    var body: some View {
        Label(category.title, systemImage: category.symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(category == .promising ? Palette.sage : Palette.creamMuted)
            .accessibilityLabel("Category: \(category.title)")
    }
}

// MARK: - Whole-tab empty state

private struct InsightsEmptyState: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Nothing to look back on yet")
                .font(.serif(.title2))
                .foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
            Text("Insights are built only from nights you record and experiments you finish. Once a few nights are in your journal, simple trends appear here. When an experiment ends, its result is grouped here with the dates and nights it used.")
                .font(.subheadline)
                .foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Log a night") { store.selectedTab = .journal }
                .buttonStyle(PrimaryButtonStyle())
            Button("Browse experiments") { store.openLibrary() }
                .buttonStyle(SecondaryButtonStyle())
        }
        .card(raised: true)
    }
}

// MARK: - Experiment findings

private struct ExperimentFindingsSection: View {
    @Environment(AppStore.self) private var store

    private func explanation(_ c: InsightCategory) -> String {
        switch c {
        case .promising:
            "Longer recorded sleep or more rested mornings than your baseline, without a conflicting signal."
        case .unclear:
            "Recorded sleep was similar or shorter, or the signals pointed in different directions."
        case .insufficient:
            "Fewer usable nights than the minimum needed to compare (currently \(store.data.rules.minValidNights))."
        }
    }

    var body: some View {
        let past = store.pastExperiments
        VStack(alignment: .leading, spacing: 16) {
            InsightsSectionHeader(eyebrow: "Your experiments", title: "What you've tried",
                                  detail: "Each finished experiment compared with the nights just before it started.")
            if past.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text(store.activeExperiment == nil
                         ? "No finished experiments yet. When one ends, its result appears here, grouped as a promising pattern, an unclear result, or not enough data."
                         : "Your current experiment appears here once it's finished.")
                        .font(.subheadline)
                        .foregroundStyle(Palette.creamMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    if store.activeExperiment == nil {
                        Button("Browse experiments") { store.openLibrary() }
                            .buttonStyle(LinkButtonStyle())
                    }
                }
                .card()
            } else {
                ForEach(InsightCategory.allCases, id: \.self) { category in
                    let items = past.filter { store.result(for: $0).category == category }
                    if !items.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Label {
                                Text(category.title)
                            } icon: {
                                Image(systemName: category.symbol).font(.footnote).foregroundStyle(Palette.sage)
                            }
                            .font(.serif(.title3))
                            .foregroundStyle(Palette.cream)
                            .accessibilityAddTraits(.isHeader)
                            Text(explanation(category))
                                .font(.footnote)
                                .foregroundStyle(Palette.creamMuted)
                                .fixedSize(horizontal: false, vertical: true)
                            HairlineDivider().padding(.top, 4)
                            ForEach(items) { e in
                                ExperimentFindingRow(experiment: e)
                                HairlineDivider()
                            }
                        }
                    }
                }
                Label(ResultEngine.causationCaveat, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct ExperimentFindingRow: View {
    @Environment(AppStore.self) private var store
    let experiment: Experiment

    var body: some View {
        let e = experiment
        let r = store.result(for: e)
        Button { store.openResult(e.id) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(e.planTitle)
                            .font(.serif(.title3))
                            .foregroundStyle(Palette.cream)
                        Text(ResultEngine.headline(r))
                            .font(.subheadline)
                            .foregroundStyle(Palette.cream.opacity(0.9))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.creamMuted)
                        .accessibilityHidden(true)
                }
                FlowLayout {
                    if e.status == .stopped { statusTag("Stopped early", symbol: "stop.circle") }
                    if let d = e.decision { statusTag(d.label, symbol: "arrow.turn.down.right") }
                    if e.includesSampleData { DemoBadge() }
                }
                VStack(alignment: .leading, spacing: 4) {
                    TraceLine("Before: " + Insights.trace(nights: e.baseline.nightCount, from: e.baseline.fromDay,
                                                          to: e.baseline.toDay, sources: e.baseline.sources))
                    TraceLine("During: " + Insights.trace(nights: r.validNights, from: r.fromDay,
                                                          to: r.toDay, sources: r.sources))
                }
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the full result")
    }

    private func statusTag(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption)
            .foregroundStyle(Palette.creamMuted)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Palette.surfaceRaised))
    }
}

// MARK: - Saved observations

private struct SavedObservationsSection: View {
    @Environment(AppStore.self) private var store
    @State private var pendingDelete: SavedObservation?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            InsightsSectionHeader(eyebrow: "Notebook", title: "Saved observations",
                                  detail: "Notes you chose to keep from your results, with the records behind them.")
            if store.data.observations.isEmpty {
                Text("Nothing saved yet. When you review an experiment's result, you can save what it showed as an observation, and it will be kept here with its dates and nights.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)

            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HairlineDivider()
                    ForEach(store.data.observations) { o in
                        ObservationCard(observation: o) { pendingDelete = o }
                            .padding(.vertical, 8)
                        HairlineDivider()
                    }
                }
            }
        }
        .confirmationDialog("Delete this observation?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible, presenting: pendingDelete) { o in
            Button("Delete observation", role: .destructive) { store.deleteObservation(id: o.id) }
        } message: { _ in
            Text("Only the saved note is removed. The experiment and its nights stay.")
        }
    }
}

private struct ObservationCard: View {
    @Environment(AppStore.self) private var store
    let observation: SavedObservation
    let onDelete: () -> Void

    var body: some View {
        let o = observation
        let linked = o.experimentID.flatMap { store.experiment(id: $0) }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                FlowLayout {
                    InsightCategoryChip(category: o.category)
                    if linked?.includesSampleData == true { DemoBadge() }
                }
                Spacer(minLength: 8)
                Menu {
                    if let linked {
                        Button("Open result", systemImage: "doc.text") { store.openResult(linked.id) }
                    }
                    Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Palette.creamMuted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Options for this observation")
            }
            Text(o.experimentTitle)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Palette.creamMuted)
            Text(o.text)
                .font(.body)
                .foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
            Text("Saved \(o.savedAt.formatted(date: .abbreviated, time: .omitted))")
                .font(.caption)
                .foregroundStyle(Palette.creamMuted)
            VStack(alignment: .leading, spacing: 4) {
                TraceLine("Before: " + Insights.trace(nights: o.baselineNights, from: o.baselineFrom,
                                                      to: o.baselineTo, sources: [:]))
                TraceLine("During: " + Insights.trace(nights: o.experimentNights, from: o.experimentFrom,
                                                      to: o.experimentTo, sources: o.sources))
            }
        }
        .padding(.vertical, 6)
        .contextMenu {
            Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
        }
        .accessibilityAction(named: "Delete", onDelete)
    }
}

// MARK: - Guidance

private struct GuidanceCard: View {
    let reason: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("A gentle note")
                .font(.serif(.title3))
                .foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
            Text(reason)
                .font(.subheadline)
                .foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
            Text("If sleep problems last for weeks or affect your days, consider talking to a doctor or sleep specialist. Tonight can't diagnose or treat sleep conditions.")
                .font(.subheadline)
                .foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}
