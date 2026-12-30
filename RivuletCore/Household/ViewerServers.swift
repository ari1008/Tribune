// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// The media servers as the people at home use them: each server's signed-in users, and the one in place.
@MainActor
struct ViewerServers {
    struct Server {
        let kind: MediaProviderKind
        let users: () -> [OtherServerKind.ServerUser]
        let enterUser: (String) async -> ServerUserSwitchResult
        /// Name, password: fails when they are not the user's.
        let checkPassword: (String, String) async throws -> Void
        /// Its provider id, where the kind can have several servers.
        var id: String?
        var name: String?
    }

    /// Read again at each use: servers come and go while the app runs.
    var servers: [Server] { list() }
    private let list: () -> [Server]

    init(servers: @autoclosure @escaping () -> [Server]) { list = servers }

    static let signedIn = ViewerServers(servers: OtherServerKind.all.map {
        Server(kind: $0.kind, users: $0.users, enterUser: $0.enterUser, checkPassword: $0.addUser, id: $0.serverID, name: $0.account()?.name)
        // Last, so that Plex never moves for someone another server keeps out.
    } + [PlexPeople.shared.server].compactMap { $0 })

    func server(_ kind: MediaProviderKind, id: String?) -> Server? {
        servers.first { $0.kind == kind && (id == nil || $0.id == id) }
    }

    func activeUser(on server: Server) -> String? { server.users().first(where: \.isActive)?.id }

    // MARK: Whose user is whose

    // `Viewer.serverUsers` has one entry per kind, the only one an older version of the app reads, and one per server
    // for the kinds with several. The two can disagree after a change made on an older version.

    /// `viewer`'s own user on `server`; nil when they share the first person's.
    func user(of viewer: Viewer, on server: Server) -> String? {
        let own = viewer.serverUsers ?? [:], ofKind = own[server.kind.rawValue]
        // The app's own Plex sign-in is the first person's, whether it was written down or not.
        if server.kind == .plex { return viewer.isFirst ? PlexPeople.homeID : ofKind }
        guard let id = server.id else { return ofKind }
        if let ofKind, server.users().contains(where: { $0.id == ofKind }) { return ofKind }
        // The kind's user is another server's, or was signed in on another device only.
        return own[id] ?? (isAlone(server) && !own.keys.contains { $0.hasPrefix("\(server.kind.rawValue):") } ? ofKind : nil)
    }

    /// `viewer.serverUsers` with their user on `server` changed.
    func serverUsers(of viewer: Viewer, with userID: String?, on server: Server) -> [String: String]? {
        var users = viewer.serverUsers ?? [:]
        let key = server.kind.rawValue
        let same = servers.filter { $0.kind == server.kind }
        let holder = same.first { other in other.users().contains { $0.id == users[key] } }
        if let id = server.id { users[id] = userID }
        // An older version reads the kind's entry as the first server's.
        if holder?.id == server.id && holder != nil || holder == nil && same.first?.id == server.id { users[key] = userID }
        return users.isEmpty ? nil : users
    }

    private func isAlone(_ server: Server) -> Bool { servers.count { $0.kind == server.kind } == 1 }

    /// The servers a child was not given. Two servers rate the same films differently and hold different ones, so with
    /// several of a kind each one is given by name; a kind's only server is shared as before.
    func withheld(from viewer: Viewer) -> Set<String> {
        guard viewer.isChild else { return [] }
        return Set(servers.filter { !isAlone($0) && user(of: viewer, on: $0) == nil }.compactMap(\.id))
    }

    /// The server user whose password can stand in for `viewer`'s forgotten code.
    func account(of viewer: Viewer) -> (server: Server, name: String)? {
        // Plex takes no password from the app.
        for server in servers where server.kind != .plex {
            let users = server.users()
            let user = user(of: viewer, on: server).map { id in users.first { $0.id == id } } ?? users.first(where: \.isActive)
            if let user { return (server, user.name) }
        }
        return nil
    }

    /// Puts each server on `viewer`'s user, or on the first person's for who has none of their own. Says what went
    /// wrong, with every server then back where it was. The first person always comes in: they are the one who can
    /// sign in again.
    func follow(_ viewer: Viewer, first: Viewer?) async -> String? {
        var left: [(server: Server, userID: String)] = []
        let withheld = withheld(from: viewer)
        for server in servers where !withheld.contains(server.id ?? "") {
            let own = user(of: viewer, on: server), users = server.users()
            // Signed out of this server: nothing to keep apart.
            let active = users.first(where: \.isActive)?.id
            guard !users.isEmpty, let wanted = own ?? first.flatMap({ user(of: $0, on: server) }), active != wanted else { continue }
            let problem: String?
            if let user = users.first(where: { $0.id == wanted }) {
                let result = await server.enterUser(wanted)
                if result.didSwitch, let active { left.append((server, active)) }
                problem = result.message(userName: user.name)
            } else if server.kind == .plex {
                problem = own == nil ? nil : ServerUserSwitchResult.linkPlex.message(userName: viewer.name)
            } else {
                let place = isAlone(server) ? server.kind.displayName : server.name ?? server.kind.displayName
                problem = own == nil ? nil : String(localized: "\(viewer.name)'s \(place) user isn't signed in on this device. Add it under Account, in the first person's profile.")
            }
            guard let problem, !viewer.isFirst else { continue }
            for (server, userID) in left { _ = await server.enterUser(userID) }
            return problem
        }
        return nil
    }
}
