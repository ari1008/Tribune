// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//
//  TopShelfFeed.swift
//  Rivulet
//
//  What the Apple TV Home Screen shows above the apps. The poster row: every server's Continue Watching in one list,
//  most recently watched first, then Recently Added (alone when there is none). The full screen slides (`TopShelfSlides`)
//  add suggestions. Both stores call `refresh` when their row changes.
//

import Foundation

@MainActor
enum TopShelfFeed {
    /// The poster row's.
    static let limit = 10

    /// The refresh asked for last is the one that writes.
    private static var lastRefresh = 0

    static func refresh() async {
        lastRefresh += 1
        let refresh = lastRefresh
        let auth = PlexAuthManager.shared
        let profiles = PlexUserProfileManager.shared
        // The Home screen row sits outside the PIN gate (a remembered PIN reopens it unasked).
        guard !auth.relocksOnLaunch || profiles.selectedUser.map(profiles.hasRememberedPin(for:)) ?? false else {
            DiagLog.notice(.topShelf, "Cleared: profile relocks and its PIN is not remembered")
            TopShelfCache.shared.clear()
            return
        }
        // Until a Home profile is entered there is no Plex row to show; keep the last one.
        guard !auth.isContentWithheld else {
            DiagLog.notice(.topShelf, "Skipped: content withheld until a profile is entered")
            return
        }
        let viewers = ViewerStore.shared
        let person = viewers.activeID
        // A code keeps what its owner watches from the rest of the home, on the Home Screen too.
        let hidesWatching = viewers.active?.code != nil
        let serverURL = auth.selectedServerURL
        let token = auth.selectedServerToken
        var plex: [TopShelfItem] = []
        // Top Shelf shows the rows Home shows: a row hidden in Settings > Home Rows stays off it.
        let cwHub = PlexDataStore.shared.continueWatchingHub
        if let serverURL, let token, !HomeRowSettings.isHidden(cwHub?.hubIdentifier) {
            // /hubs/continueWatching, as the in-app row uses. The global /hubs drops movies (#194).
            plex = TopShelfMapper.items(from: cwHub?.Metadata ?? [],
                                        serverURL: serverURL, token: token, limit: limit * 2)
        }
        let serverStore = ServerDataStore.shared
        let sources = serverStore.sources
        let users = MediaProviderRegistry.shared.secondaryProviders.map(\.sessionKey)
        let otherRows = serverStore.visibleHomeRows.filter(\.isContinueWatching).map(\.items)
        var others = otherRows.flatMap { TopShelfMapper.items(from: $0, limit: limit * 2) }
        // The same title on two servers or in two libraries is one card, as in Home's row.
        let primaryID = MediaProviderRegistry.shared.plexProvider?.id
        let primaryRow = primaryID == nil ? [] : PlexDataStore.shared.homeItems.first(where: \.isContinueWatching)?.items ?? []
        let cards = ContinueWatchingRow.shared.cards([primaryRow] + otherRows, identity: { $0.identity ?? [] },
                                                     showKey: \.showKey, watched: \.userState.lastViewedAt)
        if otherRows.isEmpty {
            // The hub can hold more than Home's row, so one server only drops the merged copies.
            let copies = Set(cards.flatMap(\.others).map(\.ref))
            plex.removeAll { item in primaryID.map { copies.contains(MediaItemRef(providerID: $0, itemID: item.ratingKey)) } ?? false }
        } else {
            let shown = Set(cards.map(\.item.ref))
            plex.removeAll { item in primaryID.map { !shown.contains(MediaItemRef(providerID: $0, itemID: item.ratingKey)) } ?? false }
            others.removeAll { !shown.contains(MediaItemRef(providerID: $0.serverIdentifier, itemID: $0.ratingKey)) }
        }
        if hidesWatching { (plex, others) = ([], []) }

        var row = TopShelfMapper.merge(plex, others, limit: limit)
        let source = row.isEmpty ? "Recently Added" : "Continue Watching"
        var recent = recentlyAdded(serverURL: serverURL, token: token)
        // No Continue Watching anywhere: Recently Added leads, and the carousel shows it.
        if row.isEmpty {
            row = recent
            recent = []
        }
        let cwKeys = Set(row.map(\.ratingKey))
        recent.removeAll { cwKeys.contains($0.ratingKey) }
        DiagLog.notice(.topShelf, "Refresh: \(row.count) items from \(source), \(recent.count) recently added (plex cw \(plex.count), other cw \(others.count))")
        TopShelfCache.shared.writeItems(row, sectionTitle: source, recent: recent)
        guard TopShelfCache.shared.fullScreen else {
            // None left behind for whoever turns them on again.
            TopShelfCache.shared.writeSlides([])
            return
        }

        let picks = TopShelfSlides.pick(continuing: hidesWatching ? [] : cards.map(\.item), new: newTitles(),
                                        suggested: await suggestions(person: person))
        guard refresh == lastRefresh else { return }
        let slides = await TopShelfComposer.composite(items: TopShelfSlides.items(for: picks, plexServerURL: serverURL))
        guard refresh == lastRefresh else { return }
        // A profile or server user changed, locked or signed out meanwhile.
        guard auth.selectedServerToken == token, serverStore.sources == sources, viewers.activeID == person,
              MediaProviderRegistry.shared.secondaryProviders.map(\.sessionKey) == users else {
            DiagLog.notice(.topShelf, "Dropped: profile or sources changed while composing")
            return
        }
        DiagLog.notice(.topShelf, "Slides: \(slides.compactMap(\.reason?.rawValue).joined(separator: ", ")), \(slides.filter { $0.compositeFileName != nil }.count) composites")
        TopShelfCache.shared.writeSlides(slides)
    }

