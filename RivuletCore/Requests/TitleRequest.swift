// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Observation

/// Asking for a title from its own page: a film or a show that no signed-in server has, or the seasons a show lacks there.
/// With a server chosen for requests (`RequestTarget`), what that one lacks, whatever the others have.
/// An IPTV subscription is no server: what it streams today can be gone tomorrow, so its titles can all be asked for.
/// Nothing is asked of any server when there is nowhere to send a request, which is always so for a child.
@Observable @MainActor
final class TitleRequest {
    /// The title a page shows, when it is one that can be asked for.
    struct Subject: Equatable {
        /// What the page knows, until the request server answers. Nil when a subscription gives no TMDB id: see `finder`.
        let title: SeerrTitle?
        /// The seasons the servers have between them; nil for a title from a catalog or a subscription, on no server as far
        /// as its page knows. Empty for a film, and once a server is chosen for requests: only that one can say.
        let seasonsHere: Set<Int>?
        /// Set for a subscription's title: its name as a search takes it.
        let finder: TitleFinder?

        /// Nil for a film where requests are made for, for an episode, and for a title whose server gives no TMDB id.
        init?(_ item: MediaItem, externalIDs: [String: String]?, seasons: [MediaItem]) {
            guard item.kind == .movie || item.kind == .show else { return nil }
            let type: SeerrMediaType = item.kind == .movie ? .movie : .tv
            let givenID = (externalIDs?["tmdb"] ?? item.externalIDs?["tmdb"]).flatMap(Int.init)
            let tmdbID: Int?
            if MediaProviderKind(providerID: item.ref.providerID) == .iptv {
                // Its sort title goes without the panel's "FR - ".
                let finder = TitleFinder(type: type, name: item.sortTitle ?? item.title, year: item.year)
                title = givenID.map { SeerrTitle(id: .init(type: type, tmdbID: $0), title: finder.name, year: item.year) }
                self.finder = finder
                seasonsHere = nil
                return
            } else if item.isMetadataOnly {
                tmdbID = item.tmdbID
                seasonsHere = nil
            } else if item.kind == .movie || RequestTarget.id != nil {
                // The page's seasons are those of every server.
                guard item.kind == .show || RequestTarget.isElsewhere(than: item.ref) else { return nil }
                tmdbID = givenID
                seasonsHere = []
            } else {
                // Without its seasons, every one of them would look missing.
                guard !seasons.isEmpty else { return nil }
                tmdbID = givenID
                seasonsHere = Set(seasons.compactMap(\.seasonNumber))
            }
            guard let tmdbID else { return nil }
            title = SeerrTitle(id: .init(type: type, tmdbID: tmdbID), title: item.title, year: item.year)
            finder = nil
        }

        func isSameTitle(as other: Subject?) -> Bool { title?.id == other?.title?.id && finder == other?.finder }
    }

    private(set) var subject: Subject?
    private(set) var isRequesting = false
    private(set) var isLooking = false
    /// The request server's answer: only it knows the seasons and what was asked already.
    private var answer: SeerrTitle?
    /// The title a subscription's name stands for, found by the search or picked.
    private var identified: SeerrTitle?
    /// The titles a subscription's name could stand for, when the app can't tell: the person picks (`choose`).
    private(set) var choices: [SeerrTitle] = []
    /// What the servers have, nil until they said: asking for a title they have would be a mistake.
    private(set) var look: SeerrTitle.Look?
    @ObservationIgnored private let session: SeerrSession
    @ObservationIgnored private let patience: Duration
    @ObservationIgnored private let pause: Duration
    @ObservationIgnored private var providers: [any MediaProvider] = []

    init(session: SeerrSession? = nil, patience: Duration = .seconds(10), pause: Duration = .seconds(60)) {
        self.session = session ?? .shared
        self.patience = patience
        self.pause = pause
    }

    /// Whether there is a request server or a link to ask at. A page reads nothing more when there isn't.
    var isOffered: Bool { session.isOffered && session.client != nil || !RequestLinks.shared.places.isEmpty }

    var title: SeerrTitle? { answer ?? subject?.title ?? identified }

    /// The servers' copies of a title from a catalog or a subscription. A catalog's page can open before Discover knows a
    /// server has it.
    var copies: [MediaItem] { subject?.seasonsHere == nil ? look?.copies ?? [] : [] }

    /// Whether a catalog title is where requests are made for: it is watched, not asked for.
    private var isArrived: Bool { !copies.isEmpty && look?.isHere == true }

    /// Whether all there is to do with a catalog title is to watch it.
    var isOnlyWatched: Bool { !copies.isEmpty && !isRequestShown && status.label == nil && unanswered == nil && places.isEmpty }

    /// Whether the title is there in part, so only the rest is asked for.
    var isMore: Bool { subject?.seasonsHere != nil && look?.isHere == true }

    /// The seasons to ask for: neither on a server nor on their way.
    var seasons: [SeerrTitle.Season] { answer.flatMap { look?.missingSeasons(of: $0) } ?? [] }

