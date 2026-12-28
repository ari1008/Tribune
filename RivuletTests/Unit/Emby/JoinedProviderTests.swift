// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import XCTest
@testable import Rivulet

@MainActor
final class JoinedProviderTests: XCTestCase {
    // Ids of their own: `KnownTitles` is shared by the whole run.
    private let bigID = "emby:\(UUID().uuidString)", smallID = "emby:\(UUID().uuidString)"
    private lazy var big = StubMediaProvider(id: bigID, kind: .emby, displayName: "Big")
    private lazy var small = StubMediaProvider(id: smallID, kind: .emby, displayName: "Small")
    private let reach = ServerReach()
    private lazy var joined = JoinedProvider(big, others: { [small] in [small] }, reach: reach,
                                             limits: .init(patience: .milliseconds(300), grace: .seconds(2), list: .milliseconds(300)))

    private func item(_ id: String, _ server: String, _ kind: MediaKind = .movie, tmdb: String? = nil, show: String? = nil, season: Int? = nil,
                      episode: Int? = nil, played: Bool = false, rating: String? = nil) -> MediaItem {
        MediaFixtures.item(id, on: server, kind, tmdb: tmdb, rating: rating, show: show, season: season, episode: episode, played: played)
    }

    private func stream(_ id: String) -> StreamInfo {
        StreamInfo(source: MediaFixtures.source(id), playSessionID: nil, trackInfoAvailable: true)
    }

    private func bothHaveTheShow() {
        KnownTitles.shared.learn([item("show", bigID, .show, tmdb: "9")])
        small.ownedItemsResult = [item("theirs", smallID, .show, tmdb: "9")]
        big.childrenByParent["show"] = [item("s1", bigID, .season, show: "show", season: 1)]
        small.childrenByParent["theirs"] = [item("t1", smallID, .season, show: "theirs", season: 1), item("t2", smallID, .season, show: "theirs", season: 2)]
        big.episodesByShow["show"] = [item("e1", bigID, .episode, show: "show", season: 1, episode: 1, played: true)]
        small.episodesByShow["theirs"] = [item("f1", smallID, .episode, show: "theirs", season: 1, episode: 1),
                                          item("f2", smallID, .episode, show: "theirs", season: 2, episode: 1)]
    }

    private func bothHaveTheFilm() {
        KnownTitles.shared.learn([item("film", bigID, tmdb: "7")])
        small.ownedItemsResult = [item("copy", smallID, tmdb: "7", played: true)]
    }

    // MARK: Shows

    func test_seasonsOfBothServers() async throws {
        bothHaveTheShow()
        let seasons = try await joined.children(of: MediaItemRef(providerID: bigID, itemID: "show"))
        XCTAssertEqual(seasons.map(\.ref.itemID), ["s1", "t2"])
        let episodes = try await joined.allEpisodes(of: MediaItemRef(providerID: bigID, itemID: "show"))
        XCTAssertEqual(episodes.map(\.ref.itemID), ["e1", "f2"])
    }

    func test_theShowsNextEpisodeCanBeOnTheOther() async throws {
        bothHaveTheShow()
        big.detailResult = MediaFixtures.detail(item("show", bigID, .show, tmdb: "9"))
        let detail = try await joined.fullDetail(for: MediaItemRef(providerID: bigID, itemID: "show"))
        XCTAssertEqual(detail.nextEpisode?.ref.itemID, "f2")
        XCTAssertEqual(detail.item.childProgress, ChildProgress(played: 1, total: 2))
        XCTAssertFalse(detail.item.userState.isPlayed)
    }

    func test_aServerWithoutTheShowChangesNothing() async throws {
        bothHaveTheShow()
        small.ownedItemsResult = [item("other", smallID, .show, tmdb: "10")]
        let seasons = try await joined.children(of: MediaItemRef(providerID: bigID, itemID: "show"))
        XCTAssertEqual(seasons.map(\.ref.itemID), ["s1"])
    }

    // MARK: A server that is off

    func test_theOtherBeingOffCostsOnlyItsPart() async throws {
        bothHaveTheShow()
        small.ownedItemsError = MediaProviderError.unreachable
        let seasons = try await joined.children(of: MediaItemRef(providerID: bigID, itemID: "show"))
        XCTAssertEqual(seasons.map(\.ref.itemID), ["s1"])
        XCTAssertTrue(reach.isResting(smallID))
    }

