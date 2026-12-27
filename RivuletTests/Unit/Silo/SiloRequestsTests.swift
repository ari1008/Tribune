// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// Requests through Silo's own API. The answers are cut from a real server's (built from its main branch, 2026-12-27).
@MainActor
final class SiloRequestsTests: XCTestCase {
    private let server = FakeSeerr()
    private let base = URL(string: "http://nas:8090")!

    private func silo(refresh: String = "r1", access: String? = "a1",
                      renewed: @escaping @Sendable (SiloSignIn, SiloSignIn) async -> Void = { _, _ in }) -> SiloRequests {
        SiloRequests(baseURL: base, profileID: "p1",
                     access: SiloAccess(SiloSignIn(refreshToken: refresh, profileID: "p1"), access: access, renewed: renewed),
                     transport: server.transport)
    }

    private func assertThrows(_ expected: SeerrError, _ work: () async throws -> Void) async {
        do {
            try await work()
            XCTFail("expected \(expected)")
        } catch { XCTAssertEqual(error as? SeerrError, expected) }
    }

    private func respond(_ route: String, status: Int = 200, _ body: String = "{}") {
        let parts = route.split(separator: " ")
        server.respond("\(parts[0]) /api/v2/\(parts[1])", status: status, body)
    }

    private func problem(_ type: String, _ detail: String = "") -> String {
        #"{"type":"https://siloserver.org/docs/api/v2/problems/\#(type)","detail":"\#(detail)"}"#
    }

    // MARK: - Reading

    func test_search_readsWhatCanBeRequested() async throws {
        respond("GET requests/search", """
        {"page":1,"results":[
          {"media_type":"movie","tmdb_id":949,"title":"Heat","year":1995,"poster_path":"/p.jpg","release_date":"1995-12-15","vote_average":8,
           "availability":"available","request":{"requestable":false,"reason":"already_available"}},
          {"media_type":"movie","tmdb_id":605,"title":"Revolutions","availability":"missing",
           "request":{"status":"pending","state":"pending","requestable":false,"reason":"already_requested","request_id":"158285538711833227"}},
          {"media_type":"movie","tmdb_id":155,"title":"Dark","availability":"missing","request":{"requestable":true}},
          {"media_type":"movie","tmdb_id":156,"title":"Full","availability":"missing","request":{"requestable":false,"reason":"quota_exceeded"}},
          {"media_type":"movie","tmdb_id":157,"title":"Off","availability":"missing","request":{"requestable":false,"reason":"blocked"}},
          {"media_type":"person","tmdb_id":1,"title":"Someone"}]}
        """)
        let titles = try await silo().search("l'été & moi")
        XCTAssertEqual(titles.map(\.title), ["Heat", "Revolutions", "Dark", "Full", "Off"])
        XCTAssertEqual(titles.map(\.availability), [.available, .waitingForApproval, .notRequested, .notRequested, .notRequested])
        // Over the limit the button stays: the server's refusal says why.
        XCTAssertEqual(titles.map(\.canRequest), [false, false, true, true, false])
        XCTAssertEqual(titles[0].year, "1995")
        XCTAssertEqual(titles[0].posterURL?.absoluteString, "https://image.tmdb.org/t/p/w500/p.jpg")
        let request = try XCTUnwrap(server.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "http://nas:8090/api/v2/requests/search?q=l%27%C3%A9t%C3%A9%20%26%20moi")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer a1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Profile-Id"), "p1")
    }

