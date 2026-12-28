// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// Asking for a title from its own page.
@MainActor
final class TitleRequestTests: XCTestCase {
    private let server = FakeSeerr()
    private let media = StubMediaProvider(id: "emby:big", kind: .emby)
    private var defaults: UserDefaults!
    private let suite = "TitleRequestTests"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        server.respond("GET /settings/public", #"{"initialized":true,"applicationTitle":"Home"}"#)
        server.respond("GET /auth/me", #"{"id":4,"displayName":"Ana"}"#)
        server.respond("POST /request", status: 201)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        KeychainHelper.delete(SeerrSession.credentialKey)
    }

    private func request(signedIn: Bool = true) async throws -> TitleRequest {
        let session = SeerrSession(defaults: defaults, transport: server.transport)
        if signedIn { try await session.signIn(address: "seerr.local:5055", method: .apiKey, user: "", secret: "key") }
        return TitleRequest(session: session)
    }

    private func catalog(_ tmdb: Int, _ kind: MediaKind = .movie) -> MediaItem {
        MediaFixtures.item(TMDBMediaMapper.encodeItemID(tmdbId: tmdb, type: kind == .movie ? .movie : .tv),
                           on: TMDBMediaMapper.providerID, kind, title: "Heat")
    }

    private func subject(_ item: MediaItem, seasons: [Int] = []) -> TitleRequest.Subject? {
        .init(item, externalIDs: item.externalIDs, seasons: seasons.map { MediaFixtures.item("s\($0)", on: "emby:big", .season, season: $0) })
    }

    private let show = MediaFixtures.item("9", on: "emby:big", .show, tmdb: "7", title: "Lost")

    /// Seasons 1 to 4; the last is announced, with no episode yet.
    private func respondShow(mediaInfo: String = "null") {
        let seasons = (0...4).map { #"{"seasonNumber":\#($0),"episodeCount":\#($0 == 4 ? 0 : 8)}"# }.joined(separator: ",")
        server.respond("GET /tv/7", #"{"id":7,"name":"Lost","seasons":[\#(seasons)],"mediaInfo":\#(mediaInfo)}"#)
    }

    // MARK: What can be asked for

    func test_onlyWhatCanBeMissingIsLookedUp() {
        XCTAssertEqual(subject(catalog(5))?.title.id, .init(type: .movie, tmdbID: 5))
        XCTAssertNil(subject(catalog(5))?.seasonsHere)
        XCTAssertEqual(subject(show, seasons: [1, 2])?.seasonsHere, [1, 2])
        XCTAssertNil(subject(show), "its seasons are not known: all of them would look missing")
        XCTAssertNil(subject(MediaFixtures.item("1", on: "emby:big", .movie, tmdb: "5")), "a film the server has")
        XCTAssertNil(subject(MediaFixtures.item("9", on: "emby:big", .show), seasons: [1]), "no TMDB id")
        XCTAssertNil(subject(MediaFixtures.item("e", on: "emby:big", .episode, tmdb: "5")))
    }

    // MARK: A catalog title

    func test_aFilmNoServerHas_isAskedForOnce() async throws {
        server.respond("GET /movie/5", #"{"id":5,"title":"Heat"}"#)
        let request = try await request()
        await request.load(subject(catalog(5)), on: [media])
        XCTAssertTrue(request.canRequest)
        XCTAssertEqual(request.status, .notRequested)
        XCTAssertEqual(media.ownedRequests.first?.first?.externalIDs, ["tmdb": "5"])

        server.respond("GET /movie/5", #"{"id":5,"title":"Heat","mediaInfo":{"status":2}}"#)
        try await request.request()
        XCTAssertFalse(request.canRequest, "the button would ask twice")
        XCTAssertEqual(request.status, .waitingForApproval)
        let sent = try XCTUnwrap(server.requests.last { $0.httpMethod == "POST" }?.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: sent) as? [String: Any])
        XCTAssertEqual(body["mediaId"] as? Int, 5)
        XCTAssertEqual(body["mediaType"] as? String, "movie")
    }

    func test_aCopyOnAnyServer_isWatchedAndNotAskedFor() async throws {
        server.respond("GET /movie/5", #"{"id":5,"title":"Heat"}"#)
        let small = StubMediaProvider(id: "emby:small", kind: .emby)
        small.ownedItemsResult = [MediaFixtures.item("1", on: "emby:small", tmdb: "5")]
        let request = try await request()
        await request.load(subject(catalog(5)), on: [media, small])
        XCTAssertEqual(request.copies.map(\.ref.providerID), ["emby:small"])
        XCTAssertFalse(request.canRequest)
        XCTAssertTrue(request.places.isEmpty)
    }

    func test_nothingIsAskedOfAnyServer_withNowhereToSendARequest() async throws {
        let request = try await request(signedIn: false)
        try XCTSkipIf(request.isOffered, "a request link exists on this simulator")
        await request.load(subject(catalog(5)), on: [media])
        XCTAssertTrue(media.ownedRequests.isEmpty)
        XCTAssertTrue(server.requests.isEmpty)
        XCTAssertFalse(request.canRequest)
    }

    func test_aSilentRequestServer_offersNothing_andKeepsWhatItSaid() async throws {
        let request = try await request()
        await request.load(subject(catalog(5)), on: [media])
        XCTAssertFalse(request.canRequest)

        server.respond("GET /movie/6", #"{"id":6,"title":"Ran"}"#)
        await request.load(subject(catalog(6)), on: [media])
        XCTAssertTrue(request.canRequest)
        server.respond("GET /movie/6", status: 500)
        await request.load(subject(catalog(6)), on: [media])
        XCTAssertTrue(request.canRequest)
        await request.load(subject(catalog(5)), on: [media])
        XCTAssertFalse(request.canRequest, "another title's answer is not this one's")
    }

    // MARK: A show that is here

    func test_aShowIsAskedOnlyForTheSeasonsNoServerHas() async throws {
        respondShow()
        let request = try await request()
        await request.load(subject(show, seasons: [1]), on: [media])
        XCTAssertEqual(request.seasons.map(\.seasonNumber), [2, 3])
        XCTAssertTrue(request.canRequest)
        XCTAssertTrue(media.ownedRequests.isEmpty, "its page already knows it is here")

        await request.load(subject(show, seasons: [1, 2, 3]), on: [media])
        XCTAssertFalse(request.canRequest)
        XCTAssertEqual(request.status, .notRequested)
    }

    func test_aShowSaysOnlyWhereItsMissingSeasonsStand() async throws {
        let request = try await request()
        // Season 1 is here. The request server's own state of the show says nothing of season 3.
        respondShow(mediaInfo: #"{"status":4,"seasons":[{"seasonNumber":1,"status":3}],"requests":[{"status":2,"seasons":[{"seasonNumber":3}]}]}"#)
        await request.load(subject(show, seasons: [1]), on: [media])
        XCTAssertEqual(request.seasons.map(\.seasonNumber), [2])
        XCTAssertEqual(request.status, .processing)

        respondShow(mediaInfo: #"{"status":4,"requests":[{"status":2,"seasons":[{"seasonNumber":3}]},{"status":1,"seasons":[{"seasonNumber":2}]}]}"#)
        await request.load(subject(show, seasons: [1]), on: [media])
        XCTAssertFalse(request.canRequest)
        XCTAssertEqual(request.status, .waitingForApproval)

        respondShow(mediaInfo: #"{"status":3,"seasons":[{"seasonNumber":1,"status":3}]}"#)
        await request.load(subject(show, seasons: [1]), on: [media])
        XCTAssertEqual(request.status, .notRequested, "a season that is here is not waited for")
    }
}
