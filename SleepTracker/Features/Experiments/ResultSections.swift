import SwiftUI

// Sections for `ExperimentResultView`. Everything shown comes from the frozen baseline,
// the result (frozen or live), and stored records. Missing data stays missing.

// MARK: - Comparison

/// Baseline versus experiment: two aligned rows, one shared-axis dot comparison, and the difference.
struct ResultComparisonSection: View {
    let experiment: Experiment
    let result: ExperimentResult
    let inProgress: Bool

    var body: some View {
        let b = experiment.baseline
        let r = result
        let rules = experiment.rules
        let scale = DurationScale.fitting(b.durations + r.durations)
        ExperimentSection(title: "Average recorded sleep") {
            VStack(alignment: .leading, spacing: 18) {
                period(
                    title: "Baseline",
                    dates: "Mornings \(ExperimentCopy.range(b.fromDay, b.toDay))",
                    spokenDates: "Mornings \(ExperimentCopy.spokenRange(b.fromDay, b.toDay))",
                    usable: "\(Fmt.plural(b.nightCount, "usable night")) of \(rules.baselineWindowNights) mornings",
                    average: b.averageMinutes,
                    sources: b.sources)
                HairlineDivider()
                if r.resolvedEvenings == 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Experiment").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.cream)
                        Text("No completed evenings yet. The first night is recorded the morning after you start.")
                            .experimentBody()
                    }
                } else {
                    period(
                        title: inProgress ? "Experiment (so far)" : "Experiment",
                        dates: "Evenings \(ExperimentCopy.range(r.fromDay, r.toDay))",
                        spokenDates: "Evenings \(ExperimentCopy.spokenRange(r.fromDay, r.toDay))",
                        usable: "\(Fmt.plural(r.validNights, "usable night")) · \(r.loggedNights ?? r.validNights) logged · \(Fmt.plural(r.resolvedEvenings, "evening")) elapsed",
                        average: r.averageMinutes,
                        sources: r.sources)
                }
            }

            if b.durations.isEmpty && r.durations.isEmpty {
                Text("No usable nights to chart yet.").experimentBody()
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    dotRow("Baseline", values: b.durations, tint: Palette.slate, range: scale)
                    dotRow("Experiment", values: r.durations, tint: Palette.sage, range: scale)
                    DurationAxis(range: scale)
                }
                .padding(.top, 4)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Comparison chart of recorded sleep")
                .accessibilityValue("\(describe("Baseline", b.durations, b.averageMinutes)). \(describe("Experiment", r.durations, r.averageMinutes)).")
                Text("Each dot is one usable night on the same scale; the line marks the average. Missing nights aren't drawn.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ValueRow(label: "Difference in average", value: r.durationDiffMinutes.map(ExperimentCopy.difference) ?? "—")
                .font(.body)
            if r.durationDiffMinutes == nil {
                Text("Not calculated. A comparison needs at least \(rules.minValidNights) usable experiment nights and \(rules.minBaselineNights) baseline nights.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func sourcesLine(_ sources: [String: Int]) -> String? {
        let src = sources.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        return src.isEmpty ? nil : "Sources: \(src)"
    }

    private func period(title: String, dates: String, spokenDates: String, usable: String,
                        average: Int?, sources: [String: Int]) -> some View {
        let avg = Text(average.map(Fmt.duration) ?? "—")
            .font(.serif(.title2)).monospacedDigit().foregroundStyle(Palette.cream)
            .fixedSize()
        return VStack(alignment: .leading, spacing: 4) {
            // Same structure for every period: label and average share one line, details sit under it.
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                avg
            }
            Text(dates).font(.footnote).foregroundStyle(Palette.creamMuted)
                .accessibilityLabel(spokenDates)
            Text(usable).font(.footnote).monospacedDigit().foregroundStyle(Palette.creamMuted)
            if let line = sourcesLine(sources) {
                Text(line).font(.caption).foregroundStyle(Palette.creamFaint)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(average.map { "Average \(Fmt.spokenDuration($0))" } ?? "No average, not recorded"). \(dates). \(usable)")
    }

    private func describe(_ name: String, _ values: [Int], _ avg: Int?) -> String {
        guard let avg, !values.isEmpty else { return "\(name): no usable nights" }
        let lo = values.min() ?? avg, hi = values.max() ?? avg
        return "\(name): \(Fmt.plural(values.count, "night")), average \(Fmt.spokenDuration(avg)), from \(Fmt.spokenDuration(lo)) to \(Fmt.spokenDuration(hi))"
    }

    private func dotRow(_ title: String, values: [Int], tint: Color, range: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(tint).frame(width: 8, height: 8)
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(Palette.cream)
                Text(Fmt.plural(values.count, "night")).font(.caption).monospacedDigit().foregroundStyle(Palette.creamMuted)
            }
            if values.isEmpty {
                Text("No usable nights").font(.caption).foregroundStyle(Palette.creamMuted)
                    .frame(minHeight: 34, alignment: .leading)
            } else {
                DurationDotStrip(values: values, range: range, tint: tint)
            }
        }
    }
}

// MARK: - Restfulness

struct ResultRestfulnessSection: View {
    let experiment: Experiment
    let result: ExperimentResult

