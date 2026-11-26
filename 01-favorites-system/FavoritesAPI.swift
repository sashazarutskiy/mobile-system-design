import Foundation

/// Implementations should classify a rejection only when non-application is guaranteed.
enum FavoriteMutationError: Error, Sendable {
    case rejected
    case outcomeUnknown
}

protocol FavoritesAPI: Sendable {
    func getFavorites() async throws -> Set<String>
    /// Sets an explicit desired state; repeating the same value must be idempotent.
    func setFavorite(_ id: String, isFavorite: Bool) async throws
}
