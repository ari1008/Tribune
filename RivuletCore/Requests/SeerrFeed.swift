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
    /// What the servers have of each request still on its way, by the request's number.
    private var looks: [Int: SeerrTitle.Look] = [:]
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

    /// Where a request stands: the servers' word before the request server's, which hears of an arrival later.
    func status(of requested: Requested) -> SeerrAvailability {
        looks[requested.id]?.status(of: requested.title, for: requested.request) ?? requested.request.availability
    }

    /// Where a title of the lists stands: as in the person's requests, when it is one of them.
    func status(of title: SeerrTitle) -> SeerrAvailability {
        requested.first { $0.title.id == title.id }.map(status) ?? title.availability
    }

    /// Loads the page, then reads the requests again every `pause` while one is on its way, for as long as the page shows.
    func follow(_ session: SeerrSession, every pause: Duration = .seconds(60), on providers: () -> [any MediaProvider],
                updated: () -> Void = {}) async {
        await load(session)
        updated()
        while !Task.isCancelled {
            await look(on: providers())
            guard !Task.isCancelled else { return }
            updated()
            guard requested.contains(where: { status(of: $0).isExpected }), (try? await Task.sleep(for: pause)) != nil else { return }
            await reloadRequests(session)
        }
    }

    /// Asks the servers for what is on its way, four titles at a time.
    private func look(on providers: [any MediaProvider]) async {
        var expected = requested.filter { status(of: $0).isExpected }[...]
        while !expected.isEmpty {
            let some = expected.prefix(4)
            expected = expected.dropFirst(4)
            let found = await withTaskGroup(of: (Int, SeerrTitle.Look).self) { group in
                for one in some { group.addTask { (one.id, await one.title.look(on: providers, within: .seconds(5))) } }
                return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
            }
            guard !Task.isCancelled else { return }
            looks.merge(found) { _, new in new }
            // A server that is off would hold up every other title as long.
            if found.values.contains(where: { !$0.silent.isEmpty }) { return }
        }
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