    // MARK: - Slides

    /// The newest titles of the Recently Added rows Home shows, one per title.
    private static func newTitles() -> [MediaItem] {
        let plexRows = MediaProviderRegistry.shared.plexProvider == nil ? [] : PlexDataStore.shared.homeItems
        let rows = (plexRows + ServerDataStore.shared.visibleHomeRows).filter {
            !$0.isContinueWatching && JoinedTitles.isRecentlyAdded(rowID: $0.hubIdentifier ?? $0.id)
        }
        return JoinedTitles.oncePerTitle(JoinedTitles.newestFirst(rows.map(\.items)),
                                         servers: MediaProviderRegistry.shared.joinedServers, keys: JoinedTitles.showKeys(of:))
    }

    /// From the libraries Home shows.
    private static func suggestions(person: String) async -> [MediaItem] {
        let servers = ServerDataStore.shared
        var trending = servers.visibleTrending
        var libraries = servers.visibleLibraries.filter { $0.isPinnedToHome && ServerDataStore.homeRowKinds.contains($0.kind) }
        let auth = PlexAuthManager.shared
        if let id = MediaProviderRegistry.shared.plexProvider?.id, let serverURL = auth.selectedServerURL, let token = auth.selectedServerToken {
            let shown = PlexDataStore.shared.librariesPinnedToHome
            let hero = PlexLibraryVisibilityFilter.filter(PlexDataStore.shared.getCachedHeroItems(forLibrary: "home") ?? [],
                                                          toLibraryKeys: shown.map(\.key))
            trending.insert(hero.map { PlexMediaMapper.item($0, providerID: id, serverURL: serverURL, authToken: token) }, at: 0)
            libraries = shown.map { PlexMediaMapper.library($0, providerID: id) }.filter { ServerDataStore.homeRowKinds.contains($0.kind) } + libraries
        }
        return await TopShelfSuggestions.shared.items(trending: trending, libraries: libraries, person: person)
    }

    // MARK: - Poster row

    /// Newest unwatched titles from the selected Plex server's loaded library hubs and the
    /// other servers' Recently Added rows.
    private static func recentlyAdded(serverURL: String?, token: String?) -> [TopShelfItem] {
        var plex: [TopShelfItem] = []
        var plexKeys = Set<String>()
        let joins = !MediaProviderRegistry.shared.joinedServers.isEmpty
        if let serverURL, let token {
            let store = PlexDataStore.shared
            let metadata = store.librariesPinnedToHome
                .flatMap { store.homeHubs(forLibraryKey: $0.key) }
                .filter { !HomeRowSettings.isHidden($0.hubIdentifier) }
                .filter { ($0.hubIdentifier ?? "").lowercased().contains("recentlyadded") }
                .flatMap { $0.Metadata ?? [] }
            if joins {
                let items = metadata.map { PlexMediaMapper.item($0, providerID: "", serverURL: serverURL, authToken: token) }
                plexKeys = Set(items.flatMap(JoinedTitles.showKeys(of:)))
            }
            plex = TopShelfMapper.recentlyAddedItems(from: metadata, serverURL: serverURL, token: token, limit: limit * 2)
        }
        let others = ServerDataStore.shared.visibleHomeRows
            .filter { $0.id.hasSuffix(".recentlyAdded") }
            // A music library's row lists albums, which Top Shelf leaves out as it does Plex's.
            .flatMap { TopShelfMapper.items(from: $0.items.filter { !$0.userState.isPlayed && $0.isMusic != true
                && plexKeys.isDisjoint(with: JoinedTitles.showKeys(of: $0)) },
                                            limit: limit * 2) }
        return TopShelfMapper.merge(plex, others, limit: limit)
    }
}
