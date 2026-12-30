// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation

/// A server beside the others signed in, whatever their kinds: the same server, with what the others know of the same titles. A show has
/// the seasons and episodes of all of them, a title is watched once any of them says so, and when this server does not
/// answer, the copy another one has takes over. Every item keeps the server it is on, so playing it, its resume point
/// and its watched mark stay between the app and that server: nothing is copied from one server to another.
final class JoinedProvider: MediaProvider, @unchecked Sendable {
    struct Limits {
        /// How long this server has before a copy elsewhere is tried. It still answers when there is none.
        var patience = Duration.seconds(8)
        /// How much later than this server's own the others' part of an answer may come.
        var grace = Duration.seconds(2)
        /// How long this server has for a list that is shown beside another server's.
        var list = Duration.seconds(10)
    }

    let base: any MediaProvider
    /// The other servers as this person sees them, in the preferred order.
    private let others: () -> [any MediaProvider]
    private let reach: ServerReach
    private let limits: Limits

    nonisolated let id: String
    nonisolated let kind: MediaProviderKind
    nonisolated let displayName: String

    init(_ base: any MediaProvider, others: @escaping () -> [any MediaProvider], reach: ServerReach, limits: Limits = Limits()) {
        self.base = base
        self.others = others
        self.reach = reach
        self.limits = limits
        id = base.id
        kind = base.kind
        displayName = base.displayName
    }

    // MARK: - The same title elsewhere

    private struct Copy: Sendable {
        let provider: any MediaProvider
        let item: MediaItem
    }

    private var titleCopies: [String: (copies: [Copy], at: Date)] = [:]
    private static let copyLifetime: TimeInterval = 300

    /// A film or a show on the other servers, by its ids.
    private func copies(kind: MediaKind, ids: [String: String], name: String?) async -> [Copy] {
        guard kind == .movie || kind == .show else { return [] }
        let keys = JoinedTitles.keys(kind: kind, ids: ids)
        guard !keys.isEmpty else { return [] }
        let key = keys.joined(separator: ",")
        if let known = titleCopies[key], Date.now.timeIntervalSince(known.at) < Self.copyLifetime { return known.copies }
        let title = TitleMatch(kind: kind, externalIDs: ids.filter { ["tmdb", "imdb", "tvdb"].contains($0.key) }, plexGUID: nil)
        let servers = others()
        let answers = await withTaskGroup(of: (Int, [MediaItem]?).self) { group in
            for (index, server) in servers.enumerated() where !reach.isResting(server.id) {
                group.addTask { (index, await self.ask(server) { try await Self.owned(title, name: name, on: server) }) }
            }
            return await group.reduce(into: [Int: [MediaItem]]()) { $0[$1.0] = $1.1 }
        }
        let copies = servers.indices.flatMap { index in
            (answers[index] ?? []).filter { title.matches(kind: $0.kind, ids: $0.externalIDs ?? [:]) }
                .map { Copy(provider: servers[index], item: $0) }
        }
        KnownTitles.shared.learn(copies.map(\.item))
        if answers.count == servers.count { titleCopies[key] = (copies, .now) }
        return copies
    }

    /// The server's copy of a title. Plex finds one by its ids only through plex.tv, which may not know it or not answer:
    /// then by its name, keeping what has the ids.
    static func owned(_ title: TitleMatch, name: String?, on server: any MediaProvider) async throws -> [MediaItem] {
        let owned = Result { try await server.ownedItems(matching: [title], limit: 1) }
        guard server.kind == .plex, let name, (try? owned.get())?.isEmpty != false else { return try owned.get() }
        if case .failure(let error) = owned, error.isUnreachableServer { throw error }
        let named = try await server.search(name).filter { $0.kind == title.kind }
        if let copy = named.first(where: { title.matches(kind: $0.kind, ids: $0.externalIDs ?? [:]) }) { return [copy] }
        // A search can leave the ids out: the title's own page has them.
        for item in named.filter({ JoinedTitles.sharedIDs($0.externalIDs ?? [:]).isEmpty }).prefix(5) {
            let ids = try await server.fullDetail(for: item.ref).externalIDs
            guard title.matches(kind: item.kind, ids: ids) else { continue }
            var copy = item
            copy.externalIDs = ids
            return [copy]
        }
        return []
    }

