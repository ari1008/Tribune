// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The Plex accounts of the people at home, beside the one the app is signed in with: each person watches with their own,
/// in a Plex Home or not. They open the server the app uses, never one of their own choosing.
///
/// The app's own sign-in is never touched: an account here lies over it while its person is here, and what was under it,
/// a Home profile included, is found again as it was. The tokens are in the Keychain and never leave the device.
@MainActor
final class PlexPeople {
    static let shared = PlexPeople()

    nonisolated struct Account: Codable, Equatable, Identifiable, Sendable {
        let id: Int
        let name: String
        var thumb: String?
        /// A managed account of a Plex Home, and the limits it has there.
        var restricted: Bool?
        var restrictionProfile: String?

        /// The account as the pages that show a Plex profile read it.
        var asProfile: PlexHomeUser {
            PlexHomeUser(id: id, uuid: "", title: name, thumb: thumb, restricted: restricted ?? false, restrictionProfile: restrictionProfile)
        }
    }

    /// Kept in the Keychain, one item for each account.
    nonisolated private struct Tokens: Codable {
        var plex: String
        /// By the server's machineIdentifier.
        var servers: [String: String] = [:]
    }

    enum Failure: LocalizedError, Equatable {
        case notSignedIn
        /// The account approved is the one the app is signed in with.
        case homeAccount(String)
        case noAccess(account: String, server: String)

        var errorDescription: String? {
            switch self {
            case .notSignedIn: String(localized: "Sign in to Plex first.")
            case .homeAccount(let name): String(localized: "\(name) is the account this app already uses. Approve the code with this person's own Plex account: sign out of plex.tv in the browser first if needed.")
            case .noAccess(let account, let server): String(localized: "\(account) has no access to \(server). Share its libraries with this account in Plex, then try again.")
            }
        }
    }

    /// What plex.tv answers. Tests pass their own.
    struct PlexTV {
        var approval = PlexApproval(app: .init(clientIdentifier: PlexAPI.clientIdentifier, name: PlexAPI.productName))
        var account: (_ token: String) async throws -> Account = PlexPeople.account
        var servers: (_ token: String) async throws -> [PlexDevice] = { try await PlexNetworkManager.shared.getServers(authToken: $0) }
        var revoke: (_ token: String) async -> Void = { await PlexNetworkManager.shared.revokeToken($0) }
    }

    /// Names the app's own sign-in in `Viewer.serverUsers`. The same on every device, unlike an account id.
    nonisolated static let homeID = "home"
    /// UserDefaults: whose account content loads with now; absent for the app's own sign-in.
    nonisolated static let activeKey = "plexPersonInPlace"
    private static let accountsKey = "plexPersonAccounts"
    nonisolated private static let tokensPrefix = "plexPersonTokens_"

    private let defaults: UserDefaults
    var plexTV: PlexTV
    private(set) var accounts: [Account]
    /// Whose content the pages hold, to load them again only when it changed.
    private var shownID: Int?

    init(defaults: UserDefaults = .standard, plexTV: PlexTV = PlexTV()) {
        self.defaults = defaults
        self.plexTV = plexTV
        accounts = defaults.data(forKey: Self.accountsKey).flatMap { try? JSONDecoder().decode([Account].self, from: $0) } ?? []
        shownID = Self.activeID(in: defaults)
    }

    // MARK: - Who is in place

    nonisolated static func activeID(in defaults: UserDefaults = .standard) -> Int? { defaults.object(forKey: activeKey) as? Int }

    var active: Account? { Self.activeID(in: defaults).flatMap { id in accounts.first { $0.id == id } } }

    func account(_ id: String?) -> Account? { id.flatMap { id in accounts.first { String($0.id) == id } } }

    static func plexToken(of id: Int) -> String? { tokens(of: id)?.plex }

    static func serverToken(of id: Int, on machineID: String?) -> String? { machineID.flatMap { tokens(of: id)?.servers[$0] } }

    private static func tokens(of id: Int) -> Tokens? {
        KeychainHelper.get(tokensPrefix + String(id)).flatMap { try? JSONDecoder().decode(Tokens.self, from: Data($0.utf8)) }
    }

    @discardableResult
    private static func keep(_ tokens: Tokens, of id: Int) -> Bool {
        guard let data = try? JSONEncoder().encode(tokens) else { return false }
        return KeychainHelper.set(String(decoding: data, as: UTF8.self), forKey: tokensPrefix + String(id))
    }

    // MARK: - Entering

    /// Plex as one of the servers the people at home have a user on; nil while the app is signed out of it.
    var server: ViewerServers.Server? {
        guard PlexAuthManager.shared.hasCredentials else { return nil }
        return ViewerServers.Server(kind: .plex, users: { self.users }, enterUser: { await self.enter($0) },
                                    checkPassword: { _, _ in throw MediaProviderError.unauthorized })
    }

    private var users: [OtherServerKind.ServerUser] {
        let auth = PlexAuthManager.shared, active = Self.activeID(in: defaults)
        return [.init(id: Self.homeID, name: auth.username ?? "Plex", isActive: active == nil)]
            // One whose token is missing for this server is to be entered again, not taken as being in place.
            + accounts.map { .init(id: String($0.id), name: $0.name, isActive: $0.id == active && !auth.isContentWithheld) }
    }

    /// Puts Plex on a person's account, or back on the app's own sign-in, which always works: it asks nobody.
    func enter(_ id: String) async -> ServerUserSwitchResult {
        let auth = PlexAuthManager.shared
        if id == Self.homeID {
            guard Self.activeID(in: defaults) != nil else { return .unchanged }
            defaults.removeObject(forKey: Self.activeKey)
            auth.contentSignInChanged()
            PlexUserProfileManager.shared.personLeft()
            return .switched
        }
        guard let account = account(id) else { return .linkPlex }
        if let problem = await renewAccess(of: account.id) { return problem }
        defaults.set(account.id, forKey: Self.activeKey)
        auth.contentSignInChanged()
        PlexUserProfileManager.shared.personEntered(account)
        return .switched
    }

