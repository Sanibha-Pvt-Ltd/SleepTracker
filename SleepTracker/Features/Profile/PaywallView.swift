import SwiftUI

/// Premium offer. Prices and products come from StoreKit; nothing here is hard-coded or simulated.
/// Success is only shown once the store reports an active entitlement.
struct PaywallView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: String?
    @State private var showManage = false

    var body: some View {
        NavigationStack {
            ScreenScroll {
                header
                PlanComparison()
                if let e = store.entitlement {
                    activeCard(e)
                } else {
                    offersSection
                }
                messages
                Button {
                    Task { await store.restorePurchases() }
                } label: {
                    HStack(spacing: 8) {
                        if store.isRestoring { ProgressView().tint(Palette.sage) }
                        Text(store.isRestoring ? "Restoring…" : "Restore purchases")
                    }
                }
                .buttonStyle(LinkButtonStyle())
                .disabled(store.isRestoring || store.purchasingID != nil)
                .frame(maxWidth: .infinity)
                footer
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(store.isPremium ? "Done" : "Not now", action: close)
                }
            }
        }
        .tonightManageSubscriptionsSheet(isPresented: $showManage)
        .onAppear { store.paywallShown() }
        .task { await store.loadOffers() }
    }

    private func close() {
        store.showPaywall = false
        dismiss()
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow("Tonight Premium")
            Text(store.isPremium ? "Premium is active" : "Keep testing what helps")
                .font(.serif(.title))
                .foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            Text("Your first complete experiment is free. Premium lets you keep going: one small change at a time, each compared with your own records.")
                .font(.subheadline)
                .foregroundStyle(Palette.creamMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 8)
    }

    // MARK: Already premium

    private func activeCard(_ e: Entitlement) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(e.planName, systemImage: "checkmark.seal")
                .font(.headline)
                .foregroundStyle(Palette.sage)
            if let expiry = e.expiryText {
                Text(expiry).font(.subheadline).foregroundStyle(Palette.creamMuted)
            }
            if e.isTestEnvironment {
                Label("Test environment", systemImage: "hammer")
                    .font(.footnote).foregroundStyle(Palette.caution)
            }
            Text("Guided experiments beyond the first, result comparisons and ongoing plans are unlocked.")
                .font(.subheadline).foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
            if e.isSubscription {
                Button("Manage subscription") { showManage = true }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .heroCard()
    }

    // MARK: Offers

    @ViewBuilder private var offersSection: some View {
        switch store.offers {
        case .idle, .loading:
            HStack(spacing: 12) {
                ProgressView().tint(Palette.sage)
                Text("Loading plans…").font(.subheadline).foregroundStyle(Palette.creamMuted)
            }
            .frame(maxWidth: .infinity, minHeight: 120)
            .card()
            .accessibilityElement(children: .combine)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 12) {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(Palette.caution)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Retry") { Task { await store.loadOffers() } }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .card()
        case .loaded(let offers):
            loadedOffers(offers)
        }
    }

    @ViewBuilder private func loadedOffers(_ offers: [PlanOffer]) -> some View {
        let selected = offers.first { $0.id == selectedID } ?? offers.first
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Choose a plan")
            ForEach(offers) { offer in
                PlanCard(offer: offer, selected: offer.id == selected?.id) { selectedID = offer.id }
            }
            if PricingConfig.usesTestPrices {
                Label("Test prices from the app's StoreKit configuration.", systemImage: "hammer")
                    .font(.caption)
                    .foregroundStyle(Palette.creamMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .calmAnimation(selected?.id)
        if let selected {
            Button {
                Task { await store.purchase(selected) }
            } label: {
                HStack(spacing: 10) {
                    if store.purchasingID == selected.id { ProgressView().tint(Palette.midnight) }
                    Text(store.purchasingID == selected.id ? "Waiting for the App Store…" : "Continue with \(selected.name)")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(store.purchasingID != nil || store.isRestoring)
        }
    }

    // MARK: Messages & footer

    @ViewBuilder private var messages: some View {
        if let message = store.purchaseMessage {
            Label(message, systemImage: store.isPremium ? "checkmark.circle" : "clock")
                .font(.subheadline)
                .foregroundStyle(Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
                .card(padding: 14)
        }
        if let error = store.purchaseError {
            Label(error, systemImage: "exclamationmark.circle")
                .font(.subheadline)
                .foregroundStyle(Palette.caution)
                .fixedSize(horizontal: false, vertical: true)
                .card(padding: 14)
        }
    }

    private var footer: some View {
        Text("Payment is charged to your Apple Account when you confirm the purchase. Subscriptions renew automatically until cancelled at least 24 hours before the end of the current period. Manage or cancel any time in your Apple Account settings. Your recorded nights and past results stay available on any plan.")
            .font(.caption)
            .foregroundStyle(Palette.creamMuted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Pieces

private struct PlanComparison: View {
    private let free = ["Basic sleep history", "Manual logging", "Baseline observations", "Your first complete experiment"]
    private let premium = ["Guided experiments beyond the first", "Result comparisons", "Ongoing personalised plans"]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 24) {
                column("Free", items: free, symbol: "circle", tint: Palette.creamFaint)
                column("Premium", items: premium, symbol: "checkmark", tint: Palette.sage)
            }
            VStack(alignment: .leading, spacing: 20) {
                column("Free", items: free, symbol: "circle", tint: Palette.creamFaint)
                HairlineDivider()
                column("Premium", items: premium, symbol: "checkmark", tint: Palette.sage)
            }
        }
    }

    private func column(_ title: String, items: [String], symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.serif(.title3)).foregroundStyle(Palette.cream)
                .accessibilityAddTraits(.isHeader)
            ForEach(items, id: \.self) { item in
                Label {
                    Text(item).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: symbol).foregroundStyle(tint)
                }
                .font(.subheadline)
                .foregroundStyle(Palette.cream)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

private struct PlanCard: View {
    let offer: PlanOffer
    let selected: Bool
    let onSelect: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous)
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        selectionMark
                        Text(offer.name).font(.headline).foregroundStyle(Palette.cream)
                        Spacer(minLength: 8)
                        Text(offer.displayPrice).font(.headline).foregroundStyle(Palette.cream).monospacedDigit()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            selectionMark
                            Text(offer.name).font(.headline).foregroundStyle(Palette.cream)
                        }
                        Text(offer.displayPrice).font(.headline).foregroundStyle(Palette.cream).monospacedDigit()
                    }
                }
                Text(offer.billingTerms)
                    .font(.footnote)
                    .foregroundStyle(Palette.creamMuted)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(selected ? Palette.surface : Color.clear))
            .overlay(shape.strokeBorder(selected ? Palette.sage : Palette.divider, lineWidth: selected ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var selectionMark: some View {
        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
            .foregroundStyle(selected ? Palette.sage : Palette.creamMuted)
            .accessibilityHidden(true)
    }
}