    func test_title_offersOnlySeasonsThatLack() async throws {
        respond("GET requests/detail/series/95396", """
        {"media_type":"series","tmdb_id":95396,"title":"Severance","genres":["Drama"],"release_date":"2022-02-17","availability":"available",
         "request":{"requestable":true},"seasons":[
          {"season_number":1,"name":"Season 1","episode_count":9,"availability":"available","requested":false},
          {"season_number":2,"name":"Season 2","episode_count":10,"availability":"partial","requested":false},
          {"season_number":3,"name":"Season 3","episode_count":8,"availability":"missing","requested":true},
          {"season_number":4,"name":"Season 4","episode_count":0,"availability":"missing","requested":false},
          {"season_number":5,"name":"Season 5","episode_count":8,"availability":"missing","requested":false}]}
        """)
        let title = try await silo().title(.init(type: .tv, tmdbID: 95396))
        XCTAssertEqual(title.requestableSeasons.map(\.seasonNumber), [2, 5])
        XCTAssertEqual(title.availability, .available)
        XCTAssertTrue(title.canRequest)
        XCTAssertEqual(title.genres, ["Drama"])
    }

    func test_shows_withARequestStanding_takeNoOther() async throws {
        respond("GET requests/detail/series/1", """
        {"media_type":"series","tmdb_id":1,"title":"Show","availability":"missing","request":{"state":"approved","requestable":false,"reason":"already_requested"},
         "seasons":[{"season_number":1,"episode_count":9,"requested":true},{"season_number":2,"episode_count":9,"requested":false}]}
        """)
        let title = try await silo().title(.init(type: .tv, tmdbID: 1))
        XCTAssertEqual(title.availability, .processing)
        XCTAssertFalse(title.canRequest)
    }

