// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// In-memory Seerr: answers by method and path, and records what was asked. Anything else is an unreachable host.
nonisolated final class FakeSeerr: @unchecked Sendable {
    private let lock = NSLock()
    private var routes: [String: (status: Int, body: String, headers: [String: String])] = [:]
    private var recorded: [URLRequest] = []

    func respond(_ route: String, status: Int = 200, headers: [String: String] = [:], _ body: String = "{}") {
        lock.withLock { routes[route] = (status, body, headers) }
    }

    var requests: [URLRequest] { lock.withLock { recorded } }

    var transport: SeerrClient.Transport {
        { [self] request in
            let route = "\(request.httpMethod ?? "GET") \(request.url!.path().replacingOccurrences(of: "/api/v1", with: ""))"
            let match = lock.withLock {
                recorded.append(request)
                return routes[route]
            }
            guard let match else { throw URLError(.cannotConnectToHost) }
            return (Data(match.body.utf8), HTTPURLResponse(url: request.url!, statusCode: match.status, httpVersion: nil,
                                                           headerFields: match.headers)!)
        }
    }
}

@MainActor
final class SeerrClientTests: XCTestCase {
    private let server = FakeSeerr()

    private func client(_ credential: SeerrCredential? = .session("abc")) -> SeerrClient {
        SeerrClient(baseURL: URL(string: "http://seerr.local:5055")!, credential: credential, transport: server.transport)
    }

    private func assertThrows(_ expected: SeerrError, _ work: () async throws -> Void) async {
        do {
            try await work()
            XCTFail("expected \(expected)")
        } catch { XCTAssertEqual(error as? SeerrError, expected) }
    }

    // MARK: - Transport

    func test_url_escapesEveryReservedCharacter() {
        let url = SeerrClient.url(URL(string: "http://h/sub")!, "search", ["query": "C++ & l'été/1:2", "page": "1"])
        XCTAssertEqual(url.absoluteString, "http://h/sub/api/v1/search?page=1&query=C%2B%2B%20%26%20l%27%C3%A9t%C3%A9%2F1%3A2")
    }