    /// `ref` on the other servers: a film or a show by its ids, a season or an episode by its show's and its number.
    private func copies(of ref: MediaItemRef) async -> [Copy] {
        guard let known = KnownTitles.shared[ref] else { return [] }
        guard let show = known.show else { return await copies(kind: known.kind, ids: known.ids, name: known.title) }
        guard let season = known.season, let show = KnownTitles.shared[show] else { return [] }
        let shows = await copies(kind: .show, ids: show.ids, name: show.title)
        return await withTaskGroup(of: (Int, Copy?).self) { group in
            for (index, show) in shows.enumerated() {
                group.addTask {
                    let list = await self.ask(show.provider) {
                        known.kind == .season ? try await show.provider.children(of: show.item.ref)
                            : try await show.provider.allEpisodes(of: show.item.ref)
                    }
                    let item = list?.first {
                        $0.kind == known.kind && $0.seasonNumber == season && $0.episodeNumber == known.episode
                    }
                    return (index, item.map { Copy(provider: show.provider, item: $0) })
                }
            }
            let found = await group.reduce(into: [Int: Copy]()) { $0[$1.0] = $1.1 }
            return shows.indices.compactMap { found[$0] }
        }
    }

    /// Another server's answer. A failure costs only that server's part.
    private func ask<T: Sendable>(_ server: any MediaProvider, _ work: @escaping @Sendable () async throws -> T) async -> T? {
        switch await Result { try await work() } {
        case .success(let answer):
            reach.answered(server.id)
            return answer
        case .failure(let error):
            if error.isUnreachableServer { reach.failed(server.id) }
            return nil
        }
    }

    // MARK: - Asking this server

    /// `task`'s value, or nil once `limit` has passed. The task goes on.
    nonisolated static func value<T: Sendable>(of task: Task<T, Never>, within limit: Duration) async -> T? {
        let (answers, continuation) = AsyncStream.makeStream(of: T?.self)
        let waiting = Task { continuation.yield(await task.value) }
        let clock = Task {
            try? await Task.sleep(for: limit)
            continuation.yield(nil)
        }
        defer {
            waiting.cancel()
            clock.cancel()
        }
        for await answer in answers { return answer }
        return nil
    }

    /// This server's answer about `ref`, or that of a copy when it cannot be reached or stays silent.
    private func answer<T: Sendable>(for ref: MediaItemRef, _ own: @escaping @Sendable () async throws -> T,
                                     elsewhere: @escaping @Sendable (Copy) async throws -> T) async throws -> T {
        let asked = Task { await Result { try await own() } }
        return try await withTaskCancellationHandler {
            let answered = await Self.value(of: asked, within: reach.isResting(id) ? .milliseconds(200) : limits.patience)
            try Task.checkCancellation()
            switch answered {
            case .success(let answer)?:
                reach.answered(id)
                return answer
            case .failure(let error)? where !error.isUnreachableServer:
                throw error
            default:
                reach.failed(id)
            }
            for copy in await copies(of: ref) {
                if let answer = await ask(copy.provider, { try await elsewhere(copy) }) {
                    asked.cancel()
                    return answer
                }
            }
            let late = try await asked.value.get()
            reach.answered(id)
            return late
        } onCancel: {
            asked.cancel()
        }
    }

    /// A list shown beside the other servers': this one is left out for a while once it fails to answer in time.
    private func inTime<T: Sendable>(_ own: @escaping @Sendable () async throws -> T) async throws -> T {
        guard !reach.isResting(id) else { throw MediaProviderError.unreachable }
        let asked = Task { await Result { try await own() } }
        return try await withTaskCancellationHandler {
            guard let answered = await Self.value(of: asked, within: limits.list) else {
                asked.cancel()
                try Task.checkCancellation()
                reach.failed(id)
                throw MediaProviderError.unreachable
            }
            switch answered {
            case .success(let answer):
                reach.answered(id)
                return answer
            case .failure(let error):
                if error.isUnreachableServer { reach.failed(id) }
                throw error
            }
        } onCancel: {
            asked.cancel()
        }
    }

