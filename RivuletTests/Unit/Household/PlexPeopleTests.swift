// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// A person's own Plex account over the app's own sign-in. plex.tv is played by closures; the managers are the app's.
@MainActor
final class PlexPeopleTests: XCTestCase {
    private var auth: PlexAuthManager { .shared }
    private var saved: (token: String?, server: PlexDevice?, active: Any?, url: Any?, address: String?)!
    private var defaults: UserDefaults!
    private let urlKey = "selectedServerURL"
    private var revoked: [String] = []
    /// What plex.tv lists for each token.
    private var shared: [String: [PlexDevice]] = [:]
    private var failure: Error?
    private let lea = PlexPeople.Account(id: 9_000_101, name: "Léa"), tom = PlexPeople.Account(id: 9_000_102, name: "Tom")

    override func setUp() async throws {
        saved = (auth.authToken, auth.selectedServer, UserDefaults.standard.object(forKey: PlexPeople.activeKey), UserDefaults.standard.object(forKey: urlKey), auth.selectedServerURL)
        // The managers read the app's own defaults, so the keys they share are put back afterwards.
        defaults = .standard
        auth.authToken = "home-token"
        defaults.set("http://192.0.2.1:32400", forKey: urlKey)
        auth.selectedServerURL = "http://192.0.2.1:32400"
        auth.selectedServer = try device("nas", token: "home-nas")
        PlexUserProfileManager.onProfileChanged = nil
    }

    override func tearDown() async throws {
        people().signedOut()
        for account in [lea, tom] { KeychainHelper.delete("plexPersonTokens_\(account.id)") }
        auth.authToken = saved.token
        auth.selectedServer = saved.server
        if let active = saved.active { defaults.set(active, forKey: PlexPeople.activeKey) }
        defaults.set(saved.url, forKey: urlKey)
        auth.selectedServerURL = saved.address
        PlexUserProfileManager.shared.reset()
        auth.contentSignInChanged()
    }

    private func device(_ id: String, token: String?) throws -> PlexDevice {
        var json: [String: Any] = ["name": id, "product": "Plex Media Server", "productVersion": "1.43.4", "clientIdentifier": id,
                                   "createdAt": "", "lastSeenAt": "", "provides": "server"]
        json["accessToken"] = token
        return try JSONDecoder().decode(PlexDevice.self, from: JSONSerialization.data(withJSONObject: json))
    }

    /// `approves` is whose account the phone approves the code with.
    private func people(approves account: PlexPeople.Account? = nil) -> PlexPeople {
        var approval = PlexApproval(app: .init(clientIdentifier: "test", name: "Test"))
        approval.requestPin = { _ in ("ABCD", 1) }
        approval.token = { _, _ in "plex-\(account?.name ?? "")" }
        approval.pause = {}
        return PlexPeople(plexTV: .init(
            approval: approval,
            account: { _ in try XCTUnwrap(account) },
            servers: { token in
                if let failure = self.failure { throw failure }
                return self.shared[token] ?? []
            },
            revoke: { self.revoked.append($0) }))
    }

    private func linkLea() async throws -> PlexPeople {
        shared["plex-Léa"] = [try device("other", token: "lea-other"), try device("nas", token: "lea-nas")]
        let people = people(approves: lea)
        let account = try await people.link { _ in }
        XCTAssertEqual(account, lea)
        return people
    }

    func test_enteringUsesTheirTokenAndLeavesTheAppsSignInAlone() async throws {
        let people = try await linkLea()
        XCTAssertNil(PlexPeople.activeID(), "linking changes nobody's content")
        let result = await people.enter(String(lea.id))
        XCTAssertEqual(result, .switched)
        XCTAssertEqual(auth.selectedServerToken, "lea-nas", "the app's server, not the first of theirs")
        XCTAssertEqual(auth.accountContentToken, "plex-Léa", "their watchlist")
        XCTAssertEqual(auth.contentOwnerID, lea.id)
        XCTAssertEqual(PlexProfileSession.profileUserID(), lea.id)
        XCTAssertEqual(PlexUserProfileManager.shared.selectedUser?.id, lea.id)
        XCTAssertEqual(auth.authToken, "home-token")

        let home = await people.enter(PlexPeople.homeID)
        XCTAssertEqual(home, .switched)
        XCTAssertNil(PlexPeople.activeID())
        XCTAssertNotEqual(auth.selectedServerToken, "lea-nas")
        XCTAssertNotEqual(auth.contentOwnerID, lea.id)
        XCTAssertNotEqual(auth.accountContentToken, "plex-Léa")
    }

