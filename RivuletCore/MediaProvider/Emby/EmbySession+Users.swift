// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

//
//  EmbySession+Users.swift
//  Rivulet
//
//  More users of a signed-in Emby server, for the profile picker. `account(on:)` stays the one
//  active user every other part of the app reads; the others wait in `savedUsers(on:)`, each with
//  its own token under `CredentialScope.serverUser`. Switching swaps one in, so nothing keyed
//  on the active account changes shape. A switch is device-local: iCloud Sync keeps carrying the
//  user the server was signed in with (`vaultCredential`), and saved users never ride it.
//

import Foundation

extension EmbySession {

    static let savedUsersKey = "embySavedUsers"
    /// The user whose sign-in iCloud Sync carries, set when the server is signed in or adopted.
    static let vaultUserKey = "embyVaultUser"

    /// Runs just before a switch changes the active user (the tvOS music queue stops here).
    static var onWillSwitchUser: (() -> Void)?

    /// The first server's other signed-in users.
    static var savedUsers: [Account] { savedUsers(on: nil) }

    /// Every signed-in user of the first server, the active one first.
    static var users: [Account] { users(on: nil) }

    static func users(on server: String?) -> [Account] { [account(on: server)].compactMap { $0 } + savedUsers(on: server) }

    private static func savedScope(_ user: Account) -> CredentialScope {
        .serverUser(providerID: user.providerID, userID: user.userID)
    }

    /// The user the vault holds; the active one until a switch says otherwise.
    static var vaultUserID: String? { vaultUserID(on: nil) }

    static func vaultUserID(on server: String?) -> String? { pinnedVaultUser(on: server) ?? account(on: server)?.userID }

    static var vaultCredential: (account: Account, token: String)? { vaultCredential(on: nil) }

    /// What iCloud Sync exports for a server: the user it was signed in with and that user's token,
    /// wherever a switch has put them. Nil once that user was removed here.
    static func vaultCredential(on server: String?) -> (account: Account, token: String)? {
        guard let active = account(on: server), let vaultID = vaultUserID(on: server) else { return nil }
        if active.userID == vaultID {
            return CredentialRegistry.shared.token(for: .server(providerID: active.providerID)).map { (active, $0) }
        }
        guard let saved = savedUsers(on: server).first(where: { $0.userID == vaultID }),
              let token = CredentialRegistry.shared.token(for: savedScope(saved)) else { return nil }
        return (saved, token)
    }

    /// Ends a session this device opened, unless the token is one it still holds: a server may hand
    /// back the same token for the same user and device.
    private static func endSession(
        token: String, serverURL: URL, transport: @escaping EmbyClient.Transport
    ) {
        let held = accounts.compactMap { CredentialRegistry.shared.token(for: .server(providerID: $0.providerID)) }
            + accounts.flatMap { savedUsers(on: $0.providerID) }.compactMap { CredentialRegistry.shared.token(for: savedScope($0)) }
        guard !held.contains(token) else { return }
        let client = EmbyClient(baseURL: serverURL, token: token, transport: transport)
        Task { try? await client.post("Sessions/Logout") }
    }

    /// Signs another user of a signed-in server in and keeps them for the picker; the active
    /// user stays. Signing in the active user again changes nothing.
    @discardableResult
    static func addUser(
        username: String,
        password: String,
        on server: String? = nil,
        transport: @escaping EmbyClient.Transport = { try await URLSession.shared.data(for: $0) },
        isShared: @MainActor (String) -> Bool = { CloudSync.shared.wasShared(accountID: $0) }
    ) async throws -> Account {
        guard let active = account(on: server) else { throw MediaProviderError.unauthorized }
        let client = EmbyClient(baseURL: active.serverURL, token: nil, transport: transport)
        let auth = try await client.authenticate(username: username, password: password)
        guard let token = auth.accessToken, let userID = auth.user?.id?.value else { throw MediaProviderError.unauthorized }
        // The address may now reach another server; a user of it does not belong in this picker.
        guard auth.serverId == active.serverID else {
            endSession(token: token, serverURL: active.serverURL, transport: transport)
            throw EmbySignInError.notEmby
        }
        guard userID != active.userID else {
            endSession(token: token, serverURL: active.serverURL, transport: transport)
            return active
        }
        let policy = await fetchUserPolicy(EmbyClient(baseURL: active.serverURL, token: token, transport: transport),
                                           userID: userID)
        // The sign-in waited on the network: the user it was for must still be the active one.
        guard let now = account(on: active.providerID), now.userID == active.userID else {
            endSession(token: token, serverURL: active.serverURL, transport: transport)
            throw CancellationError()
        }
        let user = Account(serverURL: active.serverURL, serverID: active.serverID, serverName: active.serverName,
                           userID: userID, userName: auth.user?.name ?? username, policy: policy)
        let replaced = CredentialRegistry.shared.token(for: savedScope(user))
        guard KeychainHelper.set(token, forKey: savedScope(user).keychainKey) else {
            endSession(token: token, serverURL: active.serverURL, transport: transport)
            throw MediaProviderError.backendSpecific(underlying: String(localized: "Failed to write credential to Keychain"))
        }
        setSavedUsers(savedUsers(on: user.providerID).filter { $0.userID != userID } + [user], on: user.providerID)
        onChanged?()
        // The same user added again: the session their old token held ends, unless iCloud shared it.
        if let replaced, replaced != token, !(userID == vaultUserID(on: user.providerID) && isShared(user.providerID)) {
            endSession(token: replaced, serverURL: active.serverURL, transport: transport)
        }
        return user
    }