    var body: some View {
        ExperimentSection(title: "How rested you felt") {
            Text(ResultEngine.restfulnessLine(result, baseline: experiment.baseline))
                .font(.body).foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 14) {
                row("Baseline", levels: experiment.baseline.checkIns)
                row("Experiment", levels: result.checkIns)
            }
            legend
            Text("Kept separate from recorded sleep. Only mornings with a check-in are counted, so each period has its own total.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ title: String, levels: [RestedLevel]) -> some View {
        let rested = levels.filter { $0 == .rested }.count
        let summary = levels.isEmpty ? "No check-ins" : "\(rested) of \(levels.count) rested"
        return VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.cream)
                    Spacer(minLength: 12)
                    Text(summary).font(.subheadline).monospacedDigit().foregroundStyle(Palette.creamMuted)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.cream)
                    Text(summary).font(.subheadline).monospacedDigit().foregroundStyle(Palette.creamMuted)
                }
            }
            CheckInDots(levels: levels)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(levels.isEmpty ? summary : RestedLevel.allCases.map { l in
            "\(levels.filter { $0 == l }.count) \(l.label.lowercased())"
        }.joined(separator: ", "))
    }

    private var legend: some View {
        FlowLayout(spacing: 12, lineSpacing: 4) {
            ForEach(Array(RestedLevel.allCases.reversed())) { l in
                Label(l.label, systemImage: l.dotSymbol)
            }
        }
        .font(.caption).foregroundStyle(Palette.creamMuted)
        .accessibilityHidden(true)
    }
}

// MARK: - Adherence

struct ResultAdherenceSection: View {
    let result: ExperimentResult

    var body: some View {
        let r = result
        ExperimentSection(title: "Following the plan", quiet: true) {
            VStack(spacing: 8) {
                ValueRow(label: Adherence.yes.label, value: "\(r.adherenceYes)")
                ValueRow(label: Adherence.no.label, value: "\(r.adherenceNo)")
                ValueRow(label: Adherence.notSure.label, value: "\(r.adherenceNotSure)")
                ValueRow(label: "No answer", value: "\(r.adherenceUnanswered)")
            }
            Text("Across \(Fmt.plural(r.resolvedEvenings, "completed evening")). Your answers are recorded separately; every usable night counts in the comparison whatever you answered.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Missing entries

struct ResultMissingEntriesSection: View {
    @Environment(AppStore.self) private var store
    let result: ExperimentResult

    private func status(_ evening: Day) -> String {
        store.night(wakeDay: evening + 1) == nil ? "Not recorded" : "Logged, outside usable range"
    }

    var body: some View {
        let missing = result.missingEvenings
        ExperimentSection(title: "Missing nights", quiet: true) {
            if result.resolvedEvenings == 0 {
                Text("No completed evenings yet.").experimentBody()
            } else if missing.isEmpty {
                Text("None. Every completed evening has a usable night.").experimentBody()
            } else {
                Text("\(Fmt.plural(missing.count, "evening")) had no usable night the next morning (nothing logged, or a record outside \(Fmt.duration(store.data.rules.minNightMinutes))–\(Fmt.duration(store.data.rules.maxNightMinutes))). They're left out of the comparison and never filled in.")
                    .experimentBody()
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(missing, id: \.self) { day in
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Text("Evening of \(Fmt.shortDate(day))").foregroundStyle(Palette.cream)
                                Spacer(minLength: 12)
                                Text(status(day)).foregroundStyle(Palette.caution)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Evening of \(Fmt.shortDate(day))").foregroundStyle(Palette.cream)
                                Text(status(day)).foregroundStyle(Palette.caution)
                            }
                        }
                        .font(.subheadline)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Evening of \(Fmt.longDate(day)), \(status(day).lowercased())")
                    }
                }
            }
        }
    }
}

// MARK: - Target changes

struct ResultTargetChangesSection: View {
    let experiment: Experiment