    func test_anAccountWithoutTheServerIsRefusedAndForgotten() async throws {
        shared["plex-Tom"] = [try device("other", token: "tom-other")]
        let people = people(approves: tom)
        do {
            _ = try await people.link { _ in }
            XCTFail("linked")
        } catch {
            XCTAssertEqual(error as? PlexPeople.Failure, .noAccess(account: "Tom", server: auth.savedServerName ?? "Plex"))
        }
        XCTAssertTrue(people.accounts.isEmpty)
        XCTAssertNil(PlexPeople.plexToken(of: tom.id))
        XCTAssertEqual(revoked, ["plex-Tom"])
    }

    /// Never the app's own account in the place of someone's.
    func test_whoCannotEnterDoesNotGetTheAppsAccount() async throws {
        let people = try await linkLea()
        shared["plex-Léa"] = []
        let taken = await people.enter(String(lea.id))
        XCTAssertEqual(taken, .noAccess)
        failure = PlexAPIError.httpError(statusCode: 401, data: nil)
        let expired = await people.enter(String(lea.id))
        XCTAssertEqual(expired, .linkPlex)
        XCTAssertNil(PlexPeople.activeID())

        // A launch as her whose token for this server is not known: nothing loads.
        defaults.set(tom.id, forKey: PlexPeople.activeKey)
        auth.contentSignInChanged()
        XCTAssertNil(auth.selectedServerToken)
        XCTAssertTrue(auth.isContentWithheld)
        XCTAssertNil(auth.accountContentToken)
    }

    func test_enteringWorksWhilePlexTVIsAway() async throws {
        let people = try await linkLea()
        failure = URLError(.notConnectedToInternet)
        let result = await people.enter(String(lea.id))
        XCTAssertEqual(result, .switched)
        XCTAssertEqual(auth.selectedServerToken, "lea-nas")
        auth.selectedServer = try device("other", token: nil)
        let elsewhere = await people.enter(String(lea.id))
        XCTAssertEqual(elsewhere, .unreachable, "no token was ever known for that server")
    }

    func test_aNewTokenReplacesTheirsWhileTheyAreHere() async throws {
        let people = try await linkLea()
        _ = await people.enter(String(lea.id))
        shared["plex-Léa"] = [try device("nas", token: "lea-nas-2")]
        let renewed = await people.renewActive()
        XCTAssertTrue(renewed)
        XCTAssertEqual(auth.selectedServerToken, "lea-nas-2")
    }

    func test_unusedAccountsLeaveTheDeviceAndPlex() async throws {
        let people = try await linkLea()
        people.forget(allBut: [String(lea.id)])
        XCTAssertEqual(people.accounts, [lea])
        people.forget(allBut: [])
        XCTAssertTrue(people.accounts.isEmpty)
        XCTAssertNil(PlexPeople.plexToken(of: lea.id))
        await Task.yield()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(revoked, ["plex-Léa"])
    }

    func test_tokensAreInTheKeychainOnly() async throws {
        let people = try await linkLea()
        _ = await people.enter(String(lea.id))
        let kept = String(describing: defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("plexPerson") }.mapValues { value in
            (value as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "\(value)"
        })
        XCTAssertFalse(kept.contains("plex-Léa") || kept.contains("lea-nas"), kept)
        XCTAssertFalse(SyncCatalog.isSynced(PlexPeople.activeKey))
        XCTAssertFalse(SyncCatalog.isSynced("plexPersonAccounts"))
        XCTAssertTrue(HouseholdDefaults.profileKeys.contains(PlexPeople.activeKey))
    }
}