    /// Makes a saved user the active one; the active user takes their place in `savedUsers`. The
    /// user's token is tried first, so a revoked sign-in changes nothing. Never touches iCloud
    /// Sync: the vault keeps the user the server was signed in with. `evenOffline` also switches when
    /// the server can't be reached, so a person can enter their profile and watch their downloads.
    @discardableResult
    static func switchUser(
        to userID: String,
        on server: String? = nil,
        evenOffline: Bool = false,
        transport: @escaping EmbyClient.Transport = { try await URLSession.shared.data(for: $0) }
    ) async -> ServerUserSwitchResult {
        guard let active = account(on: server), active.userID != userID else { return .unchanged }
        let server = active.providerID
        guard let next = savedUsers(on: server).first(where: { $0.userID == userID }),
              let nextToken = CredentialRegistry.shared.token(for: savedScope(next))
        else { return .failed }
        do {
            let _: EmbyUser = try await EmbyClient(baseURL: next.serverURL, token: nextToken, transport: transport).get("Users/\(next.userID)")
        } catch MediaProviderError.unauthorized {
            return .signInAgain
        } catch {
            guard evenOffline else { return .unreachable }
        }
        // The check waited on the network; the swap needs the same state it started from.
        guard account(on: server) == active, savedUsers(on: server).contains(next),
              CredentialRegistry.shared.token(for: savedScope(next)) == nextToken,
              let activeToken = CredentialRegistry.shared.token(for: .server(providerID: active.providerID))
        else { return .failed }
        let activeSaved = CredentialRegistry.shared.token(for: savedScope(active))
        guard KeychainHelper.set(activeToken, forKey: savedScope(active).keychainKey) else { return .failed }
        guard KeychainHelper.set(nextToken, forKey: CredentialScope.server(providerID: next.providerID).keychainKey) else {
            // Nothing else changed: put the first write back so no second copy of the token stays.
            if let activeSaved { KeychainHelper.set(activeSaved, forKey: savedScope(active).keychainKey) }
            else { KeychainHelper.delete(savedScope(active).keychainKey) }
            return .failed
        }
        onWillSwitchUser?()
        // The first switch pins the vault to the user being left, before anything else moves.
        if pinnedVaultUser(on: server) == nil { setVaultUser(active.userID, on: server) }
        KeychainHelper.delete(savedScope(next).keychainKey)
        setSavedUsers(savedUsers(on: server).filter { $0.userID != userID } + [active], on: server)
        try? store(next)
        TitleCopies.Cache.shared.removeAll()
        MediaProviderRegistry.shared.populateFromCurrentAuth()
        MusicProviderRegistry.shared.populateFromCurrentAuth()
        onChanged?()
        if !evenOffline { ViewerStore.shared.serverUserChosen(userID, on: .emby, server: server) }
        return .switched
    }

    /// Forgets a saved user here and ends their server session without waiting. The user the
    /// vault carries keeps that session once iCloud shared it: another device holds the same
    /// token. `revoke` overrides that default.
    static func removeUser(
        _ userID: String,
        on server: String? = nil,
        revoke: Bool? = nil,
        isShared: @MainActor (String) -> Bool = { CloudSync.shared.wasShared(accountID: $0) },
        transport: @escaping EmbyClient.Transport = { try await URLSession.shared.data(for: $0) }
    ) async {
        guard let user = savedUsers(on: server).first(where: { $0.userID == userID }) else { return }
        let revoke = revoke ?? !(user.userID == vaultUserID(on: server) && isShared(user.providerID))
        let token = CredentialRegistry.shared.token(for: savedScope(user))
        await CredentialRegistry.shared.clearToken(for: savedScope(user))
        setSavedUsers(savedUsers(on: server).filter { $0.userID != userID }, on: server)
        onChanged?()
        guard revoke, let token else { return }
        endSession(token: token, serverURL: user.serverURL, transport: transport)
    }

    /// Part of signing out of the server: every saved user goes too, and their own sessions end
    /// (only the vault user's token may be one iCloud shared). `vaultUserID` is read before the
    /// sign-out clears it.
    static func removeAllSavedUsers(
        on server: String, scope: SignOutScope, vaultUserID: String?, shared: Bool, transport: @escaping EmbyClient.Transport
    ) async {
        for user in savedUsers(on: server) {
            let revoke = scope.revokesOwnToken(sharedViaICloud: shared && user.userID == vaultUserID)
            await removeUser(user.userID, on: server, revoke: revoke, transport: transport)
        }
        setSavedUsers([], on: server)
    }

    private static func fetchUserPolicy(_ client: EmbyClient, userID: String) async -> Policy {
        guard let user: EmbyUser = try? await client.get("Users/\(userID)") else { return Policy() }
        return Policy(user.policy)
    }
}
