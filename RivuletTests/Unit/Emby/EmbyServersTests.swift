// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import XCTest
@testable import Rivulet

/// Two Emby servers signed in at once: what is kept where, and what an older version of the app still finds.
@MainActor
final class EmbyServersTests: XCTestCase {
    private let keys = [EmbySession.accountKey, EmbySession.savedUsersKey, EmbySession.vaultUserKey, EmbySession.otherAccountsKey,
                        EmbySession.otherSavedUsersKey, EmbySession.otherVaultUsersKey, EmbySession.preferredKey, RequestLinks.storageKey]
    private var before: [String: Any] = [:]
    private let noNetwork: EmbyClient.Transport = { _ in throw URLError(.timedOut) }

    override func setUp() async throws {
        try await super.setUp()
        guard EmbySession.accounts.isEmpty else { throw XCTSkip("an Emby sign-in exists on this simulator") }
        for key in keys { before[key] = UserDefaults.standard.object(forKey: key) }
    }

    override func tearDown() async throws {
        for account in EmbySession.accounts { await EmbySession.signOut(on: account.providerID, transport: noNetwork) }
        for key in keys { UserDefaults.standard.set(before[key], forKey: key) }
        MediaProviderRegistry.shared.populateFromCurrentAuth()
        try await super.tearDown()
    }

    private func account(_ server: String, user: String = "u1", admin: Bool = false) -> EmbySession.Account {
        var policy = EmbySession.Policy()
        policy.isAdministrator = admin
        return EmbySession.Account(serverURL: URL(string: "http://127.0.0.1:9")!, serverID: server, serverName: server.capitalized,
                                   userID: "\(server)-\(user)", userName: user, policy: policy)
    }

    private func signInBoth() async throws {
        try await EmbySession.persist(account("big"), token: "big-token")
        try await EmbySession.persist(account("small", admin: true), token: "small-token")
    }

    // MARK: Storage

    func test_theFirstServerStaysWhereItAlwaysWas() async throws {
        try await EmbySession.persist(account("big"), token: "big-token")
        let alone = UserDefaults.standard.data(forKey: EmbySession.accountKey)
        try await EmbySession.persist(account("small"), token: "small-token")
        XCTAssertEqual(EmbySession.accounts.map(\.serverID), ["big", "small"])
        let stored = try XCTUnwrap(UserDefaults.standard.data(forKey: EmbySession.accountKey))
        XCTAssertEqual(try JSONDecoder().decode(EmbySession.Account.self, from: stored).serverID, "big", "an older version reads this one")
        XCTAssertEqual(try JSONDecoder().decode(EmbySession.Account.self, from: try XCTUnwrap(alone)).serverID, "big")
        XCTAssertEqual(CredentialRegistry.shared.token(for: .server(providerID: "emby:big")), "big-token")
        XCTAssertEqual(CredentialRegistry.shared.token(for: .server(providerID: "emby:small")), "small-token")
    }

    func test_signingOutOfTheFirstKeepsTheOtherWithItsUsers() async throws {
        try await signInBoth()
        EmbySession.setSavedUsers([account("small", user: "lea")], on: "emby:small")
        await EmbySession.signOut(on: "emby:big", transport: noNetwork)
        XCTAssertEqual(EmbySession.account?.serverID, "small")
        XCTAssertEqual(EmbySession.accounts.count, 1)
        XCTAssertEqual(EmbySession.savedUsers(on: "emby:small").map(\.userName), ["lea"])
        XCTAssertNil(CredentialRegistry.shared.token(for: .server(providerID: "emby:big")))
        XCTAssertEqual(CredentialRegistry.shared.token(for: .server(providerID: "emby:small")), "small-token")
    }

    func test_signingOutOfTheSecondLeavesTheFirstAlone() async throws {
        try await signInBoth()
        EmbySession.setSavedUsers([account("big", user: "tom")], on: "emby:big")
        EmbySession.setSavedUsers([account("small", user: "lea")], on: "emby:small")
        await EmbySession.signOut(on: "emby:small", transport: noNetwork)
        XCTAssertEqual(EmbySession.accounts.map(\.serverID), ["big"])
        XCTAssertEqual(EmbySession.savedUsers(on: nil).map(\.userName), ["tom"])
        XCTAssertTrue(EmbySession.savedUsers(on: "emby:small").isEmpty)
    }

    // MARK: Order

    func test_thePreferredServerComesFirst() async throws {
        guard PlexAuthManager.shared.selectedServerToken == nil else { throw XCTSkip("a Plex sign-in exists on this simulator") }
        try await signInBoth()
        XCTAssertEqual(MediaProviderRegistry.shared.joinedServers, ["emby:big", "emby:small"])
        EmbySession.preferredServer = "emby:small"
        MediaProviderRegistry.shared.populateFromCurrentAuth()
        XCTAssertEqual(MediaProviderRegistry.shared.joinedServers, ["emby:small", "emby:big"])
        XCTAssertTrue(MediaProviderRegistry.shared.provider(for: "emby:big") is JoinedProvider)
        await EmbySession.signOut(on: "emby:small", transport: noNetwork)
        XCTAssertNil(EmbySession.preferredServer)
        XCTAssertTrue(MediaProviderRegistry.shared.joinedServers.isEmpty)
        XCTAssertFalse(MediaProviderRegistry.shared.provider(for: "emby:big") is JoinedProvider, "one server is as before")
    }