    var body: some View {
        let e = experiment
        ExperimentSection(title: "Target changes", quiet: true) {
            if e.targetChanges.isEmpty {
                Text("None. The target stayed at \(e.kind.targetLabel(e.target)) throughout.").experimentBody()
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(e.targetChanges.enumerated()), id: \.offset) { _, c in
                        ValueRow(label: Fmt.shortDate(c.day),
                                 value: "\(e.kind.targetLabel(c.from)) → \(e.kind.targetLabel(c.to))")
                            .accessibilityLabel("On \(Fmt.longDate(c.day)), changed from \(e.kind.targetLabel(c.from)) to \(e.kind.targetLabel(c.to))")
                    }
                }
                Text("Nights before and after a change are compared together, so keep this in mind when reading the result.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Notes

struct ResultNotesSection: View {
    let notes: [(day: Day, text: String)]

    var body: some View {
        ExperimentSection(title: "Your notes", quiet: true) {
            if notes.isEmpty {
                Text("No journal notes were written during these nights.").experimentBody()
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(notes.enumerated()), id: \.offset) { _, n in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Morning of \(Fmt.shortDate(n.day))")
                                .font(.caption.weight(.semibold)).foregroundStyle(Palette.creamMuted)
                            Text("“\(n.text)”")
                                .font(.serif(.body)).italic().foregroundStyle(Palette.cream)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(Palette.sage.opacity(0.5)).frame(width: 2)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Text("Notes are shown as you wrote them. They aren't analysed.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
            }
        }
    }
}

// MARK: - Why you tried this

struct ResultWhyTriedSection: View {
    let reasons: [String]

    var body: some View {
        ExperimentSection(title: "Why you tried this", quiet: true) {
            if reasons.isEmpty {
                Text("No suggestion reasons were recorded when this started.").experimentBody()
            } else {
                ReasonList(reasons: reasons, title: "Captured when you started")
            }
        }
    }
}

// MARK: - Limitations

struct ResultLimitationsSection: View {
    let experiment: Experiment

    var body: some View {
        let rules = experiment.rules
        ExperimentSection(title: "Limitations") {
            Text(experiment.kind.limitations).experimentBody()
            Text("Recorded sleep is time asleep when it was recorded, otherwise time in bed. Nights shorter than \(Fmt.duration(rules.minNightMinutes)) or longer than \(Fmt.duration(rules.maxNightMinutes)) aren't usable.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            Text("Results describe your own records. They can't show that a habit caused a change, and they aren't medical advice.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Next experiment

/// After a result: the next suggested experiment and the stored records and rules behind the suggestion.
struct ResultNextSection: View {
    @Environment(AppStore.self) private var store
    let experiment: Experiment

    var body: some View {
        let set = store.recommendations
        if let top = set.top {
            let usable = store.usableNights(endingAt: store.today, days: 14).count
            ExperimentSection(title: "If you try something else next", quiet: true) {
                HStack(alignment: .top, spacing: 12) {
                    IconTile(systemName: top.kind.symbol)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(top.kind.title).font(.serif(.title3)).foregroundStyle(Palette.cream)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(top.kind.exploringQuestion).font(.subheadline).foregroundStyle(Palette.creamMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                ReasonList(reasons: top.reasons, title: "Why this fits")
                Text("Based on your stated goal, \(Fmt.plural(usable, "usable night")) in the last 14 days, and \(Fmt.plural(store.data.experiments.filter { !$0.status.isRunning || $0.id == experiment.id }.count, "experiment")) so far, including this one.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted).fixedSize(horizontal: false, vertical: true)
                if let note = set.note {
                    Text(note).font(.footnote).foregroundStyle(Palette.caution).fixedSize(horizontal: false, vertical: true)
                }
                if store.activeExperiment != nil && store.activeExperiment?.id != experiment.id {
                    Text("Another experiment is running. You can plan the next one when it finishes.")
                        .font(.footnote).foregroundStyle(Palette.creamMuted)
                        .fixedSize(horizontal: false, vertical: true)
                } else if store.needsPremiumToStart {
                    Text("Your first complete experiment was free. Starting another needs Premium. Your nights and results stay available.")
                        .font(.footnote).foregroundStyle(Palette.creamMuted).fixedSize(horizontal: false, vertical: true)
                    Button("See plans") { store.presentPaywall() }.buttonStyle(LinkButtonStyle())
                } else if experiment.status.isRunning {
                    Text("Choose “Choose another experiment” below to stop here and plan this one.")
                        .font(.footnote).foregroundStyle(Palette.creamMuted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Button("Plan \(top.kind.title.lowercased())") { store.openLibrary(top.kind) }
                        .buttonStyle(LinkButtonStyle())
                }
            }
        }
    }
}
