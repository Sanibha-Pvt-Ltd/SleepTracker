import Foundation
import Observation
import StoreKit

/// The three purchasable plans. Raw values are the App Store product identifiers.
enum PremiumPlan: String, CaseIterable, Identifiable {
    case annual = "drowse.premium.annual"
    case monthly = "drowse.premium.monthly"
    case lifetime = "drowse.premium.lifetime"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .annual: "Annual"
        case .monthly: "Monthly"
        case .lifetime: "Lifetime"
        }
    }

    var isSubscription: Bool { self != .lifetime }
}

/// What the user currently owns.
struct PremiumEntitlement: Equatable {
    var plan: PremiumPlan
    /// End of the current paid/trial period. `nil` for lifetime.
    var expiresOn: Date?
    /// Whether the subscription renews automatically. `nil` when unknown or lifetime.
    var willRenew: Bool?
    var isFreeTrial: Bool
}

enum PremiumOutcome: Equatable {
    case success
    case cancelled
    case pending
    case failed(String)
}

@Observable
final class PremiumStore {
    static let shared = PremiumStore()

    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case unavailable(String)
    }

    private(set) var products: [PremiumPlan: Product] = [:]
    private(set) var loadState: LoadState = .idle
    private(set) var entitlement: PremiumEntitlement?
    /// Whether this Apple ID can still use the introductory offer of the subscription group.
    private(set) var isEligibleForIntroOffer = false
    private(set) var purchasingPlan: PremiumPlan?
    private(set) var isRestoring = false

    var isPremium: Bool { entitlement != nil }

    @ObservationIgnored private var updatesTask: Task<Void, Never>?

    private init() {
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                if case .verified(let transaction) = result {
                    await transaction.finish()
                }
                await self.refreshEntitlements()
            }
        }
        Task { [weak self] in
            await self?.refreshEntitlements()
            await self?.loadProducts()
        }
    }

    // MARK: Products

    func loadProducts() async {
        if loadState == .loading { return }
        loadState = .loading
        do {
            let fetched = try await Product.products(for: PremiumPlan.allCases.map(\.rawValue))
            var map: [PremiumPlan: Product] = [:]
            for product in fetched {
                if let plan = PremiumPlan(rawValue: product.id) { map[plan] = product }
            }
            guard !map.isEmpty else {
                products = [:]
                loadState = .unavailable("The App Store returned no plans. If you launched Drowse outside Xcode, the StoreKit test configuration isn't active.")
                return
            }
            products = map
            if let subscription = (map[.annual] ?? map[.monthly])?.subscription {
                isEligibleForIntroOffer = await subscription.isEligibleForIntroOffer
            } else {
                isEligibleForIntroOffer = false
            }
            loadState = .loaded
            // Entitlement details (renewal state) depend on product info.
            await refreshEntitlements()
        } catch {
            products = [:]
            loadState = .unavailable(error.localizedDescription)
        }
    }

    // MARK: Entitlements

    func refreshEntitlements() async {
        var best: PremiumEntitlement?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  transaction.revocationDate == nil,
                  let plan = PremiumPlan(rawValue: transaction.productID) else { continue }
            if let expiry = transaction.expirationDate, expiry <= .now { continue }

            var candidate = PremiumEntitlement(
                plan: plan,
                expiresOn: transaction.expirationDate,
                willRenew: nil,
                isFreeTrial: transaction.offerType == .introductory
            )
            if plan.isSubscription {
                candidate.willRenew = await renewalState(for: plan)
            }
            if best == nil || plan == .lifetime || (best?.plan != .lifetime && (candidate.expiresOn ?? .distantFuture) > (best?.expiresOn ?? .distantPast)) {
                best = candidate
            }
        }
        if entitlement != best { entitlement = best }
    }

    private func renewalState(for plan: PremiumPlan) async -> Bool? {
        guard let statuses = try? await products[plan]?.subscription?.status else { return nil }
        for status in statuses {
            if case .verified(let renewal) = status.renewalInfo {
                return renewal.willAutoRenew
            }
        }
        return nil
    }

    // MARK: Purchase / restore

    func purchase(_ plan: PremiumPlan) async -> PremiumOutcome {
        guard let product = products[plan] else {
            return .failed("This plan isn't available right now. Check your connection and try again.")
        }
        guard purchasingPlan == nil else { return .cancelled }
        purchasingPlan = plan
        defer { purchasingPlan = nil }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                guard case .verified(let transaction) = verification else {
                    return .failed("The App Store couldn't verify this purchase, so Premium was not unlocked. You haven't been charged for an unverified purchase.")
                }
                await transaction.finish()
                await refreshEntitlements()
                return .success
            case .userCancelled:
                return .cancelled
            case .pending:
                return .pending
            @unknown default:
                return .failed("The purchase didn't complete. Please try again.")
            }
        } catch StoreKitError.userCancelled {
            return .cancelled
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    func restore() async -> PremiumOutcome {
        guard !isRestoring else { return .cancelled }
        isRestoring = true
        defer { isRestoring = false }
        do {
            try await AppStore.sync()
        } catch StoreKitError.userCancelled {
            return .cancelled
        } catch {
            return .failed(error.localizedDescription)
        }
        await refreshEntitlements()
        return isPremium ? .success : .failed("No previous purchases were found for this Apple ID.")
    }
}