    /// Whether the page shows Request: the title can be asked for, or it has to be picked first.
    var isRequestShown: Bool { canRequest || !choices.isEmpty }

    /// A catalog title that is here is watched, not asked for: the server's own page offers its missing seasons.
    var canRequest: Bool {
        guard let answer, let look else { return false }
        return !isArrived && look.canRequest(answer)
    }

    /// The servers to hear from before anything is asked for, in words. nil when they all answered.
    var unanswered: String? { isArrived ? nil : look?.unanswered(for: answer) }

    /// Where the title stands; for a show a server has, only the seasons on their way.
    var status: SeerrAvailability {
        guard let answer, !isArrived else { return .notRequested }
        if answer.id.type == .tv, let here = subject?.seasonsHere?.union(look?.seasons ?? []) {
            return answer.mediaInfo?.progress(ofSeasonsBeyond: here) ?? .notRequested
        }
        let isPlayable = subject?.seasonsHere != nil || !copies.isEmpty
        // Requests are for another server, which has this film: nothing is on its way.
        if isPlayable, look?.isHere == true || [.available, .partiallyAvailable].contains(answer.availability) { return .notRequested }
        return answer.availability
    }

    var places: [RequestLinks.Place] { look?.places ?? [] }

    /// Reads where `subject` stands, then again every `pause` while it is on its way: a page left open goes from the request
    /// to the server's copy by itself. `updated` is called after each reading.
    func follow(_ subject: Subject?, on providers: [any MediaProvider], updated: () -> Void = {}) async {
        await load(subject, on: providers)
        await follow(updated: updated)
    }

    /// The same for the title already read, once it was picked or asked for.
    func follow(updated: () -> Void) async {
        while !Task.isCancelled {
            updated()
            guard status.isExpected, (try? await Task.sleep(for: pause)) != nil else { return }
            await load(subject, on: providers, quietly: true)
        }
    }

    /// Reads where `subject` stands. What was shown stays while the same title is read again; `quietly`, no button waits for it.
    func load(_ subject: Subject?, on providers: [any MediaProvider], quietly: Bool = false) async {
        if subject?.isSameTitle(as: self.subject) != true { (answer, look, identified, choices) = (nil, nil, nil, []) }
        self.subject = subject
        self.providers = providers
        guard let subject, isOffered else { return }
        isLooking = !quietly
        // A load for another title goes on after this one.
        defer { if self.subject == subject { isLooking = false } }
        if subject.finder != nil { return await loadFromSubscription(subject) }
        guard let title = subject.title else { return }
        let asksServersFirst = subject.seasonsHere == nil || RequestTarget.id != nil
        async let early = asksServersFirst ? title.look(on: providers, within: patience) : nil
        async let answer = try? session.client?.title(title.id)
        let found = await (look: early, answer: answer)
        guard !Task.isCancelled, self.subject == subject else { return }
        self.answer = found.answer ?? self.answer
        guard let here = subject.seasonsHere else { return look = found.look }
        var look = SeerrTitle.Look(seasons: here)
        if RequestTarget.id != nil {
            look = found.look ?? look
        } else if let answer = self.answer, look.canRequest(answer) || answer.mediaInfo?.progress(ofSeasonsBeyond: here) != nil {
            // The page's own list can lack the part of a server that is slow or off, or a season that has just arrived.
            look = await title.look(on: providers, within: patience)
            guard !Task.isCancelled, self.subject == subject else { return }
            look.seasons.formUnion(here)
        }
        self.look = look
    }

    /// The request server first: Plex is searched by name, and a panel's own is seldom the title's.
    private func loadFromSubscription(_ subject: Subject) async {
        if subject.title == nil, identified == nil {
            guard let client = session.client, let found = try? await subject.finder?.search(client),
                  !Task.isCancelled, self.subject == subject else { return }
            switch found {
            case .found(let title): identified = title
            case .unsure(let titles): return choices = titles
            }
        }
        guard let known = subject.title ?? identified else { return }
        let answer = try? await session.client?.title(known.id)
        let look = await (answer ?? known).look(on: providers, within: patience)
        guard !Task.isCancelled, self.subject == subject else { return }
        self.answer = answer ?? self.answer
        self.look = look
        choices = []
    }

    /// Takes one of `choices` for the page's title, and reads where it stands.
    func choose(_ title: SeerrTitle) async {
        identified = title
        await load(subject, on: providers)
    }

    /// Asks the servers again, once the one that was off may be back.
    func lookAgain() async { await load(subject, on: providers) }

    /// Asks for the film, or for these seasons of the show. It ends once the page knows where that stands: a button back
    /// before then would ask a second time.
    func request(seasons: [Int] = []) async throws {
        guard let id = title?.id, !isRequesting else { return }
        isRequesting = true
        defer { isRequesting = false }
        try await session.request(id, seasons: seasons)
        guard let read = try? await session.client?.title(id), title?.id == id else { return }
        answer = read
    }
}