    func test_aFilmPlaysFromTheCopyWhenItsServerIsOff() async throws {
        bothHaveTheFilm()
        let film = MediaItemRef(providerID: bigID, itemID: "film")
        small.streamResult = stream("copy")
        big.streamError = MediaProviderError.unreachable
        let played = try await joined.resolveStream(for: film, sourceID: "big-file", maxBitrate: nil)
        XCTAssertEqual(played.source.id, "copy")
        XCTAssertTrue(small.playbackCalls.contains("stream(copy,nil)"), "a file id means nothing on the other server")
        // Progress and the watched mark follow the server that plays.
        try await joined.updateProgress(film, position: 42)
        try await joined.markPlayed(film)
        XCTAssertEqual(small.progressUpdates.map(\.0.itemID), ["copy"])
        XCTAssertEqual(small.markedPlayed.map(\.itemID), ["copy"])
        XCTAssertTrue(big.progressUpdates.isEmpty && big.markedPlayed.isEmpty)
        // Back on its own server, so are they.
        big.streamError = nil
        big.streamResult = stream("own")
        reach.answered(bigID)
        _ = try await joined.resolveStream(for: film, sourceID: nil, maxBitrate: nil)
        try await joined.markPlayed(film)
        XCTAssertEqual(big.markedPlayed.map(\.itemID), ["film"])
    }

    // MARK: With Plex

    private let plexID = "plex:\(UUID().uuidString)"
    private lazy var plex = StubMediaProvider(id: plexID, kind: .plex, displayName: "Plex")

    func test_plexTitlePlaysFromEmbyOnlyWhenPlexIsOff() async {
        let film = item("film", plexID, tmdb: "7")
        KnownTitles.shared.learn([film])
        small.ownedItemsResult = [item("copy", smallID, tmdb: "7")]
        small.detailResultFor = { ref in MediaFixtures.detail(MediaFixtures.item(ref.itemID, on: ref.providerID, tmdb: "7")) }
        plex.detailResult = MediaFixtures.detail(film)
        let joined = JoinedProvider(plex, others: { [small] in [small] }, reach: reach, limits: .init(patience: .milliseconds(300)))
        let own = await joined.playable(film)
        XCTAssertEqual(own.ref, film.ref)
        XCTAssertFalse(small.playbackCalls.contains("detail(copy)"))
        plex.detailResultFor = { _ in throw MediaProviderError.unreachable }
        let copy = await joined.playable(film)
        XCTAssertEqual(copy.ref, MediaItemRef(providerID: smallID, itemID: "copy"), "the server that plays keeps the progress")
        plex.detailResultFor = { _ in throw MediaProviderError.unauthorized }
        reach.answered(plexID)
        let refused = await joined.playable(film)
        XCTAssertEqual(refused.ref, film.ref, "only a server that does not answer gives way")
    }

    /// Plex finds a title by its ids only through plex.tv. Its own search does the rest, held to the ids.
    func test_plexCopyIsFoundThroughItsSearch_byIDNotByName() async throws {
        let film = MediaFixtures.item("film", on: bigID, tmdb: "7", title: "Hamlet")
        KnownTitles.shared.learn([film])
        big.streamError = MediaProviderError.unreachable
        plex.streamResult = stream("plex-file")
        let joined = JoinedProvider(big, others: { [plex] in [plex] }, reach: reach, limits: .init(patience: .milliseconds(300)))
        plex.searchItems = [MediaFixtures.item("twin", on: plexID, tmdb: "8", title: "Hamlet"), MediaFixtures.item("none", on: plexID, title: "Hamlet")]
        let none = try? await joined.resolveStream(for: film.ref, sourceID: nil, maxBitrate: nil)
        XCTAssertNil(none)
        plex.searchItems.append(MediaFixtures.item("right", on: plexID, tmdb: "7", title: "Hamlet"))
        let again = JoinedProvider(big, others: { [plex] in [plex] }, reach: ServerReach(), limits: .init(patience: .milliseconds(300)))
        _ = try await again.resolveStream(for: film.ref, sourceID: nil, maxBitrate: nil)
        XCTAssertTrue(plex.playbackCalls.contains("stream(right,nil)"))
    }

    func test_anErrorOfTheServerIsNotHidden() async {
        bothHaveTheFilm()
        small.streamResult = stream("copy")
        big.streamError = MediaProviderError.unauthorized
        do {
            _ = try await joined.resolveStream(for: MediaItemRef(providerID: bigID, itemID: "film"), sourceID: nil, maxBitrate: nil)
            XCTFail("played")
        } catch { XCTAssertFalse(small.playbackCalls.contains { $0.hasPrefix("stream") }) }
    }

    func test_aSlowServersListsAreLeftOut() async {
        big.searchGate = { try? await Task.sleep(for: .seconds(5)) }
        let start = Date.now
        do {
            _ = try await joined.search("x")
            XCTFail("waited")
        } catch {}
        XCTAssertLessThan(Date.now.timeIntervalSince(start), 3)
        XCTAssertTrue(reach.isResting(bigID))
    }

