// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation

/// Several Emby servers at once. The first one stays under the keys it always had; the others are kept beside it,
/// under keys an older version of the app does not read. A server is named by its provider id, nil for the first.
extension EmbySession {
    /// The other servers' active users: [Account].
    static let otherAccountsKey = "embyOtherAccounts"
    /// Their other signed-in users, all servers together: [Account].
    static let otherSavedUsersKey = "embyOtherSavedUsers"
    /// Which of their users iCloud Sync carries, by provider id.
    static let otherVaultUsersKey = "embyOtherVaultUsers"

    /// Each signed-in server's active user, in the order the servers were added.
    static var accounts: [Account] { [account].compactMap { $0 } + accounts(under: otherAccountsKey) }

    static func account(on server: String?) -> Account? {
        guard let server else { return account }
        return accounts.first { $0.providerID == server }
    }

    private static func isFirst(_ server: String?) -> Bool { server == nil || server == account?.providerID }

    /// Puts an account in its server's place, or after the others when the server is new.
    static func store(_ account: Account) throws {
        guard let first = self.account, first.providerID != account.providerID else {
            UserDefaults.standard.set(try JSONEncoder().encode(account), forKey: accountKey)
            return
        }
        var others = accounts(under: otherAccountsKey)
        if let index = others.firstIndex(where: { $0.providerID == account.providerID }) { others[index] = account } else { others.append(account) }
        set(others, under: otherAccountsKey)
    }

    /// Drops a signed-out server. When it was the first, the next one takes its place, with its users.
    static func forget(_ server: String) {
        let next = accounts(under: otherAccountsKey).first
        guard isFirst(server) else {
            setSavedUsers([], on: server)
            setVaultUser(nil, on: server)
            return set(accounts(under: otherAccountsKey).filter { $0.providerID != server }, under: otherAccountsKey)
        }
        for key in [accountKey, savedUsersKey, vaultUserKey] { UserDefaults.standard.removeObject(forKey: key) }
        guard let next else { return }
        let users = savedUsers(on: next.providerID), vaultUser = pinnedVaultUser(on: next.providerID)
        forget(next.providerID)
        try? store(next)
        setSavedUsers(users, on: nil)
        setVaultUser(vaultUser, on: nil)
    }

    // MARK: Order

    /// The server whose copy of a title is shown and played first. Synced: a provider id is no secret.
    static let preferredKey = "preferredEmbyServer"

    /// Nil until chosen, and when the chosen one is signed out here: then the order they were added in.
    static var preferredServer: String? {
        get { UserDefaults.standard.string(forKey: preferredKey).flatMap { account(on: $0)?.providerID } }
        set { if let newValue { UserDefaults.standard.set(newValue, forKey: preferredKey) } else { UserDefaults.standard.removeObject(forKey: preferredKey) } }
    }

    static var accountsInPreferredOrder: [Account] {
        let accounts = accounts, preferred = preferredServer
        return accounts.filter { $0.providerID == preferred } + accounts.filter { $0.providerID != preferred }
    }

    // MARK: Users of each server

    /// The server's other signed-in users, active one excluded, in the order they were added.
    static func savedUsers(on server: String?) -> [Account] {
        isFirst(server) ? accounts(under: savedUsersKey) : accounts(under: otherSavedUsersKey).filter { $0.providerID == server }
    }

    static func setSavedUsers(_ users: [Account], on server: String?) {
        guard !isFirst(server) else { return set(users, under: savedUsersKey) }
        set(accounts(under: otherSavedUsersKey).filter { $0.providerID != server } + users, under: otherSavedUsersKey)
    }

    /// The user a switch pinned the vault to; nil until one did.
    static func pinnedVaultUser(on server: String?) -> String? {
        guard let server, !isFirst(server) else { return UserDefaults.standard.string(forKey: vaultUserKey) }
        return otherVaultUsers[server]
    }

    static func setVaultUser(_ userID: String?, on server: String?) {
        guard let server, !isFirst(server) else {
            if let userID { UserDefaults.standard.set(userID, forKey: vaultUserKey) } else { UserDefaults.standard.removeObject(forKey: vaultUserKey) }
            return
        }
        var users = otherVaultUsers
        users[server] = userID
        if users.isEmpty { UserDefaults.standard.removeObject(forKey: otherVaultUsersKey) } else { UserDefaults.standard.set(users, forKey: otherVaultUsersKey) }
    }

    private static var otherVaultUsers: [String: String] {
        UserDefaults.standard.dictionary(forKey: otherVaultUsersKey) as? [String: String] ?? [:]
    }

    // MARK: Storage

    private static func accounts(under key: String) -> [Account] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Account].self, from: $0) } ?? []
    }

    private static func set(_ accounts: [Account], under key: String) {
        guard !accounts.isEmpty, let data = try? JSONEncoder().encode(accounts) else { return UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.set(data, forKey: key)
    }
}