    func test_trending_takesMoviesAndShowsInTurn() async throws {
        respond("GET requests/discover/trending_movies",
                #"{"results":[{"media_type":"movie","tmdb_id":1,"title":"A"},{"media_type":"movie","tmdb_id":2,"title":"B"}]}"#)
        respond("GET requests/discover/trending_series", #"{"results":[{"media_type":"series","tmdb_id":3,"title":"C"}]}"#)
        let titles = try await silo().shelf(.trending)
        XCTAssertEqual(titles.map(\.title), ["A", "C", "B"])
        XCTAssertFalse(silo().shelves.contains(.upcomingShows))
    }

    func test_requested_namesItsTitlesAndLeavesOutTheCancelled() async throws {
        func entry(_ id: String, _ state: String, type: String = "movie", seasons: String = "[]") -> String {
            #"{"id":"\#(id)","media_type":"\#(type)","tmdb_id":27205,"title":"Inception","year":2010,"state":"\#(state)","seasons":\#(seasons),"created_at":"2026-12-27T23:05:33.324Z"}"#
        }
        respond("GET requests/mine", """
        {"items":[\(entry("158285539114486411", "approved")),\(entry("2", "pending")),\(entry("3", "declined", type: "series", seasons: "[2,1]")),
                  \(entry("4", "cancelled")),\(entry("5", "available")),\(entry("6", "failed")),\(entry("7", "partially_available")),\(entry("8", "brand_new"))]}
        """)
        let mine = try await silo().requested(by: 2)
        XCTAssertEqual(mine.map(\.id), [158285539114486411, 2, 3, 5, 6, 7, 8])
        XCTAssertEqual(mine.map(\.request.availability),
                       [.processing, .waitingForApproval, .declined, .available, .failed, .partiallyAvailable, .processing])
        XCTAssertEqual(mine.map(\.request.canCancel), [false, true, false, false, false, false, false])
        XCTAssertEqual(mine[0].title.title, "Inception")
        XCTAssertEqual(mine[2].request.seasonNumbers, [1, 2])
    }

    // MARK: - Asking

    func test_request_sendsTheTitleWithItsID() async throws {
        respond("GET requests/detail/movie/27205", #"{"media_type":"movie","tmdb_id":27205,"title":"Inception","release_date":"2010-07-15"}"#)
        respond("POST requests", status: 201)
        try await silo().request(.init(type: .movie, tmdbID: 27205), seasons: [])
        let body = try XCTUnwrap(server.requests.last?.httpBody)
        let sent = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? NSDictionary)
        XCTAssertEqual(sent, ["media_type": "movie", "tmdb_id": 27205, "title": "Inception", "year": 2010])
    }

    func test_request_refusals() async {
        let heat = SeerrTitle.ID(type: .movie, tmdbID: 1)
        respond("GET requests/detail/movie/1", #"{"media_type":"movie","tmdb_id":1,"title":"Heat"}"#)
        for (status, type, expected) in [(409, "conflict", SeerrError.alreadyRequested), (409, "capability_disabled", .requestsOff),
                                         (429, "rate_limited", .quotaReached), (403, "permission_denied", .notAllowed)] {
            respond("POST requests", status: status, problem(type))
            await assertThrows(expected) { try await silo().request(heat, seasons: []) }
        }
    }

    func test_cancel_asksByID() async throws {
        respond("POST requests/158285539114486411/cancel")
        try await silo().cancel(requestID: 158285539114486411)
        XCTAssertEqual(server.requests.count, 1)
    }

    // MARK: - Session

    func test_refusedToken_isRenewedOnceAndKept() async throws {
        let kept = expectation(description: "the renewed sign-in is kept")
        // The fake answers by route, so the old token is refused through its own transport.
        let transport = server.transport
        respond("POST auth/refresh", #"{"access_token":"a2","refresh_token":"r2"}"#)
        respond("GET requests/mine", #"{"items":[]}"#)
        var silo = silo { old, new in
            XCTAssertEqual([old.refreshToken, new.refreshToken], ["r1", "r2"])
            XCTAssertEqual(new.profileID, "p1")
            kept.fulfill()
        }
        silo.transport = { request in
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer a1" {
                return (Data(), HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!)
            }
            return try await transport(request)
        }
        async let first = silo.requested(by: 1), second = silo.requested(by: 1)
        _ = try await (first, second)
        await fulfillment(of: [kept], timeout: 2)
        XCTAssertEqual(server.requests.filter { $0.url?.lastPathComponent == "refresh" }.count, 1, "one renewal for both")
    }

    func test_expiredSignIn_saysSo() async {
        respond("POST auth/refresh", status: 401, problem("session_expired"))
        await assertThrows(.signedOut) { _ = try await silo(access: nil).requested(by: 1) }
    }

    func test_find_goesFromTheAppsPortToSilosOwn() async throws {
        let transport: SeerrClient.Transport = { request in
            let isSilo = request.url?.port == 8090
            return (Data((isSilo ? #"{"server_id":"x"}"# : "{}").utf8),
                    HTTPURLResponse(url: request.url!, statusCode: isSilo ? 200 : 404, httpVersion: nil, headerFields: nil)!)
        }
        let found = try await SiloRequests.find(URL(string: "http://nas:8096")!, transport: transport)
        XCTAssertEqual(found.baseURL.absoluteString, "http://nas:8090")
        let nowhere: SeerrClient.Transport = { _ in throw URLError(.cannotConnectToHost) }
        await assertThrows(.unreachable) { _ = try await SiloRequests.find(base, transport: nowhere) }
    }

    func test_profile_isTheOneNamedOrTheMainOne() throws {
        let profiles = [SiloRequests.Profile(id: "1", name: "Papa", hasPin: true, isPrimary: true),
                        .init(id: "2", name: "Ari", hasPin: false, isPrimary: false)]
        XCTAssertEqual(try SiloRequests.profile(named: "ari", of: profiles).id, "2")
        XCTAssertEqual(try SiloRequests.profile(named: nil, of: profiles).id, "2", "the main one asks for a PIN")
        XCTAssertThrowsError(try SiloRequests.profile(named: "Papa", of: profiles)) { XCTAssertEqual($0 as? SeerrError, .profileLocked) }
        XCTAssertThrowsError(try SiloRequests.profile(named: "Nobody", of: profiles)) { XCTAssertEqual($0 as? SeerrError, .wrongCredentials) }
    }
}

/// The Requests account when it is a Silo's.
@MainActor
final class SiloRequestsSessionTests: XCTestCase {
    private let server = FakeSeerr()
    private let suite = "SiloRequestsSessionTests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        KeychainHelper.delete(SeerrSession.credentialKey)
        server.respond("GET /api/v2/system/identity", #"{"server_id":"x"}"#)
        server.respond("POST /api/v2/auth/login", #"{"access_token":"a1","refresh_token":"r1","user":{"id":"2","username":"ari"}}"#)
        server.respond("GET /api/v2/profiles", #"{"items":[{"id":"p1","name":"ari","has_pin":false,"is_primary":true}]}"#)
        server.respond("GET /api/v2/requests/status", #"{"allowed":true,"requests_enabled":true}"#)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        KeychainHelper.delete(SeerrSession.credentialKey)
    }

    private func session() -> SeerrSession { SeerrSession(defaults: defaults, transport: server.transport) }

    func test_signIn_isRememberedWithoutThePassword() async throws {
        let session = session()
        try await session.signIn(address: "nas:8090", method: .silo, user: "ari", secret: "secret-word")
        XCTAssertEqual(session.account?.service, .silo)
        XCTAssertEqual(session.account?.userName, "ari")
        XCTAssertNil(session.syncBody, "each device renews its own sign-in")
        XCTAssertFalse(session.isShareable)
        XCTAssertEqual(KeychainHelper.get(SeerrSession.credentialKey), "silo:p1:r1")
        let next = self.session()
        XCTAssertTrue(next.client is SiloRequests)
        XCTAssertEqual(next.homeMethod, .silo)
        next.signOut()
        XCTAssertFalse(self.session().isSignedIn)
    }

    func test_renewedToken_isTheOneKept() async throws {
        let session = session()
        try await session.signIn(address: "nas:8090", method: .silo, user: "ari", secret: "pw")
        server.respond("POST /api/v2/auth/refresh", #"{"access_token":"a2","refresh_token":"r2"}"#)
        server.respond("GET /api/v2/requests/mine", #"{"items":[]}"#)
        _ = try await session.client?.requested(by: 2)
        XCTAssertEqual(KeychainHelper.get(SeerrSession.credentialKey), "silo:p1:r2")
    }

    func test_requestsTurnedOff_isSaidAtSignIn() async {
        server.respond("GET /api/v2/requests/status", #"{"allowed":false,"requests_enabled":false}"#)
        let session = session()
        do {
            try await session.signIn(address: "nas:8090", method: .silo, user: "ari", secret: "pw")
            XCTFail("signed in to nothing")
        } catch { XCTAssertEqual(error as? SeerrError, .requestsOff) }
        XCTAssertFalse(session.isSignedIn)
    }

    func test_linkSilo_neverTakesThePlaceOfASeerr() async throws {
        server.respond("GET /settings/public", #"{"initialized":true,"applicationTitle":"Home"}"#)
        server.respond("GET /auth/me", #"{"id":4,"displayName":"Ana"}"#)
        let session = session()
        try await session.signIn(address: "seerr:5055", method: .apiKey, user: "", secret: "key")
        await session.linkSilo(address: URL(string: "http://nas:8096")!, user: "ari", password: "pw")
        XCTAssertEqual(session.account?.service, .seerr)
        session.signOut()
        await session.linkSilo(address: URL(string: "http://nas:8096")!, user: "ari", password: "pw")
        XCTAssertEqual(session.account?.service, .silo)
    }

    func test_iCloudSeerr_doesNotReplaceTheSiloHere() async throws {
        let session = session()
        try await session.signIn(address: "nas:8090", method: .silo, user: "ari", secret: "pw")
        let other = SeerrSession.Account(serverURL: URL(string: "http://seerr")!, serverName: "Home", userID: 1, userName: "Ana")
        let outcome = await session.adopt(.init(account: other, credential: "key:k"))
        XCTAssertEqual(outcome, .refused)
        XCTAssertEqual(session.account?.service, .silo)
    }
}
