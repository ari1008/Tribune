// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation

/// The server requests are made for: what it lacks can be asked for, even when another server has it. Until one is chosen,
/// only what no server has can be.
enum RequestTarget {
    /// Synced: a provider id is no secret.
    nonisolated static let key = "requestTargetServer"

    /// Its lasting id (`MediaProviderRegistry.lastingID`); nil for all the servers together. It may name a server that is
    /// signed out here, which then counts for nothing.
    static var id: String? { UserDefaults.standard.string(forKey: key).flatMap { $0.isEmpty ? nil : $0 } }

    static func choose(_ id: String?) {
        if let id { UserDefaults.standard.set(id, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
    }

    /// The servers to choose from; empty with one server, and for whoever doesn't look after the app: the choice is the home's.
    static func choices() -> [PreferredServer.Choice] {
        ViewerStore.shared.isManager && RequestLinks.isForWhoIsHere ? PreferredServer.choices() : []
    }

    /// The one in place among `choices`; nil for all the servers.
    static func current(among choices: [PreferredServer.Choice]) -> PreferredServer.Choice? {
        id.flatMap { id in choices.first { $0.id == id } }
    }

    /// The provider id of the chosen server among `providers`.
    static func providerID(among providers: [any MediaProvider]) -> String? {
        id.flatMap { id in providers.first { MediaProviderRegistry.shared.lastingID(of: $0) == id }?.id }
    }

    /// Whether a server was chosen, and it is not the one this title is on: the chosen one may lack it.
    static func isElsewhere(than ref: MediaItemRef) -> Bool {
        id.map { $0 != MediaProviderRegistry.shared.lastingID(of: ref.providerID) } ?? false
    }
}
