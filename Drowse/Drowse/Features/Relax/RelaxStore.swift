import Foundation
import Observation

/// Persisted favorites and recently played items (UserDefaults).
@Observable
final class RelaxStore {
    static let shared = RelaxStore()

    private(set) var favoriteIDs: [String]
    private(set) var recentIDs: [String]

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private static let favoritesKey = "relax.favorites.v1"
    @ObservationIgnored private static let recentsKey = "relax.recents.v1"

    private init() {
        favoriteIDs = UserDefaults.standard.stringArray(forKey: Self.favoritesKey) ?? []
        recentIDs = UserDefaults.standard.stringArray(forKey: Self.recentsKey) ?? []
    }

    var favorites: [RelaxItem] { favoriteIDs.compactMap { RelaxLibrary.item(id: $0) } }
    var recents: [RelaxItem] { recentIDs.compactMap { RelaxLibrary.item(id: $0) } }

    func isFavorite(_ item: RelaxItem) -> Bool { favoriteIDs.contains(item.id) }

    func toggleFavorite(_ item: RelaxItem) {
        if let i = favoriteIDs.firstIndex(of: item.id) {
            favoriteIDs.remove(at: i)
        } else {
            favoriteIDs.insert(item.id, at: 0)
        }
        defaults.set(favoriteIDs, forKey: Self.favoritesKey)
    }

    func markPlayed(_ item: RelaxItem) {
        recentIDs.removeAll { $0 == item.id }
        recentIDs.insert(item.id, at: 0)
        if recentIDs.count > 8 { recentIDs.removeLast(recentIDs.count - 8) }
        defaults.set(recentIDs, forKey: Self.recentsKey)
    }
}
