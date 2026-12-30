// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Observation

/// The signed-in server for requests, a Seerr or a Silo. The address and name are preferences; the credential stays in the Keychain,
/// and the password is never stored. Each person signs in with their own account, so a request waits for an answer
/// under their name; the first person's Seerr is also in iCloud. A Silo sign-in stays on its device, since each device
/// renews its own.
@Observable @MainActor
final class SeerrSession {
    static let shared = SeerrSession()

    nonisolated enum Service: String, Codable { case seerr, silo }

    nonisolated struct Account: Codable, Equatable {
        let serverURL: URL
        let serverName: String
        let userID: Int
        let userName: String
        /// Nil is a Seerr, as in every account stored before Silo.
        var kind: Service?
        /// Whether the others at home sign in to it with Plex. Nil in an account stored before that was possible.
        var isForPlex: Bool?

        var service: Service { kind ?? .seerr }
    }

    /// What iCloud carries, in its encrypted record.
    nonisolated struct SyncBody: Codable, Equatable {
        let account: Account
        let credential: String
    }

    enum SignInMethod: Hashable { case plex, mediaServer, seerr, apiKey, silo }

    nonisolated static let syncID = "seerr"
    nonisolated static let accountKey = "seerrAccount"
    static let credentialKey = "seerrCredential"

    private(set) var account: Account? {
        didSet { if account != oldValue { feed = SeerrFeed() } }
    }
    /// What the Requests page last showed this account, so it opens on it.
    private(set) var feed = SeerrFeed()
    /// Bumped when a request is made or taken back, so pages showing its state ask again.
    private(set) var revision = 0

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let transport: SeerrClient.Transport?
    /// The signed-in server; one for each sign-in, since a Silo's holds its session.
    @ObservationIgnored private var server: (any RequestServer)?
    /// Whose account this is (`Viewer.suffix`), nil for the first person.
    private var viewer: String?

    init(defaults: UserDefaults = .standard, transport: SeerrClient.Transport? = nil) {
        self.defaults = defaults
        self.transport = transport
        use(viewer: defaults.string(forKey: ViewerKeys.activeKey))
    }

    // MARK: - Whose account

    /// Someone else is here, with their own account or none yet.
    func use(viewer: String?) {
        let saved = saved(for: viewer)
        self.viewer = viewer
        server = saved.map { makeServer($0.account, $0.credential, for: viewer) }
        account = saved?.account
        revision += 1
    }

    /// Everything a person who left the app had here.
    static func forget(viewer: String) { KeychainHelper.delete(ViewerKeys.key(credentialKey, viewer: viewer)) }

    private func saved(for viewer: String?) -> (account: Account, credential: SeerrCredential)? {
        guard let data = defaults.data(forKey: ViewerKeys.key(Self.accountKey, viewer: viewer)),
              let account = try? JSONDecoder().decode(Account.self, from: data),
              let credential = KeychainHelper.get(ViewerKeys.key(Self.credentialKey, viewer: viewer)).flatMap(SeerrCredential.init(stored:))
        else { return nil }
        return (account, credential)
    }

    /// The home's server, which the others sign in to with their own account.
    var homeServer: URL? { saved(for: nil)?.account.serverURL }
    /// The way of signing in that fits `homeServer`.
    var homeMethod: SignInMethod {
        guard let home = saved(for: nil)?.account else { return .mediaServer }
        return home.service == .silo ? .silo : home.isForPlex == true ? .plex : .mediaServer
    }
    /// The way of signing in that likely fits who is here, before they choose.
    var suggestedMethod: SignInMethod { viewer != nil ? homeMethod : plexAccount != nil ? .plex : .mediaServer }
    /// Whether this sign-in is one iCloud may carry.
    var isShareable: Bool { account?.service == .seerr }

    var isSignedIn: Bool { account != nil }
    /// Whether the Requests page shows: signed in, or invited to. It lists films of every kind.
    var isOffered: Bool {
        // Read first, so a view asking follows the account.
        let isSignedIn = isSignedIn
        return RequestLinks.isForWhoIsHere && (isSignedIn || viewer != nil && homeServer != nil)
    }

    /// The signed-in server, nil when signed out.
    var client: (any RequestServer)? { account == nil ? nil : server }

    /// What the server at this address is, before anyone signs in.
    func probe(_ address: String) async throws -> (info: SeerrServerInfo, baseURL: URL) {
        guard let url = URL(string: sanitizeURL(address)), url.host() != nil else { throw SeerrError.notSeerr }
        return try await makeClient(url, nil).serverInfo()
    }

