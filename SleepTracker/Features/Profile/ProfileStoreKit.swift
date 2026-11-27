import SwiftUI
import StoreKit

/// Kept in its own file so `StoreKit.AppStore` never competes with the app's `AppStore` type elsewhere.
extension View {
    /// Apple's in-app subscription management sheet.
    func tonightManageSubscriptionsSheet(isPresented: Binding<Bool>) -> some View {
        manageSubscriptionsSheet(isPresented: isPresented)
    }
}

extension Entitlement {
    /// True for auto-renewing plans that can be managed in the subscriptions sheet.
    var isSubscription: Bool { kind == .annual || kind == .monthly }

    var planName: String {
        switch kind {
        case .annual: "Premium · Annual"
        case .monthly: "Premium · Monthly"
        case .lifetime: "Premium · Lifetime"
        case nil: "Premium"
        }
    }

    /// "Current period ends Oct 17, 2027", "Never expires", or nil when unknown.
    var expiryText: String? {
        if kind == .lifetime { return "One-time purchase · never expires" }
        guard let expirationDate else { return nil }
        return "Current period ends \(expirationDate.formatted(date: .abbreviated, time: .omitted))"
    }
}
