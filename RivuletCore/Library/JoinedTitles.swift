// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation
import Synchronization

/// How the titles of several Emby servers become one list. Two copies are the same title only when they share a TMDB,
/// IMDb or TVDB id, and an episode or a season also its number: never by name.
nonisolated enum JoinedTitles {
    /// Stands for the joined servers where a row or a group names one server.
    static let providerID = "\(MediaProviderKind.emby.rawValue):joined"

    /// The ids two servers can share, as keys: "movie|tmdb|603".
    static func keys(kind: MediaKind, ids: [String: String]) -> [String] {
        ["tmdb", "imdb", "tvdb"].compactMap { source in ids[source].map { "\(kind)|\(source)|\($0)" } }
    }

    static func keys(of item: MediaItem) -> [String] { keys(kind: item.kind, ids: item.externalIDs ?? [:]) }

    /// Each film, show and episode once, where its first copy stands, as the copy of the server listed first. Anything else,
    /// and every title of a server outside `servers`, passes through.
    static func oncePerTitle(_ items: [MediaItem], servers: [String]) -> [MediaItem] {
        guard servers.count > 1 else { return items }
        func rank(_ item: MediaItem) -> Int? { servers.firstIndex(of: item.ref.providerID) }
        var shown: [MediaItem] = []
        var places: [String: Int] = [:]
        for item in items {
            let keys = keys(of: item)
            guard let itemRank = rank(item), !keys.isEmpty else {
                shown.append(item)
                continue
            }
            // Two copies on one server stay two cards, as that server shows them.
            if let place = keys.lazy.compactMap({ places[$0] }).first, shown[place].ref.providerID != item.ref.providerID {
                let standing = shown[place]
                let isBetter = itemRank < rank(standing) ?? .max
                shown[place] = (isBetter ? item : standing).with(state: state(standing.userState, item.userState))
                for key in keys { places[key] = places[key] ?? place }
            } else {
                for key in keys { places[key] = places[key] ?? shown.count }
                shown.append(item)
            }
        }
        return shown
    }

    /// Several rows newest first, as one.
    static func newestFirst(_ rows: [[MediaItem]]) -> [MediaItem] {
        rows.flatMap(\.self).enumerated().sorted { a, b in
            let (first, second) = (a.element.addedAt ?? .distantPast, b.element.addedAt ?? .distantPast)
            return first == second ? a.offset < b.offset : first > second
        }.map(\.element)
    }

    /// The Recently Added rows of the servers as one of films and one of shows, where the first of them stood. A kind only
    /// one server has keeps its rows, one per library, and so do the libraries that mix kinds.
    static func recentlyAdded<Row>(_ rows: [Row], servers: [String], server: (Row) -> String, id: (Row) -> String,
                                   items: (Row) -> [MediaItem],
                                   make: (_ first: Row, _ id: String, _ title: String, _ items: [MediaItem]) -> Row) -> [Row] {
        guard servers.count > 1 else { return rows }
        func kind(_ row: Row) -> MediaKind? {
            guard servers.contains(server(row)), id(row).hasSuffix(".recentlyAdded") else { return nil }
            let kinds = Set(items(row).map(\.kind))
            return kinds == [.movie] ? .movie : kinds.isSubset(of: [.show, .season, .episode]) && !kinds.isEmpty ? .show : nil
        }
        var joined = rows
        for (wanted, name, title) in [(MediaKind.movie, "movies", String(localized: "Recently Added Movies")),
                                      (.show, "shows", String(localized: "Recently Added TV Shows"))] {
            let mine = joined.indices.filter { kind(joined[$0]) == wanted }
            guard let first = mine.first, Set(mine.map { server(joined[$0]) }).count > 1 else { continue }
            let titles = oncePerTitle(newestFirst(mine.map { items(joined[$0]) }), servers: servers)
            let row = make(joined[first], "\(providerID)|\(name).recentlyAdded", title, Array(titles.prefix(rowLimit)))
            joined = joined.indices.filter { $0 == first || !mine.contains($0) }.map { $0 == first ? row : joined[$0] }
        }
        return joined
    }

    private static let rowLimit = 40

    /// `own` with what `others` have and it lacks, by season or episode number. A number both have stays once, with the
    /// furthest state. Items without a number are kept as they are, from `own` only.
    static func byNumber(_ own: [MediaItem], _ others: [MediaItem]) -> [MediaItem] {
        func number(_ item: MediaItem) -> [Int]? {
            guard let season = item.seasonNumber else { return nil }
            return item.kind == .season ? [season] : item.episodeNumber.map { [season, $0] }
        }
        var joined = own
        var places: [[Int]: Int] = [:]
        for (index, item) in own.enumerated() { if let number = number(item) { places[number] = places[number] ?? index } }
        for item in others {
            guard let number = number(item) else { continue }
            if let place = places[number] {
                joined[place] = joined[place].with(state: state(joined[place].userState, item.userState),
                                                   progress: progress(joined[place].childProgress, item.childProgress))
            } else {
                places[number] = joined.count
                joined.append(item)
            }
        }
        guard joined.count > own.count else { return joined }
        // Specials last, as every server's list has them.
        func order(_ item: MediaItem) -> [Int] {
            let season = item.seasonNumber ?? .max
            return [season == 0 ? .max : season, item.episodeNumber ?? 0]
        }
        return joined.enumerated().sorted { a, b in
            let (first, second) = (order(a.element), order(b.element))
            return first == second ? a.offset < b.offset : first.lexicographicallyPrecedes(second)
        }.map(\.element)
    }

    /// Watched on one server is watched. The resume point is that of the server used last.
    static func state(_ a: MediaUserState, _ b: MediaUserState) -> MediaUserState {
        let (dateA, dateB) = (a.lastViewedAt ?? .distantPast, b.lastViewedAt ?? .distantPast)
        let last = dateA == dateB ? (a.viewOffset >= b.viewOffset ? a : b) : (dateA > dateB ? a : b)
        return MediaUserState(isPlayed: a.isPlayed || b.isPlayed, viewOffset: last.viewOffset,
                              isFavorite: a.isFavorite || b.isFavorite, lastViewedAt: last.lastViewedAt)
    }

    private static func progress(_ a: ChildProgress?, _ b: ChildProgress?) -> ChildProgress? {
        guard let a, let b else { return a ?? b }
        return ChildProgress(played: max(a.played, b.played), total: max(a.total, b.total))
    }

    /// What a show plays next: the episode under way that was watched last, else the first one not seen after the last seen.
    static func next(in episodes: [MediaItem]) -> MediaItem? {
        let regular = episodes.filter { ($0.seasonNumber ?? 0) > 0 }
        func date(_ item: MediaItem) -> Date { item.userState.lastViewedAt ?? .distantPast }
        let last = regular.indices.filter { regular[$0].userState.lastViewedAt != nil || regular[$0].userState.isPlayed }
            .max { (date(regular[$0]), $0) < (date(regular[$1]), $1) }
        guard let last else { return regular.first }
        if regular[last].userState.viewOffset > 0 { return regular[last] }
        return regular[last...].first { !$0.userState.isPlayed }
    }
}

