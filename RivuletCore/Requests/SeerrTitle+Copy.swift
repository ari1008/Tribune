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
        /// The seasons a show has, on any of them.
        var seasons: Set<Int> = []
        /// The names of the servers that are off or took too long: what they have is not known.
        var silent: [String] = []

        var isHere: Bool { !copies.isEmpty || !seasons.isEmpty }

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

        /// The servers' own links, for a title that no server has. A link takes a title and no season, so a show already
        /// here is not asked for there.
        @MainActor var places: [RequestLinks.Place] { silent.isEmpty && !isHere ? RequestLinks.shared.places : [] }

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
        var look = Look()
        var having: [any MediaProvider] = []
        for (provider, answer) in zip(providers, answers) {
            guard let answer else { look.silent.append(provider.displayName); continue }
            guard let copy = answer.first(where: { match.matches(kind: $0.kind, ids: $0.externalIDs ?? [:]) }) else { continue }
            look.copies.append(copy)
            look.owners.append(provider.displayName)
            having.append(provider)
        }
        guard id.type == .tv, !having.isEmpty else { return look }
        let shows = Dictionary(zip(having.map(\.id), look.copies.map(\.ref)), uniquingKeysWith: { first, _ in first })
        let lists = await having.answers(within: limit) { server in
            guard let show = shows[await server.id] else { return [] }
            return try await server.children(of: show)
        }
        for (provider, list) in zip(having, lists) {
            guard let list else { look.silent.append(provider.displayName); continue }
            look.seasons.formUnion(list.filter { $0.kind == .season }.compactMap(\.seasonNumber))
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
