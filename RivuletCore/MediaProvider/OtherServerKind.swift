// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//
//  OtherServerKind.swift
//  Rivulet
//
//  What each server beside the selected Plex one supplies to the registries and
//  `ServerDataStore`. A kind with one account has one entry; Emby has one per
//  signed-in server. A new kind adds its entry to `all`, in `MediaProviderKind` order.
//

import Foundation

struct OtherServerKind: Identifiable {
    let kind: MediaProviderKind
    /// The signed-in server this entry stands for, where the kind can have several; nil in the entry that adds one.
    var serverID: String?
    /// The signed-in account, read without building a provider (the sidebar's first render).
    let account: () -> (providerID: String, name: String)?
    /// The video provider rebuilt from the stored account; nil when signed out.
    let storedProvider: () -> (any MediaProvider)?
    let storedMusicProvider: () -> (any MusicProvider)?
    /// Whether two music providers are one account, so its caches stay.
    let isSameMusicAccount: (any MusicProvider, any MusicProvider) -> Bool
    /// Puts the kind's servers' Live TV in or out of Live TV, given the signed-in providers.
    let syncLiveTV: ([any MediaProvider]) -> Void
    /// The signed-in user's name, for an account page.
    let userName: () -> String?
    /// Address, username, password. Registers the provider on success.
    let signIn: (URL, String, String) async throws -> Void
    /// Sign-in by a code approved on another device; nil where the server has none. Hands the code to the closure.
    let quickConnect: ((URL, (String) -> Void) async throws -> Void)?
    /// Sign-in by an online account that lists its servers (Emby Connect); nil where there is none.
    let onlineAccount: OnlineAccount?
    /// Nil scope is a sign-out nobody was asked about: this device only.
    let signOut: (SignOutScope?) async -> Void
    /// What a failed sign-in tells the user.
    let failureMessage: (Error) -> String
    let quickConnectFailureMessage: (Error) -> String
    /// Every signed-in user of the server, the active one first (`EmbySession.users`, `JellyfinSession.jellyfin.users`).
    let users: () -> [ServerUser]
    /// Username, password: another user of the signed-in server, kept beside the active one.
    let addUser: (String, String) async throws -> Void
    /// `addUser` by a code approved on a device signed in as that user; nil where the server has none.
    let addUserWithQuickConnect: (((String) -> Void) async throws -> Void)?
    /// Makes a kept user the active one, after trying that user's token.
    let switchUser: (String) async -> ServerUserSwitchResult
    /// `switchUser` for a person entering their profile: also done when the server can't be reached.
    let enterUser: (String) async -> ServerUserSwitchResult
    let removeUser: (String) async -> Void

    /// Said beside the address field: which address to type, or which other servers speak this one's language.
    var addressNote: String? {
        switch kind {
        case .jellyfin:
            String(localized: "An Ether-Remix server signs in here too, with its own address, once Jellyfin is turned on under Applications in its console.")
        case .silo:
            String(localized: "The address your server gives for Jellyfin apps, usually with port 8096. If your account has several profiles, write the profile after the username, like name#Profile.")
        default: nil
        }
    }

    /// Said beside a Quick Connect code: where to approve it.
    var quickConnectSteps: String {
        kind == .silo ? siloQuickConnectSteps
            : String(localized: "On a device signed in to \(kind.displayName), open Settings, choose Quick Connect and enter this code.")
    }

    var quickConnectStepsToAddUser: String {
        kind == .silo ? siloQuickConnectSteps
            : String(localized: "On a device signed in to \(kind.displayName) as the user to add, open Settings, choose Quick Connect and enter this code.")
    }

    /// Its page also asks for the profile to use, so adding a user needs no other words.
    private var siloQuickConnectSteps: String {
        String(localized: "In a browser signed in to Silo, open your server's address followed by /activate, enter this code and choose the profile.")
    }

    struct OnlineAccount {
        let name: String
        /// Email or username, password: the servers linked to the account.
        let servers: (String, String) async throws -> [LinkedServer]
        let failureMessage: (Error) -> String
    }

    struct LinkedServer: Identifiable {
        let id: String
        let name: String
        /// Signs in to it. Registers the provider on success.
        let signIn: () async throws -> Void
    }

    struct ServerUser: Identifiable, Equatable {
        let id: String
        let name: String
        let isActive: Bool
    }

    /// Every signed-in server, and for a kind with none the entry that signs in to one.
    static var all: [OtherServerKind] { [.jellyfin] + embyServers(EmbySession.accounts) + [.silo] }

    /// `all` with the preferred Emby server before the others: the order Home and the libraries use.
    static var inPreferredOrder: [OtherServerKind] { [.jellyfin] + embyServers(EmbySession.accountsInPreferredOrder) + [.silo] }

    static func entry(for kind: MediaProviderKind) -> OtherServerKind? {
        all.first { $0.kind == kind }
    }

    /// Names the entry among the others in a list.
    var id: String { serverID ?? kind.rawValue }

    /// The entry that signs in to one more server, once the kind has one; nil where it takes only one.
    static var another: OtherServerKind? { EmbySession.account == nil ? nil : emby(nil) }
    /// Puts an Emby server before the others everywhere, now.
    static func preferEmbyServer(_ id: String?) {
        EmbySession.preferredServer = id
        TitleCopies.Cache.shared.removeAll()
        MediaProviderRegistry.shared.populateFromCurrentAuth()
        EmbySession.onChanged?()
    }

