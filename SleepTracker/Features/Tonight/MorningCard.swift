import SwiftUI

/// Secondary card: this morning's check-in and a short summary of last night.
struct MorningCard: View {
    @Environment(AppStore.self) private var store
    let open: (TonightSheet) -> Void
    @State private var changing = false

    var body: some View {
        let day = store.today
        let answer = store.checkIn(on: day)
        VStack(alignment: .leading, spacing: 16) {
            HairlineDivider()
            Eyebrow("This morning")
            if let answer, !changing {
                answered(answer)
            } else if store.hasSkippedCheckIn(on: day) && !changing {
                skipped
            } else if isEvening && !changing {
                eveningRow
            } else {
                prompt(day: day, current: answer)
            }
            HairlineDivider()
            LastNightSummary(open: open)
        }
        .calmAnimation(answer)
        .calmAnimation(changing)
        .sensoryFeedback(.selection, trigger: answer)
    }

    /// After 5 PM the morning question is out of the way: one quiet row instead of three big buttons.
    private var isEvening: Bool { Calendar.current.component(.hour, from: store.now) >= 17 }

    private var eveningRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                Text("This morning's check-in isn't answered.").font(.subheadline).foregroundStyle(Palette.creamMuted)
                Spacer(minLength: 8)
                answerNow
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("This morning's check-in isn't answered.").font(.subheadline).foregroundStyle(Palette.creamMuted)
                answerNow
            }
        }
    }

    private func prompt(day: Day, current: RestedLevel?) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How rested do you feel?")
                .font(.headline).foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { options(day: day, current: current) }
                VStack(spacing: 10) { options(day: day, current: current) }
            }
            HStack(spacing: 16) {
                Button("Skip for now") {
                    store.skipCheckIn(on: day)
                    changing = false
                }
                .buttonStyle(LinkButtonStyle())
                if changing {
                    Button("Cancel") { changing = false }
                        .buttonStyle(LinkButtonStyle())
                }
            }
        }
    }

    @ViewBuilder private func options(day: Day, current: RestedLevel?) -> some View {
        ForEach(RestedLevel.allCases) { level in
            Button {
                store.setCheckIn(level, on: day)
                changing = false
            } label: {
                VStack(spacing: 6) {
                    Image(systemName: level.symbol).font(.title3).symbolRenderingMode(.hierarchical)
                        .accessibilityHidden(true)
                    Text(level.label).fixedSize()
                }
            }
            .buttonStyle(ChoiceStyle(selected: current == level))
            .accessibilityAddTraits(current == level ? .isSelected : [])
        }
    }

    private func answered(_ level: RestedLevel) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                feeling(level)
                Spacer(minLength: 8)
                changeButton
            }
            VStack(alignment: .leading, spacing: 4) {
                feeling(level)
                changeButton
            }
        }
    }

    private func feeling(_ level: RestedLevel) -> some View {
        HStack(spacing: 12) {
            IconTile(systemName: level.symbol, tint: Palette.cream)
            VStack(alignment: .leading, spacing: 2) {
                Text("You feel").font(.footnote).foregroundStyle(Palette.creamMuted)
                Text(level.label).font(.serif(.title3)).foregroundStyle(Palette.cream)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var changeButton: some View {
        Button("Change") { changing = true }
            .buttonStyle(LinkButtonStyle())
            .accessibilityLabel("Change how rested you feel")
    }

    private var skipped: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                skippedLabel
                Spacer(minLength: 8)
                answerNow
            }
            VStack(alignment: .leading, spacing: 4) {
                skippedLabel
                answerNow
            }
        }
    }

    private var skippedLabel: some View {
        Label("Skipped for today. That's fine.", systemImage: "forward.end")
            .font(.subheadline).foregroundStyle(Palette.creamMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var answerNow: some View {
        Button("Answer now") { changing = true }.buttonStyle(LinkButtonStyle())
    }
}

// MARK: - Last night

private struct LastNightSummary: View {
    @Environment(AppStore.self) private var store
    let open: (TonightSheet) -> Void
    @State private var expanded = false

    var body: some View {
        let day = store.today
        VStack(alignment: .leading, spacing: 12) {
            Text("Last night")
                .font(.footnote.weight(.semibold)).foregroundStyle(Palette.sage)
                .accessibilityAddTraits(.isHeader)
            if let n = store.night(wakeDay: day) {
                recorded(n, day: day)
            } else {
                Text("No record for last night yet.")
                    .font(.subheadline).foregroundStyle(Palette.cream)
                Text(store.healthConnected
                     ? "It may still arrive from Apple Health, or you can add it yourself."
                     : "Add it if you like, so it counts in your comparisons.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Log last night") { open(.journal(day)) }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    @ViewBuilder private func recorded(_ n: Night, day: Day) -> some View {
        let avg = store.recentAverage(before: day)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                duration(n)
                window(n)
            }
            VStack(alignment: .leading, spacing: 2) {
                duration(n)
                window(n)
            }
        }
        RecordChip(n)
        Button {
            expanded.toggle()
        } label: {
            Label(expanded ? "Hide details" : "Details and comparison", systemImage: expanded ? "chevron.up" : "chevron.down")
        }
        .buttonStyle(LinkButtonStyle())
        .calmAnimation(expanded)
        if expanded { details(n, avg: avg, day: day) }
    }

    @ViewBuilder private func details(_ n: Night, avg: TracedAverage?, day: Day) -> some View {
        Text(n.durationMeaning)
            .font(.footnote).foregroundStyle(Palette.creamMuted)
            .fixedSize(horizontal: false, vertical: true)

        if let avg {
            ComparisonBar(value: n.durationMinutes, reference: avg.minutes)
            Text(comparison(n, avg: avg))
                .font(.subheadline).foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
            TraceLine(avg.trace)
        } else {
            Text("Log a few more nights to compare.")
                .font(.footnote).foregroundStyle(Palette.creamMuted)
        }

        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { actions(n, day: day) }
            VStack(spacing: 10) { actions(n, day: day) }
        }
    }

    private func duration(_ n: Night) -> some View {
        Text(Fmt.duration(n.durationMinutes))
            .font(.serif(.title3)).monospacedDigit().foregroundStyle(Palette.cream)
            .accessibilityLabel(Fmt.spokenDuration(n.durationMinutes))
    }

    private func window(_ n: Night) -> some View {
        Text("\(Fmt.time(n.bedtime)) – \(Fmt.time(n.wakeTime))")
            .font(.subheadline).monospacedDigit().foregroundStyle(Palette.creamMuted)
            .accessibilityLabel("In bed from \(Fmt.time(n.bedtime)) to \(Fmt.time(n.wakeTime))")
    }

    @ViewBuilder private func actions(_ n: Night, day: Day) -> some View {
        Button("Open in Journal") { open(.night(n.id)) }
            .buttonStyle(SecondaryButtonStyle())
        Button("Correct last night") { open(.journal(day)) }
            .buttonStyle(SecondaryButtonStyle())
    }

    private func comparison(_ n: Night, avg: TracedAverage) -> String {
        let diff = n.durationMinutes - avg.minutes
        let base = "your recent average of \(Fmt.duration(avg.minutes))"
        if abs(diff) <= 15 { return "About the same as \(base)." }
        return "\(Fmt.magnitude(diff)) \(diff > 0 ? "longer" : "shorter") than \(base)."
    }
}
