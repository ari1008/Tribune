// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation
import Observation

/// The Invite page: how to sign in to each of the home's servers, and the address to reach it at.
@MainActor @Observable
final class InvitationDraft {
    struct Row: Identifiable {
        let kind: MediaProviderKind
        let serverID: String
        let serverName: String
        /// The names already known on this server, to pick from.
        var users: [String] = []
        /// Empty leaves the server out. Not for Plex, where everyone signs in with an account of their own.
        var user = ""
        var address = ""
        /// For Plex only: whether it is in the code, and the Tailscale machine it is reached through away from home.
        var isIncluded = true
        var machine: String?

        var id: String { "\(kind.rawValue):\(serverID)" }
        var isPlex: Bool { kind == .plex }
    }

    /// Where a server's address can be used from.
    enum Reach { case invalid, home, tailscale, anywhere }

    /// Who it is for; nil when only a server's user is known.
    let name: String?
    var rows: [Row]
    @ObservationIgnored private let clients: [TrackingService: String]
    @ObservationIgnored private let defaults: UserDefaults

    /// By provider id: the address given out can differ from the one this device uses at home.
    nonisolated private static let addressesKey = "invitationAddresses"

    init(name: String? = nil, rows: [Row], clients: [TrackingService: String] = [:], defaults: UserDefaults = .standard) {
        self.name = name
        self.clients = clients
        self.defaults = defaults
        let kept = defaults.dictionary(forKey: Self.addressesKey) as? [String: String] ?? [:]
        self.rows = rows.map { row in
            var row = row
            row.address = kept[row.id] ?? row.address
            return row
        }
    }

    /// For one of the people at home, with the server users they have.
    convenience init(for viewer: Viewer?) {
        self.init(name: viewer?.name, rows: [Self.plex].compactMap { $0 } + Self.signedIn { server in
            guard let viewer, let id = ViewerStore.shared.serverUser(of: viewer, on: server.kind, server: server.serverID) else { return "" }
            return server.users().first { $0.id == id }?.name ?? ""
        }, clients: TrackingApps.shared.clientIDs)
    }

    /// For a user of one server, from its Manage page.
    convenience init(user: String, on providerID: String) {
        self.init(rows: Self.signedIn { $0.account()?.providerID == providerID ? user : "" }.filter { $0.id == providerID },
                  clients: TrackingApps.shared.clientIDs)
    }

    /// Whether there is a server to invite someone to.
    static var isOffered: Bool { ViewerStore.shared.isManager && (plex != nil || OtherServerKind.all.contains { $0.address() != nil }) }

    private static func signedIn(user: (OtherServerKind) -> String) -> [Row] {
        OtherServerKind.all.compactMap { server in
            guard let account = server.account(), let address = server.address() else { return nil }
            return Row(kind: server.kind, serverID: String(account.providerID.dropFirst(server.kind.rawValue.count + 1)), serverName: account.name,
                       users: server.users().map(\.name), user: user(server), address: Invitation.address(address.absoluteString)?.absoluteString ?? "")
        }
    }

    /// The Plex server in use. The machine is known when it is reached through one; at home, a single chosen machine is a fair guess.
    private static var plex: Row? {
        let auth = PlexAuthManager.shared
        guard auth.isAuthenticated, let id = auth.selectedServerMachineID else { return nil }
        let machines = machines
        let door = auth.selectedServerURL.flatMap(URL.init(string:)).map(TailnetRoutes.shared.original).flatMap { machine(at: $0) }
        return Row(kind: .plex, serverID: id, serverName: auth.selectedServer?.name ?? auth.savedServerName ?? "Plex",
                   machine: door ?? (machines.count == 1 ? machines[0] : nil))
    }

    /// The Tailscale machines Plex can be said to be on.
    static var machines: [String] { TailnetRoutes.shared.machines.map(\.name) }

    /// Nil until one server can be signed in to.
    var invitation: Invitation? {
        let servers = rows.compactMap { row -> Invitation.Server? in
            if row.isPlex {
                return row.isIncluded ? Invitation.Server(kind: .plex, id: row.serverID, name: row.serverName, tailscale: row.machine) : nil
            }
            let user = row.user.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !user.isEmpty, let url = Invitation.address(row.address) else { return nil }
            return Invitation.Server(kind: row.kind, id: row.serverID, name: row.serverName, url: url, user: user, tailscale: Self.machine(at: url))
        }
        return servers.isEmpty ? nil : Invitation(name: name, servers: servers, clients: clients)
    }

    func setAddress(_ address: String, of id: String) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].address = address
        var kept = defaults.dictionary(forKey: Self.addressesKey) as? [String: String] ?? [:]
        // Cleaned first: what is kept never holds a password written in an address.
        kept[id] = Invitation.address(address)?.absoluteString
        defaults.set(kept, forKey: Self.addressesKey)
    }

    func reach(of row: Row) -> Reach {
        guard let url = Invitation.address(row.address) else { return .invalid }
        if Self.machine(at: url) != nil { return .tailscale }
        // A name without a domain, such as "nas", is only known at home.
        return url.host()?.contains(where: { ".:".contains($0) }) != true || ServerLocation.classify(url) == .local ? .home : .anywhere
    }

    /// Said under a server: from where its address works, or what Plex needs.
    func note(for row: Row) -> String {
        if row.isPlex {
            return String(localized: "Share your libraries with this person in Plex first. They sign in with their own Plex account.")
        }
        return switch reach(of: row) {
        case .invalid: String(localized: "This isn't an address someone else's phone can use.")
        case .home: String(localized: "This address only works at home. For someone who lives elsewhere, type the one that works from outside.")
        case .tailscale: String(localized: "This address goes through Tailscale. Share the machine with this person in Tailscale too.")
        case .anywhere: String(localized: "The address the code gives. It should work away from home.")
        }
    }

    /// The Tailscale machine an address leads to: one chosen here, or any address only Tailscale gives.
    static func machine(at url: URL, among routes: TailnetRoutes = .shared) -> String? {
        guard let host = url.host()?.lowercased() else { return nil }
        if let machine = routes.machines.first(where: { $0.isNamed(host) }) { return machine.name }
        if host.hasSuffix(".ts.net") { return host.split(separator: ".").first.map(String.init) }
        let bytes = host.split(separator: ".").compactMap { UInt8($0) }
        return bytes.count == 4 && bytes[0] == 100 && (64...127).contains(bytes[1]) ? host : nil
    }
}
