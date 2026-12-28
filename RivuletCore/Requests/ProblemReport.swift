// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Observation

/// What can be wrong with a title (Seerr's `IssueType`).
nonisolated enum TitleProblem: Int, CaseIterable, Identifiable, Sendable {
    case picture = 1, sound, subtitles, other

    var id: Self { self }

    var title: String {
        switch self {
        case .picture: String(localized: "problem.picture", defaultValue: "Picture")
        case .sound: String(localized: "problem.sound", defaultValue: "Sound")
        case .subtitles: String(localized: "problem.subtitles", defaultValue: "Subtitles")
        case .other: String(localized: "problem.other", defaultValue: "Something Else")
        }
    }

    /// SF Symbol name.
    var symbol: String {
        switch self {
        case .picture: "tv"
        case .sound: "speaker.wave.2"
        case .subtitles: "captions.bubble"
        case .other: "ellipsis.bubble"
        }
    }

    /// The kind alone says nothing here.
    var needsNote: Bool { self == .other }
}

/// "Something is wrong with this title", sent from its page to whoever runs the Seerr server. Offered only for a title that
/// Seerr has on the media server it is tied to: it could do nothing about a copy elsewhere.
@Observable @MainActor
final class ProblemReport {
    /// What a report is about.
    struct Target: Equatable {
        fileprivate let mediaID: Int
        let title: String
        /// Who reads it.
        let seerrName: String
        /// The server whose copy it is about.
        let serverName: String
        /// A show's seasons that are there; empty for a film.
        let seasons: [Int]
        /// The page's own episode.
        let episode: Episode?
        /// Kinds a film already has an open report for, from anyone.
        fileprivate(set) var reported: Set<TitleProblem>
    }

    struct Episode: Equatable {
        let season: Int
        let number: Int
    }

    /// nil while nothing can be reported.
    private(set) var target: Target?
    private(set) var isSending = false
    @ObservationIgnored private let session: SeerrSession

    init(session: SeerrSession? = nil) { self.session = session ?? .shared }

    /// Reads whether `detail`'s title can be reported. `providers` are the signed-in servers.
    func load(_ detail: MediaItemDetail?, on providers: [any MediaProvider]) async {
        let found = await find(detail, on: providers)
        if !Task.isCancelled { target = found }
    }

    private func find(_ detail: MediaItemDetail?, on providers: [any MediaProvider]) async -> Target? {
        guard let item = detail?.item, !item.isMetadataOnly, [.movie, .show, .episode].contains(item.kind),
              session.isOffered, let account = session.account, let client = session.client as? SeerrClient else { return nil }
        var whole = item, ids = detail?.externalIDs ?? [:], episode: Episode?
        if item.kind == .episode {
            // Seerr knows shows, not episodes.
            guard let ref = item.grandparentRef, let season = item.seasonNumber, let number = item.episodeNumber,
                  let show = try? await providers.first(where: { $0.id == ref.providerID })?.fullDetail(for: ref) else { return nil }
            (whole, ids, episode) = (show.item, show.externalIDs, Episode(season: season, number: number))
        }
        guard let tmdbID = (ids["tmdb"] ?? whole.externalIDs?["tmdb"]).flatMap(Int.init),
              let title = try? await client.title(.init(type: whole.kind == .movie ? .movie : .tv, tmdbID: tmdbID)),
              let info = title.mediaInfo, let mediaID = info.id, [.available, .partiallyAvailable].contains(info.mediaStatus),
              let server = await server(holding: title, info, shown: whole.ref, on: providers),
              // Asked last: most titles never get here.
              (try? await client.currentUser())?.canReportProblems == true else { return nil }
        let here = (info.seasons ?? []).filter {
            [.available, .partiallyAvailable].contains($0.status.flatMap(SeerrMediaStatus.init)) && $0.seasonNumber > 0
        }
        let open = (info.issues ?? []).filter(\.isOpen).compactMap { $0.issueType.flatMap(TitleProblem.init) }
        return Target(mediaID: mediaID, title: title.title, seerrName: account.serverName, serverName: server,
                      seasons: whole.kind == .movie ? [] : here.map(\.seasonNumber).sorted(), episode: episode,
                      // A show's reports don't say which season they are about.
                      reported: whole.kind == .movie ? Set(open) : [])
    }

    /// The name of the server with the copy Seerr knows: the page's own, else another one's. nil when none has it.
    private func server(holding title: SeerrTitle, _ info: SeerrMediaInfo, shown: MediaItemRef, on providers: [any MediaProvider]) async -> String? {
        func name(_ ref: MediaItemRef) -> String? { providers.first { $0.id == ref.providerID }?.displayName }
        if info.holds(shown.itemID) { return name(shown) }
        guard providers.count > 1 else { return nil }
        return await title.look(on: providers).copies.first { info.holds($0.ref.itemID) }.flatMap { name($0.ref) }
    }

    /// Whether a note can go with this kind as it is.
    static func canSend(_ problem: TitleProblem, note: String) -> Bool {
        !problem.needsNote || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// `season` nil is the whole show, or the page's own episode.
    func send(_ problem: TitleProblem, note: String = "", season: Int? = nil) async throws {
        guard let target, !isSending, Self.canSend(problem, note: note), let client = session.client as? SeerrClient else { return }
        isSending = true
        defer { isSending = false }
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        // Seerr takes no report without words.
        try await client.report(problem, message: note.isEmpty ? problem.title : note, mediaID: target.mediaID,
                                season: target.episode?.season ?? season ?? 0, episode: target.episode?.number ?? 0)
        if target.seasons.isEmpty, target.episode == nil, self.target?.mediaID == target.mediaID { self.target?.reported.insert(problem) }
    }
}
