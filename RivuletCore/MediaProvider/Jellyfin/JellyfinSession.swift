// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//
//  JellyfinSession.swift
//  Rivulet
//
//  The signed-in server that speaks Jellyfin's API: sign in, sign out, and the
//  stored account the provider registry rebuilds from at launch. `jellyfin` is a
//  Jellyfin server, `silo` a Silo one, which answers the same routes. One server
//  of each at a time, the same model Plex uses. The token lives in the Keychain under
//  CredentialScope.server; everything else in UserDefaults.
//

import Foundation

/// Connection failures `MediaProviderError` has no name for. The client throws
/// `untrustedCertificate` on any request; the other two come from sign-in.
enum JellyfinSignInError: Error, Equatable {
    case notJellyfin
    case serverTooOld(version: String)
    case untrustedCertificate
}

@MainActor
struct JellyfinSession {
    static let jellyfin = JellyfinSession(kind: .jellyfin)
    static let silo = JellyfinSession(kind: .silo)

    let kind: MediaProviderKind

    struct Account: Codable, Equatable {
        let serverURL: URL
        let serverID: String
        let serverName: String
        let userID: String
        let userName: String
        /// Nil is Jellyfin, as in every account stored before Silo.
        var kind: MediaProviderKind?

        var providerID: String { "\((kind ?? .jellyfin).rawValue):\(serverID)" }
    }

    /// UserDefaults keys are the kind's own, so one of each can be signed in.
    var accountKey: String { "\(kind.rawValue)Account" }

    /// Set at launch (`RivuletApp.init`) to reload the Jellyfin browse state.
    /// Runs after sign-in and sign-out, once the registry holds the new
    /// provider (or no longer does). A closure so the session stays free of
    /// view-layer stores, like `PlexAuthManager.onAuthenticated`.
    static var onChanged: (() -> Void)?

    /// Every route JellyfinProvider calls exists unchanged in 10.10.7, 10.11.11
    /// and 12.1.0 (checked against each release's OpenAPI spec), and all three
    /// accept the MediaBrowser header and `ApiKey=`. Older servers lack
    /// /UserViews and /UserItems/Resume.
    nonisolated static let minimumVersion = (major: 10, minor: 10)

    var account: Account? {
        guard let data = UserDefaults.standard.data(forKey: accountKey) else { return nil }
        return try? JSONDecoder().decode(Account.self, from: data)
    }

    /// The provider for the stored account, or nil when signed out or the
    /// Keychain lost the token.
    func storedProvider() -> JellyfinProvider? {
        guard let account,
              let token = CredentialRegistry.shared.token(for: .server(providerID: account.providerID))
        else { return nil }
        return JellyfinProvider(
            serverID: account.serverID,
            displayName: account.serverName,
            userID: account.userID,
            client: JellyfinClient(baseURL: account.serverURL, token: token),
            kind: kind
        )
    }

    /// Probe, check the version, trade the password for a token, persist, and
    /// register the provider. The password is never stored.
    func signIn(
        serverURL: URL,
        username: String,
        password: String,
        transport: @escaping JellyfinClient.Transport = { try await URLSession.shared.data(for: $0) }
    ) async throws -> Account {
        let (anonymous, info) = try await findServer(at: serverURL, transport: transport)
        let auth: JFAuthenticationResult = try await anonymous.post(
            "Users/AuthenticateByName", body: JFAuthenticateByName(username: username, pw: password)
        )
        return try await save(auth, info: info, serverURL: TailnetRoutes.shared.original(anonymous.baseURL), username: username)
    }

    /// Sign-in by Quick Connect (#481): hands `showCode` the code to approve on a
    /// signed-in device, then polls until it is approved or the task is cancelled.
    /// A server with Quick Connect off answers `unauthorized`; an expired code `notFound`.
    func signInWithQuickConnect(
        serverURL: URL,
        pollInterval: Duration = .seconds(3),
        showCode: (String) -> Void,
        transport: @escaping JellyfinClient.Transport = { try await URLSession.shared.data(for: $0) }
    ) async throws -> Account {
        let (anonymous, info) = try await findServer(at: serverURL, transport: transport)
        let started: JFQuickConnect = try await anonymous.post("QuickConnect/Initiate")
        guard let code = started.code, let secret = started.secret else { throw MediaProviderError.notFound }
        showCode(code)
        while true {
            try await Task.sleep(for: pollInterval)
            let status: JFQuickConnect = try await anonymous.get(
                "QuickConnect/Connect", [URLQueryItem(name: "secret", value: secret)]
            )
            if status.authenticated == true { break }
        }
        let auth: JFAuthenticationResult = try await anonymous.post(
            "Users/AuthenticateWithQuickConnect", body: JFQuickConnectAuthenticate(secret: secret)
        )
        return try await save(auth, info: info, serverURL: TailnetRoutes.shared.original(anonymous.baseURL), username: "")
    }

