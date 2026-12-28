// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation
import Synchronization

/// The TMDB, IMDb and TVDB ids of a Plex server's titles, which is how they are recognised on the other servers. Its lists
/// of seasons and episodes never name the ids of the show, and a search may leave out a title's own: those are asked for
/// together, once, and remembered, a title without any included. With one server nothing is asked.
nonisolated final class PlexSharedIDs: Sendable {
    static let shared = PlexSharedIDs()

    typealias Fetch = @Sendable (_ keys: [String]) async throws -> [PlexMetadata]

    private let known = Mutex<[MediaItemRef: [String: String]]>([:])
    private static let limit = 20_000
    private static let batch = 100

    /// `items` with the ids already known, and for a season or an episode those of its show (`JoinedTitles.showPrefix`).
    func filled(_ items: [MediaItem]) -> [MediaItem] {
        let known = known.withLock { $0 }
        guard !known.isEmpty else { return items }
        return items.map { item in
            var ids = item.externalIDs ?? [:]
            if JoinedTitles.sharedIDs(ids).isEmpty { ids.merge(known[item.ref] ?? [:]) { own, _ in own } }
            if let show = Self.show(of: item) {
                for (key, id) in known[show] ?? [:] { ids[JoinedTitles.showPrefix + key] = id }
            }
            guard ids != item.externalIDs ?? [:] else { return item }
            var item = item
            item.externalIDs = ids
            return item
        }
    }

    /// Asks for what `items` lack. True when it learned something. A failure is asked again next time.
    func learn(_ items: [MediaItem], fetch: Fetch) async -> Bool {
        let known = known.withLock { $0 }
        var wanted: [MediaItemRef] = []
        var seen = Set<MediaItemRef>()
        for item in items {
            let own = [.movie, .show, .episode].contains(item.kind) && JoinedTitles.sharedIDs(item.externalIDs ?? [:]).isEmpty ? item.ref : nil
            for ref in [own, Self.show(of: item)].compactMap(\.self)
            where known[ref] == nil && !ref.itemID.isEmpty && seen.insert(ref).inserted { wanted.append(ref) }
        }
        var learned = false
        for start in stride(from: 0, to: wanted.count, by: Self.batch) {
            let refs = Array(wanted[start..<min(start + Self.batch, wanted.count)])
            guard !Task.isCancelled, let answer = try? await fetch(refs.map(\.itemID)) else { return learned }
            let guids = Dictionary(answer.compactMap { meta in meta.ratingKey.map { ($0, meta.Guid) } }, uniquingKeysWith: { a, _ in a })
            let found = refs.map { ref in (ref, PlexMediaMapper.externalIDs(guids[ref.itemID] ?? nil)) }
            self.known.withLock { known in
                if known.count + found.count > Self.limit { known = [:] }
                for (ref, ids) in found { known[ref] = ids }
            }
            learned = learned || found.contains { !$0.1.isEmpty }
        }
        return learned
    }

    /// `items` with their ids, asked for where needed.
    func identified(_ items: [MediaItem], serverURL: String, authToken: String,
                    network: PlexNetworkManager = .shared) async -> [MediaItem] {
        guard await MainActor.run(body: { !MediaProviderRegistry.shared.joinedServers.isEmpty }) else { return items }
        _ = await learn(items) { try await network.getGuids(serverURL: serverURL, authToken: authToken, ratingKeys: $0) }
        return filled(items)
    }

    private static func show(of item: MediaItem) -> MediaItemRef? {
        item.kind == .episode ? item.grandparentRef : item.kind == .season ? item.parentRef : nil
    }
}