// MARK: - Pricing copy derived from StoreKit products

/// A plain description of a free trial / introductory offer, built from StoreKit data (never hardcoded).
struct PremiumIntroOffer {
    /// "7-day"
    let lengthAdjective: String
    /// "7 days"
    let lengthNoun: String
    let isFree: Bool
    let displayPrice: String
    let endDate: Date
}

extension PremiumStore {
    func product(_ plan: PremiumPlan) -> Product? { products[plan] }

    /// The introductory offer for a subscription plan, or nil when none exists or the user is ineligible.
    func introOffer(for plan: PremiumPlan) -> PremiumIntroOffer? {
        guard isEligibleForIntroOffer,
              let offer = products[plan]?.subscription?.introductoryOffer else { return nil }
        let periods = max(offer.periodCount, 1)
        let (component, value, unitName) = Self.components(for: offer.period)
        let total = value * periods
        let (adjective, noun): (String, String)
        if component == .day && total % 7 == 0 && total > 7 {
            (adjective, noun) = ("\(total / 7)-week", "\(total / 7) weeks")
        } else {
            (adjective, noun) = ("\(total)-\(unitName)", "\(total) \(unitName)\(total == 1 ? "" : "s")")
        }
        let end = Calendar.current.date(byAdding: component, value: total, to: .now) ?? .now
        return PremiumIntroOffer(
            lengthAdjective: adjective,
            lengthNoun: noun,
            isFree: offer.paymentMode == .freeTrial,
            displayPrice: offer.displayPrice,
            endDate: end
        )
    }

    /// Price of a plan for one month, as a localised string ("$3.33"). Nil for lifetime.
    func monthlyEquivalent(for plan: PremiumPlan) -> String? {
        guard let product = products[plan], let subscription = product.subscription else { return nil }
        let period = subscription.subscriptionPeriod
        let months: Decimal
        switch period.unit {
        case .year: months = Decimal(12 * period.value)
        case .month: months = Decimal(period.value)
        case .week: months = Decimal(period.value) / Decimal(string: "4.348")!
        case .day: months = Decimal(period.value) / Decimal(string: "30.4375")!
        @unknown default: return nil
        }
        return (product.price / months).formatted(product.priceFormatStyle)
    }

    /// "Save 52%" relative to paying monthly for a year. Nil when it can't be computed or isn't a saving.
    func annualSavingsPercent() -> Int? {
        guard let annual = products[.annual]?.price, let monthly = products[.monthly]?.price, monthly > 0 else { return nil }
        let yearOfMonthly = monthly * 12
        guard yearOfMonthly > annual else { return nil }
        let fraction = NSDecimalNumber(decimal: (yearOfMonthly - annual) / yearOfMonthly).doubleValue
        let percent = Int((fraction * 100).rounded())
        return percent > 0 ? percent : nil
    }

    /// "year", "month" – the unit used in "$39.99 per year".
    func billingUnit(for plan: PremiumPlan) -> String? {
        guard let period = products[plan]?.subscription?.subscriptionPeriod else { return nil }
        let (_, value, name) = Self.components(for: period)
        return value == 1 ? name : "\(value) \(name)s"
    }

    private static func components(for period: Product.SubscriptionPeriod) -> (Calendar.Component, Int, String) {
        switch period.unit {
        case .day: (.day, period.value, "day")
        case .week: (.day, period.value * 7, "day")
        case .month: (.month, period.value, "month")
        case .year: (.year, period.value, "year")
        @unknown default: (.day, period.value, "day")
        }
    }
}

extension PremiumStore {
    /// Date of the first charge if the user subscribes now (end of trial/intro, or one period from today).
    func firstChargeDate(for plan: PremiumPlan) -> Date? {
        guard let subscription = products[plan]?.subscription else { return nil }
        if let intro = introOffer(for: plan) { return intro.endDate }
        let (component, value, _) = Self.components(for: subscription.subscriptionPeriod)
        return Calendar.current.date(byAdding: component, value: value, to: .now)
    }
}

extension PremiumEntitlement {
    /// One-line, human description of the current entitlement.
    var summary: String {
        guard let expiresOn else { return "Lifetime access. Thank you for supporting Drowse." }
        let date = expiresOn.formatted(date: .long, time: .omitted)
        switch (isFreeTrial, willRenew) {
        case (true, false?): return "Free trial ends \(date). It will not renew."
        case (true, _): return "Free trial ends \(date), then renews automatically."
        case (false, false?): return "Premium ends \(date). It will not renew."
        case (false, true?): return "Renews automatically on \(date)."
        case (false, nil): return "Current period ends \(date)."
        }
    }
}