    // MARK: Watch state

    func test_watchedOnTheOtherShows_andUnwatchedReachesIt() async throws {
        bothHaveTheFilm()
        big.detailResult = MediaFixtures.detail(item("film", bigID, tmdb: "7"))
        let film = MediaItemRef(providerID: bigID, itemID: "film")
        let detail = try await joined.fullDetail(for: film)
        XCTAssertTrue(detail.item.userState.isPlayed)
        try await joined.markPlayed(film)
        XCTAssertTrue(small.markedPlayed.isEmpty, "nothing is copied between servers")
        try await joined.markUnplayed(film)
        XCTAssertEqual(small.markedUnplayed.map(\.itemID), ["copy"])
    }

    // MARK: Copies of a title page

    func test_copiesAreFoundByIDAndNeverByNameAlone() async {
        small.searchItems = [MediaFixtures.item("twin", on: smallID, tmdb: "8", title: "Hamlet")]
        small.detailResultFor = { ref in MediaFixtures.detail(MediaFixtures.item(ref.itemID, on: ref.providerID, tmdb: "7", title: "Hamlet")) }
        var detail = MediaFixtures.detail(MediaFixtures.item("film", on: bigID, tmdb: "7", title: "Hamlet"))
        detail.externalIDs = ["tmdb": "7"]
        let none = await TitleCopies.versions(of: detail, on: [small])
        XCTAssertTrue(none.copies.isEmpty)
        XCTAssertFalse(small.playbackCalls.contains("detail(twin)"))
        TitleCopies.Cache.shared.removeAll()
        small.ownedItemsResult = [MediaFixtures.item("copy", on: smallID, tmdb: "7", title: "Amleto")]
        let found = await TitleCopies.versions(of: detail, on: [small])
        XCTAssertEqual(found.copies.map(\.item.ref.itemID), ["copy"], "another language's name is no obstacle")
        XCTAssertEqual(found.copies.first?.server, "Small")
    }

    // MARK: A child

    private func refused() throws -> RefusedTitles {
        let name = "JoinedProviderTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return RefusedTitles(defaults: try XCTUnwrap(UserDefaults(suiteName: name)))
    }

    func test_whatOneServerRatesTooOldStaysOutOfBoth() async throws {
        let list = try refused()
        big.searchItems = [item("film", bigID, tmdb: "7", rating: "PG"), item("fine", bigID, tmdb: "8", rating: "PG")]
        small.ownedItemsResult = [item("copy", smallID, tmdb: "7", rating: "R")]
        let first = try await ChildSafeProvider(big, age: 10, others: { [small] in [small] }, refused: list).search("x")
        XCTAssertEqual(first.map(\.ref.itemID), ["fine"])
        // The server that said so is off now: its word stands.
        small.ownedItemsError = MediaProviderError.unreachable
        let later = try await ChildSafeProvider(big, age: 10, others: { [small] in [small] }, refused: list).search("x")
        XCTAssertEqual(later.map(\.ref.itemID), ["fine"])
        let older = try await ChildSafeProvider(big, age: 17, others: { [small] in [small] }, refused: list).search("x")
        XCTAssertEqual(older.count, 2)
    }

    func test_theCopyOfAChildsFilmIsHeldToTheirAge() async throws {
        let list = try refused()
        KnownTitles.shared.learn([item("film", bigID, tmdb: "7")])
        small.ownedItemsResult = [item("copy", smallID, tmdb: "7", rating: "R")]
        small.streamResult = stream("copy")
        small.detailResultFor = { ref in MediaFixtures.detail(MediaFixtures.item(ref.itemID, on: ref.providerID, tmdb: "7", rating: "R")) }
        big.detailResult = MediaFixtures.detail(item("film", bigID, tmdb: "7", rating: "PG"))
        big.streamError = MediaProviderError.unreachable
        let safeSmall = ChildSafeProvider(small, age: 10, refused: list)
        let child = JoinedProvider(ChildSafeProvider(big, age: 10, refused: list), others: { [safeSmall] }, reach: reach,
                                   limits: .init(patience: .milliseconds(300), grace: .milliseconds(300), list: .milliseconds(300)))
        do {
            _ = try await child.resolveStream(for: MediaItemRef(providerID: bigID, itemID: "film"), sourceID: nil, maxBitrate: nil)
            XCTFail("played")
        } catch { XCTAssertFalse(small.playbackCalls.contains { $0.hasPrefix("stream") }) }
    }
}
