import SwiftUI

struct ExperimentResultView: View {
    @Environment(AppStore.self) private var store
    let experimentID: UUID

    var body: some View {
        ScreenScroll {
            if let e = store.experiment(id: experimentID) {
                content(e, store.result(for: e))
            } else {
                Text("This experiment no longer exists.").foregroundStyle(Palette.creamMuted)
            }
        }
        .navigationTitle("Result")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    @ViewBuilder private func content(_ e: Experiment, _ r: ExperimentResult) -> some View {
        let running = e.status.isRunning
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                IconTile(systemName: outcomeSymbol(r.outcome),
                         tint: r.outcome == .insufficient || r.outcome == .disagreement ? Palette.caution : Palette.sage)
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow(running ? "Result preview" : (e.status == .stopped ? "Stopped early" : "Result"))
                    Text(e.planTitle).font(.subheadline).foregroundStyle(Palette.creamMuted)
                }
                Spacer(minLength: 0)
            }
            if e.includesSampleData { SampleBadge() }
            Text(headline(r)).font(.serif(.title, weight: .semibold)).foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if r.outcome != .insufficient {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { summaryTiles(e, r) }.fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 10) { summaryTiles(e, r) }
                }
            }
            Text(detail(r, e)).font(.body).foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
            if r.outcome == .disagreement {
                Text("Recorded sleep and morning feelings don't agree here. With so few nights, either can be noise, so neither is the “right” answer.")
                    .font(.subheadline).foregroundStyle(Palette.caution)
            }
        }
        .heroCard()

        sleepCard(e, r)
        restedCard(e, r)
        adherenceCard(r)

        VStack(alignment: .leading, spacing: 8) {
            Label("Other changes could also explain the difference.", systemImage: "info.circle")
                .font(.headline).foregroundStyle(Palette.cream)
            Text("This compares your own averages. It can't show that the experiment caused any change. Not a medical device. All numbers are estimates.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
        }
        .card()

        if running {
            VStack(spacing: 10) {
                Button("Save result and finish") {
                    store.finish(e.id)
                }
                .buttonStyle(PrimaryButtonStyle())
                Text("Saving freezes this result. Nights you edit afterwards won't change it.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
            }
        } else {
            VStack(spacing: 10) {
                if store.needsPremiumToStart {
                    Text("Your free experiment is complete. Another needs Premium. This result and all your nights stay available.")
                        .font(.footnote).foregroundStyle(Palette.creamMuted)
                    Button("See Premium preview") { store.showSubscriptionPreview = true }
                        .buttonStyle(SecondaryButtonStyle())
                }
                Button("Back to experiments") { store.experimentsPath = [] }.buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    // MARK: Copy

    private func headline(_ r: ExperimentResult) -> String {
        switch r.outcome {
        case .insufficient: "Not enough nights to tell"
        case .longer: "Recorded sleep was longer on experiment nights"
        case .shorter: "Recorded sleep was shorter on experiment nights"
        case .similar: "Recorded sleep was about the same"
        case .disagreement: "Sleep time and morning feelings point different ways"
        }
    }

    private func outcomeSymbol(_ o: Outcome) -> String {
        switch o {
        case .insufficient: "questionmark.circle"
        case .longer: "arrow.up.right"
        case .shorter: "arrow.down.right"
        case .similar: "equal"
        case .disagreement: "arrow.left.arrow.right"
        }
    }

    @ViewBuilder private func summaryTiles(_ e: Experiment, _ r: ExperimentResult) -> some View {
        if let d = r.durationDiffMinutes {
            summaryTile(value: "\(d >= 0 ? "+" : "−")\(Fmt.magnitude(d))", caption: "average recorded sleep",
                        spoken: "\(d >= 0 ? "Plus" : "Minus") \(Fmt.spokenDuration(abs(d))) average recorded sleep")
        }
        if let p = r.restedShareDiffPoints {
            summaryTile(value: "\(p >= 0 ? "+" : "−")\(abs(p)) \(abs(p) == 1 ? "pt" : "pts")", caption: "rested mornings",
                        spoken: "\(p >= 0 ? "Plus" : "Minus") \(Fmt.plural(abs(p), "percentage point")) rested mornings")
        } else {
            summaryTile(value: "–", caption: "too few check-ins", spoken: "Too few check-ins to compare feelings")
        }
    }

    private func summaryTile(value: String, caption: String, spoken: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(Palette.cream)
            Text(caption).font(.caption).foregroundStyle(Palette.creamMuted)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.midnight.opacity(0.45)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func detail(_ r: ExperimentResult, _ e: Experiment) -> String {
        if r.outcome == .insufficient {
            var parts: [String] = []
            if r.validNights < e.rules.minValidNights {
                parts.append("\(Fmt.plural(r.validNights, "valid experiment night")) (need at least \(e.rules.minValidNights))")
            }
            if r.baselineNights < e.rules.minBaselineNights {
                parts.append("\(Fmt.plural(r.baselineNights, "baseline night")) (need at least \(e.rules.minBaselineNights))")
            }
            return "You have " + parts.joined(separator: " and ") + ". The numbers below are shown for reference only. No comparison is made."
        }
        var s = ""
        if let d = r.durationDiffMinutes, let a = r.averageMinutes, let b = e.baseline.averageMinutes {
            switch r.durationVerdict {
            case .longer: s = "Experiment nights averaged \(Fmt.magnitude(d)) longer than your baseline (\(Fmt.duration(a)) vs \(Fmt.duration(b)))."
            case .shorter: s = "Experiment nights averaged \(Fmt.magnitude(d)) shorter than your baseline (\(Fmt.duration(a)) vs \(Fmt.duration(b)))."
            default: s = "Experiment nights were within \(e.rules.similarMinutes) minutes of your baseline (\(Fmt.duration(a)) vs \(Fmt.duration(b)))."
            }
        }
        switch r.feelingVerdict {
        case .moreRested: s += " A larger share of check-in mornings were Rested."
        case .fewerRested: s += " A smaller share of check-in mornings were Rested."
        case .similar: s += " The share of Rested mornings was similar."
        case .notEnoughCheckIns: s += " Not enough morning check-ins to compare feelings (need \(e.rules.minCheckInsPerSide) on each side)."
        }
        return s
    }

    // MARK: Cards

    private func sleepCard(_ e: Experiment, _ r: ExperimentResult) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Eyebrow("Recorded sleep")
            let scale = DurationScale.fitting(e.baseline.durations + r.durations)
            durationRow(title: "Baseline", values: e.baseline.durations, avg: e.baseline.averageMinutes, tint: Palette.slate, range: scale)
            durationRow(title: "Experiment", values: r.durations, avg: r.averageMinutes, tint: Palette.sage, range: scale)
            DurationAxis(range: scale)
            HairlineDivider()
            if let d = r.durationDiffMinutes {
                ValueRow(label: "Difference in average", value: "\(d >= 0 ? "+" : "−")\(Fmt.magnitude(d))")
            } else {
                Text("No difference is calculated without enough nights.").font(.footnote).foregroundStyle(Palette.creamMuted)
            }
            Text("Each dot is one night; the bar marks the average. Manual nights are logged bed-to-wake windows, not measured sleep.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
        }
        .card()
    }

    private func durationRow(title: String, values: [Int], avg: Int?, tint: Color, range: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.cream)
                Spacer()
                Text(avg.map(Fmt.duration) ?? "–").font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Palette.cream)
            }
            Text(Fmt.plural(values.count, "night")).font(.footnote).monospacedDigit().foregroundStyle(Palette.creamMuted)
            DurationDotStrip(values: values, range: range, tint: tint)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(avg.map { "Average \(Fmt.spokenDuration($0)) across \(Fmt.plural(values.count, "night"))" } ?? "No nights")
    }

    private func restedCard(_ e: Experiment, _ r: ExperimentResult) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Eyebrow("Rested mornings")
            restedRow(title: "Baseline", levels: e.baseline.checkIns)
            restedRow(title: "Experiment", levels: r.checkIns)
            HairlineDivider()
            if let p = r.restedShareDiffPoints {
                ValueRow(label: "Difference in rested share", value: "\(p >= 0 ? "+" : "−")\(abs(p)) points")
            }
            let missing = max(0, r.resolvedEvenings - r.checkIns.count)
            Text("Only mornings with a check-in are counted, so each side has its own total.\(missing > 0 ? " \(Fmt.plural(missing, "experiment morning")) had no check-in." : "")")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
        }
        .card()
    }

    private func restedRow(title: String, levels: [RestedLevel]) -> some View {
        let rested = levels.filter { $0 == .rested }.count
        let text = levels.isEmpty ? "No check-ins" : "\(rested) of \(levels.count) check-ins Rested"
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.cream)
                Spacer()
                Text(levels.isEmpty ? "–" : Fmt.percent(rested, of: levels.count))
                    .font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Palette.cream)
            }
            Text(text).font(.footnote).monospacedDigit().foregroundStyle(Palette.creamMuted)
            CheckInDots(levels: levels)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(text)
    }

    private func adherenceCard(_ r: ExperimentResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow("Plan adherence")
            ValueRow(label: "Followed the plan", value: "\(r.adherenceYes)")
            ValueRow(label: "Didn't follow the plan", value: "\(r.adherenceNo)")
            ValueRow(label: "No answer", value: "\(r.adherenceUnanswered)")
            Text("Recorded separately. Every valid night is included above, whatever you answered.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
        }
        .card()
    }
}
