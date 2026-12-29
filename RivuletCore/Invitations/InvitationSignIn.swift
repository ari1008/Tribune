// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation
import Observation

/// The other side of an invitation: its servers, each signed in to on its own. A password goes to the one server it was
/// typed for: a code made to trap someone could slip its own server among theirs.
@MainActor @Observable
final class InvitationSignIn {
    struct Entry: Identifiable {
        let server: Invitation.Server
        var isDone = false
        var failure: String?
        var id: String { server.providerID }
    }

    /// Nil when signed in, else what to tell the person.
    typealias Connect = @MainActor (Invitation.Server, String) async -> String?

    let name: String?
    private(set) var entries: [Entry]
    /// The server being signed in to.
    private(set) var checking: String?
    @ObservationIgnored private var clients: [TrackingService: String]
    @ObservationIgnored private let connect: Connect
    @ObservationIgnored private let apps: TrackingApps

    init(_ invitation: Invitation, apps: TrackingApps = .shared, connect: @escaping Connect = InvitationSignIn.connect) {
        name = invitation.name
        entries = invitation.servers.map { Entry(server: $0) }
        clients = invitation.clients
        self.apps = apps
        self.connect = connect
    }

    var isDone: Bool { entries.allSatisfy(\.isDone) }
    var needsTailscale: Bool { entries.contains { !$0.isDone && $0.server.tailscale != nil } }

    /// `password` is unused for Plex, whose own sign-in comes first.
    func signIn(to id: String, password: String = "") async {
        guard checking == nil, let index = entries.firstIndex(where: { $0.id == id && !$0.isDone }) else { return }
        checking = id
        defer { checking = nil }
        entries[index].failure = nil
        let failure = await connect(entries[index].server, password)
        entries[index].failure = failure
        entries[index].isDone = failure == nil
        if failure == nil { keepClients() }
    }

    /// Only once the person joined, and never in place of a registration this device already has.
    private func keepClients() {
        for (service, clientID) in clients where apps.clientIDs[service] == nil { _ = apps.adopt(clientID, for: service) }
        clients = [:]
    }

    private static func connect(_ server: Invitation.Server, password: String) async -> String? {
        let url = chooseMachine(of: server, among: TailnetNode.shared.status.machines.map { TailnetMachine(name: $0.name, address: $0.address) })
        if server.kind == .plex { return await connectPlex(server) }
        guard let url, let user = server.user else { return nil }
        let ofKind = OtherServerKind.all.filter { $0.kind == server.kind }
        let known = ofKind.first { $0.account()?.providerID == server.providerID }
        let entry = known ?? ofKind.first { $0.serverID == nil } ?? .emby(nil)
        do {
            if known != nil {
                // Already here for someone else: they join its users, and nobody is signed out.
                try await entry.addUser(user, password)
            } else if entry.account() != nil {
                return String(localized: "This device already has another \(server.kind.displayName) server. Sign out of it first, under Account.")
            } else {
                try await entry.signIn(url, user, password)
            }
            return nil
        } catch {
            return entry.failureMessage(error)
        }
    }

    /// Puts the invited server in use, once the person is signed in to Plex.
    private static func connectPlex(_ server: Invitation.Server) async -> String? {
        let auth = PlexAuthManager.shared
        guard let token = auth.authToken else { return String(localized: "Sign in to Plex first.") }
        do {
            guard let device = try await PlexNetworkManager.shared.getServers(authToken: token).first(where: { $0.machineIdentifier == server.id }) else {
                return String(localized: "This Plex account can't see \(server.name) yet. Accept the invitation Plex sent by email, then try again.")
            }
            // With a server already in use, this one shows beside it.
            if auth.isAuthenticated {
                if !PlexExtraServers.shared.isEnabled(machineID: server.id) { PlexExtraServers.shared.setEnabled(true, machineID: server.id) }
                return nil
            }
            return await auth.selectServer(device) ? nil : String(localized: "Could not connect to server. Check your network.")
        } catch {
            return error.localizedDescription
        }
    }

    /// The server's address, its machine being chosen on the way when this device is in the same Tailscale network.
    /// A machine shared with someone can have another address there, but keeps its name.
    @discardableResult
    static func chooseMachine(of server: Invitation.Server, among machines: [TailnetMachine], routes: TailnetRoutes = .shared) -> URL? {
        guard let wanted = server.tailscale else { return server.url }
        if let host = server.url?.host(), let machine = machines.first(where: { $0.isNamed(host) }) {
            routes.set(machine, isOn: true)
            return server.url
        }
        guard let machine = machines.first(where: { $0.isNamed(wanted) }) else { return server.url }
        routes.set(machine, isOn: true)
        guard let url = server.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.host = machine.address
        return parts.url
    }
}
