import SwiftUI

/// Compact bottom navigation: four destinations, consistent outline icons, short labels.
/// The active destination is shown by ivory text, a sage filled icon and a thin top indicator. No pill, no glass.
struct AppTabBar: View {
    @Binding var selection: AppTab

    private struct Item { let tab: AppTab; let title: String; let symbol: String; let id: String }
    private let items = [
        Item(tab: .tonight, title: "Tonight", symbol: "moon", id: "tab-tonight"),
        Item(tab: .experiments, title: "Experiments", symbol: "flask", id: "tab-experiments"),
        Item(tab: .journal, title: "Journal", symbol: "book.closed", id: "tab-journal"),
        Item(tab: .insights, title: "Insights", symbol: "chart.xyaxis.line", id: "tab-insights"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.id) { item in
                let active = selection == item.tab
                Button { selection = item.tab } label: {
                    VStack(spacing: 4) {
                        Image(systemName: active && item.tab != .insights ? item.symbol + ".fill" : item.symbol)
                            .font(.system(size: 20, weight: .regular))
                            .frame(height: 24)
                        Text(item.title).font(.caption2.weight(active ? .semibold : .regular))
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(active ? Palette.cream : Palette.creamFaint)
                    .overlay(alignment: .top) {
                        Rectangle().fill(active ? Palette.sage : .clear).frame(width: 24, height: 2)
                            .offset(y: -10)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(item.id)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(active ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(.top, 10)
        .padding(.horizontal, 8)
        .background(Palette.midnight)
        .overlay(alignment: .top) { Rectangle().fill(Palette.divider).frame(height: 1) }
    }
}
