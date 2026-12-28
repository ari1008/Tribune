// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation
@testable import Rivulet

/// Titles of a made-up server, for tests that only care where they are and what they are.
enum MediaFixtures {
    nonisolated static func item(_ id: String, on server: String, _ kind: MediaKind = .movie, tmdb: String? = nil, ids: [String: String]? = nil,
                                 title: String? = nil, rating: String? = nil, show: String? = nil, season: Int? = nil, episode: Int? = nil,
                                 played: Bool = false, offset: TimeInterval = 0, favorite: Bool = false, seen: Date? = nil, added: Date? = nil) -> MediaItem {
        let showRef = show.map { MediaItemRef(providerID: server, itemID: $0) }
        return MediaItem(
            ref: MediaItemRef(providerID: server, itemID: id), kind: kind, title: title ?? id, sortTitle: nil, overview: nil, year: nil,
            contentRating: rating, runtime: nil, parentRef: kind == .season ? showRef : nil, grandparentRef: kind == .episode ? showRef : nil,
            episodeNumber: episode, seasonNumber: season, childProgress: nil,
            userState: MediaUserState(isPlayed: played, viewOffset: offset, isFavorite: favorite, lastViewedAt: seen),
            artwork: MediaArtwork(poster: nil, backdrop: nil, thumbnail: nil, logo: nil), parentArtwork: nil, grandparentArtwork: nil,
            externalIDs: ids ?? tmdb.map { ["tmdb": $0] }, addedAt: added)
    }

    nonisolated static func source(_ id: String) -> MediaSource {
        MediaSource(id: id, container: "mkv", duration: 100, bitrate: nil, fileSize: nil, fileName: nil, versionName: nil, videoResolution: nil,
                    videoTracks: [], audioTracks: [], subtitleTracks: [], streamKind: .directPlay, streamURL: nil)
    }

    /// With one file.
    nonisolated static func detail(_ item: MediaItem) -> MediaItemDetail {
        var detail = MediaItemDetail(item: item, tagline: nil, genres: [], studios: [], cast: [], directors: [], writers: [], chapters: [],
                                     mediaSources: [source(item.ref.itemID)], trailerURL: nil, contentRating: item.contentRating, nextEpisode: nil, collections: [])
        detail.externalIDs = item.externalIDs ?? [:]
        return detail
    }
}