    private func learned(_ items: [MediaItem]) -> [MediaItem] {
        KnownTitles.shared.learn(items)
        return items
    }

    private func learned(_ hubs: [MediaHub]) -> [MediaHub] {
        hubs.forEach { KnownTitles.shared.learn($0.items) }
        return hubs
    }

    private func learned(_ page: PagedResult<MediaItem>) -> PagedResult<MediaItem> {
        KnownTitles.shared.learn(page.items)
        return page
    }

    // MARK: - Seasons and episodes

    func children(of itemRef: MediaItemRef) async throws -> [MediaItem] {
        let early = KnownTitles.shared[itemRef]
        let theirs = early.map { known in Task { await self.childrenElsewhere(of: itemRef, known) } }
        let own = learned(try await answer(for: itemRef) { [base] in try await base.children(of: itemRef) } elsewhere: { copy in
            try await copy.provider.children(of: copy.item.ref)
        })
        if own.first?.ref.providerID != id, !own.isEmpty { return own }
        if let theirs { return JoinedTitles.byNumber(own, await Self.value(of: theirs, within: limits.grace) ?? []) }
        // Opened from somewhere no list told of it: its children say what it is.
        guard let first = own.first, let show = first.kind == .season ? itemRef : first.kind == .episode ? first.grandparentRef : nil else { return own }
        if KnownTitles.shared[show] == nil { await learnTitle(show) }
        let known = KnownTitles.Known(kind: first.kind == .season ? .show : .season, ids: KnownTitles.shared[show]?.ids ?? [:],
                                      title: KnownTitles.shared[show]?.title,
                                      show: first.kind == .season ? nil : show, season: first.seasonNumber)
        let late = Task { await self.childrenElsewhere(of: itemRef, known) }
        return JoinedTitles.byNumber(own, await Self.value(of: late, within: limits.grace) ?? [])
    }

    private func childrenElsewhere(of ref: MediaItemRef, _ known: KnownTitles.Known) async -> [MediaItem] {
        guard known.kind == .show || known.kind == .season else { return [] }
        let show = known.show ?? ref
        if known.kind == .season, KnownTitles.shared[show] == nil { await learnTitle(show) }
        let title = known.kind == .show ? known : KnownTitles.shared[show]
        var found: [MediaItem] = []
        for copy in await copies(kind: .show, ids: title?.ids ?? [:], name: title?.title) {
            let provider = copy.provider, theirShow = copy.item.ref
            let list = await ask(provider) {
                known.kind == .show ? try await provider.children(of: theirShow)
                    : try await provider.allEpisodes(of: theirShow).filter { $0.seasonNumber == known.season }
            }
            found = JoinedTitles.byNumber(found, list ?? [])
        }
        return learned(found)
    }

    /// Asks this server what `ref` is, for a title no list named.
    private func learnTitle(_ ref: MediaItemRef) async {
        guard !reach.isResting(id), let detail = try? await base.fullDetail(for: ref) else { return }
        learn(detail)
    }

    private func learn(_ detail: MediaItemDetail) {
        KnownTitles.shared.learn([detail.item])
        guard !detail.externalIDs.isEmpty, detail.item.kind == .movie || detail.item.kind == .show else { return }
        KnownTitles.shared.learn(detail.item.ref, kind: detail.item.kind, ids: detail.externalIDs, title: detail.item.title)
    }

    func allEpisodes(of showRef: MediaItemRef) async throws -> [MediaItem] {
        let theirs = Task { await self.episodesElsewhere(of: showRef) }
        let own = learned(try await answer(for: showRef) { [base] in try await base.allEpisodes(of: showRef) } elsewhere: { copy in
            try await copy.provider.allEpisodes(of: copy.item.ref)
        })
        guard own.first?.ref.providerID == id || own.isEmpty else { return own }
        return JoinedTitles.byNumber(own, await Self.value(of: theirs, within: limits.grace) ?? [])
    }

