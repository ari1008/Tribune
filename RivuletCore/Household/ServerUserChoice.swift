// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation

/// What the first person can pick for someone on one server: whose user they watch with.
struct ServerUserChoice: Identifiable, Equatable {
    /// Nil shares the first person's user, or keeps the server from a child when its kind has several.
    let userID: String?
    let title: String
    var id: String { userID ?? "" }

    /// The one in place among `all`: with one server, the first person's own user is no choice of its own.
    @MainActor
    static func current(on server: OtherServerKind, for viewer: Viewer, in store: ViewerStore) -> String? {
        let user = store.serverUser(of: viewer, on: server.kind, server: server.serverID)
        return all(on: server, for: viewer, in: store).contains { $0.userID == user } ? user : nil
    }

    @MainActor
    static func all(on server: OtherServerKind, for viewer: Viewer, in store: ViewerStore) -> [Self] {
        let sameAsFirst = String(localized: "Same as \(store.first?.name ?? "")")
        let users = server.users()
        let others = users.filter { !$0.isActive }.map { Self(userID: $0.id, title: $0.name) }
        guard viewer.isChild, OtherServerKind.isOneOfSeveral(server) else { return [Self(userID: nil, title: sameAsFirst)] + others }
        // The person choosing is the first one, so the user in place is theirs.
        let shared = users.filter(\.isActive).map { Self(userID: $0.id, title: sameAsFirst) }
        return [Self(userID: nil, title: String(localized: "Not Shown"))] + shared + others
    }
}

extension OtherServerKind {
    /// Whether another server of this one's kind is signed in too.
    static func isOneOfSeveral(_ server: OtherServerKind) -> Bool {
        server.serverID != nil && all.count { $0.kind == server.kind } > 1
    }
}
