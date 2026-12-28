// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// "Your Movie Is Ready": what is news, once, and only for the person who asked.
@MainActor
final class ReadyRequestsTests: XCTestCase {
    private let server = FakeSeerr()
    private let suite = "ReadyRequestsTests"
    private var defaults: UserDefaults!
    private var ready: ReadyRequests!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        server.respond("GET /settings/public", #"{"initialized":true,"applicationTitle":"Home"}"#)
        server.respond("GET /auth/me", #"{"id":4,"displayName":"Ana"}"#)
        for id in 1...9 { server.respond("GET /movie/\(id)", #"{"id":\#(id),"title":"Film \#(id)"}"#) }
        server.respond("GET /tv/1", #"{"id":1,"name":"Lost"}"#)
        let session = SeerrSession(defaults: defaults, transport: server.transport)
        try await session.signIn(address: "seerr.local:5055", method: .apiKey, user: "", secret: "key")
        ready = ReadyRequests(session: session, defaults: defaults)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        KeychainHelper.delete(SeerrSession.credentialKey)
    }

    private func film(_ id: Int, status: Int = 2, media: Int = 3, by user: Int = 4, more: String = "") -> String {
        #"{"id":\#(id),"status":\#(status),"type":"movie","media":{"tmdbId":\#(id),"status":\#(media)},"requestedBy":{"id":\#(user)}\#(more)}"#
    }

    private func answer(_ requests: String...) {
        server.respond("GET /request", #"{"results":[\#(requests.joined(separator: ","))]}"#)
    }

    private func arrivals() async -> [Int] { await ready.check().map(\.id) }

    func test_whatWasAlreadyThereIsNoNews_whatArrivesIsToldOnce() async {
        answer(film(1, status: 5, media: 5), film(2))
        var news = await arrivals()
        XCTAssertEqual(news, [])
        XCTAssertTrue(ready.isWaiting)

        answer(film(1, status: 5, media: 5), film(2, status: 5, media: 5))
        let found = await ready.check()
        XCTAssertEqual(found.map(\.title.title), ["Film 2"])
        XCTAssertFalse(ready.isWaiting)
        news = await arrivals()
        XCTAssertEqual(news, [2], "not shown yet, so still news")
        ready.markTold(found)
        news = await arrivals()
        XCTAssertEqual(news, [])
    }

    func test_onlyOnesOwn() async {
        answer(film(1))
        _ = await arrivals()
        answer(film(1), film(2, status: 5, media: 5, by: 9))
        let news = await arrivals()
        XCTAssertEqual(news, [])
        XCTAssertTrue(server.requests.contains { $0.url!.query()?.contains("requestedBy=4") == true })
    }

    func test_aDeletedTitleIsNotReady_andA4KRequestWaitsForItsOwnCopy() async {
        answer()
        _ = await arrivals()
        answer(film(1, status: 5, media: 7), film(2, media: 5, more: #","is4k":true"#), film(3, status: 5, media: 5, more: #","is4k":true"#))
        let news = await arrivals()
        XCTAssertEqual(news, [3])
        XCTAssertTrue(ready.isWaiting, "the 4K copy of film 2")
    }

    func test_aServerThatIsOffChangesNothing() async {
        answer(film(1))
        _ = await arrivals()
        server.respond("GET /request", status: 500)
        var news = await arrivals()
        XCTAssertEqual(news, [])
        XCTAssertTrue(ready.isWaiting)
        answer(film(1, status: 5, media: 5))
        news = await arrivals()
        XCTAssertEqual(news, [1])
    }

    func test_aTitleThatCantBeReadIsToldNextTime() async {
        answer()
        _ = await arrivals()
        answer(film(1, status: 5, media: 5))
        server.respond("GET /movie/1", status: 500)
        var news = await arrivals()
        XCTAssertEqual(news, [])
        server.respond("GET /movie/1", #"{"id":1,"title":"Film 1"}"#)
        news = await arrivals()
        XCTAssertEqual(news, [1])
    }

    func test_turnedOffItAsksNothing_andStartsAfresh() async {
        answer(film(1))
        _ = await arrivals()
        defaults.set(false, forKey: ReadyRequests.enabledKey)
        let asked = server.requests.count
        answer(film(1, status: 5, media: 5))
        var news = await arrivals()
        XCTAssertEqual(news, [])
        XCTAssertEqual(server.requests.count, asked)
        XCTAssertFalse(ready.isWaiting)
        defaults.set(true, forKey: ReadyRequests.enabledKey)
        news = await arrivals()
        XCTAssertEqual(news, [])
    }

    func test_words() async {
        answer()
        _ = await arrivals()
        answer(#"{"id":20,"status":5,"type":"tv","media":{"tmdbId":1,"status":4},"seasons":[{"seasonNumber":2,"status":5}],"requestedBy":{"id":4}}"#)
        let show = await ready.check()
        XCTAssertEqual(show.count, 1, "its season is there, the others are not")
        XCTAssertTrue(ReadyRequests.messages(for: show).first?.body.contains("2") == true)

        answer(film(1, status: 5, media: 5), film(2, status: 5, media: 5), film(3, status: 5, media: 5), film(4, status: 5, media: 5))
        ready.markTold(show)
        let many = await ready.check()
        let messages = ReadyRequests.messages(for: many)
        XCTAssertEqual(messages.count, 1)
        XCTAssertTrue(messages[0].title.contains("\(many.count)"))
    }
}
