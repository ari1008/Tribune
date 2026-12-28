// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation

/// The server whose copy of a title is shown and played first when several are one library. Any kind of server.
enum PreferredServer {
    /// Named for Emby, the first kind it was made for. Synced: a provider id is no secret.
    static let key = EmbySession.preferredKey

    /// Its lasting id (`MediaProviderRegistry.lastingID`); nil until chosen. It may name a server that is signed out here, which then counts for nothing.
    static var id: String? { UserDefaults.standard.string(forKey: key) }

    /// Puts a server before the others everywhere, now.
    static func choose(_ id: String?) {
        if let id { UserDefaults.standard.set(id, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        TitleCopies.Cache.shared.removeAll()
        MediaProviderRegistry.shared.populateFromCurrentAuth()
        EmbySession.onChanged?()
    }

    struct Choice: Identifiable, Equatable {
        let id: String
        let name: String
    }

    /// The servers to choose from; empty with one server.
    static func choices(in registry: MediaProviderRegistry? = nil) -> [Choice] {
        let registry = registry ?? .shared
        let servers = registry.mediaServers
        guard servers.count > 1 else { return [] }
        let labels = ServerLabels(providers: servers)
        return servers.map { Choice(id: registry.lastingID(of: $0), name: labels.badge(providerID: $0.id) ?? $0.displayName) }
    }

    /// The one in place among `choices`: the first until one is chosen.
    static func current(among choices: [Choice]) -> Choice? { choices.first { $0.id == id } ?? choices.first }
}