    // MARK: Managing

    func test_onlyTheServerWithAnAdministratorIsManaged() async throws {
        try await signInBoth()
        XCTAssertEqual(EmbyAdmin.signedIn.map(\.id), ["emby:small"])
        XCTAssertNil(HomeManager(server: "emby:big"))
        XCTAssertEqual(HomeManager(server: "emby:small")?.serverID, "emby:small")
    }

    // MARK: iCloud

    func test_eachServerIsAnEntryOfItsOwn() async throws {
        try await signInBoth()
        let exports = await SyncedAccountKind.emby.export()
        XCTAssertEqual(exports.map(\.id), ["emby:big", "emby:small"])
        let tombstone = SyncedAccounts.Entry(id: "emby:small", kind: "emby", identity: nil, updatedAt: .now, deleted: true, body: nil)
        await SyncedAccountKind.emby.remove(tombstone)
        XCTAssertEqual(EmbySession.accounts.map(\.serverID), ["big"])
    }

    func test_anOlderVersionLeavesTheSecondServerInICloud() {
        func entry(_ id: String) -> SyncedAccounts.Entry {
            .init(id: id, kind: "emby", identity: nil, updatedAt: Date(timeIntervalSince1970: 1), deleted: false, body: Data(#"{"v":1}"#.utf8))
        }
        let remote = SyncedAccounts(entries: [entry("emby:big"), entry("emby:small")])
        // It has one server, and refuses the other's entry.
        let plan = AccountSyncPlanner.plan(exports: [.init(id: "emby:big", kind: "emby", identity: nil, body: Data(#"{"v":1}"#.utf8))],
                                           handled: ["emby"], updatesInPlace: [], remote: remote, state: .init(), now: Date(timeIntervalSince1970: 2))
        XCTAssertFalse(plan.needsUpload)
        XCTAssertEqual(plan.merged["emby:small"]?.deleted, false)
        XCTAssertTrue(plan.remove.isEmpty)
    }

    // MARK: Request links

    func test_aLinkIsKeptPerServer() async throws {
        try await signInBoth()
        let name = "EmbyServersTests.\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { UserDefaults.standard.removePersistentDomain(forName: name) }
        let links = RequestLinks(defaults: defaults)
        XCTAssertFalse(links.set("not a link", for: "emby:big"))
        XCTAssertTrue(links.set(" discord.gg/abc ", for: "emby:big"))
        XCTAssertEqual(links.places.map(\.id), ["emby:big"])
        XCTAssertEqual(links.places.first?.isDiscord, true)
        XCTAssertEqual(links.link(for: "emby:big")?.absoluteString, "https://discord.gg/abc")
        XCTAssertEqual(RequestLinks(defaults: defaults).link(for: "emby:big"), links.link(for: "emby:big"))
        let exports = await links.syncKind.export()
        XCTAssertEqual(exports.map(\.id), ["requestlink:emby:big"])
        XCTAssertTrue(links.set("", for: "emby:big"))
        XCTAssertTrue(links.places.isEmpty)
    }

    func test_whatIsADiscordLink() {
        for (text, isDiscord) in ["https://discord.com/channels/1/2": true, "discord://-/channels/1/2": true, "https://notdiscord.com/x": false,
                                  "https://example.org/ask": false] {
            XCTAssertEqual(RequestLinks.url(from: text).map(RequestLinks.isDiscord), isDiscord, text)
        }
        for text in ["", "javascript:alert(1)", "file:///etc", "two words.com"] { XCTAssertNil(RequestLinks.url(from: text), text) }
        XCTAssertEqual(RequestLinks.message(title: "Heat", year: "1995", tmdbID: 949, isMovie: true), "Heat (1995)\nhttps://www.themoviedb.org/movie/949")
    }

    // MARK: People

    func test_aChildSeesOnlyTheServersTheyWereGiven() {
        func server(_ id: String, _ users: [String]) -> ViewerServers.Server {
            .init(kind: .emby, users: { users.map { .init(id: $0, name: $0, isActive: $0 == users[0]) } }, enterUser: { _ in .switched },
                  checkPassword: { _, _ in }, id: id, name: id)
        }
        let two = ViewerServers(servers: [server("emby:big", ["b1", "b2"]), server("emby:small", ["s1", "s2"])])
        var child = Viewer(id: "A", name: "Lea")
        child.childAge = 8
        XCTAssertEqual(two.withheld(from: child), ["emby:big", "emby:small"])
        child.serverUsers = two.serverUsers(of: child, with: "s2", on: two.servers[1])
        XCTAssertEqual(two.withheld(from: child), ["emby:big"])
        XCTAssertEqual(two.user(of: child, on: two.servers[1]), "s2")
        XCTAssertNil(two.user(of: child, on: two.servers[0]))
        child.childAge = nil
        XCTAssertTrue(two.withheld(from: child).isEmpty, "a grown-up shares the first person's")
        // Saved by an older version, which knows one Emby.
        var old = Viewer(id: "B", name: "Tom")
        old.childAge = 8
        old.serverUsers = ["emby": "b2"]
        XCTAssertEqual(two.user(of: old, on: two.servers[0]), "b2")
        XCTAssertEqual(two.withheld(from: old), ["emby:small"])
        XCTAssertTrue(ViewerServers(servers: [server("emby:big", ["b1"])]).withheld(from: child).isEmpty)
    }
}
