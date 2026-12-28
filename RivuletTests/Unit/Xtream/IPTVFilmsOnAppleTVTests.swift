// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// What the Apple TV's own pages take of a subscription's films, against a made-up panel holding pornography.
@MainActor
final class IPTVFilmsOnAppleTVTests: XCTestCase {
    private let suite = "IPTVFilmsOnAppleTVTests"
    private let registry = MediaProviderRegistry.shared
    private let account = XtreamAccount(server: URL(string: "http://panel.test")!, username: "u", password: "p")
    private var directory: URL!
    private var defaults: UserDefaults!
    private var lock: AdultLock!
    private var provider: XtreamMediaProvider!
    private var savedAge: (() -> Int?)!

    override func setUp() async throws {
        MockURLProtocol.reset()
        savedAge = registry.childAge
        registry.childAge = { nil }
        directory = .temporaryDirectory.appending(path: UUID().uuidString)
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
        var code: String?
        lock = AdultLock(defaults: defaults, vault: .init(read: { code }, write: { code = $0; return true }), isActive: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let service = XtreamService(account: account, session: URLSession(configuration: configuration))
        let answers = [
            "get_vod_streams": """
            [{"stream_id":1,"name":"Dune","added":"100","category_id":"3"},
             {"stream_id":2,"name":"Dune naked","added":"300","category_id":"4"},
             {"stream_id":3,"name":"Dune bare","added":"200","category_id":"3","is_adult":"1"},
             {"stream_id":4,"name":"Arrival","added":"50","category_id":"3"},{"stream_id":5,"name":"Solaris","added":"40","category_id":"3"}]
            """,
            "get_vod_categories": #"[{"category_id":"3","category_name":"Sci-Fi"},{"category_id":"4","category_name":"XXX"}]"#,
            "get_series": "[]", "get_series_categories": "[]",
        ]
        for (action, body) in answers {
            let url = service.endpoint("player_api.php", query: [URLQueryItem(name: "action", value: action)])
            MockURLProtocol.mockResponses[url] = (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        provider = XtreamMediaProvider(
            name: "test", sourceName: "Panel", service: service,
            catalog: XtreamCatalog(service: service, name: "test", sourceID: "xtream", directory: directory),
            watchStore: XtreamWatchStore(defaults: defaults), adultLock: lock)
        registry.setIPTVProviders([provider])
        _ = try await provider.libraries()
    }

    override func tearDown() async throws {
        registry.setIPTVProviders([])
        registry.childAge = savedAge
        MockURLProtocol.reset()
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Adult titles

    func test_search_hidesPornographyUntilTheCode() async {
        var hits = await PlexHomeViewController.subscriptionHits("dune", in: [provider.id])
        XCTAssertEqual(hits.titles.map(\.title), ["Dune"])
        XCTAssertTrue(lock.create(code: "1234"))
        hits = await PlexHomeViewController.subscriptionHits("dune", in: [provider.id])
        XCTAssertEqual(hits.titles.count, 3)
        lock.lockAgain()
        hits = await PlexHomeViewController.subscriptionHits("dune", in: [provider.id])
        XCTAssertEqual(hits.titles.map(\.title), ["Dune"])
    }

    func test_search_findsNothingForAChild() async {
        XCTAssertTrue(lock.create(code: "1234"))
        registry.childAge = { 10 }
        let hits = await PlexHomeViewController.subscriptionHits("dune", in: [provider.id])
        XCTAssertTrue(hits.isEmpty)
    }

    /// Home's row and My Space's lists are this model.
    func test_homeAndMySpace_dropPornographyAsSoonAsItIsLocked() async throws {
        let model = MergedTitlesModel()
        func show() async throws -> Set<String> {
            let request = MergedTitlesModel.Request(libraries: [provider.library(.films)], sort: .addedAtDesc, shield: lock.shield.hashValue)
            model.show(request, load: { [provider] library in { try await provider!.items(in: library, sort: .addedAtDesc, page: $0) } })
            XCTAssertTrue(model.titles.isEmpty, "nothing stays from the other side of the lock")
            for _ in 0..<200 where model.state == .loading { try await Task.sleep(for: .milliseconds(10)) }
            return Set(model.titles.map(\.title))
        }
        var shown = try await show()
        XCTAssertEqual(shown, ["Dune", "Arrival", "Solaris"])
        XCTAssertTrue(lock.create(code: "1234"))
        shown = try await show()
        XCTAssertEqual(shown.count, 5)
        lock.lockAgain()
        shown = try await show()
        XCTAssertEqual(shown, ["Dune", "Arrival", "Solaris"])
    }

    func test_noTitleOfASubscriptionIsKeptAfterASearch() async throws {
        let page = try await provider.items(in: provider.library(.films), sort: .addedAtDesc, page: Page(offset: 0, limit: 5))
        let film = try XCTUnwrap(page.items.first)
        XCTAssertFalse(PlexHomeViewController.isKeptAfterSearch(film))
    }

    func test_recentlySearchedIsEachPersonsOwnAndStaysHere() {
        XCTAssertTrue(ViewerKeys.personal.contains(ViewerKeys.recentSearchItems))
        XCTAssertFalse(SyncCatalog.isSynced(ViewerKeys.recentSearchItems))
        XCTAssertNotEqual(ViewerKeys.key(ViewerKeys.recentSearchItems, viewer: "kid"), ViewerKeys.recentSearchItems)
    }

    // MARK: Memory

    func test_aGridOfHundredsOfThousandsHoldsOnlyWhatWasReadAndALittleMore() {
        XCTAssertEqual(PlexHomeViewController.openGridCount(shown: 0, read: 60, listed: 203_000), 180)
        XCTAssertEqual(PlexHomeViewController.openGridCount(shown: 180, read: 120, listed: 203_000), 240)
        XCTAssertEqual(PlexHomeViewController.openGridCount(shown: 240, read: 60, listed: 203_000), 240, "a page read again takes nothing away")
        XCTAssertEqual(PlexHomeViewController.openGridCount(shown: 0, read: 60, listed: 75), 75)
    }

    // MARK: One stream

    private final class Channel: RunningStream {
        var stops = 0
        func stop() { stops += 1; RunningStreams.shared.stopped(self) }
    }

    func test_aFilmStopsTheChannelFirst_andWaitsForThePanel() async {
        let channel = Channel(), film = NSObject()
        let line = SubscriptionLine(settling: .milliseconds(200))
        line.giveUp = { RunningStreams.shared.stopAll() }
        RunningStreams.shared.started(channel)
        let start = ContinuousClock.now
        await line.take(for: film)
        XCTAssertEqual(channel.stops, 1)
        XCTAssertGreaterThanOrEqual(ContinuousClock.now - start, .milliseconds(200), "the panel still counts it for a moment")
        line.release(film)
    }

    func test_aFilmOpenedRightAfterAChannelWasLeft_waitsToo() {
        let channel = Channel()
        RunningStreams.shared.started(channel)
        channel.stop()
        XCTAssertTrue(RunningStreams.shared.stopAll())
        XCTAssertEqual(channel.stops, 1, "it is not stopped twice")
    }
}
