// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Finds which of the person's own requests have arrived since the last look. No server sends this to the app, so each
/// app looks when it can, and calls `markTold` once it has shown the news.
@MainActor
final class ReadyRequests {
    static let shared = ReadyRequests()
    /// What this person has been told, on this device.
    nonisolated static let storageKey = "readyRequests"
    nonisolated static let enabledKey = "alertsReadyRequests"
    /// Past this many at once, one message counts them.
    private static let limit = 3

    /// A request whose title can now be watched.
    struct Arrival: Identifiable, Hashable {
        let request: SeerrRequest
        let title: SeerrTitle
        var id: Int { request.id }
    }

    private nonisolated struct Saved: Codable {
        /// Request numbers mean something for one account only.
        let account: String
        var told: Set<Int>
        var isWaiting: Bool
    }

    private let session: SeerrSession
    private let defaults: UserDefaults

    init(session: SeerrSession? = nil, defaults: UserDefaults = .standard) {
        self.session = session ?? .shared
        self.defaults = defaults
    }

    var isEnabled: Bool { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }

    /// Whether something asked for has yet to arrive, as of the last look.
    var isWaiting: Bool { isEnabled && RequestLinks.isForWhoIsHere && saved?.isWaiting == true }

    private var key: String { ViewerKeys.current(Self.storageKey, in: defaults) }
    private var saved: Saved? { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } }
    private func save(_ saved: Saved) { defaults.set(try? JSONEncoder().encode(saved), forKey: key) }

    /// What has arrived and was not told yet, for whoever is here: never for a child. The first look at an account tells
    /// nothing, or every film it ever asked for would be news.
    func check() async -> [Arrival] {
        guard isEnabled else {
            // Turned on again, it starts afresh.
            defaults.removeObject(forKey: key)
            return []
        }
        guard RequestLinks.isForWhoIsHere, let account = session.account, let client = session.client else { return [] }
        let key = key, name = Self.name(of: account)
        guard let requests = try? await client.requests(by: account.userID),
              // Someone else may have come in while the server answered.
              !Task.isCancelled, isHere(account, key) else { return [] }
        let own = requests.filter { $0.requestedBy.map { $0.id == account.userID } ?? true }
        let ready = own.filter(\.isReady)
        let told = saved.flatMap { $0.account == name ? $0.told : nil }
        save(Saved(account: name, told: told ?? Set(ready.map(\.id)), isWaiting: own.contains(where: \.isWaiting)))
        guard let told else { return [] }
        var arrivals: [Arrival] = []
        for request in ready where !told.contains(request.id) {
            // Without its title there is nothing to say yet: the next look tries again.
            if let title = try? await client.title(request.titleID) { arrivals.append(Arrival(request: request, title: title)) }
        }
        return !Task.isCancelled && isHere(account, key) ? arrivals : []
    }

    func markTold(_ arrivals: [Arrival]) {
        guard !arrivals.isEmpty, let account = session.account, var saved, saved.account == Self.name(of: account) else { return }
        saved.told.formUnion(arrivals.map(\.id))
        save(saved)
    }

    private func isHere(_ account: SeerrSession.Account, _ key: String) -> Bool {
        RequestLinks.isForWhoIsHere && session.account == account && self.key == key
    }

    private static func name(of account: SeerrSession.Account) -> String { "\(account.serverURL.absoluteString)#\(account.userID)" }

    // MARK: Words

    /// One message for each, or a single one that counts them.
    static func messages(for arrivals: [Arrival], now: Date = Date()) -> [PlannedAlert] {
        guard arrivals.count <= limit else {
            let names = arrivals.map(\.title.title).formatted(.list(type: .and))
            return [PlannedAlert(id: "many/\(arrivals[0].id)", date: now, title: String(localized: "\(arrivals.count) Requests Are Ready"), body: names)]
        }
        return arrivals.map { arrival in
            let isMovie = arrival.title.id.type == .movie
            return PlannedAlert(id: "\(arrival.id)", date: now,
                                title: isMovie ? String(localized: "Your Movie Is Ready") : String(localized: "Your Show Is Ready"),
                                body: arrival.name)
        }
    }
}

private extension ReadyRequests.Arrival {
    /// The title, with its season when one alone was asked for.
    var name: String {
        guard title.id.type == .tv, request.seasonNumbers.count == 1, let season = request.seasonNumbers.first else { return title.title }
        return String(localized: "\(title.title), season \(season)")
    }
}