    private func episodesElsewhere(of show: MediaItemRef) async -> [MediaItem] {
        if KnownTitles.shared[show] == nil { await learnTitle(show) }
        var found: [MediaItem] = []
        for copy in await copies(of: show) {
            found = JoinedTitles.byNumber(found, await ask(copy.provider) { try await copy.provider.allEpisodes(of: copy.item.ref) } ?? [])
        }
        return learned(found)
    }

    // MARK: - Detail

    /// With the furthest watch state of its copies, and for a show what comes next on any server.
    func fullDetail(for itemRef: MediaItemRef) async throws -> MediaItemDetail {
        let isKnown = KnownTitles.shared[itemRef] != nil
        let early = isKnown ? Task { await self.elsewhere(itemRef) } : nil
        var detail = try await answer(for: itemRef) { [base] in try await base.fullDetail(for: itemRef) } elsewhere: { copy in
            try await copy.provider.fullDetail(for: copy.item.ref)
        }
        learn(detail)
        guard detail.item.ref == itemRef else { return detail }
        let theirs = await Self.value(of: early ?? Task { await self.elsewhere(itemRef) }, within: limits.grace) ?? Elsewhere()
        for state in theirs.states { detail.item.userState = JoinedTitles.state(detail.item.userState, state) }
        if detail.item.kind == .show, !theirs.episodes.isEmpty, let own = try? await base.allEpisodes(of: itemRef) {
            let episodes = JoinedTitles.byNumber(learned(own), theirs.episodes)
            let played = episodes.count { $0.userState.isPlayed }
            detail.nextEpisode = JoinedTitles.next(in: episodes)
            detail.item.childProgress = ChildProgress(played: played, total: episodes.count)
            let state = detail.item.userState
            detail.item.userState = MediaUserState(isPlayed: played == episodes.count, viewOffset: state.viewOffset,
                                                   isFavorite: state.isFavorite, lastViewedAt: state.lastViewedAt)
        }
        return detail
    }

    private struct Elsewhere: Sendable {
        var states: [MediaUserState] = []
        /// A show's.
        var episodes: [MediaItem] = []
    }

    private func elsewhere(_ ref: MediaItemRef) async -> Elsewhere {
        let states = await copies(of: ref).map(\.item.userState)
        guard !states.isEmpty, KnownTitles.shared[ref]?.kind == .show else { return Elsewhere(states: states) }
        return Elsewhere(states: states, episodes: await episodesElsewhere(of: ref))
    }

    func themeVideoURL(for itemRef: MediaItemRef) async throws -> URL? { try await base.themeVideoURL(for: itemRef) }
    func themeSong(for itemRef: MediaItemRef) async throws -> ThemeSong? { try await base.themeSong(for: itemRef) }
    func contentAdvisory(for ref: MediaItemRef) async throws -> ContentAdvisory? { try await base.contentAdvisory(for: ref) }

    func related(for ref: MediaItemRef, kind: MediaKind) async throws -> RelatedContent {
        try await answer(for: ref) { [base] in try await base.related(for: ref, kind: kind) } elsewhere: { copy in
            try await copy.provider.related(for: copy.item.ref, kind: kind)
        }
    }

    func moreLikeThis(for ref: MediaItemRef, kind: MediaKind) async throws -> [MediaItem] {
        learned(try await answer(for: ref) { [base] in try await base.moreLikeThis(for: ref, kind: kind) } elsewhere: { copy in
            try await copy.provider.moreLikeThis(for: copy.item.ref, kind: kind)
        })
    }

    // MARK: - Playback

    /// `item`, or its copy on a server that answers when its own cannot be reached. For Plex, whose players ask their
    /// server themselves: what this reads is the answer they then share (`RecentReads`), so a press waits for nothing more.
    func playable(_ item: MediaItem) async -> MediaItem {
        let answered = try? await answer(for: item.ref) { [base] in
            _ = try await base.fullDetail(for: item.ref)
            return item
        } elsewhere: { copy in
            try await copy.provider.fullDetail(for: copy.item.ref).item
        }
        return answered ?? item
    }

