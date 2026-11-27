import StoreKit
import SwiftUI

/// Full-screen premium paywall. The close button is always visible; prices, trial length and the
/// first charge date all come from the StoreKit products.
struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    private let store = PremiumStore.shared

    @State private var selected: PremiumPlan = .annual
    @State private var alert: PaywallAlert?
    @State private var showManage = false
    @State private var showPrivacy = false

    private struct PaywallAlert: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    private let benefits: [(icon: String, text: String)] = [
        ("chart.bar.xaxis", "Unlimited sleep history"),
        ("waveform", "All sounds and custom mixes"),
        ("book.closed.fill", "All bedtime stories and meditations"),
        ("alarm.fill", "Smart alarm with gentle wake"),
        ("heart.fill", "Sleep sync with Apple Health"),
    ]

    /// The chosen plan, or the first available one if the chosen product wasn't returned by the App Store.
    private var effectivePlan: PremiumPlan {
        if store.product(selected) != nil { return selected }
        return PremiumPlan.allCases.first { store.product($0) != nil } ?? selected
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView {
                VStack(spacing: Metrics.gap + 4) {
                    header
                    benefitsCard
                    if let entitlement = store.entitlement {
                        activeCard(entitlement)
                    } else {
                        plansSection
                        if store.loadState == .loaded, let product = store.product(effectivePlan) {
                            chargeSummary(for: effectivePlan, product: product)
                            purchaseButton(for: effectivePlan, product: product)
                            reassurance(for: effectivePlan)
                        }
                    }
                    footer
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.top, 56)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)

            closeButton
        }
        .nightScreen()
        .task {
            if store.loadState != .loaded { await store.loadProducts() }
        }
        .onChange(of: store.isPremium) { wasPremium, isPremium in
            if isPremium && !wasPremium {
                ProfileHaptics.success()
                dismiss()
            }
        }
        .alert(item: $alert) { item in
            Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("OK")))
        }
        .manageSubscriptionsSheet(isPresented: $showManage)
        .sheet(isPresented: $showPrivacy) {
            NavigationStack { ProfilePrivacyView() }
                .preferredColorScheme(.dark)
        }
    }

    // MARK: Header

    private var closeButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Palette.text)
                .frame(width: 44, height: 44)
                .background(Palette.cardRaised, in: Circle())
        }
        .accessibilityLabel("Close")
        .padding(.top, 8)
        .padding(.trailing, Metrics.margin)
    }

    private var header: some View {
        VStack(spacing: 10) {
            Image(systemName: "moon.stars.fill")
                .font(.system(size: 44))
                .foregroundStyle(Palette.accentWarm)
                .padding(.bottom, 4)
            Text("Drowse Premium")
                .font(.largeTitle.bold())
                .foregroundStyle(Palette.text)
            Text("Everything you need for deeper, calmer nights.")
                .font(.body)
                .foregroundStyle(Palette.textMuted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private var benefitsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(benefits, id: \.text) { benefit in
                HStack(spacing: 14) {
                    Image(systemName: benefit.icon)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                        .frame(width: 28)
                    Text(benefit.text)
                        .font(.body)
                        .foregroundStyle(Palette.text)
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 20)
    }

    // MARK: Already premium

    private func activeCard(_ entitlement: PremiumEntitlement) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("You have Drowse Premium", systemImage: "checkmark.seal.fill")
                .font(.headline)
                .foregroundStyle(Palette.good)
            Text("\(entitlement.plan.title) plan")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.text)
            Text(entitlement.summary)
                .font(.subheadline)
                .foregroundStyle(Palette.textMuted)
            if entitlement.plan.isSubscription {
                Button("Manage Subscription") { showManage = true }
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 20)
    }

    // MARK: Plans

    @ViewBuilder
    private var plansSection: some View {
        switch store.loadState {
        case .idle, .loading:
            HStack(spacing: 12) {
                ProgressView().tint(Palette.accent)
                Text("Loading plans…")
                    .foregroundStyle(Palette.textMuted)
            }
            .frame(maxWidth: .infinity, minHeight: 120)
            .card()
        case .unavailable(let reason):
            unavailableCard(reason)
        case .loaded:
            VStack(spacing: 10) {
                ForEach(PremiumPlan.allCases) { plan in
                    if let product = store.product(plan) {
                        planRow(plan, product: product)
                    }
                }
            }
        }
    }

    private func unavailableCard(_ reason: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.title)
                .foregroundStyle(Palette.warn)
            Text("Plans unavailable")
                .font(.headline)
                .foregroundStyle(Palette.text)
            Text("We couldn't load Premium plans from the App Store, so you won't be charged for anything. Check your connection and try again.")
                .font(.subheadline)
                .foregroundStyle(Palette.textMuted)
                .multilineTextAlignment(.center)
            Text(reason)
                .font(.caption)
                .foregroundStyle(Palette.textFaint)
                .multilineTextAlignment(.center)
            Button("Try Again") {
                Task { await store.loadProducts() }
            }
            .buttonStyle(PrimaryButtonStyle())
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .card(padding: 20)
    }

    private func planRow(_ plan: PremiumPlan, product: Product) -> some View {
        let isSelected = effectivePlan == plan
        return Button {
            ProfileHaptics.tap()
            selected = plan
        } label: {
            HStack(spacing: 14) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Palette.accent : Palette.textFaint)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(plan.title)
                            .font(.headline)
                            .foregroundStyle(Palette.text)
                        if let badge = badge(for: plan) {
                            Text(badge)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Palette.night)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Palette.accentWarm, in: Capsule())
                        }
                    }
                    Text(planSubtitle(plan, product: product))
                        .font(.footnote)
                        .foregroundStyle(Palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(product.displayPrice)
                        .font(.headline)
                        .foregroundStyle(Palette.text)
                    Text(priceCaption(plan))
                        .font(.caption)
                        .foregroundStyle(Palette.textMuted)
                }
            }
            .padding(16)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
                    .stroke(isSelected ? Palette.accent : .clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func badge(for plan: PremiumPlan) -> String? {
        if plan == .annual, let intro = store.introOffer(for: .annual), intro.isFree {
            return "\(intro.lengthAdjective.uppercased()) FREE TRIAL"
        }
        if plan == .annual, let percent = store.annualSavingsPercent() {
            return "SAVE \(percent)%"
        }
        return nil
    }

    private func planSubtitle(_ plan: PremiumPlan, product: Product) -> String {
        switch plan {
        case .lifetime:
            return "One-time payment. No subscription."
        case .annual, .monthly:
            let unit = store.billingUnit(for: plan) ?? "period"
            if let intro = store.introOffer(for: plan) {
                return intro.isFree
                    ? "Free for \(intro.lengthNoun), then \(product.displayPrice) per \(unit)"
                    : "\(intro.displayPrice) for \(intro.lengthNoun), then \(product.displayPrice) per \(unit)"
            }
            return "Billed \(plan == .annual ? "yearly" : "monthly"). Cancel anytime."
        }
    }

    private func priceCaption(_ plan: PremiumPlan) -> String {
        switch plan {
        case .lifetime: "once"
        case .monthly: "per month"
        case .annual:
            if let monthly = store.monthlyEquivalent(for: .annual) { "\(monthly)/mo" } else { "per year" }
        }
    }

    // MARK: Charge summary / purchase

    /// Prominent "what you pay and when" block shown directly above the purchase button.
    private func chargeSummary(for plan: PremiumPlan, product: Product) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What you'll pay")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Palette.textMuted)
                .textCase(.uppercase)

            if plan == .lifetime {
                summaryLine("Today", amount: product.displayPrice, detail: "One-time payment. It never renews.")
            } else {
                let unit = store.billingUnit(for: plan) ?? "period"
                let chargeDate = store.firstChargeDate(for: plan)?.formatted(date: .long, time: .omitted) ?? "the end of the trial"
                if let intro = store.introOffer(for: plan) {
                    if intro.isFree {
                        summaryLine("Today", amount: zeroPrice(product), detail: "Your \(intro.lengthAdjective) free trial starts.")
                        summaryLine(chargeDate, amount: product.displayPrice, detail: "Charged automatically, then every \(unit) until you cancel.")
                    } else {
                        summaryLine("Today", amount: intro.displayPrice, detail: "Introductory price for \(intro.lengthNoun).")
                        summaryLine(chargeDate, amount: product.displayPrice, detail: "Charged automatically, then every \(unit) until you cancel.")
                    }
                } else {
                    summaryLine("Today", amount: product.displayPrice, detail: "Charged to your Apple ID now.")
                    summaryLine(chargeDate, amount: product.displayPrice, detail: "Renews automatically, then every \(unit) until you cancel.")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 18)
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
                .stroke(Palette.accentWarm.opacity(0.55), lineWidth: 1)
        )
    }

    private func summaryLine(_ when: String, amount: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(when)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.text)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Palette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(amount)
                .font(.title3.weight(.bold))
                .foregroundStyle(Palette.text)
        }
    }

    private func zeroPrice(_ product: Product) -> String {
        (0 as Decimal).formatted(product.priceFormatStyle)
    }

    private func purchaseButton(for plan: PremiumPlan, product: Product) -> some View {
        Button {
            Task { await buy(plan) }
        } label: {
            if store.purchasingPlan != nil {
                ProgressView().tint(Palette.night)
            } else {
                Text(purchaseTitle(for: plan, product: product))
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(store.purchasingPlan != nil || store.isRestoring)
    }

    private func purchaseTitle(for plan: PremiumPlan, product: Product) -> String {
        switch plan {
        case .lifetime:
            return "Buy Lifetime for \(product.displayPrice)"
        case .annual, .monthly:
            if let intro = store.introOffer(for: plan), intro.isFree {
                return "Start \(intro.lengthAdjective) free trial"
            }
            return "Subscribe for \(product.displayPrice) per \(store.billingUnit(for: plan) ?? "period")"
        }
    }

    @ViewBuilder
    private func reassurance(for plan: PremiumPlan) -> some View {
        if plan != .lifetime, let date = store.firstChargeDate(for: plan) {
            let formatted = date.formatted(date: .long, time: .omitted)
            let text: String = {
                if let intro = store.introOffer(for: plan), intro.isFree {
                    return "You won't be charged if you cancel before \(formatted). To avoid renewal, cancel at least 24 hours before the trial ends in Settings › Apple ID › Subscriptions."
                }
                return "Renews automatically on \(formatted) unless cancelled at least 24 hours before in Settings › Apple ID › Subscriptions."
            }()
            Text(text)
                .font(.footnote)
                .foregroundStyle(Palette.textMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func buy(_ plan: PremiumPlan) async {
        switch await store.purchase(plan) {
        case .success, .cancelled:
            break
        case .pending:
            alert = PaywallAlert(title: "Waiting for approval", message: "Your purchase is pending approval (for example from a family organiser). Premium unlocks automatically once it's approved.")
        case .failed(let message):
            alert = PaywallAlert(title: "Purchase didn't go through", message: message)
        }
    }

    private func restore() async {
        switch await store.restore() {
        case .success, .cancelled:
            break
        case .pending:
            break
        case .failed(let message):
            alert = PaywallAlert(title: "Nothing to restore", message: message)
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 14) {
            Button("Maybe later") { dismiss() }
                .font(.body.weight(.medium))
                .foregroundStyle(Palette.text)
                .frame(minHeight: 44)

            HStack(spacing: 18) {
                Button {
                    Task { await restore() }
                } label: {
                    if store.isRestoring {
                        ProgressView().tint(Palette.accent)
                    } else {
                        Text("Restore Purchases")
                    }
                }
                .disabled(store.isRestoring)
                Link("Terms of Use", destination: ProfileAppInfo.termsURL)
                Button("Privacy") { showPrivacy = true }
            }
            .font(.footnote)
            .foregroundStyle(Palette.accent)

            Text("Payment is charged to your Apple ID account. Subscriptions renew automatically unless cancelled at least 24 hours before the end of the current period. Manage or cancel anytime in your Apple ID settings.")
                .font(.caption)
                .foregroundStyle(Palette.textFaint)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