    /// The first of `addresses(for:)` where a server answers. Nothing but the public server info is asked
    /// before a server is found.
    private func findServer(
        at typed: URL, transport: @escaping JellyfinClient.Transport
    ) async throws -> (JellyfinClient, JFPublicSystemInfo) {
        let addresses = addresses(for: typed)
        var unanswered: (any Error)?
        for (index, address) in addresses.enumerated() {
            // A guess that nothing answers, such as a closed port, must not hold the sign-in for long.
            let probe: JellyfinClient.Transport = index == 0 ? transport : { request in
                var request = request
                request.timeoutInterval = 8
                return try await transport(request)
            }
            do {
                let info = try await checkedServer(JellyfinClient(baseURL: address, token: nil, transport: probe))
                return (JellyfinClient(baseURL: address, token: nil, transport: transport), info)
            } catch JellyfinSignInError.notJellyfin {
                continue
            } catch let error as JellyfinSignInError {
                throw error
            } catch {
                // The address typed must answer; the others are only guesses. A Silo typed without its port
                // gets the guesses too.
                if index == 0 {
                    guard kind == .silo else { throw error }
                    unanswered = error
                }
                try Task.checkCancellation()
            }
        }
        throw unanswered ?? JellyfinSignInError.notJellyfin
    }

    /// The address typed, then `/jellyfin` under it: Ether-Remix answers Plex apps at its address and
    /// Jellyfin apps there, and some reverse proxies do the same. A Silo server answers Jellyfin apps on
    /// a port of their own, so its everyday address leads there too.
    func addresses(for typed: URL) -> [URL] {
        let address = Self.normalizedServerURL(typed)
        var addresses = [address]
        if address.lastPathComponent != "jellyfin" { addresses.append(address.appending(path: "jellyfin")) }
        if kind == .silo, let other = SiloPorts.jellyfin(for: address) { addresses.append(other) }
        return addresses
    }

    /// The address answers as a Jellyfin server new enough for Rivulet.
    private func checkedServer(_ anonymous: JellyfinClient) async throws -> JFPublicSystemInfo {
        let info: JFPublicSystemInfo
        do {
            info = try await anonymous.get("System/Info/Public")
        } catch MediaProviderError.unreachable {
            throw MediaProviderError.unreachable
        } catch JellyfinSignInError.untrustedCertificate {
            throw JellyfinSignInError.untrustedCertificate
        } catch {
            // Reachable but not Jellyfin's API: a wrong port, a web page, Emby.
            throw JellyfinSignInError.notJellyfin
        }
        guard info.productName == "Jellyfin Server", let serverID = info.id, !serverID.isEmpty else {
            throw JellyfinSignInError.notJellyfin
        }
        guard Self.isSupported(version: info.version) else {
            throw JellyfinSignInError.serverTooOld(version: info.version ?? "unknown")
        }
        return info
    }

    private func save(
        _ auth: JFAuthenticationResult, info: JFPublicSystemInfo, serverURL: URL, username: String
    ) async throws -> Account {
        guard let token = auth.accessToken, let userID = auth.user?.id, let serverID = info.id else {
            throw MediaProviderError.unauthorized
        }

        let account = Account(
            serverURL: serverURL,
            serverID: serverID,
            serverName: info.serverName ?? kind.displayName,
            userID: userID,
            userName: auth.user?.name ?? username,
            kind: kind == .jellyfin ? nil : kind
        )
        try await persist(account, token: token)
        return account
    }

    private func persist(_ account: Account, token: String) async throws {
        try await CredentialRegistry.shared.setToken(token, for: .server(providerID: account.providerID))
        UserDefaults.standard.set(try JSONEncoder().encode(account), forKey: accountKey)
        UserDefaults.standard.removeObject(forKey: vaultUserKey)
        MediaProviderRegistry.shared.populateFromCurrentAuth()
        MusicProviderRegistry.shared.populateFromCurrentAuth()
        Self.onChanged?()
        CloudSync.shared.accountsChanged()
    }

    /// Signs in with a token another device holds, after one authenticated call proves the server takes it.
    /// Refused when this device already has a server or the server rejects the token.
    func adopt(
        account: Account, token: String,
        transport: @escaping JellyfinClient.Transport = { try await URLSession.shared.data(for: $0) }
    ) async -> AdoptOutcome {
        guard self.account == nil else { return .refused }
        let client = JellyfinClient(baseURL: account.serverURL, token: token, transport: transport)
        do {
            let _: JFUser = try await client.get("Users/Me")
        } catch MediaProviderError.unauthorized {
            return .refused
        } catch {
            return .unavailable
        }
        return (try? await persist(account, token: token)) != nil ? .adopted : .unavailable
    }

