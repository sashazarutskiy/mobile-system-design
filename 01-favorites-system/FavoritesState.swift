import Foundation

enum FavoriteStatus: Equatable {
    case unknown, favorite, notFavorite
}

enum FavoritesLoadingState {
    case idle
    case loading
    case loaded(Set<String>)
    case failed(any Error)
}