    /// Asks plex.tv for the token of the person in place, which can change while they stay. False when they have none.
    func renewActive() async -> Bool {
        guard let id = Self.activeID(in: defaults) else { return true }
        let problem = await renewAccess(of: id)
        // Someone else came in meanwhile.
        guard Self.activeID(in: defaults) == id else { return true }
        PlexAuthManager.shared.contentSignInChanged()
        return problem == nil || !PlexAuthManager.shared.isContentWithheld
    }

    /// Nil when the account can open the app's server, now or as far as was known the last time.
    private func renewAccess(of id: Int) async -> ServerUserSwitchResult? {
        guard var tokens = Self.tokens(of: id) else { return .linkPlex }
        do {
            let (machineID, token) = try await access(with: tokens.plex)
            if tokens.servers[machineID] != token {
                tokens.servers[machineID] = token
                Self.keep(tokens, of: id)
            }
        } catch PlexAPIError.httpError(let status, _) where status == 401 || status == 403 {
            return .linkPlex
        } catch PlexAPIError.authenticationFailed {
            return .linkPlex
        } catch is Failure {
            return .noAccess
        } catch {
            // plex.tv is away: the server still knows the token it gave last.
            return Self.serverToken(of: id, on: PlexAuthManager.shared.selectedServerMachineID) == nil ? .unreachable : nil
        }
        return nil
    }

    /// The server the app uses, and the token this account has for it.
    private func access(with plexToken: String) async throws -> (machineID: String, token: String) {
        let auth = PlexAuthManager.shared
        let servers = try await plexTV.servers(plexToken)
        guard let server = auth.selectedServer(in: servers), let id = server.machineIdentifier else {
            throw Failure.noAccess(account: "", server: auth.savedServerName ?? "Plex")
        }
        return (id, server.accessToken ?? plexToken)
    }

    /// Loads the pages again when Plex changed hands. After the person did too, so nothing of one is filed under the other.
    func showContentOfWhoIsHere() {
        let id = Self.activeID(in: defaults)
        guard id != shownID else { return }
        shownID = id
        Task { await PlexUserProfileManager.shared.personChanged() }
    }

    // MARK: - Linking

    /// Someone's own account, approved on plex.tv with the code `ask` shows. No password passes through the app.
    func link(ask: @escaping @MainActor (PlexApproval.Code) -> Void) async throws -> Account {
        let auth = PlexAuthManager.shared
        guard auth.hasCredentials else { throw Failure.notSignedIn }
        await auth.loadAccountUserIDIfNeeded()
        let token = try await plexTV.approval.grant(from: nil) { await ask($0) }
        let account = try await plexTV.account(token)
        // Not revoked: plex.tv may have given the very token the app is signed in with.
        guard account.id != auth.syncAccountUserID else { throw Failure.homeAccount(account.name) }
        let isKnown = accounts.contains { $0.id == account.id }
        do {
            let (machineID, serverToken) = try await access(with: token)
            try Task.checkCancellation()
            guard Self.keep(Tokens(plex: token, servers: [machineID: serverToken]), of: account.id) else { throw PlexAPIError.authenticationFailed }
        } catch {
            if !isKnown { await plexTV.revoke(token) }
            if case Failure.noAccess(_, let server) = error { throw Failure.noAccess(account: account.name, server: server) }
            throw error
        }
        save(accounts.filter { $0.id != account.id } + [account])
        return account
    }

    /// Forgets the accounts nobody at home has any more, here and on plex.tv.
    func forget(allBut used: Set<String>) {
        let gone = accounts.filter { !used.contains(String($0.id)) }
        guard !gone.isEmpty else { return }
        for account in gone {
            if let token = Self.plexToken(of: account.id) { Task { [plexTV] in await plexTV.revoke(token) } }
            KeychainHelper.delete(Self.tokensPrefix + String(account.id))
        }
        save(accounts.filter { account in !gone.contains(account) })
    }

    /// The app signed out of Plex: the others watched through that sign-in.
    func signedOut() {
        defaults.removeObject(forKey: Self.activeKey)
        shownID = nil
        forget(allBut: [])
    }

    /// Tokens left in the Keychain by an install that is gone.
    static func deleteTokens() { KeychainHelper.deleteAll(withPrefix: tokensPrefix) }

    private func save(_ accounts: [Account]) {
        self.accounts = accounts
        if accounts.isEmpty { defaults.removeObject(forKey: Self.accountsKey) } else { defaults.set(try? JSONEncoder().encode(accounts), forKey: Self.accountsKey) }
    }

    private static func account(token: String) async throws -> Account {
        struct User: Decodable {
            let id: Int
            let title: String?
            let username: String?
            let friendlyName: String?
            let thumb: String?
            let restricted: Bool?
            let restrictionProfile: String?
        }
        let data = try await PlexNetworkManager.shared.requestData(
            URL(string: "https://plex.tv/api/v2/user")!,
            headers: ["X-Plex-Token": token, "X-Plex-Client-Identifier": PlexAPI.clientIdentifier, "Accept": "application/json"])
        let user = try JSONDecoder().decode(User.self, from: data)
        let name = [user.friendlyName, user.title, user.username].compactMap { $0 }.first { !$0.isEmpty }
        return Account(id: user.id, name: name ?? "Plex", thumb: user.thumb, restricted: user.restricted, restrictionProfile: user.restrictionProfile)
    }
}