    /// The Plex account of who is here: the one signed in for the first person, their own for someone who has one.
    var plexAccount: (name: String?, token: String)? {
        guard viewer == nil || PlexPeople.shared.active != nil, let token = PlexAuthManager.shared.accountContentToken else { return nil }
        return (PlexUserProfileManager.shared.selectedUser?.displayName ?? PlexAuthManager.shared.username, token)
    }

    /// Signs in with a Plex account, as Seerr's own page does. `account` is one signed in here; without it, `ask` shows the
    /// code to approve on plex.tv.
    func signInWithPlex(address: String, account: String?, approval: (PlexApproval.App) -> PlexApproval = { PlexApproval(app: $0) },
                        ask: @escaping @MainActor (PlexApproval.Code) -> Void) async throws {
        let owner = viewer
        let server = try await probe(address)
        guard server.info.isForPlex else { throw SeerrError.notForPlex }
        guard server.info.mediaServerLogin != false else { throw SeerrError.signInDisabled }
        let app = PlexApproval.App(clientIdentifier: server.info.plexClientIdentifier ?? UUID().uuidString, name: "Seerr")
        let token = try await approval(app).grant(from: account) { await ask($0) }
        try finish(try await makeClient(server.baseURL, nil).signIn(plexToken: token), on: server, user: "", for: owner)
    }

    private func finish(_ signedIn: (user: SeerrUser, credential: SeerrCredential), on server: (info: SeerrServerInfo, baseURL: URL),
                        user: String, for owner: String?) throws {
        let account = Account(serverURL: server.baseURL, serverName: server.info.applicationTitle ?? "Seerr", userID: signedIn.user.id,
                              userName: signedIn.user.displayName ?? user, isForPlex: server.info.isForPlex)
        guard keep(account, signedIn.credential, for: owner) else { throw SeerrError.server(nil) }
        if owner == nil { CloudSync.shared.accountsChanged() }
    }

    /// Every way but Plex. `user` is a user name, an email or empty, and `secret` a password or the API key, as `method` says.
    func signIn(address: String, method: SignInMethod, user: String, secret: String) async throws {
        let owner = viewer
        if method == .silo { return try await signInToSilo(address: address, user: user, password: secret, for: owner) }
        let server = try await probe(address)
        let anonymous = makeClient(server.baseURL, nil)
        let signedIn: (user: SeerrUser, credential: SeerrCredential)
        switch method {
        case .mediaServer: signedIn = try await anonymous.signIn(mediaServerUser: user, password: secret)
        case .seerr: signedIn = try await anonymous.signIn(email: user, password: secret)
        case .apiKey:
            let key = SeerrCredential.apiKey(secret.trimmingCharacters(in: .whitespacesAndNewlines))
            do {
                signedIn = (try await makeClient(server.baseURL, key).currentUser(), key)
            } catch SeerrError.signedOut {
                throw SeerrError.wrongCredentials
            }
        case .plex, .silo: return
        }
        try finish(signedIn, on: server, user: user, for: owner)
    }

    // MARK: - Silo

    private func signInToSilo(address: String, user: String, password: String, for owner: String?) async throws {
        guard let url = URL(string: sanitizeURL(address)), url.host() != nil else { throw SeerrError.notSilo }
        let silo = try await SiloRequests.find(url, transport: transport ?? { try await SeerrClient.session.data(for: $0) })
        let signedIn = try await silo.signIn(user: user, password: password)
        var asking = silo
        asking.profileID = signedIn.signIn.profileID
        asking.access = SiloAccess(signedIn.signIn, access: signedIn.accessToken)
        do {
            try await asking.checkTakesRequests()
        } catch {
            await asking.signOut()
            throw error
        }
        let account = Account(serverURL: silo.baseURL, serverName: "Silo", userID: signedIn.userID, userName: signedIn.userName, kind: .silo)
        guard keep(account, .silo(signedIn.signIn), for: owner) else { throw SeerrError.server(nil) }
    }

    /// After signing in to a Silo media server: the same account makes its requests, so nobody signs in twice. Says
    /// nothing when it can't (requests turned off, an address of its own): the Requests account page is there for that.
    /// Another request server already signed in stays.
    func linkSilo(address: URL, user: String, password: String) async {
        let owner = viewer
        guard saved(for: owner) == nil else { return }
        try? await signInToSilo(address: address.absoluteString, user: user, password: password, for: owner)
    }

    /// The server replaced the token a sign-in is kept by. Not if that sign-in is no longer the one here.
    private func renewed(_ old: SiloSignIn, _ new: SiloSignIn, for owner: String?) {
        guard saved(for: owner)?.credential == .silo(old) else { return }
        KeychainHelper.set(SeerrCredential.silo(new).stored, forKey: ViewerKeys.key(Self.credentialKey, viewer: owner))
    }

