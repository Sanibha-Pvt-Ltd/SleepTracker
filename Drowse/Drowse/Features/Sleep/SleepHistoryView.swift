import SwiftUI

/// One night in a list: wake-up day, duration, score.
struct SleepNightRow: View {
    let night: SleepNight

    var body: some View {
        HStack(spacing: 14) {
            SleepScoreRing(score: night.displayScore, size: 46, lineWidth: 5)
                .overlay { if night.displayScore == nil { Image(systemName: "moon.zzz").foregroundStyle(Palette.textFaint) } }
            VStack(alignment: .leading, spacing: 3) {
                Text(night.end.formatted(.dateTime.weekday(.wide).month().day())).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.text)
                Text(night.durationSummary + (night.summary.snoreMinutes > 0 ? " · snoring \(SleepFormat.percent(night.summary.snoreFraction))" : ""))
                    .font(.caption).foregroundStyle(Palette.textMuted)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.textFaint)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct SleepHistoryView: View {
    private let store = SleepStore.shared

    var body: some View {
        Group {
            if store.nights.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "moon.zzz").font(.system(size: 40)).foregroundStyle(Palette.textFaint)
                    Text("No nights yet").font(.headline).foregroundStyle(Palette.text)
                    Text("Start sleep tracking tonight and your reports will show up here.").font(.subheadline).foregroundStyle(Palette.textMuted).multilineTextAlignment(.center)
                }
                .padding(Metrics.margin)
            } else {
                List {
                    Section {
                        SleepWeekChart(nights: store.recentNights(days: 7)).listRowBackground(Palette.card)
                    } header: { Text("Last 7 days").foregroundStyle(Palette.textMuted) }
                    Section {
                        ForEach(store.nights) { night in
                            NavigationLink(value: SleepRoute.report(night.id)) { SleepNightRow(night: night) }
                                .listRowBackground(Palette.card)
                        }
                        .onDelete { offsets in
                            let ids = offsets.map { store.nights[$0].id }
                            ids.forEach { store.delete($0) }
                        }
                    } header: { Text("All nights").foregroundStyle(Palette.textMuted) }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .nightScreen()
    }
}
