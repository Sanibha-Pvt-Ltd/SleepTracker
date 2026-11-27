import SwiftUI

// MARK: - 4 Baseline

/// Shows the baseline that would be frozen if an experiment started today, or explains honestly
/// that a baseline collection period comes first. Every number comes from stored records.
struct OnboardingBaselineStep: View {
    @Environment(AppStore.self) private var store
    let onContinue: () -> Void
    @State private var showJournal = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            OnboardingTitle("Your starting point")
            if store.hasEnoughBaseline {
                OnboardingBody("Each experiment is compared with your own recent nights, not with anyone else's.")
                BaselineSummaryCard(baseline: store.baselinePreview())
            } else {
                insufficient
            }
            Button("Continue", action: onContinue)
                .buttonStyle(PrimaryButtonStyle())
                .padding(.top, 4)
        }
        .calmAnimation(store.hasEnoughBaseline)
        .sheet(isPresented: $showJournal) {
            JournalEntryForm(entry: store.journalEntry(for: store.today))
        }
    }

    @ViewBuilder private var insufficient: some View {
        let progress = store.baselineCollectionProgress
        let window = store.data.rules.baselineWindowNights
        VStack(alignment: .leading, spacing: 14) {
            Eyebrow("Not enough recent nights yet")
            Text("\(progress.have) of \(progress.need)")
                .font(.serif(.largeTitle)).monospacedDigit()
                .foregroundStyle(Palette.cream)
                .accessibilityLabel("\(progress.have) of \(progress.need) usable nights")
            Text("usable nights in the last \(window) mornings")
                .font(.subheadline).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            HairlineDivider()
            Text("A fair comparison needs at least \(Fmt.plural(progress.need, "night")) of your usual sleep first. So a short baseline collection period will start: log or sync your nights for a few days, keep your routine as it is, and your experiment begins once there are enough.")
                .font(.subheadline).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            Text(store.healthConnected
                 ? "Apple Health nights sync automatically. You can also add a night by hand."
                 : "One quick entry each morning is enough.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showJournal = true
            } label: {
                Label(store.night(wakeDay: store.today) == nil ? "Log last night" : "Review last night", systemImage: "pencil.line")
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        .card(raised: true)
    }
}

private struct BaselineSummaryCard: View {
    @Environment(AppStore.self) private var store
    let baseline: Baseline

    private var averageText: String { baseline.averageMinutes.map(Fmt.duration) ?? "—" }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack { Eyebrow("Your baseline"); Spacer(); if store.isDemo { DemoBadge() } }
                VStack(alignment: .leading, spacing: 6) { Eyebrow("Your baseline"); if store.isDemo { DemoBadge() } }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(averageText)
                    .font(.serif(.largeTitle)).monospacedDigit()
                    .foregroundStyle(Palette.cream)
                Text("average recorded sleep")
                    .font(.subheadline).foregroundStyle(Palette.creamMuted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Average recorded sleep, \(baseline.averageMinutes.map(Fmt.spokenDuration) ?? "not recorded")")

            VStack(alignment: .leading, spacing: 4) {
                DurationDotStrip(values: baseline.durations)
                DurationAxis()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Sleep durations for \(Fmt.plural(baseline.nightCount, "night")), average \(baseline.averageMinutes.map(Fmt.spokenDuration) ?? "not recorded")")

            VStack(alignment: .leading, spacing: 8) {
                ValueRow(label: "Usable nights", value: "\(baseline.nightCount)")
                ValueRow(label: "Dates", value: "\(Fmt.shortDate(baseline.fromDay)) – \(Fmt.shortDate(baseline.toDay))")
                ValueRow(label: "Morning check-ins", value: baseline.checkIns.isEmpty ? "Not recorded" : "\(baseline.checkIns.count)")
            }
            Text("Recorded sleep is time asleep when it was recorded, otherwise time in bed.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            TraceLine(Insights.trace(nights: baseline.nightCount, from: baseline.fromDay, to: baseline.toDay, sources: baseline.sources))
        }
        .heroCard()
    }
}

// MARK: - 5 Suggestion

struct OnboardingSuggestionStep: View {
    @Environment(AppStore.self) private var store
    let kind: ExperimentKind
    let onPick: (ExperimentKind) -> Void
    let onContinue: () -> Void

    var body: some View {
        let set = store.recommendations
        VStack(alignment: .leading, spacing: 18) {
            OnboardingTitle("One small change to try")
            if set.ranked.isEmpty {
                OnboardingBody("There's nothing new to suggest right now. You can browse every experiment from the Experiments tab later.")
            } else {
                selectedCard(set)
                others(set)
            }
            Button("Continue with \(kind.title.lowercased())", action: onContinue)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(set.ranked.isEmpty)
        }
        .calmAnimation(kind)
    }

    private func selectedCard(_ set: RecommendationSet) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                IconTile(systemName: kind.symbol)
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow(set.top?.kind == kind ? "Suggested for you" : "Your choice")
                    Text(kind.title).font(.serif(.title2)).foregroundStyle(Palette.cream)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(kind.exploringQuestion)
                .font(.serif(.title3)).foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
            Text(kind.whyObserve)
                .font(.subheadline).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            HairlineDivider()
            ReasonList(reasons: set.reasons(for: kind))
            if let note = set.note {
                Label(note, systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .heroCard()
    }

    @ViewBuilder private func others(_ set: RecommendationSet) -> some View {
        let rest = set.ranked.filter { $0.kind != kind }
        if !rest.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Or try something else")
                    .font(.serif(.title3)).foregroundStyle(Palette.cream)
                    .padding(.bottom, 8)
                    .accessibilityAddTraits(.isHeader)
                HairlineDivider()

                ForEach(rest) { rec in
                    Button { onPick(rec.kind) } label: { OtherRow(rec: rec) }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows this experiment instead")
                    HairlineDivider()
                }
            }
        }
    }
}

private struct OtherRow: View {
    let rec: Recommendation
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(rec.kind.title).font(.body).foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
                if let reason = rec.reasons.first {
                    Text(reason).font(.footnote).foregroundStyle(Palette.creamMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.footnote).foregroundStyle(Palette.creamFaint)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 6 Customise & preview

struct OnboardingPlanStep: View {
    @Environment(AppStore.self) private var store
    let kind: ExperimentKind
    @Binding var target: Int
    let onDone: () -> Void
    @State private var startError: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            OnboardingTitle("Make it yours")
            OnboardingBody(kind.summary)

            VStack(alignment: .leading, spacing: 14) {
                TargetPicker(kind: kind, target: $target)
                Text(kind.planTitle(target))
                    .font(.serif(.title3)).foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .card(raised: true)

            VStack(alignment: .leading, spacing: 10) {
                Eyebrow("What can be compared")
                ForEach(kind.comparableOutcomes, id: \.self) { OnboardingBullet(text: $0) }
                Eyebrow("Limitations").padding(.top, 6)
                Text(kind.limitations)
                    .font(.subheadline).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HairlineDivider()

            VStack(alignment: .leading, spacing: 12) {
                Eyebrow(store.hasEnoughBaseline ? "Your seven nights" : "Your seven nights, after the baseline")
                PlanPreview(kind: kind, target: target, startDay: store.hasEnoughBaseline ? store.today : nil)
                if !store.hasEnoughBaseline {
                    Text("Dates move to the evening your baseline is ready.")
                        .font(.footnote).foregroundStyle(Palette.creamMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HairlineDivider()

            actions
        }
        .calmAnimation(target)
    }

    @ViewBuilder private var actions: some View {
        let reasons = store.recommendations.reasons(for: kind)
        if let running = store.activeExperiment {
            Label("\(running.planTitle) is already running. It carries on as it is.", systemImage: "info.circle")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Continue", action: onDone).buttonStyle(PrimaryButtonStyle())
        } else if store.needsPremiumToStart {
            Label("Your free experiment has been used. Premium unlocks more guided experiments.", systemImage: "info.circle")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            Button("See plans") { store.presentPaywall() }.buttonStyle(PrimaryButtonStyle())
            Button("Continue without starting", action: onDone)
                .buttonStyle(LinkButtonStyle())
                .frame(maxWidth: .infinity)
        } else if store.hasEnoughBaseline {
            if let startError {
                Label(startError, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Palette.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Start tonight") {
                if store.startExperiment(kind: kind, target: target, reasons: reasons) != nil {
                    onDone()
                } else {
                    startError = "This experiment couldn't be started. Check the Experiments tab for one that's already running."
                }
            }
            .buttonStyle(PrimaryButtonStyle())
        } else {
            Button("Start baseline collection") {
                store.startBaselineCollection(kind: kind, target: target, reasons: reasons)
                onDone()
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }
}

// MARK: - 7 Free & Premium

struct OnboardingPremiumStep: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            OnboardingTitle("You're set for tonight")
            startedSummary

            VStack(alignment: .leading, spacing: 16) {
                Text(store.isPremium ? "Premium is active." : "Your first complete experiment is free.")
                    .font(.serif(.title2)).foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                PlanColumn(title: "Free", items: ["Sleep history", "Manual logging", "Baseline observations"])
                PlanColumn(title: "Premium", items: ["Guided experiments beyond the first", "Result comparisons", "Ongoing personalised plans"])
                if !store.isPremium {
                    Button("See plans") { store.presentPaywall() }
                        .buttonStyle(SecondaryButtonStyle())
                    Text("No need to decide now. You can see plans any time from your profile.")
                        .font(.footnote).foregroundStyle(Palette.creamMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HairlineDivider()

            Button("Continue to Tonight") { store.completeOnboarding() }
                .buttonStyle(PrimaryButtonStyle())
        }
    }

    @ViewBuilder private var startedSummary: some View {
        if let e = store.activeExperiment {
            VStack(alignment: .leading, spacing: 4) {
                Text(e.planTitle).font(.serif(.title3)).foregroundStyle(Palette.cream)
                Text("Tonight: \(e.kind.tonightAction(e.target))").font(.subheadline).foregroundStyle(Palette.creamMuted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            HairlineDivider()
        } else if let c = store.data.baselineCollection {
            let progress = store.baselineCollectionProgress
            VStack(alignment: .leading, spacing: 4) {
                Text("Baseline collection started").font(.serif(.title3)).foregroundStyle(Palette.cream)
                Text("\(c.plannedKind.planTitle(c.plannedTarget)) begins once there are \(Fmt.plural(progress.need, "usable night")) (\(progress.have) so far).")
                    .font(.subheadline).foregroundStyle(Palette.creamMuted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            HairlineDivider()
        }
    }
}

private struct PlanColumn: View {
    let title: String
    let items: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(title)
            ForEach(items, id: \.self) { OnboardingBullet(text: $0) }
        }
        .accessibilityElement(children: .combine)
    }
}
