import SwiftUI

/// Preview only. No prices, no purchase, no StoreKit.
struct SubscriptionPreviewView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScreenScroll {
                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow("Premium preview")
                    Text("Keep testing what helps").font(.serif(.largeTitle)).foregroundStyle(Palette.cream)
                        .accessibilityAddTraits(.isHeader)
                    Text("Your first complete experiment is free. Premium will let you run more of them, one at a time.")
                        .font(.body).foregroundStyle(Palette.creamMuted)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Label("Always free: every night you record", systemImage: "checkmark.circle")
                    Label("Always free: every past result", systemImage: "checkmark.circle")
                    Label("Premium: additional experiments", systemImage: "moon.stars")
                }
                .font(.subheadline).foregroundStyle(Palette.cream)
                .card()

                ForEach(store.plans) { plan in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(plan.name).font(.serif(.title3)).foregroundStyle(Palette.cream)
                        Text("Price not available").font(.headline).foregroundStyle(Palette.creamMuted)
                        Text(plan.note).font(.footnote).foregroundStyle(Palette.creamMuted)
                    }
                    .card()
                    .accessibilityElement(children: .combine)
                }

                Button("Not available in this prototype") {}
                    .buttonStyle(PrimaryButtonStyle()).disabled(true)
                Text("No purchase can be made in this build. Plans and prices will come from the App Store once purchases are connected.")
                    .font(.footnote).foregroundStyle(Palette.creamMuted)
                Button("Maybe later") { dismiss() }.buttonStyle(SecondaryButtonStyle())
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}
