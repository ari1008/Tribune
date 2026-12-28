// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

extension SeerrTitle {
    /// The copy a signed-in server already has, the first server given winning. Asked of the servers and
    /// not of Seerr, which can say Available for a server that isn't signed in here.
    @MainActor
    func copy(on providers: [any MediaProvider], isShown: (MediaItem) -> Bool) async -> MediaItem? {
        await copies(on: providers, isShown: isShown).first
    }

    /// Every server's copy, in the servers' order.
    @MainActor
    func copies(on providers: [any MediaProvider], isShown: (MediaItem) -> Bool) async -> [MediaItem] {
        guard let match = DiscoverOwnership.title(asItem) else { return [] }
        let found = await withTaskGroup(of: (Int, [MediaItem]).self) { group in
            for (index, provider) in providers.enumerated() {
                group.addTask { (index, (try? await provider.alone.ownedItems(matching: [match], limit: 1)) ?? []) }
            }
            return await group.reduce(into: [Int: [MediaItem]]()) { $0[$1.0] = $1.1 }
        }
        return providers.indices.compactMap { index in
            found[index]?.first { match.matches(kind: $0.kind, ids: $0.externalIDs ?? [:]) && isShown($0) }
        }
    }

    private var asItem: MediaItem {
        TMDBMediaMapper.item(TMDBListItem(
            id: id.tmdbID, title: title, overview: overview, posterPath: posterPath, backdropPath: backdropPath,
            releaseDate: releaseDate, voteAverage: voteAverage, mediaType: id.type == .movie ? .movie : .tv))
    }

    /// What to paste where a server's owner takes requests.
    var requestMessage: String { RequestLinks.message(title: title, year: year, tmdbID: id.tmdbID, isMovie: id.type == .movie) }
}
