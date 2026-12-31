// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

extension SeerrTitle {
    /// What the signed-in servers have of a title. Asked of the servers and not of Seerr, which knows only the one it is
    /// tied to. Every page that offers a request goes by this, so they all say the same.
    struct Look {
        /// Every server's copy, in the servers' order.
        var copies: [MediaItem] = []
        /// The names of the servers with a copy.
        var owners: [String] = []
        /// The server requests are made for (`RequestTarget`), when it is one of those asked: `isHere`, `seasons`, `episodes`
        /// and `silent` then speak of it alone. nil for all of them together.
        var target: String?
        /// The seasons a show has, on any of them.
        var seasons: Set<Int> = []
        /// How many episodes of a season the fullest server has, where one says.
        var episodes: [Int: Int] = [:]
        /// The names of the servers that are off or took too long: what they have is not known.
        var silent: [String] = []
        /// Every server that didn't answer, by id.
        var away: Set<String> = []

        /// Whether the title is where requests are made for. A copy elsewhere is in `copies` all the same.
        var isHere: Bool { copies.contains { concerns($0.ref.providerID) } || !seasons.isEmpty }

        func concerns(_ server: String) -> Bool { target == nil || target == server }

        /// Where a title stands, or one request for it. What a server has can be watched, whatever the request server still
        /// says: it hears of an arrival at its next scan only.
        func status(of title: SeerrTitle, for request: SeerrRequest? = nil) -> SeerrAvailability {
            let said = request?.availability ?? title.availability
            // The copy here says nothing of the 4K one that was asked for.
            guard isHere, said != .available, request?.is4k != true else { return said }
            guard title.id.type == .tv else { return .available }
            let asked = Set(request?.seasonNumbers ?? [])
            let wanted = title.seasons.filter {
                $0.seasonNumber > 0 && $0.episodeCount != 0 && (asked.isEmpty || asked.contains($0.seasonNumber))
            }
            guard wanted.contains(where: { seasons.contains($0.seasonNumber) }) else { return said }
            return wanted.allSatisfy(isWhole) ? .available : .partiallyAvailable
        }

        private func isWhole(_ season: Season) -> Bool {
            seasons.contains(season.seasonNumber) && episodes[season.seasonNumber].map { $0 >= season.episodeCount ?? 0 } ?? true
        }

        /// The seasons to ask for: neither on a server nor on their way.
        func missingSeasons(of title: SeerrTitle) -> [Season] {
            guard isHere else { return title.requestableSeasons }
            // An announced season has no episode yet: a show being made would never look whole.
            return title.requestableSeasons.filter { !seasons.contains($0.seasonNumber) && $0.episodeCount != 0 }
        }

        /// Whether something can be asked for, as far as the servers that answered know.
        private func isMissing(_ title: SeerrTitle) -> Bool {
            title.canRequest && (title.id.type == .movie ? !isHere : !missingSeasons(of: title).isEmpty)
        }

        func canRequest(_ title: SeerrTitle) -> Bool { silent.isEmpty && isMissing(title) }

        /// The servers' own links, for a title that is missing. A link takes a title and no season, so a show already
        /// here is not asked for there, nor is anything asked of a server that has it or may have it.
        @MainActor var places: [RequestLinks.Place] {
            guard silent.isEmpty, !isHere else { return [] }
            let owners = Set(copies.map(\.ref.providerID))
            return RequestLinks.shared.places.filter { !owners.contains($0.id) && !away.contains($0.id) }
        }

        fileprivate mutating func missed(_ server: any MediaProvider) {
            away.insert(server.id)
            if concerns(server.id) { silent.append(server.displayName) }
        }

        /// The servers to hear from before anything is asked for, in words: one of them may have it. nil when it changes
        /// nothing.
        @MainActor
        func unanswered(for title: SeerrTitle?) -> String? {
            guard !silent.isEmpty, title.map(isMissing) == true || !isHere && !RequestLinks.shared.places.isEmpty else { return nil }
            return String(localized: "Can't reach \(silent.formatted(.list(type: .and)))")
        }
    }

    @MainActor
    func look(on providers: [any MediaProvider], within limit: Duration = .seconds(10)) async -> Look {
        guard let match = DiscoverOwnership.title(asItem) else { return Look() }
        let answers = await providers.answers(within: limit) { [title] in try await JoinedProvider.owned(match, name: title, on: $0) }
        var look = Look(target: RequestTarget.providerID(among: providers))
        var having: [any MediaProvider] = []
        for (provider, answer) in zip(providers, answers) {
            guard let answer else { look.missed(provider); continue }
            guard let copy = answer.first(where: { match.matches(kind: $0.kind, ids: $0.externalIDs ?? [:]) }) else { continue }
            look.copies.append(copy)
            look.owners.append(provider.displayName)
            if look.concerns(provider.id) { having.append(provider) }
        }
        guard id.type == .tv, !having.isEmpty else { return look }
        let shows = Dictionary(look.copies.map { ($0.ref.providerID, $0.ref) }, uniquingKeysWith: { first, _ in first })
        let lists = await having.answers(within: limit) { server in
            guard let show = shows[await server.id] else { return [] }
            return try await server.children(of: show)
        }
        for (provider, list) in zip(having, lists) {
            guard let list else { look.missed(provider); continue }
            for season in list where season.kind == .season {
                guard let number = season.seasonNumber else { continue }
                look.seasons.insert(number)
                if let progress = season.childProgress, progress.unplayedOnly != true {
                    look.episodes[number] = max(look.episodes[number] ?? 0, progress.total)
                }
            }
        }
        return look
    }

    private var asItem: MediaItem {
        TMDBMediaMapper.item(TMDBListItem(
            id: id.tmdbID, title: title, overview: overview, posterPath: posterPath, backdropPath: backdropPath,
            releaseDate: releaseDate, voteAverage: voteAverage, mediaType: id.type == .movie ? .movie : .tv))
    }

    /// What to paste where a server's owner takes requests.
    var requestMessage: String { RequestLinks.message(title: title, year: year, tmdbID: id.tmdbID, isMovie: id.type == .movie) }
}

extension [any MediaProvider] {
    /// Each server's own list, asked all at once: nil from one that is off or slower than `limit`. A refusal is an answer,
    /// an empty one: waiting for that server would not help.
    @MainActor
    func answers(within limit: Duration, _ ask: @escaping @Sendable (any MediaProvider) async throws -> [MediaItem]) async -> [[MediaItem]?] {
        let asked = map { provider in
            Task { () -> [MediaItem]? in
                switch await Result(catching: { try await ask(provider.alone) }) {
                case .success(let items): items
                case .failure(let error): error.isUnreachableServer ? nil : []
                }
            }
        }
        let clock = ContinuousClock(), end = clock.now + limit
        var answers: [[MediaItem]?] = []
        for task in asked {
            answers.append(await JoinedProvider.value(of: task, within: Swift.max(end - clock.now, .milliseconds(1))) ?? nil)
        }
        return answers
    }
}