    /// The copy that plays instead of a title whose server did not answer: its server gets the progress.
    private var standIns: [MediaItemRef: Copy] = [:]

    private func player(of ref: MediaItemRef) -> (provider: any MediaProvider, ref: MediaItemRef) {
        standIns[ref].map { ($0.provider, $0.item.ref) } ?? (base, ref)
    }

    private func stream(of ref: MediaItemRef, _ own: @escaping @Sendable () async throws -> StreamInfo,
                        elsewhere: @escaping @Sendable (Copy) async throws -> StreamInfo) async throws -> StreamInfo {
        let answer = try await answer(for: ref) { (try await own(), nil as Copy?) } elsewhere: { (try await elsewhere($0), $0) }
        standIns[ref] = answer.1
        return answer.0
    }

    func resolveStream(for itemRef: MediaItemRef, sourceID: String?, maxBitrate: Int?) async throws -> StreamInfo {
        try await stream(of: itemRef) { [base] in
            try await base.resolveStream(for: itemRef, sourceID: sourceID, maxBitrate: maxBitrate)
        } elsewhere: { copy in
            try await copy.provider.resolveStream(for: copy.item.ref, sourceID: nil, maxBitrate: maxBitrate)
        }
    }

    func resolveStream(for itemRef: MediaItemRef, sourceID: String?, maxBitrate: Int?, startTime: TimeInterval) async throws -> StreamInfo {
        try await stream(of: itemRef) { [base] in
            try await base.resolveStream(for: itemRef, sourceID: sourceID, maxBitrate: maxBitrate, startTime: startTime)
        } elsewhere: { copy in
            try await copy.provider.resolveStream(for: copy.item.ref, sourceID: nil, maxBitrate: maxBitrate, startTime: startTime)
        }
    }

    func transcodeStream(for itemRef: MediaItemRef, sourceID: String?, startTime: TimeInterval, maxBitrate: Int?,
                         audioStreamIndex: Int?, subtitleStreamIndex: Int?) async throws -> StreamInfo {
        let player = player(of: itemRef)
        return try await player.provider.transcodeStream(for: player.ref, sourceID: sourceID, startTime: startTime, maxBitrate: maxBitrate,
                                                         audioStreamIndex: audioStreamIndex, subtitleStreamIndex: subtitleStreamIndex)
    }

    func progressReporter(for itemRef: MediaItemRef, sourceID: String?, playSessionID: String?) -> any ProgressReporter {
        let player = player(of: itemRef)
        return player.provider.progressReporter(for: player.ref, sourceID: sourceID, playSessionID: playSessionID)
    }

    func playbackExtras(for itemRef: MediaItemRef, sourceID: String?) async -> PlaybackExtras {
        let player = player(of: itemRef)
        return await player.provider.playbackExtras(for: player.ref, sourceID: sourceID)
    }

    func scrubPreviews(for itemRef: MediaItemRef, sourceID: String?) async -> (any ScrubPreviewSource)? {
        let player = player(of: itemRef)
        return await player.provider.scrubPreviews(for: player.ref, sourceID: sourceID)
    }

    func setSelectedAudioTrack(_ trackID: String, source sourceID: String, of itemRef: MediaItemRef) async throws {
        let player = player(of: itemRef)
        try await player.provider.setSelectedAudioTrack(trackID, source: sourceID, of: player.ref)
    }

    func setSelectedSubtitleTrack(_ trackID: String?, source sourceID: String, of itemRef: MediaItemRef) async throws {
        let player = player(of: itemRef)
        try await player.provider.setSelectedSubtitleTrack(trackID, source: sourceID, of: player.ref)
    }

    // MARK: - Watch state

    /// On the server that plays it alone: one of them saying so is enough for the title to show as watched.
    func markPlayed(_ itemRef: MediaItemRef) async throws {
        let player = player(of: itemRef)
        try await player.provider.markPlayed(player.ref)
    }