    /// False when the Keychain won't hold the credential.
    private func keep(_ account: Account, _ credential: SeerrCredential, for owner: String?) -> Bool {
        guard let data = try? JSONEncoder().encode(account),
              KeychainHelper.set(credential.stored, forKey: ViewerKeys.key(Self.credentialKey, viewer: owner)) else { return false }
        defaults.set(data, forKey: ViewerKeys.key(Self.accountKey, viewer: owner))
        guard owner == viewer else { return true }
        server = makeServer(account, credential, for: owner)
        self.account = account
        revision += 1
        return true
    }

    // MARK: - iCloud

    var syncBody: SyncBody? {
        guard let saved = saved(for: nil), saved.account.service == .seerr else { return nil }
        return SyncBody(account: saved.account, credential: saved.credential.stored)
    }

    /// Signs in with another device's account, once the server has accepted it from here.
    func adopt(_ body: SyncBody) async -> AdoptOutcome {
        // A Silo signed in here is this device's choice: another device's Seerr doesn't take its place.
        guard saved(for: nil)?.account.service != .silo, body.account.service == .seerr,
              let credential = SeerrCredential(stored: body.credential) else { return .refused }
        do {
            _ = try await makeClient(body.account.serverURL, credential).currentUser()
        } catch SeerrError.signedOut {
            return .refused
        } catch {
            return .unavailable
        }
        return keep(body.account, credential, for: nil) ? .adopted : .unavailable
    }

    /// Ends the session on the server too, unless other devices use it. An API key is the server's own, so it stays valid.
    func signOut(scope: SignOutScope = .thisDevice) {
        // Another device only ever removes the first person's.
        let owner = scope == .syncedRemoval ? nil : viewer
        let saved = saved(for: owner), isSilo = saved?.account.service == .silo
        if let saved, saved.credential.isOwnSession,
           scope.revokesToken(everShared: !isSilo && owner == nil && CloudSync.shared.wasShared(accountID: Self.syncID)) {
            let client = makeServer(saved.account, saved.credential, for: owner)
            Task { await client.signOut() }
        }
        if scope != .syncedRemoval, owner == nil, !isSilo { CloudSync.shared.signedOut(accountID: Self.syncID, identity: nil, scope: scope) }
        KeychainHelper.delete(ViewerKeys.key(Self.credentialKey, viewer: owner))
        defaults.removeObject(forKey: ViewerKeys.key(Self.accountKey, viewer: owner))
        guard owner == viewer else { return }
        server = nil
        account = nil
        revision += 1
    }

    func request(_ id: SeerrTitle.ID, seasons: [Int] = []) async throws {
        guard let client else { throw SeerrError.signedOut }
        try await client.request(id, seasons: seasons)
        revision += 1
    }

    func cancel(_ request: SeerrRequest) async throws {
        guard let client else { throw SeerrError.signedOut }
        try await client.cancel(requestID: request.id)
        revision += 1
    }

    private func makeServer(_ account: Account, _ credential: SeerrCredential, for owner: String?) -> any RequestServer {
        guard case .silo(let signIn) = credential else { return makeClient(account.serverURL, credential) }
        var silo = SiloRequests(baseURL: account.serverURL, profileID: signIn.profileID, access: SiloAccess(signIn) { [weak self] old, new in
            await self?.renewed(old, new, for: owner)
        })
        if let transport { silo.transport = transport }
        return silo
    }

    private func makeClient(_ url: URL, _ credential: SeerrCredential?) -> SeerrClient {
        var client = SeerrClient(baseURL: url, credential: credential)
        if let transport { client.transport = transport }
        return client
    }
}

nonisolated extension SeerrCredential {
    /// A session opened for this sign-in, unlike an API key, which is the server's own.
    var isOwnSession: Bool {
        if case .apiKey = self { false } else { true }
    }

    /// One Keychain string for every kind.
    var stored: String {
        switch self {
        case .session(let value): "session:" + value
        case .apiKey(let value): "key:" + value
        case .silo(let signIn): "silo:" + signIn.profileID + ":" + signIn.refreshToken
        }
    }

    init?(stored: String) {
        if stored.hasPrefix("session:") {
            self = .session(String(stored.dropFirst("session:".count)))
        } else if stored.hasPrefix("key:") {
            self = .apiKey(String(stored.dropFirst("key:".count)))
        } else if stored.hasPrefix("silo:") {
            let parts = stored.dropFirst("silo:".count).split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            self = .silo(SiloSignIn(refreshToken: String(parts[1]), profileID: String(parts[0])))
        } else {
            return nil
        }
    }
}
