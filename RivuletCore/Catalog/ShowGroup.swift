// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Collections only shows make.
nonisolated enum ShowGroup: CaseIterable, Sendable {
    case toStart, airing, ended, miniseries

    var title: String {
        switch self {
        case .toStart: String(localized: "Series to Start")
        case .airing: String(localized: "Series Still Airing")
        case .ended: String(localized: "Ended Series")
        case .miniseries: String(localized: "Miniseries")
        }
    }

    var symbol: String {
        switch self {
        case .toStart: "play.circle"
        case .airing: "antenna.radiowaves.left.and.right"
        case .ended: "checkmark.circle"
        case .miniseries: "rectangle.stack"
        }
    }
}

/// What a server or TMDB says of a show as a whole. Nil is not known, and puts the show in no collection.
nonisolated struct ShowFacts: Codable, Hashable, Sendable {
    /// No episode will follow; false while it goes on.
    var isEnded: Bool?
    /// Made as one short story. A show canceled after a season is not one.
    var isMiniseries: Bool?

    /// Emby's and Jellyfin's `Status`, and TMDB's. Those of a show not out yet say neither.
    static func isEnded(status: String?) -> Bool? {
        switch status {
        case "Ended", "Canceled": true
        case "Continuing", "Returning Series", "In Production": false
        default: nil
        }
    }

    /// TheTVDB lists it among the genres, which the servers copy.
    static func isMiniseries(genres: [String]) -> Bool? {
        genres.contains { ["mini-series", "miniseries", "mini series"].contains($0.lowercased()) } ? true : nil
    }
}

/// Which titles the Collections page is about.
nonisolated enum CollectionScope: CaseIterable, Sendable {
    case all, movies, shows

    var title: String {
        switch self {
        case .all: String(localized: "All")
        case .movies: String(localized: "Movies")
        case .shows: String(localized: "TV Shows")
        }
    }

    /// What there is to choose from: nothing when these libraries hold one kind only.
    static func choices(in libraries: [MediaLibrary]) -> [CollectionScope] {
        let kinds = Set(libraries.map(\.kind))
        return kinds.contains(.mixed) || kinds.isSuperset(of: [.movies, .shows]) ? allCases : [.all]
    }

    func includes(_ kind: MediaKind) -> Bool {
        switch self {
        case .all: true
        case .movies: kind == .movie
        case .shows: kind == .show
        }
    }

    /// Whether this library's own collections belong here. One holding both kinds does not say which its collections are.
    func includes(_ kind: MediaLibrary.LibraryKind) -> Bool {
        switch self {
        case .all: true
        case .movies: kind != .shows
        case .shows: kind != .movies
        }
    }
}
