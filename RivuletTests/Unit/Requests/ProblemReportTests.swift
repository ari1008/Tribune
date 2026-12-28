// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// "Report a Problem": for a copy Seerr looks after, from someone it lets report.
@MainActor
final class ProblemReportTests: XCTestCase {
    private let server = FakeSeerr()
    private let media = StubMediaProvider(id: "emby:home", kind: .emby)
    private let suite = "ProblemReportTests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        server.respond("GET /settings/public", #"{"initialized":true,"applicationTitle":"Home"}"#)
        allow(1 << 22)
        server.respond("POST /issue", status: 201)
        respondFilm()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        KeychainHelper.delete(SeerrSession.credentialKey)
    }

    private func allow(_ permissions: Int) {
        server.respond("GET /auth/me", #"{"id":4,"displayName":"Ana","permissions":\#(permissions)}"#)
    }

    private func respondFilm(status: Int = 5, copy: String = "AB-12", issues: String = "") {
        server.respond("GET /movie/5", #"{"id":5,"title":"Heat","mediaInfo":{"id":77,"tmdbId":5,"status":\#(status),"jellyfinMediaId":"\#(copy)","issues":[\#(issues)]}}"#)
    }

    private func load(_ item: MediaItem) async throws -> ProblemReport {
        let session = SeerrSession(defaults: defaults, transport: server.transport)
        try await session.signIn(address: "seerr.local:5055", method: .apiKey, user: "", secret: "key")
        let report = ProblemReport(session: session)
        await report.load(MediaFixtures.detail(item), on: [media])
        return report
    }

    private let film = MediaFixtures.item("ab12", on: "emby:home", .movie, tmdb: "5", title: "Heat")

    private func sent() throws -> [String: Any] {
        let body = try XCTUnwrap(server.requests.last { $0.url!.path().hasSuffix("/issue") }?.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    }

    func test_aFilmSeerrLooksAfter() async throws {
        respondFilm(issues: #"{"issueType":3,"status":1},{"issueType":2,"status":2}"#)
        let report = try await load(film)
        XCTAssertEqual(report.target?.reported, [.subtitles], "the sound one is solved")
        XCTAssertEqual(report.target?.seasons, [])
        try await report.send(.sound)
        let body = try sent()
        XCTAssertEqual(body["mediaId"] as? Int, 77)
        XCTAssertEqual(body["issueType"] as? Int, 2)
        XCTAssertEqual(body["problemSeason"] as? Int, 0)
        XCTAssertFalse((body["message"] as? String ?? "").isEmpty, "Seerr takes no report without words")
        XCTAssertEqual(report.target?.reported, [.subtitles, .sound])
    }

    func test_notOffered() async throws {
        respondFilm(copy: "other")
        var report = try await load(film)
        XCTAssertNil(report.target, "Seerr looks after another copy")

        respondFilm(status: 3)
        report = try await load(film)
        XCTAssertNil(report.target, "not there yet")

        respondFilm()
        allow(32)
        report = try await load(film)
        XCTAssertNil(report.target, "this account may not report")

        report = try await load(MediaFixtures.item("ab12", on: "emby:home", .movie))
        XCTAssertNil(report.target, "no TMDB id")
    }

    func test_aShowsSeasons() async throws {
        server.respond("GET /tv/7", #"{"id":7,"name":"Lost","mediaInfo":{"id":78,"tmdbId":7,"status":4,"ratingKey":"9","seasons":[{"seasonNumber":0,"status":5},{"seasonNumber":2,"status":4},{"seasonNumber":1,"status":5},{"seasonNumber":3,"status":1}],"issues":[{"issueType":1,"status":1}]}}"#)
        let report = try await load(MediaFixtures.item("9", on: "emby:home", .show, tmdb: "7", title: "Lost"))
        XCTAssertEqual(report.target?.seasons, [1, 2])
        XCTAssertEqual(report.target?.reported, [], "which season it is about is not known")
        try await report.send(.other, note: " Wrong episode ", season: 2)
        let body = try sent()
        XCTAssertEqual(body["problemSeason"] as? Int, 2)
        XCTAssertEqual(body["message"] as? String, "Wrong episode")
    }

    func test_anEpisodeIsNamedThroughItsShow() async throws {
        server.respond("GET /tv/7", #"{"id":7,"name":"Lost","mediaInfo":{"id":78,"tmdbId":7,"status":4,"jellyfinMediaId":"9"}}"#)
        media.detailResult = MediaFixtures.detail(MediaFixtures.item("9", on: "emby:home", .show, tmdb: "7", title: "Lost"))
        let report = try await load(MediaFixtures.item("e", on: "emby:home", .episode, tmdb: "999", show: "9", season: 2, episode: 4))
        XCTAssertEqual(report.target?.title, "Lost")
        XCTAssertEqual(report.target?.episode, .init(season: 2, number: 4))
        try await report.send(.picture)
        let body = try sent()
        XCTAssertEqual(body["mediaId"] as? Int, 78)
        XCTAssertEqual(body["problemSeason"] as? Int, 2)
        XCTAssertEqual(body["problemEpisode"] as? Int, 4)
    }

    func test_somethingElseNeedsWords() async throws {
        let report = try await load(film)
        XCTAssertFalse(ProblemReport.canSend(.other, note: "  "))
        try await report.send(.other, note: " ")
        XCTAssertFalse(server.requests.contains { $0.url!.path().hasSuffix("/issue") })
    }

    func test_aRefusalIsSaid() async throws {
        let report = try await load(film)
        server.respond("POST /issue", status: 403)
        do {
            try await report.send(.picture)
            XCTFail("expected a refusal")
        } catch { XCTAssertEqual(report.target?.reported, []) }
        XCTAssertFalse(report.isSending)
    }
}
