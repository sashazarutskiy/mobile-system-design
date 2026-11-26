import Foundation
import Observation

@MainActor
@Observable
final class FavoritesStore {
    private(set) var state: FavoritesLoadingState = .idle
    private(set) var isRefreshing = false
    private var pendingIDs: Set<String> = []
    // Uncertain mutations are blocked until an authoritative refresh succeeds.
    private(set) var uncertainIDs: Set<String> = []
    private let api: any FavoritesAPI

    init(api: any FavoritesAPI) { self.api = api }

    func favoriteStatus(_ id: String) -> FavoriteStatus {
        guard !uncertainIDs.contains(id), case .loaded(let ids) = state else {
            return .unknown
        }
        return ids.contains(id) ? .favorite : .notFavorite
    }

    func isUpdating(_ id: String) -> Bool { pendingIDs.contains(id) }

    func canToggle(_ id: String) -> Bool {
        !isRefreshing && !isUpdating(id) && favoriteStatus(id) != .unknown
    }

    func loadFavorites() async throws {
        switch state {
        case .idle, .failed: break
        case .loading, .loaded: return
        }
        state = .loading
        do {
            state = .loaded(try await api.getFavorites())
        } catch {
            state = .failed(error)
            throw error
        }
    }

    func refreshFavorites() async throws {
        guard !isRefreshing, pendingIDs.isEmpty else { return }
        guard case .loaded = state else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        state = .loaded(try await api.getFavorites())
        // Best-effort reconciliation; a late server write can still invalidate this snapshot.
        uncertainIDs.removeAll()
    }

    func toggleFavorite(_ id: String) async throws {
        guard canToggle(id), case .loaded(let ids) = state else { return }
        pendingIDs.insert(id)
        defer { pendingIDs.remove(id) }

        let previous = ids.contains(id)
        let desired = !previous
        updateLocalState(id, isFavorite: desired)
        do {
            try await api.setFavorite(id, isFavorite: desired)
        } catch FavoriteMutationError.rejected {
            updateLocalState(id, isFavorite: previous)
            throw FavoriteMutationError.rejected
        } catch {
            uncertainIDs.insert(id)
            throw error
        }
    }

    private func updateLocalState(_ id: String, isFavorite: Bool) {
        guard case .loaded(var ids) = state else { return }
        if isFavorite { ids.insert(id) } else { ids.remove(id) }
        state = .loaded(ids)
    }
}