    /// Forgets everything locally, then revokes the token server-side without
    /// waiting. An unreachable server (the likeliest reason to sign out) must
    /// not hold the row for the 60s request timeout, and a second press finds
    /// nothing left to sign out. With iCloud Sync the token is shared, so only
    /// `.everywhere` revokes it; a caller that does not ask gets this device only.
    func signOut(
        scope signOutScope: SignOutScope? = nil,
        isShared: @MainActor (String) -> Bool = { CloudSync.shared.wasShared(accountID: $0) },
        transport: @escaping JellyfinClient.Transport = { try await URLSession.shared.data(for: $0) }
    ) async {
        guard let account else { return }
        let signOutScope = signOutScope ?? .thisDevice
        let shared = isShared(account.providerID)
        let vaultID = vaultUserID
        let scope = CredentialScope.server(providerID: account.providerID)
        let token = CredentialRegistry.shared.token(for: scope)
        await CredentialRegistry.shared.clearToken(for: scope)
        await removeAllSavedUsers(scope: signOutScope, vaultUserID: vaultID, shared: shared, transport: transport)
        UserDefaults.standard.removeObject(forKey: accountKey)
        UserDefaults.standard.removeObject(forKey: vaultUserKey)
        MediaProviderRegistry.shared.populateFromCurrentAuth()
        MusicProviderRegistry.shared.populateFromCurrentAuth()
        Self.onChanged?()
        if signOutScope != .syncedRemoval {
            CloudSync.shared.signedOut(accountID: account.providerID, identity: nil, scope: signOutScope)
        }

        guard let token, signOutScope.revokesOwnToken(sharedViaICloud: shared && account.userID == vaultID) else { return }
        let client = JellyfinClient(baseURL: account.serverURL, token: token, transport: transport)
        Task { try? await client.post("Sessions/Logout") }
    }

    /// Accepts what a user copies out of a browser:
    /// "http://nas:8096/web/#/home.html" -> "http://nas:8096". A reverse-proxy
    /// subpath ("https://host/jellyfin/web/") keeps its "/jellyfin". Ether-Remix's console
    /// ("http://nas:32400/ether/") gives the address of its server.
    nonisolated static func normalizedServerURL(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.query = nil
        components.fragment = nil
        var parts = components.path.split(separator: "/")
        if let page = parts.lastIndex(where: { $0 == "web" || $0 == "ether" }) { parts.removeSubrange(page...) }
        components.path = parts.isEmpty ? "" : "/" + parts.joined(separator: "/")
        return components.url ?? url
    }

    /// "12.1.0" -> true. Unparseable -> false: refuse rather than guess.
    nonisolated static func isSupported(version: String?) -> Bool {
        let parts = (version ?? "").split(separator: ".").compactMap { Int($0) }
        guard parts.count >= 2 else { return false }
        return (parts[0], parts[1]) >= (minimumVersion.major, minimumVersion.minor)
    }

    /// What a failed Quick Connect sign-in tells the user.
    func quickConnectFailureMessage(for error: Error) -> String {
        switch error {
        case MediaProviderError.unauthorized where kind == .silo:
            String(localized: "Quick Connect is off on this server.")
        case MediaProviderError.unauthorized:
            String(localized: "Quick Connect is off on this server. Turn it on in the Jellyfin dashboard, under General.")
        case MediaProviderError.notFound:
            String(localized: "That code expired. Try again.")
        default:
            failureMessage(for: error)
        }
    }

    /// What a failed sign-in tells the user.
    func failureMessage(for error: Error) -> String {
        switch error {
        case JellyfinSignInError.notJellyfin where kind == .silo:
            String(localized: "No Silo server answers apps at that address. Ask whoever runs it for the address for Jellyfin apps, usually with port 8096.")
        case JellyfinSignInError.notJellyfin:
            String(localized: "That address isn't a Jellyfin server. Check the port. An Emby server signs in under Emby Server.")
        case JellyfinSignInError.serverTooOld(let version):
            String(localized: "This server runs Jellyfin \(version). Rivulet needs \(Self.minimumVersion.major).\(Self.minimumVersion.minor) or newer.")
        case JellyfinSignInError.untrustedCertificate:
            String(localized: "This server's HTTPS certificate isn't trusted. Try its http:// address.")
        case MediaProviderError.unauthorized where kind == .silo:
            String(localized: "Silo didn't accept that username and password. If your account has several profiles, write the profile after the name, like name#Profile.")
        case MediaProviderError.unauthorized:
            String(localized: "Jellyfin didn't accept that username and password.")
        default:
            String(localized: "Couldn't reach that server. Check the address and port.")
        }
    }
}

/// The two ports of a Silo server, as it is installed: its own pages and API, and Jellyfin apps.
nonisolated enum SiloPorts {
    static let own = 8090
    static let jellyfinApps = 8096

    static func jellyfin(for address: URL) -> URL? { address.onPort(jellyfinApps) }
    static func own(for address: URL) -> URL? { address.onPort(own) }
}

private nonisolated extension URL {
    /// The same host on another port, without a path; nil when it is the same port already.
    func onPort(_ port: Int) -> URL? {
        guard self.port != port, var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return nil }
        components.port = port
        components.path = ""
        return components.url
    }
}
