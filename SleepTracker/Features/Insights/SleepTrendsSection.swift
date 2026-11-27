import SwiftUI

/// Simple, traceable trends from recorded nights. Missing data is explained, never filled in.
struct SleepTrendsSection: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let t = store.trends
        VStack(alignment: .leading, spacing: 16) {
            InsightsSectionHeader(eyebrow: "Trends", title: "Your recent sleep",
                                  detail: "Averages use usable nights only. Days without a record stay empty.")
            last30Card(t.last30)
            HairlineDivider()
            weekCard(last: t.last7, previous: t.previous7)
            HairlineDivider()
            bedtimeCard(t.bedtimes)
            HairlineDivider()
            restedCard(t.rested14)
        }
    }

    // MARK: Cards

    private func last30Card(_ avg: TracedAverage?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Last 30 nights").font(.serif(.title3)).foregroundStyle(Palette.cream)
            TrendChart(nights: store.nights, endDay: store.today)
            Text("One dot per morning with a record. Small marks along the bottom are mornings with no record.")
                .font(.caption)
                .foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
            if let avg {
                ValueRow(label: "Average recorded sleep", value: Fmt.duration(avg.minutes))
                    .accessibilityValue(Fmt.spokenDuration(avg.minutes))
                TraceLine(avg.trace)
            } else {
                notEnough("An average needs at least 3 usable nights in the last 30 days.")
            }
        }
        .card()
    }

    private func weekCard(last: TracedAverage?, previous: TracedAverage?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Last 7 nights and the 7 before").font(.serif(.title3)).foregroundStyle(Palette.cream)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    weekColumn("Last 7 nights", last)
                    weekColumn("Previous 7 nights", previous)
                }
                VStack(alignment: .leading, spacing: 14) {
                    weekColumn("Last 7 nights", last)
                    weekColumn("Previous 7 nights", previous)
                }
            }
            if let last, let previous {
                Text(differenceLine(last.minutes - previous.minutes))
                    .font(.subheadline)
                    .foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    private func weekColumn(_ title: String, _ avg: TracedAverage?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.footnote).foregroundStyle(Palette.creamMuted)
            if let avg {
                Text(Fmt.duration(avg.minutes))
                    .font(.serif(.title2))
                    .foregroundStyle(Palette.cream)
                    .monospacedDigit()
                    .accessibilityLabel("\(title): \(Fmt.spokenDuration(avg.minutes)) average")
                TraceLine(avg.trace)
            } else {
                Text("—").font(.serif(.title2)).foregroundStyle(Palette.creamMuted)
                    .accessibilityHidden(true)
                notEnough("Not enough nights yet. Needs at least 3 usable nights.")
                    .accessibilityLabel("\(title): not enough nights yet. Needs at least 3 usable nights.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func differenceLine(_ diff: Int) -> String {
        if diff == 0 { return "The two averages are the same." }
        return "The last 7 nights averaged \(Fmt.magnitude(diff)) \(diff > 0 ? "more" : "less") recorded sleep than the 7 before."
    }

    private func bedtimeCard(_ b: BedtimeRange?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bedtimes").font(.serif(.title3)).foregroundStyle(Palette.cream)
            if let b {
                ValueRow(label: "Typical bedtime", value: Fmt.clock(b.typical))
                ValueRow(label: "Middle half of nights", value: "\(Fmt.clock(b.earlyQuartile)) – \(Fmt.clock(b.lateQuartile))")
                Text("Half of your recorded bedtimes fell inside this range.")
                    .font(.caption)
                    .foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
                TraceLine(Insights.trace(nights: b.nights, from: b.from, to: b.to, sources: sources(from: b.from, to: b.to)))
            } else {
                notEnough("A typical bedtime needs at least 5 usable nights in the last 30 days.")
            }
        }
        .padding(.vertical, 4)
    }

    private func restedCard(_ r: RestedShare?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rested mornings").font(.serif(.title3)).foregroundStyle(Palette.cream)
            if let r {
                Text("\(r.rested) of \(Fmt.plural(r.total, "morning check-in")) rested")
                    .font(.serif(.title3))
                    .foregroundStyle(Palette.cream)
                    .fixedSize(horizontal: false, vertical: true)
                TraceLine("\(Fmt.plural(r.total, "check-in")) · \(Fmt.shortDate(r.from)) – \(Fmt.shortDate(r.to)) · Morning check-ins")
            } else {
                notEnough("No morning check-ins in the last 14 days. Mornings you skip simply aren't counted.")
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: Helpers

    private func notEnough(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Palette.creamMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Record labels of the usable nights in a range, so the bedtime summary is traceable to its sources.
    private func sources(from: Day, to: Day) -> [String: Int] {
        ResultEngine.sourceCounts(store.data.nights.filter { $0.wakeDay >= from && $0.wakeDay <= to && store.isUsable($0) })
    }
}