    func updateProgress(_ itemRef: MediaItemRef, position: TimeInterval) async throws {
        let player = player(of: itemRef)
        try await player.provider.updateProgress(player.ref, position: position)
    }

    /// Also where another server has it watched, or the mark would come back from there.
    func markUnplayed(_ itemRef: MediaItemRef) async throws {
        try await base.markUnplayed(itemRef)
        for copy in await copies(of: itemRef) where copy.item.userState.isPlayed || copy.item.childProgress?.played ?? 0 > 0 {
            _ = await ask(copy.provider) { try await copy.provider.markUnplayed(copy.item.ref) }
        }
        titleCopies = [:]
    }

    /// Taking a favorite away reaches the copies too, for the same reason.
    func setFavorite(_ favorite: Bool, for ref: MediaItemRef) async throws {
        try await base.setFavorite(favorite, for: ref)
        guard !favorite else { return }
        for copy in await copies(of: ref) where copy.item.userState.isFavorite {
            _ = await ask(copy.provider) { try await copy.provider.setFavorite(false, for: copy.item.ref) }
        }
        titleCopies = [:]
    }

    func removeFromContinueWatching(_ item: MediaItem) async throws { try await base.removeFromContinueWatching(item) }
    func canRemoveFromContinueWatching(_ item: MediaItem) -> Bool { base.canRemoveFromContinueWatching(item) }

    // MARK: - Lists beside another server's

    func search(_ query: String) async throws -> [MediaItem] {
        learned(try await inTime { [base] in try await base.search(query) })
    }

    func search(_ query: String, inLibraries libraryIDs: [String]) async throws -> [MediaItem] {
        learned(try await inTime { [base] in try await base.search(query, inLibraries: libraryIDs) })
    }

    func searchHits(_ query: String, inLibraries libraryIDs: [String]?) async throws -> SearchHits {
        let hits = try await inTime { [base] in try await base.searchHits(query, inLibraries: libraryIDs) }
        KnownTitles.shared.learn(hits.titles + hits.shelves.flatMap(\.items))
        return hits
    }

    func ownedItems(matching titles: [TitleMatch], limit: Int) async throws -> [MediaItem] {
        learned(try await inTime { [base] in try await base.ownedItems(matching: titles, limit: limit) })
    }

    func favorites(in library: MediaLibrary, limit: Int) async throws -> [MediaItem] {
        learned(try await inTime { [base] in try await base.favorites(in: library, limit: limit) })
    }

    func trending(in library: MediaLibrary, from trending: [TMDBListItem], limit: Int) async throws -> [MediaItem] {
        learned(try await inTime { [base] in try await base.trending(in: library, from: trending, limit: limit) })
    }

    // MARK: - This server's own

    var connectionState: ConnectionState { base.connectionState }
    var accountID: String? { base.accountID }
    var opensOneStream: Bool { base.opensOneStream }
    var supportsFavorites: Bool { base.supportsFavorites }
    var supportsWatchlist: Bool { base.supportsWatchlist }
    var supportsPlaylists: Bool { base.supportsPlaylists }

    func libraries() async throws -> [MediaLibrary] { try await base.libraries() }

    func items(in library: MediaLibrary, sort: SortOption, page: Page) async throws -> PagedResult<MediaItem> {
        learned(try await base.items(in: library, sort: sort, page: page))
    }

    func items(in library: MediaLibrary, sort: SortOption, filter: LibraryFilter, page: Page) async throws -> PagedResult<MediaItem> {
        learned(try await base.items(in: library, sort: sort, filter: filter, page: page))
    }

    func filterOptions(in library: MediaLibrary) async throws -> LibraryFilterOptions { try await base.filterOptions(in: library) }
    func sortOptions(for kind: MediaLibrary.LibraryKind) -> [LibrarySortOption] { base.sortOptions(for: kind) }
    func letterCounts(in library: MediaLibrary) async throws -> [PlexFirstCharacter] { try await base.letterCounts(in: library) }

    func catalogEntries(in library: MediaLibrary, page: Page) async throws -> PagedResult<CatalogEntry> {
        let entries = try await base.catalogEntries(in: library, page: page)
        KnownTitles.shared.learn(entries.items.map(\.item))
        return entries
    }

