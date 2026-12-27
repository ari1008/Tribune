// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// Silo as a media server: Jellyfin's API under a kind, keys and an address of its own.
@MainActor
final class SiloServerTests: XCTestCase {
    private let providerID = "silo:silo-test"
    private var existingAccount: Data?

    override func setUp() async throws {
        existingAccount = UserDefaults.standard.data(forKey: JellyfinSession.silo.accountKey)
    }

    override func tearDown() async throws {
        if JellyfinSession.silo.account?.providerID == providerID { await JellyfinSession.silo.signOut() }
        await CredentialRegistry.shared.clearToken(for: .server(providerID: providerID))
        if let existingAccount {
            UserDefaults.standard.set(existingAccount, forKey: JellyfinSession.silo.accountKey)
            MediaProviderRegistry.shared.populateFromCurrentAuth()
        }
    }

    func test_kind_isListedAfterTheOthers() {
        XCTAssertEqual(MediaProviderKind(providerID: "silo:abc"), .silo)
        XCTAssertEqual(OtherServerKind.all.map(\.kind), [.jellyfin, .emby, .silo])
        XCTAssertNotNil(OtherServerKind.silo.quickConnect)
    }

    func test_accountStoredBeforeSilo_staysAJellyfinOne() throws {
        let stored = #"{"serverURL":"http://nas:8096","serverID":"s","serverName":"NAS","userID":"u","userName":"Ana"}"#
        let account = try JSONDecoder().decode(JellyfinSession.Account.self, from: Data(stored.utf8))
        XCTAssertEqual(account.providerID, "jellyfin:s")
    }

    func test_keys_areEachKindsOwn() {
        XCTAssertEqual(JellyfinSession.jellyfin.accountKey, "jellyfinAccount")
        XCTAssertEqual(JellyfinSession.jellyfin.savedUsersKey, "jellyfinSavedUsers")
        XCTAssertEqual(JellyfinSession.jellyfin.vaultUserKey, "jellyfinVaultUser")
        XCTAssertEqual(JellyfinSession.silo.accountKey, "siloAccount")
    }

    func test_addresses_triesThePortForJellyfinApps() {
        func addresses(_ session: JellyfinSession, _ typed: String) -> [String] {
            session.addresses(for: URL(string: typed)!).map(\.absoluteString)
        }
        XCTAssertEqual(addresses(.silo, "http://nas:8090/"), ["http://nas:8090", "http://nas:8090/jellyfin", "http://nas:8096"])
        XCTAssertEqual(addresses(.silo, "http://nas:8096"), ["http://nas:8096", "http://nas:8096/jellyfin"])
        XCTAssertEqual(addresses(.jellyfin, "http://nas:8090"), ["http://nas:8090", "http://nas:8090/jellyfin"])
    }

    /// The address typed is the one of Silo's own pages, which answers a web page to everything.
    func test_signIn_fromTheMainAddress_landsOnTheOneForApps() async throws {
        let transport: JellyfinClient.Transport = { request in
            let url = request.url!
            let body: String
            switch (url.port, url.lastPathComponent) {
            case (8096, "Public"): body = #"{"Id":"silo-test","ServerName":"Silo","Version":"12.1.0","ProductName":"Jellyfin Server"}"#
            case (8096, "AuthenticateByName"): body = #"{"AccessToken":"t","User":{"Id":"u","Name":"ari"},"ServerId":"silo-test"}"#
            default: body = "<!doctype html>"
            }
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let account = try await JellyfinSession.silo.signIn(
            serverURL: URL(string: "http://127.0.0.1:8090")!, username: "ari", password: "pw", transport: transport)
        XCTAssertEqual(account.serverURL.absoluteString, "http://127.0.0.1:8096")
        XCTAssertEqual(account.providerID, providerID)
        XCTAssertNil(JellyfinSession.jellyfin.account.flatMap { $0.serverID == "silo-test" ? $0 : nil }, "not Jellyfin's account")
        let provider = try XCTUnwrap(JellyfinSession.silo.storedProvider())
        XCTAssertEqual(provider.kind, .silo)
        XCTAssertEqual(provider.id, providerID)
        XCTAssertFalse(provider.supportsPlaylists, "Silo refuses to make one")
        XCTAssertEqual(JellyfinMusicProvider(provider).kind, .silo)
    }

    func test_signIn_whereNoAppIsAnswered_saysWhichAddressToAskFor() async {
        let transport: JellyfinClient.Transport = { request in
            guard request.url?.port != 8096 else { throw URLError(.cannotConnectToHost) }
            return (Data("<!doctype html>".utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        do {
            _ = try await JellyfinSession.silo.signIn(
                serverURL: URL(string: "http://nas:8090")!, username: "a", password: "b", transport: transport)
            XCTFail("signed in to a web page")
        } catch {
            XCTAssertEqual(error as? JellyfinSignInError, .notJellyfin)
            XCTAssertTrue(JellyfinSession.silo.failureMessage(for: error).contains("8096"))
        }
    }
}
