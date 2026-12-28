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
    /// The servers' copies of a catalog title. Its page can open before Discover knows a server has it.
    private(set) var copies: [MediaItem] = []
    private(set) var isRequesting = false
    /// The request server's answer: only it knows the seasons and what was asked already.
    private var answer: SeerrTitle?
    /// Whether the servers have said if they have a copy: asking for a title they have would be a mistake.
    private var hasLooked = false
    @ObservationIgnored private let session: SeerrSession

    init(session: SeerrSession? = nil) { self.session = session ?? .shared }

    /// Whether there is a request server or a link to ask at. A page reads nothing more when there isn't.
    var isOffered: Bool { session.isOffered && session.client != nil || !RequestLinks.shared.places.isEmpty }

    var title: SeerrTitle? { answer ?? subject?.title }

    /// The seasons to ask for: neither on a server nor on their way.
    var seasons: [SeerrTitle.Season] {
        guard let answer else { return [] }
        guard let here = subject?.seasonsHere else { return answer.requestableSeasons }
        // An announced season has no episode yet: a show being made would never look whole.
        return answer.requestableSeasons.filter { !here.contains($0.seasonNumber) && $0.episodeCount != 0 }
    }

    var canRequest: Bool {
        guard let answer, copies.isEmpty, answer.canRequest else { return false }
        return answer.id.type == .movie || !seasons.isEmpty
    }

    /// Where the title stands; for a show a server has, only the seasons on their way.
    var status: SeerrAvailability {
        guard let answer, copies.isEmpty else { return .notRequested }
        guard let here = subject?.seasonsHere else { return answer.availability }
        return answer.mediaInfo?.progress(ofSeasonsBeyond: here) ?? .notRequested
    }

    /// The servers' own links, for a title that no server has. A link takes a title and no season, so a show already here is not
    /// asked for there.
    var places: [RequestLinks.Place] {
        hasLooked && subject?.seasonsHere == nil && copies.isEmpty ? RequestLinks.shared.places : []
    }

    /// Reads where `subject` stands. What was shown stays while the same title is read again.
    func load(_ subject: Subject?, on providers: [any MediaProvider]) async {
        if subject?.title.id != self.subject?.title.id {
            answer = nil
            copies = []
            hasLooked = false
        }
        self.subject = subject
        guard let subject, isOffered else { return }
        async let copies = subject.seasonsHere == nil ? subject.title.copies(on: providers, isShown: { _ in true }) : []
        async let answer = try? session.client?.title(subject.title.id)
        let found = await (copies: copies, answer: answer)
        guard !Task.isCancelled, self.subject == subject else { return }
        self.copies = found.copies
        self.answer = found.answer ?? self.answer
        hasLooked = true
    }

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