    func startedShows(in library: MediaLibrary) async throws -> Set<String>? { try await base.startedShows(in: library) }

    func shuffledItems(in library: MediaLibrary, unwatchedOnly: Bool, limit: Int) async throws -> [MediaItem] {
        learned(try await base.shuffledItems(in: library, unwatchedOnly: unwatchedOnly, limit: limit))
    }


    /// With the titles the same name has on the other servers.
    func filmography(of person: MediaPerson) async throws -> [FilmographyEntry] {
        let theirs = Task { await self.filmographyElsewhere(of: person) }
        let own = try await base.filmography(of: person)
        let all = own + (await Self.value(of: theirs, within: limits.grace) ?? [])
        let entries = Dictionary(all.map { ($0.item.ref, $0) }, uniquingKeysWith: { first, _ in first })
        return JoinedTitles.oncePerTitle(all.map(\.item), servers: [id] + others().map(\.id)).compactMap { entries[$0.ref] }
    }

    private func filmographyElsewhere(of person: MediaPerson) async -> [FilmographyEntry] {
        var found: [FilmographyEntry] = []
        let name = SearchRank.normalized(person.name)
        for server in others() where !reach.isResting(server.id) {
            let hits = await ask(server) { try await server.searchHits(person.name, inLibraries: nil) }
            guard let same = hits?.people.first(where: { SearchRank.normalized($0.name) == name }) else { continue }
            found += await ask(server) { try await server.filmography(of: same) } ?? []
        }
        return found
    }

    func biography(of person: MediaPerson) async -> String? { await base.biography(of: person) }
    func strayEpisodes(of showRef: MediaItemRef) async -> [MediaItem] { learned(await base.strayEpisodes(of: showRef)) }

    func listsEpisodesWithoutFiles(of showRef: MediaItemRef, seasonNumber: Int?) async -> Bool {
        await base.listsEpisodesWithoutFiles(of: showRef, seasonNumber: seasonNumber)
    }

    func collections(in library: MediaLibrary) async throws -> [MediaItem] { try await base.collections(in: library) }
    func collectionItems(_ collection: MediaItemRef) async throws -> [MediaItem] { learned(try await base.collectionItems(collection)) }

    func continueWatching(limit: Int) async throws -> [MediaItem] { learned(try await base.continueWatching(limit: limit)) }
    func recentlyAdded(limit: Int) async throws -> [MediaItem] { learned(try await base.recentlyAdded(limit: limit)) }
    func hubs() async throws -> [MediaHub] { learned(try await base.hubs()) }
    func hubs(in library: MediaLibrary) async throws -> [MediaHub] { learned(try await base.hubs(in: library)) }
    func promotedHubs(in libraries: [MediaLibrary]) async throws -> [String: [MediaHub]] {
        try await base.promotedHubs(in: libraries).mapValues { learned($0) }
    }
    func recentlyAddedHub(in library: MediaLibrary) async throws -> MediaHub? {
        let hub = try await base.recentlyAddedHub(in: library)
        KnownTitles.shared.learn(hub?.items ?? [])
        return hub
    }
    func hubPage(_ hub: MediaHub, page: Page) async throws -> PagedResult<MediaItem> { learned(try await base.hubPage(hub, page: page)) }

    func imageURL(_ url: URL, width: Int, height: Int) -> URL { base.imageURL(url, width: width, height: height) }
    func logoURL(for item: MediaItem) async -> URL? { await base.logoURL(for: item) }

    /// Continue Watching asks for the ids of its shows here, which is how an episode's show is known by name of catalogue.
    func showIdentityKeys(for showIDs: [String]) async -> [String: [String]] {
        let keys = await base.showIdentityKeys(for: showIDs)
        for (show, keys) in keys {
            let ids = keys.map { $0.split(separator: ":", maxSplits: 2).map(String.init) }.filter { $0.count == 3 }.map { ($0[1], $0[2]) }
            KnownTitles.shared.learn(MediaItemRef(providerID: id, itemID: show), kind: .show, ids: Dictionary(ids, uniquingKeysWith: { a, _ in a }))
        }
        return keys
    }


