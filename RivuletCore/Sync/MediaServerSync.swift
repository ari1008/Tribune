// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// What iCloud carries for a Jellyfin, Silo or Emby sign-in: the stored account and its access token.
@MainActor
struct MediaServerSyncBody<Account: Codable>: Codable {
    var account: Account
    var token: String
}

/// The Jellyfin, Silo and Emby vault kinds, beside the Plex and Live TV ones.
extension SyncedAccountKind {
    static var jellyfin: SyncedAccountKind { .jellyfinAPI(JellyfinSession.jellyfin) }
    static var silo: SyncedAccountKind { .jellyfinAPI(JellyfinSession.silo) }

    private static func jellyfinAPI(_ session: JellyfinSession) -> SyncedAccountKind {
        let kind = session.kind.rawValue
        return SyncedAccountKind(
            kind: kind, updatesInPlace: false,
            export: {
                // The user the server was signed in with, wherever a switch has put them.
                guard let vault = session.vaultCredential else { return [] }
                return [AccountExport(id: vault.account.providerID, kind: kind, identity: nil,
                                      body: SyncBodies.encode(MediaServerSyncBody(account: vault.account, token: vault.token)))]
            },
            adopt: { entry in
                guard let body = SyncBodies.decode(MediaServerSyncBody<JellyfinSession.Account>.self, entry.body) else { return .refused }
                return await session.adopt(account: body.account, token: body.token)
            },
            remove: { entry in
                guard session.account?.providerID == entry.id else { return }
                await session.signOut(scope: .syncedRemoval)
            })
    }

    static var emby: SyncedAccountKind {
        SyncedAccountKind(
            kind: "emby", updatesInPlace: false,
            export: {
                // One entry per server: the user it was signed in with, wherever a switch has put them. An older version
                // with a server of its own refuses the others' and leaves them in the vault.
                EmbySession.accounts.compactMap { EmbySession.vaultCredential(on: $0.providerID) }.map { vault in
                    AccountExport(id: vault.account.providerID, kind: "emby", identity: nil,
                                  body: SyncBodies.encode(MediaServerSyncBody(account: vault.account, token: vault.token)))
                }
            },
            adopt: { entry in
                guard let body = SyncBodies.decode(MediaServerSyncBody<EmbySession.Account>.self, entry.body) else { return .refused }
                return await EmbySession.adopt(account: body.account, token: body.token)
            },
            remove: { entry in
                guard EmbySession.account(on: entry.id) != nil else { return }
                await EmbySession.signOut(on: entry.id, scope: .syncedRemoval)
            })
    }
}
