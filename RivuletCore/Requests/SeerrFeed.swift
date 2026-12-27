// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Observation

/// The Requests page: your requests with their titles, then the server's lists.
@Observable @MainActor
final class SeerrFeed {
    typealias Requested = RequestedTitle

    struct Row: Identifiable {
        let shelf: SeerrClient.Shelf
        let titles: [SeerrTitle]
        var id: SeerrClient.Shelf { shelf }
    }

    private(set) var requested: [Requested] = []
    private(set) var rows: [Row] = []
    private(set) var hasLoaded = false
    /// Why nothing could be shown; nil once any part of the page loaded.
    private(set) var failure: SeerrError?

    /// Loads both halves. What is on screen stays until the new answers arrive.
    func load(_ session: SeerrSession) async {
        guard let client = session.client, let account = session.account else { return }
        async let lists = Self.shelves(client)
        async let mine = Self.requested(client, user: account.userID)
        let (rows, requested) = await (lists, mine)
        guard !Task.isCancelled else { return }
        if !rows.isEmpty { self.rows = rows }
        switch requested {
        case .success(let items):
            self.requested = items
            failure = nil
        case .failure(let error):
            failure = rows.isEmpty || error == .signedOut ? error : nil
        }
        hasLoaded = true
    }

    /// Only the requests, after one was made or taken back.
    func reloadRequests(_ session: SeerrSession) async {
        guard hasLoaded, let client = session.client, let account = session.account else { return }
        guard case .success(let items) = await Self.requested(client, user: account.userID), !Task.isCancelled else { return }
        requested = items
    }

    private static func shelves(_ client: any RequestServer) async -> [Row] {
        let found = await withTaskGroup(of: (SeerrClient.Shelf, [SeerrTitle]).self) { group in
            for shelf in client.shelves {
                group.addTask { (shelf, (try? await client.shelf(shelf)) ?? []) }
            }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
        return client.shelves.compactMap { shelf in
            guard let titles = found[shelf], !titles.isEmpty else { return nil }
            return Row(shelf: shelf, titles: titles)
        }
    }

    private static func requested(_ client: any RequestServer, user: Int) async -> Result<[Requested], SeerrError> {
        do {
            return .success(try await client.requested(by: user))
        } catch {
            return .failure(error as? SeerrError ?? .unreachable)
        }
    }
}
