import SwiftUI

/// Finished and stopped experiments, newest first. Each opens its saved result.
struct PastExperimentsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let past = store.pastExperiments
        ScreenScroll {
            VStack(alignment: .leading, spacing: 10) {
                Text("Past experiments")
                    .font(.display).foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text("Every result stays here with its dates and sources, whatever you decided.")
                    .font(.body).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 8)

            if past.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Nothing here yet")
                        .font(.serif(.title3)).foregroundStyle(Palette.cream)
                        .accessibilityAddTraits(.isHeader)
                    Text("Finished and stopped experiments appear here, and stay available.")
                        .experimentBody()
                    Button("Browse the library") { store.experimentsPath = [] }
                        .buttonStyle(SecondaryButtonStyle())
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HairlineDivider()
                    ForEach(past) { e in
                        NavigationLink(value: ExperimentRoute.result(e.id)) {
                            PastExperimentRow(experiment: e)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens the result")
                        HairlineDivider()
                    }
                }
            }
        }
        .navigationTitle("Past experiments")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

private struct PastExperimentRow: View {
    @Environment(AppStore.self) private var store
    let experiment: Experiment

    var body: some View {
        let e = experiment
        let r = store.result(for: e)
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text(e.planTitle).font(.serif(.title3)).foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Evenings \(ExperimentCopy.range(r.fromDay, r.toDay)) · \(Fmt.plural(r.validNights, "usable night"))")
                    .font(.footnote).monospacedDigit().foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Text(ResultEngine.headline(r))
                    .font(.subheadline).foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
                FlowLayout(spacing: 8, lineSpacing: 6) {
                    Label(r.category.title, systemImage: r.category.symbol)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(r.category == .promising ? Palette.sage : Palette.creamMuted)
                    Text(e.kind.title).font(.caption).foregroundStyle(Palette.creamMuted)
                    if e.status == .stopped {
                        Text("Stopped early").font(.caption).foregroundStyle(Palette.caution)
                    }
                    if let d = e.decision {
                        Text(d.label).font(.caption).foregroundStyle(Palette.creamMuted)
                    }
                    if e.includesSampleData { DemoBadge() }
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Palette.creamFaint)
                .padding(.top, 8).accessibilityHidden(true)
        }
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