    func refreshMetadata(_ itemRef: MediaItemRef) async throws { try await base.refreshMetadata(itemRef) }
    func canRefreshMetadata() async -> Bool { await base.canRefreshMetadata() }
    func canDeleteMedia() async -> Bool { await base.canDeleteMedia() }
    func deleteMedia(_ itemRef: MediaItemRef) async throws { try await base.deleteMedia(itemRef) }
    func deleteConfirmation(for item: MediaItem) async -> String { await base.deleteConfirmation(for: item) }

    func canSearchSubtitles() async -> Bool { await base.canSearchSubtitles() }
    func searchSubtitles(for ref: MediaItemRef, language: String) async throws -> [SubtitleSearchResult] {
        try await base.searchSubtitles(for: ref, language: language)
    }
    func downloadSubtitle(_ result: SubtitleSearchResult, for ref: MediaItemRef) async throws {
        try await base.downloadSubtitle(result, for: ref)
    }

    func isOnWatchlist(_ ref: MediaItemRef) async -> Bool { await base.isOnWatchlist(ref) }
    func addToWatchlist(_ ref: MediaItemRef) async throws { try await base.addToWatchlist(ref) }
    func removeFromWatchlist(_ ref: MediaItemRef) async throws { try await base.removeFromWatchlist(ref) }

    func videoPlaylists() async throws -> [MediaPlaylist] { try await base.videoPlaylists() }
    func playlistEntries(_ playlist: MediaItemRef) async throws -> PlaylistContents { try await base.playlistEntries(playlist) }
    func createPlaylist(title: String, seededWith items: [MediaItemRef]) async throws -> MediaPlaylist {
        try await base.createPlaylist(title: title, seededWith: items)
    }
    func addToPlaylist(_ playlist: MediaItemRef, items: [MediaItemRef]) async throws { try await base.addToPlaylist(playlist, items: items) }
    func removeFromPlaylist(_ playlist: MediaItemRef, entryID: String) async throws {
        try await base.removeFromPlaylist(playlist, entryID: entryID)
    }
    func movePlaylistEntry(_ playlist: MediaItemRef, entryID: String, toIndex: Int, in entries: [PlaylistEntry]) async throws {
        try await base.movePlaylistEntry(playlist, entryID: entryID, toIndex: toIndex, in: entries)
    }
    func renamePlaylist(_ playlist: MediaItemRef, title: String) async throws { try await base.renamePlaylist(playlist, title: title) }
    func deletePlaylist(_ playlist: MediaItemRef) async throws { try await base.deletePlaylist(playlist) }

    func canDownloadMedia() async throws -> Bool { try await base.canDownloadMedia() }
    func downloadSource(for itemRef: MediaItemRef, sourceID: String?) async throws -> DownloadSource {
        try await base.downloadSource(for: itemRef, sourceID: sourceID)
    }
    func yearInReview(_ year: Int) async -> YearInReview? { await base.yearInReview(year) }
}

extension MediaProvider {
    /// The server without the others beside it, for what looks at each server on its own.
    var alone: any MediaProvider { (self as? JoinedProvider)?.base ?? self }
}

/// The servers that just failed to answer. They are left alone for a moment, so a server that is off does not make every
/// page wait for it again.
final class ServerReach {
    private var failures: [String: Date] = [:]
    private let rest: TimeInterval

    init(rest: TimeInterval = 20) { self.rest = rest }

    func failed(_ id: String) { failures[id] = .now }
    func answered(_ id: String) { failures[id] = nil }
    func isResting(_ id: String) -> Bool { failures[id].map { Date.now.timeIntervalSince($0) < rest } ?? false }
}

nonisolated extension Error {
    /// The server is off, or something on the way to it is. Not a refusal: that one is an answer.
    var isUnreachableServer: Bool {
        if let error = self as? MediaProviderError, case .unreachable = error { return true }
        if let error = self as? URLError { return error.code != .cancelled }
        return false
    }
}
