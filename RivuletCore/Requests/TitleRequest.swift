// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Observation

/// Asking for a title from its own page: a film or a show that no signed-in server has, or the seasons a show lacks there.
/// Nothing is asked of any server when there is nowhere to send a request, which is always so for a child.
@Observable @MainActor
final class TitleRequest {
    /// The title a page shows, when it is one that can be asked for.
    struct Subject: Equatable {
        /// What the page knows, until the request server answers.
        let title: SeerrTitle
        /// The seasons the servers have between them; nil for a catalog title, on no server as far as its page knows.
        let seasonsHere: Set<Int>?

        /// Nil for a film a server has, for an episode, and for a show whose server gives no TMDB id.
        init?(_ item: MediaItem, externalIDs: [String: String]?, seasons: [MediaItem]) {
            guard item.kind == .movie || item.kind == .show else { return nil }
            let tmdbID: Int?
            if item.isMetadataOnly {
                tmdbID = item.tmdbID
                seasonsHere = nil
            } else {
                // Without its seasons, every one of them would look missing.
                guard item.kind == .show, !seasons.isEmpty else { return nil }
                tmdbID = (externalIDs?["tmdb"] ?? item.externalIDs?["tmdb"]).flatMap(Int.init)
                seasonsHere = Set(seasons.compactMap(\.seasonNumber))
            }
            guard let tmdbID else { return nil }
            title = SeerrTitle(id: .init(type: item.kind == .movie ? .movie : .tv, tmdbID: tmdbID), title: item.title, year: item.year)
        }
    }

    private(set) var subject: Subject?
    private(set) var isRequesting = false
    private(set) var isLooking = false
    /// The request server's answer: only it knows the seasons and what was asked already.
    private var answer: SeerrTitle?
    /// What the servers have, nil until they said: asking for a title they have would be a mistake.
    private(set) var look: SeerrTitle.Look?
    @ObservationIgnored private let session: SeerrSession
    @ObservationIgnored private let patience: Duration
    @ObservationIgnored private var providers: [any MediaProvider] = []

    init(session: SeerrSession? = nil, patience: Duration = .seconds(10)) {
        self.session = session ?? .shared
        self.patience = patience
    }

    /// Whether there is a request server or a link to ask at. A page reads nothing more when there isn't.
    var isOffered: Bool { session.isOffered && session.client != nil || !RequestLinks.shared.places.isEmpty }

    var title: SeerrTitle? { answer ?? subject?.title }

    /// The servers' copies of a catalog title. Its page can open before Discover knows a server has it.
    var copies: [MediaItem] { subject?.seasonsHere == nil ? look?.copies ?? [] : [] }

    /// The seasons to ask for: neither on a server nor on their way.
    var seasons: [SeerrTitle.Season] { answer.flatMap { look?.missingSeasons(of: $0) } ?? [] }

    /// A catalog title that is here is watched, not asked for: the server's own page offers its missing seasons.
    var canRequest: Bool {
        guard let answer, let look else { return false }
        return copies.isEmpty && look.canRequest(answer)
    }

    /// The servers to hear from before anything is asked for, in words. nil when they all answered.
    var unanswered: String? { copies.isEmpty ? look?.unanswered(for: answer) : nil }

    /// Where the title stands; for a show a server has, only the seasons on their way.
    var status: SeerrAvailability {
        guard let answer, copies.isEmpty else { return .notRequested }
        guard let here = subject?.seasonsHere?.union(look?.seasons ?? []) else { return answer.availability }
        return answer.mediaInfo?.progress(ofSeasonsBeyond: here) ?? .notRequested
    }

    var places: [RequestLinks.Place] { look?.places ?? [] }

    /// Reads where `subject` stands. What was shown stays while the same title is read again.
    func load(_ subject: Subject?, on providers: [any MediaProvider]) async {
        if subject?.title.id != self.subject?.title.id {
            answer = nil
            look = nil
        }
        self.subject = subject
        self.providers = providers
        guard let subject, isOffered else { return }
        isLooking = true
        // A load for another title goes on after this one.
        defer { if self.subject == subject { isLooking = false } }
        async let early = subject.seasonsHere == nil ? subject.title.look(on: providers, within: patience) : nil
        async let answer = try? session.client?.title(subject.title.id)
        let found = await (look: early, answer: answer)
        guard !Task.isCancelled, self.subject == subject else { return }
        self.answer = found.answer ?? self.answer
        guard let here = subject.seasonsHere else { return look = found.look }
        var look = SeerrTitle.Look(seasons: here)
        if let answer = self.answer, look.canRequest(answer) {
            // The page's own list can lack the part of a server that is slow or off.
            look = await subject.title.look(on: providers, within: patience)
            guard !Task.isCancelled, self.subject == subject else { return }
            look.seasons.formUnion(here)
        }
        self.look = look
    }

    /// Asks the servers again, once the one that was off may be back.
    func lookAgain() async { await load(subject, on: providers) }

    /// Asks for the film, or for these seasons of the show. It ends once the page knows where that stands: a button back
    /// before then would ask a second time.
    func request(seasons: [Int] = []) async throws {
        guard let id = subject?.title.id, !isRequesting else { return }
        isRequesting = true
        defer { isRequesting = false }
        try await session.request(id, seasons: seasons)
        guard let read = try? await session.client?.title(id), subject?.title.id == id else { return }
        answer = read
    }
}