    /// Whether this entry is one of the kinds that take several servers.
    var allowsSeveral: Bool { kind == .emby }

    static let jellyfin = jellyfinAPI(JellyfinSession.jellyfin, syncLiveTV: { JellyfinLiveTVProvider.sync($0.first as? JellyfinProvider) })

    /// No Live TV: Silo gives Jellyfin apps none. Its requests are signed in to along the way, with the same password.
    static let silo = jellyfinAPI(JellyfinSession.silo, syncLiveTV: { _ in }, afterSignIn: { address, user, password in
        await SeerrSession.shared.linkSilo(address: address, user: user, password: password)
    })

    /// A server that answers Jellyfin's API. `afterSignIn` gets the address, name and password that were accepted.
    private static func jellyfinAPI(
        _ session: JellyfinSession,
        syncLiveTV: @escaping ([any MediaProvider]) -> Void,
        afterSignIn: (@MainActor (URL, String, String) async -> Void)? = nil
    ) -> OtherServerKind {
        OtherServerKind(
            kind: session.kind,
            account: { session.account.map { ($0.providerID, $0.serverName) } },
            storedProvider: { session.storedProvider() },
            storedMusicProvider: { session.storedProvider().map(JellyfinMusicProvider.init) },
            isSameMusicAccount: { ($0 as? JellyfinMusicProvider)?.client.token == ($1 as? JellyfinMusicProvider)?.client.token },
            syncLiveTV: syncLiveTV,
            userName: { session.account?.userName },
            signIn: { address, user, password in
                _ = try await session.signIn(serverURL: address, username: user, password: password)
                // Not waited for: the server is signed in either way.
                if let afterSignIn { Task { await afterSignIn(address, user, password) } }
            },
            quickConnect: { url, showCode in _ = try await session.signInWithQuickConnect(serverURL: url, showCode: showCode) },
            onlineAccount: nil,
            signOut: { await session.signOut(scope: $0) },
            failureMessage: session.failureMessage,
            quickConnectFailureMessage: session.quickConnectFailureMessage,
            users: { session.users.map { ServerUser(id: $0.userID, name: $0.userName, isActive: $0.userID == session.account?.userID) } },
            addUser: { _ = try await session.addUser(username: $0, password: $1) },
            addUserWithQuickConnect: { showCode in _ = try await session.addUserWithQuickConnect(showCode: showCode) },
            switchUser: { await session.switchUser(to: $0) },
            enterUser: { await session.switchUser(to: $0, evenOffline: true) },
            removeUser: { await session.removeUser($0) }
        )
    }

    /// The first signed-in Emby server, or the entry that signs in to it.
    static var emby: OtherServerKind { emby(EmbySession.account?.providerID) }

    private static func embyServers(_ accounts: [EmbySession.Account]) -> [OtherServerKind] {
        accounts.isEmpty ? [emby(nil)] : accounts.map { emby($0.providerID) }
    }

    /// One signed-in Emby server, or with nil the entry that adds one: it has no account, before and after.
    static func emby(_ server: String?) -> OtherServerKind {
        func account() -> EmbySession.Account? { server.flatMap { EmbySession.account(on: $0) } }
        return OtherServerKind(
            kind: .emby,
            serverID: server,
            account: { account().map { ($0.providerID, $0.serverName) } },
            storedProvider: { account().flatMap { EmbySession.storedProvider(on: $0.providerID) } },
            storedMusicProvider: { account().flatMap { EmbySession.storedProvider(on: $0.providerID) }.map(EmbyMusicProvider.init) },
            isSameMusicAccount: { ($0 as? EmbyMusicProvider)?.client.token == ($1 as? EmbyMusicProvider)?.client.token },
            syncLiveTV: { EmbyLiveTVProvider.sync($0.compactMap { $0 as? EmbyProvider }) },
            userName: { account()?.userName },
            signIn: { _ = try await EmbySession.signIn(serverURL: $0, username: $1, password: $2) },
            quickConnect: nil,
            onlineAccount: OnlineAccount(
                name: "Emby Connect",
                servers: { user, password in
                    try await EmbyConnect.servers(nameOrEmail: user, password: password).map { server in
                        LinkedServer(id: server.systemID, name: server.name) { _ = try await EmbySession.signIn(connect: server) }
                    }
                },
                failureMessage: EmbyConnect.failureMessage
            ),
            signOut: { scope in
                guard let server = account()?.providerID else { return }
                await EmbySession.signOut(on: server, scope: scope)
            },
            failureMessage: EmbySession.failureMessage,
            quickConnectFailureMessage: EmbySession.failureMessage,
            users: {
                guard let active = account() else { return [] }
                return EmbySession.users(on: server).map { ServerUser(id: $0.userID, name: $0.userName, isActive: $0.userID == active.userID) }
            },
            addUser: { name, password in
                guard let server = account()?.providerID else { throw MediaProviderError.unauthorized }
                _ = try await EmbySession.addUser(username: name, password: password, on: server)
            },
            addUserWithQuickConnect: nil,
            switchUser: { await EmbySession.switchUser(to: $0, on: server) },
            enterUser: { await EmbySession.switchUser(to: $0, on: server, evenOffline: true) },
            removeUser: { await EmbySession.removeUser($0, on: server) }
        )
    }
}