    func test_credential_travelsAsCookieOrKey() async throws {
        server.respond("GET /auth/me", #"{"id":3,"displayName":"Ana"}"#)
        _ = try await client(.session("s%3Aone")).currentUser()
        _ = try await client(.apiKey("k")).currentUser()
        XCTAssertEqual(server.requests[0].value(forHTTPHeaderField: "Cookie"), "connect.sid=s%3Aone")
        XCTAssertNil(server.requests[1].value(forHTTPHeaderField: "Cookie"))
        XCTAssertEqual(server.requests[1].value(forHTTPHeaderField: "X-Api-Key"), "k")
    }

    // MARK: - Sign in

    func test_signIn_keepsTheSessionCookie() async throws {
        server.respond("POST /auth/jellyfin", headers: ["Set-Cookie": "connect.sid=s%3Axyz; Path=/; HttpOnly; SameSite=Lax"],
                       #"{"id":2,"displayName":"Ana"}"#)
        let signedIn = try await client(nil).signIn(mediaServerUser: "ana", password: "pw")
        XCTAssertEqual(signedIn.credential, .session("s%3Axyz"))
        XCTAssertEqual(signedIn.user.id, 2)
        let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(server.requests[0].httpBody))
        XCTAssertEqual(body, ["username": "ana", "password": "pw"])
    }

    func test_signIn_failures() async {
        server.respond("POST /auth/jellyfin", status: 401, #"{"message":"INVALID_CREDENTIALS"}"#)
        await assertThrows(.wrongCredentials) { _ = try await client(nil).signIn(mediaServerUser: "a", password: "b") }
        server.respond("POST /auth/local", status: 500, #"{"error":"Password sign-in is disabled."}"#)
        await assertThrows(.signInDisabled) { _ = try await client(nil).signIn(email: "a", password: "b") }
    }

    func test_serverInfo_refusesAnythingThatIsNotAReadySeerr() async {
        server.respond("GET /settings/public", "<html></html>")
        await assertThrows(.notSeerr) { _ = try await client(nil).serverInfo() }
        server.respond("GET /settings/public", #"{"initialized":false}"#)
        await assertThrows(.notSeerr) { _ = try await client(nil).serverInfo() }
    }

    // MARK: - Reading

    func test_search_leavesOutPeopleAndCollections() async throws {
        server.respond("GET /search", """
        {"page":1,"totalPages":2,"results":[
          {"id":1,"mediaType":"person","name":"Someone"},
          {"id":2,"mediaType":"movie","title":"Heat","releaseDate":"1995-12-15","posterPath":"/p.jpg"},
          {"id":3,"mediaType":"tv","name":"Dark","firstAirDate":"","mediaInfo":{"tmdbId":3,"status":5}},
          {"id":4,"mediaType":"collection","title":"A Collection"}]}
        """)
        let titles = try await client().search("x")
        XCTAssertEqual(titles.map(\.title), ["Heat", "Dark"])
        XCTAssertEqual(titles[0].year, "1995")
        XCTAssertEqual(titles[0].availability, .notRequested)
        XCTAssertTrue(titles[0].canRequest)
        XCTAssertNil(titles[1].year)
        XCTAssertEqual(titles[1].availability, .available)
    }

    func test_title_offersOnlySeasonsNobodyAskedFor() async throws {
        server.respond("GET /tv/9", """
        {"id":9,"name":"Show","seasons":[{"seasonNumber":0},{"seasonNumber":1},{"seasonNumber":2},{"seasonNumber":3},{"seasonNumber":4}],
         "mediaInfo":{"tmdbId":9,"status":4,
           "seasons":[{"seasonNumber":1,"status":5},{"seasonNumber":2,"status":7}],
           "requests":[{"status":1,"is4k":false,"seasons":[{"seasonNumber":3}]},
                       {"status":3,"is4k":false,"seasons":[{"seasonNumber":4}]},
                       {"status":1,"is4k":true,"seasons":[{"seasonNumber":4}]}]}}
        """)
        let title = try await client().title(.init(type: .tv, tmdbID: 9))
        // 1 is in the library, 3 is waiting; 2 was deleted, 4 was declined and only stands in 4K.
        XCTAssertEqual(title.requestableSeasons.map(\.seasonNumber), [2, 4])
        XCTAssertTrue(title.canRequest)
    }

    func test_deletedTitle_canBeRequestedAgain_blockedCannot() async throws {
        server.respond("GET /movie/1", #"{"id":1,"title":"A","mediaInfo":{"status":7}}"#)
        server.respond("GET /movie/2", #"{"id":2,"title":"B","mediaInfo":{"status":6}}"#)
        let deleted = try await client().title(.init(type: .movie, tmdbID: 1))
        let blocked = try await client().title(.init(type: .movie, tmdbID: 2))
        XCTAssertTrue(deleted.canRequest)
        XCTAssertFalse(blocked.canRequest)
    }

    func test_requestStatus_answersBeforeTheTitlesOwn() throws {
        func availability(_ status: Int, media: Int) throws -> SeerrAvailability {
            let json = #"{"id":1,"status":\#(status),"type":"movie","media":{"tmdbId":5,"status":\#(media)}}"#
            return try JSONDecoder().decode(SeerrRequest.self, from: Data(json.utf8)).availability
        }
        XCTAssertEqual(try availability(1, media: 2), .waitingForApproval)
        XCTAssertEqual(try availability(2, media: 3), .approved)
        XCTAssertEqual(try availability(2, media: 4), .partiallyAvailable)
        XCTAssertEqual(try availability(3, media: 5), .declined)
        XCTAssertEqual(try availability(4, media: 1), .failed)
        XCTAssertEqual(try availability(5, media: 5), .available)
    }

    func test_whatIsUnderWay_saysHowFarItIs() throws {
        func show(_ seasons: String, _ downloads: String) throws -> SeerrAvailability {
            let json = #"{"id":1,"status":2,"type":"tv","seasons":[\#(seasons)],"media":{"tmdbId":5,"status":3,"downloadStatus":[\#(downloads)]}}"#
            return try JSONDecoder().decode(SeerrRequest.self, from: Data(json.utf8)).availability
        }
        func part(_ size: Int, _ left: Int, id: String, season: Int) -> String {
            #"{"size":\#(size),"sizeLeft":\#(left),"downloadId":"\#(id)","status":"downloading","episode":{"seasonNumber":\#(season)}}"#
        }
        let one = #"{"seasonNumber":1}"#
        XCTAssertEqual(try show(one, ""), .approved)
        // Two episodes of one file count once.
        XCTAssertEqual(try show(one, [part(100, 40, id: "a", season: 1), part(100, 40, id: "a", season: 1),
                                      part(300, 300, id: "b", season: 1)].joined(separator: ",")), .downloading(15))
        XCTAssertEqual(try show(one, part(100, 40, id: "a", season: 2)), .approved, "another request's season")
        XCTAssertEqual(try show(one, #"{"status":"queued"}"#), .downloading(0))
        XCTAssertTrue(SeerrAvailability.downloading(15).isExpected)
        XCTAssertFalse(SeerrAvailability.partiallyAvailable.isExpected)
    }

    // MARK: - Requesting

    func test_request_sendsSeasonsForAShowOnly() async throws {
        server.respond("POST /request", status: 201)
        try await client().request(.init(type: .movie, tmdbID: 7), seasons: [1])
        try await client().request(.init(type: .tv, tmdbID: 8), seasons: [1, 2])
        let movie = try JSONSerialization.jsonObject(with: XCTUnwrap(server.requests[0].httpBody)) as? [String: Any]
        let show = try JSONSerialization.jsonObject(with: XCTUnwrap(server.requests[1].httpBody)) as? [String: Any]
        XCTAssertEqual(movie?["mediaId"] as? Int, 7)
        XCTAssertNil(movie?["seasons"])
        XCTAssertEqual(show?["seasons"] as? [Int], [1, 2])
    }

    func test_request_failures() async {
        let movie = SeerrTitle.ID(type: .movie, tmdbID: 7)
        server.respond("POST /request", status: 409)
        await assertThrows(.alreadyRequested) { try await client().request(movie, seasons: []) }
        server.respond("POST /request", status: 202, #"{"message":"No seasons available to request"}"#)
        await assertThrows(.nothingToRequest) { try await client().request(movie, seasons: []) }
        server.respond("POST /request", status: 403, #"{"message":"Movie Quota exceeded."}"#)
        await assertThrows(.quotaReached) { try await client().request(movie, seasons: []) }
    }

    func test_403_isSignedOutOnlyWhenSeerrNoLongerKnowsTheUser() async {
        server.respond("GET /request", status: 403)
        server.respond("GET /auth/me", status: 403)
        await assertThrows(.signedOut) { _ = try await client().requests(by: 1) }
        server.respond("GET /auth/me", #"{"id":1}"#)
        await assertThrows(.notAllowed) { _ = try await client().requests(by: 1) }
    }

    func test_storedCredential_roundTrips() {
        for credential in [SeerrCredential.session("s%3Aa:b"), .apiKey("key==")] {
            XCTAssertEqual(SeerrCredential(stored: credential.stored), credential)
        }
        XCTAssertNil(SeerrCredential(stored: "other"))
    }
}

@MainActor
final class SeerrPlexSignInTests: XCTestCase {
    private let server = FakeSeerr()
    private var defaults: UserDefaults!
    private var session: SeerrSession!
    private let suite = "SeerrPlexSignInTests"
    private let signedInHeaders = ["Set-Cookie": "connect.sid=s%3Aplex; Path=/; HttpOnly"]

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        session = SeerrSession(defaults: defaults, transport: server.transport)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        KeychainHelper.delete(SeerrSession.credentialKey)
        SeerrSession.forget(viewer: "lea")
    }

    /// plex.tv, which gives Seerr's token once someone has approved, by account token or after `waits` looks at the code.
    nonisolated final class FakePlex: @unchecked Sendable {
        var approvesAccount = true
        var waits = 2
        var tries = 200
        private(set) var app: PlexApproval.App?
        private(set) var approvedWith: String?
        private var looks = 0

        func approval(_ app: PlexApproval.App) -> PlexApproval {
            self.app = app
            var approval = PlexApproval(app: app)
            approval.requestPin = { _ in ("ABCD", 7) }
            approval.approve = { [self] _, token in
                guard approvesAccount else { throw PlexAPIError.authenticationFailed }
                approvedWith = token
            }
            approval.token = { [self] _, _ in
                if approvedWith != nil { return "for-seerr" }
                looks += 1
                if looks == 1 { throw URLError(.networkConnectionLost) }
                return looks > waits ? "for-seerr" : nil
            }
            approval.pause = {}
            approval.tries = tries
            return approval
        }
    }

    private func settings(_ more: String = #""mediaServerType":1,"mediaServerLogin":true,"plexClientIdentifier":"seerr-id""#) {
        server.respond("GET /settings/public", "{\"initialized\":true,\"applicationTitle\":\"Home\",\(more)}")
        server.respond("POST /auth/plex", headers: signedInHeaders, #"{"id":5,"displayName":"Ana"}"#)
    }

    /// The codes shown on the way.
    private func signIn(_ plex: FakePlex, account: String?) async throws -> [PlexApproval.Code] {
        var codes: [PlexApproval.Code] = []
        try await session.signInWithPlex(address: "seerr.local:5055", account: account, approval: plex.approval) { codes.append($0) }
        return codes
    }

    private func assertThrows(_ expected: SeerrError, plex: FakePlex = FakePlex()) async {
        do {
            _ = try await signIn(plex, account: "mine")
            XCTFail("expected \(expected)")
        } catch { XCTAssertEqual(error as? SeerrError, expected) }
        XCTAssertFalse(session.isSignedIn)
    }

    func test_theAccountHereApprovesAndItsTokenStaysHere() async throws {
        settings()
        let plex = FakePlex()
        let codes = try await signIn(plex, account: "mine")
        XCTAssertTrue(codes.isEmpty)
        XCTAssertEqual(plex.app?.clientIdentifier, "seerr-id")
        XCTAssertEqual(plex.approvedWith, "mine")
        XCTAssertEqual(session.account?.userName, "Ana")
        let sent = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(server.requests.last?.httpBody))
        XCTAssertEqual(sent, ["authToken": "for-seerr"])
        XCTAssertEqual(KeychainHelper.get(SeerrSession.credentialKey), "session:s%3Aplex")
    }

    func test_anotherAccount_approvesTheCode() async throws {
        settings()
        let codes = try await signIn(FakePlex(), account: nil)
        XCTAssertEqual(codes.map(\.text), ["ABCD"])
        XCTAssertTrue(session.isSignedIn)
    }

    func test_theCodeShowsWhenPlexRefusesTheAccountHere() async throws {
        settings()
        let plex = FakePlex()
        plex.approvesAccount = false
        let codes = try await signIn(plex, account: "mine")
        XCTAssertEqual(codes.count, 1)
        XCTAssertTrue(session.isSignedIn)
    }

    func test_aCodeNobodyApproves_expires() async {
        settings()
        let plex = FakePlex()
        (plex.waits, plex.tries) = (100, 5)
        do {
            _ = try await signIn(plex, account: nil)
            XCTFail("expected an expired code")
        } catch { XCTAssertTrue(error is PlexApproval.Failure) }
        XCTAssertFalse(session.isSignedIn)
    }

    func test_nothingIsAskedOfPlexForAServerThatCannotTakeIt() async {
        let plex = FakePlex()
        settings(#""mediaServerType":3"#)
        await assertThrows(.notForPlex, plex: plex)
        settings(#""mediaServerType":4"#)
        await assertThrows(.notForPlex, plex: plex)
        settings(#""mediaServerType":1,"mediaServerLogin":false"#)
        await assertThrows(.signInDisabled, plex: plex)
        server.respond("GET /settings/public", #"{"initialized":false,"mediaServerType":1}"#)
        await assertThrows(.notSeerr, plex: plex)
        XCTAssertNil(plex.app)
    }

    func test_aPersonTheServerDoesNotKnow() async {
        settings()
        server.respond("POST /auth/plex", status: 403, #"{"message":"Access denied."}"#)
        await assertThrows(.plexNotInvited)
    }

    func test_anOverseerr_isForPlexWithoutSayingSo() async throws {
        settings(#""localLogin":true"#)
        let plex = FakePlex()
        _ = try await signIn(plex, account: "mine")
        XCTAssertNotNil(plex.app.flatMap { UUID(uuidString: $0.clientIdentifier) })
        XCTAssertTrue(session.isSignedIn)
    }

    func test_theOthersAtHomeAreLedToPlexWithTheirOwnAccount() async throws {
        settings()
        _ = try await signIn(FakePlex(), account: "mine")
        session.use(viewer: "lea")
        XCTAssertEqual(session.suggestedMethod, .plex)
        XCTAssertNil(session.plexAccount)
        XCTAssertFalse(session.isSignedIn)
    }

    func test_anAccountStoredBefore_stillReads() throws {
        let old = #"{"serverURL":"http://seerr.local:5055","serverName":"Home","userID":4,"userName":"Ana"}"#
        XCTAssertNil(try JSONDecoder().decode(SeerrSession.Account.self, from: Data(old.utf8)).isForPlex)
    }
}

@MainActor
final class SeerrFeedTests: XCTestCase {
    private let server = FakeSeerr()
    private var defaults: UserDefaults!
    private let suite = "SeerrFeedTests"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        KeychainHelper.delete(SeerrSession.credentialKey)
    }

    private func signedIn() async throws -> SeerrSession {
        server.respond("GET /settings/public", #"{"initialized":true,"applicationTitle":"Home"}"#)
        server.respond("GET /auth/me", #"{"id":4,"displayName":"Ana"}"#)
        let session = SeerrSession(defaults: defaults, transport: server.transport)
        try await session.signIn(address: "seerr.local:5055", method: .apiKey, user: "", secret: " key ")
        return session
    }

    func test_signIn_isRememberedAndSignOutForgetsIt() async throws {
        let session = try await signedIn()
        XCTAssertEqual(session.account?.serverName, "Home")
        XCTAssertEqual(session.account?.serverURL.absoluteString, "http://seerr.local:5055")
        XCTAssertFalse(String(decoding: defaults.data(forKey: SeerrSession.accountKey) ?? Data(), as: UTF8.self).contains("key"))
        session.signOut()
        XCTAssertFalse(session.isSignedIn)
        XCTAssertFalse(SeerrSession(defaults: defaults).isSignedIn)
    }

    func test_thePageKeepsItsContentForThisAccountOnly() async throws {
        let session = try await signedIn()
        let feed = session.feed
        await feed.load(session)
        XCTAssertTrue(session.feed.hasLoaded)
        session.signOut()
        XCTAssertFalse(session.feed.hasLoaded)
    }

    func test_load_namesEachRequestAndSkipsFailedShelves() async throws {
        let session = try await signedIn()
        server.respond("GET /request", """
        {"results":[{"id":1,"status":1,"type":"movie","media":{"tmdbId":5,"status":2}},
                    {"id":2,"status":2,"type":"tv","media":{"tmdbId":6,"status":3},"seasons":[{"seasonNumber":1}]}]}
        """)
        server.respond("GET /movie/5", #"{"id":5,"title":"Heat"}"#)
        server.respond("GET /discover/trending", #"{"results":[{"id":2,"mediaType":"movie","title":"Now"}]}"#)
        let feed = SeerrFeed()
        await feed.load(session)
        // The show's title page can't be read, so its request is left out.
        XCTAssertEqual(feed.requested.map(\.title.title), ["Heat"])
        XCTAssertEqual(feed.rows.map(\.shelf), [.trending])
        XCTAssertNil(feed.failure)
        XCTAssertTrue(server.requests.contains { $0.url?.query()?.contains("requestedBy=4") == true })
    }

    /// Seerr hears of a new file at its next scan; the server that has it answers at once.
    func test_aRequestThatArrived_saysSoBeforeSeerrDoes() async throws {
        let session = try await signedIn()
        server.respond("GET /request", #"{"results":[{"id":1,"status":2,"type":"movie","media":{"tmdbId":5,"status":3}}]}"#)
        server.respond("GET /movie/5", #"{"id":5,"title":"Heat"}"#)
        let plex = StubMediaProvider(id: "plex:a", kind: .plex)
        let feed = SeerrFeed()
        var seen: [SeerrAvailability] = []
        await feed.follow(session, every: .milliseconds(5), on: { [plex] }) {
            seen += feed.requested.map(feed.status)
            // It arrives while the page is open.
            if seen.count == 3 { plex.ownedItemsResult = [MediaFixtures.item("1", on: "plex:a", tmdb: "5")] }
        }
        XCTAssertEqual(seen.first, .approved)
        XCTAssertEqual(seen.last, .available, "and the page stops asking")
        let listed = SeerrTitle(id: .init(type: .movie, tmdbID: 5), title: "Heat", year: nil)
        XCTAssertEqual(feed.status(of: listed), .available, "the same in every list")
    }

    func test_load_reportsAnUnreachableServer() async throws {
        let session = try await signedIn()
        let feed = SeerrFeed()
        await feed.load(session)
        XCTAssertEqual(feed.failure, .unreachable)
        XCTAssertTrue(feed.hasLoaded)
    }
}
