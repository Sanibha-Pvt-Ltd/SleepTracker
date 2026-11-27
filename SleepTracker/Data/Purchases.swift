import Foundation
import StoreKit

// MARK: - Configuration

/// Product IDs and pricing source. Prices are never hard-coded in the app: they come from StoreKit.
/// In development they come from `Config/Tonight.storekit` (configurable test prices: annual $49.99,
/// monthly $7.99, lifetime $99.99), which the shared scheme attaches when you run from Xcode.
enum PricingConfig {
    static let annualID = "tonight.premium.annual"
    static let monthlyID = "tonight.premium.monthly"
    static let lifetimeID = "tonight.premium.lifetime"
    static let productIDs = [annualID, monthlyID, lifetimeID]
    /// Shown on the paywall while prices come from the local StoreKit test configuration.
    static let usesTestPrices = true
    /// Free users can run this many complete experiments before Premium is needed.
    static let freeExperimentAllowance = 1
}

enum PlanKind: String { case annual, monthly, lifetime }

struct PlanOffer: Identifiable, Equatable {
    let id: String
    let kind: PlanKind
    let name: String
    let displayPrice: String
    /// Exact billing terms shown beside the button.
    let billingTerms: String

    static func kind(for id: String) -> PlanKind? {
        switch id {
        case PricingConfig.annualID: .annual
        case PricingConfig.monthlyID: .monthly
        case PricingConfig.lifetimeID: .lifetime
        default: nil
        }
    }

    static func terms(kind: PlanKind, price: String) -> String {
        switch kind {
        case .annual: "\(price) billed once a year. Renews automatically each year until you cancel. Cancel at least 24 hours before the renewal date in your Apple Account settings."
        case .monthly: "\(price) billed once a month. Renews automatically each month until you cancel. Cancel at least 24 hours before the renewal date in your Apple Account settings."
        case .lifetime: "\(price) once. A one-time purchase, not a subscription. It never renews."
        }
    }
}

struct Entitlement: Equatable {
    var productID: String
    var expirationDate: Date?
    var isTestEnvironment: Bool
    var kind: PlanKind? { PlanOffer.kind(for: productID) }
}

enum PurchaseOutcome: Equatable { case purchased, pending, cancelled }

enum PurchaseError: LocalizedError {
    case productNotFound, unverified
    var errorDescription: String? {
        switch self {
        case .productNotFound: "That plan isn't available right now."
        case .unverified: "The App Store couldn't verify this purchase, so Premium wasn't unlocked."
        }
    }
}

// MARK: - Seam

protocol PurchaseProviding {
    func loadOffers() async throws -> [PlanOffer]
    func purchase(productID: String) async throws -> PurchaseOutcome
    /// Asks the App Store to sync transactions (may prompt for sign-in).
    func restore() async throws
    func currentEntitlement() async -> Entitlement?
    /// Calls `onChange` whenever a transaction arrives outside a purchase call (renewals, Ask to Buy, refunds).
    func observeTransactions(_ onChange: @escaping @MainActor () async -> Void) -> Task<Void, Never>
}

// MARK: - StoreKit 2

final class StoreKitPurchases: PurchaseProviding {
    private var products: [String: Product] = [:]

    func loadOffers() async throws -> [PlanOffer] {
        let loaded = try await Product.products(for: PricingConfig.productIDs)
        products = Dictionary(uniqueKeysWithValues: loaded.map { ($0.id, $0) })
        return PricingConfig.productIDs.compactMap { id in
            guard let p = products[id], let kind = PlanOffer.kind(for: id) else { return nil }
            return PlanOffer(id: id, kind: kind, name: p.displayName, displayPrice: p.displayPrice,
                             billingTerms: PlanOffer.terms(kind: kind, price: p.displayPrice))
        }
    }

    func purchase(productID: String) async throws -> PurchaseOutcome {
        guard let product = products[productID] else { throw PurchaseError.productNotFound }
        switch try await product.purchase() {
        case .success(let verification):
            guard case .verified(let transaction) = verification else { throw PurchaseError.unverified }
            await transaction.finish()
            return .purchased
        case .pending: return .pending
        case .userCancelled: return .cancelled
        @unknown default: return .cancelled
        }
    }

    func restore() async throws {
        try await StoreKit.AppStore.sync()
    }

    func currentEntitlement() async -> Entitlement? {
        var best: Entitlement?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result, t.revocationDate == nil,
                  PricingConfig.productIDs.contains(t.productID) else { continue }
            let e = Entitlement(productID: t.productID, expirationDate: t.expirationDate,
                                isTestEnvironment: t.environment != .production)
            // Lifetime wins over subscriptions; otherwise keep the latest expiry.
            if best == nil || e.kind == .lifetime || (best?.kind != .lifetime && (e.expirationDate ?? .distantFuture) > (best?.expirationDate ?? .distantPast)) {
                best = e
            }
        }
        return best
    }

    func observeTransactions(_ onChange: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        Task.detached {
            for await result in Transaction.updates {
                if case .verified(let t) = result { await t.finish() }
                await onChange()
            }
        }
    }
}