nonisolated extension MediaItem {
    /// This title with another watch state, and for a season another count.
    func with(state: MediaUserState, progress: ChildProgress? = nil) -> MediaItem {
        var item = self
        item.userState = state
        if let progress { item.childProgress = progress }
        return item
    }
}

/// What the lists said of each title: enough to find it on the other server once its own stops answering.
nonisolated final class KnownTitles: Sendable {
    static let shared = KnownTitles()

    struct Known: Sendable, Equatable {
        let kind: MediaKind
        let ids: [String: String]
        /// An episode's or a season's show, and their numbers.
        var show: MediaItemRef?
        var season: Int?
        var episode: Int?
    }

    private let titles = Mutex<[MediaItemRef: Known]>([:])
    private static let limit = 20_000

    subscript(ref: MediaItemRef) -> Known? { titles.withLock { $0[ref] } }

    func learn(_ ref: MediaItemRef, kind: MediaKind, ids: [String: String]) {
        guard !ids.isEmpty else { return }
        titles.withLock { $0[ref] = Known(kind: kind, ids: ids) }
    }

    /// Emby's alone: only its servers are joined.
    func learn(_ items: [MediaItem]) {
        let known = items.compactMap { item -> (MediaItemRef, Known)? in
            guard MediaProviderKind(providerID: item.ref.providerID) == .emby else { return nil }
            let show = item.kind == .episode ? item.grandparentRef : item.kind == .season ? item.parentRef : nil
            guard item.externalIDs?.isEmpty == false || show != nil else { return nil }
            return (item.ref, Known(kind: item.kind, ids: item.externalIDs ?? [:], show: show,
                                    season: item.seasonNumber, episode: item.episodeNumber))
        }
        guard !known.isEmpty else { return }
        titles.withLock { titles in
            if titles.count + known.count > Self.limit { titles = [:] }
            for (ref, title) in known { titles[ref] = title }
        }
    }
}
