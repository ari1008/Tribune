// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// What the online sources are asked for: the playing title, its file, and the languages wanted.
nonisolated struct SubtitleQuery: Equatable, Sendable {
    /// The movie's, or the show's for an episode. `title.episode` holds the episode and its own ids.
    var title: TrackedTitle
    /// The playing file's name, which says what release it is.
    var fileName: String?
    /// OpenSubtitles' fingerprint of the file. A subtitle made for the same file is in sync.
    var fileHash: String?
    var framesPerSecond: Double?
    /// ISO 639-1, the preferred one first.
    var languages: [String]
    /// The person reads subtitles for the deaf and hard of hearing.
    var prefersHearingImpaired = false

    var episode: (season: Int, number: Int)? { title.episode.map { ($0.season, $0.number) } }
}

extension SubtitleQuery {
    /// Everything known about the playing title. Nil for what no source knows (a home video).
    static func make(for context: SubtitleContext, languages: [String], prefersHearingImpaired: Bool) async -> SubtitleQuery? {
        guard let title = TrackedTitle(context.item) else { return nil }
        async let identified = identified(title, in: context)
        async let hash = MovieHash.of(context)
        let video = context.item.Media?.first?.Part?.first?.Stream?.first { $0.streamType == 1 }
        return await SubtitleQuery(
            title: identified,
            fileName: context.fileName,
            fileHash: hash,
            framesPerSecond: video?.frameRate,
            languages: languages,
            prefersHearingImpaired: prefersHearingImpaired)
    }

    /// The title and file names alone, which need no server: enough to choose inside a pack.
    static func named(_ context: SubtitleContext) -> SubtitleQuery? {
        TrackedTitle(context.item).map { SubtitleQuery(title: $0, fileName: context.fileName, languages: []) }
    }

    /// An episode as the server lists it often lacks its show's ids, which most sources search by.
    private static func identified(_ title: TrackedTitle, in context: SubtitleContext) async -> TrackedTitle {
        guard title.episode != nil, title.ids.isEmpty else { return title }
        if let playback = context.playback {
            return await PlaybackScrobbler.identified(title, playback) ?? title
        }
        guard !context.serverURL.isEmpty, let show = context.item.grandparentRatingKey,
              let detail = try? await PlexNetworkManager.shared.getFullMetadata(
                serverURL: context.serverURL, authToken: context.token, ratingKey: show) else { return title }
        var found = title
        found.ids = TrackedTitle.IDs(plex: (detail.Guid ?? []).compactMap(\.id))
        return found
    }
}
