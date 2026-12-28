// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class TopShelfSlidesTests: XCTestCase {
    private func title(_ id: String, on server: String = "emby:a", _ kind: MediaKind = .movie, tmdb: String? = nil,
                       show: String? = nil, played: Bool = false, offset: TimeInterval = 0, backdrop: Bool = true) -> MediaItem {
        var item = MediaFixtures.item(id, on: server, kind, tmdb: tmdb, show: show, season: 1, episode: 2, played: played, offset: offset)
        if backdrop {
            item.artwork = MediaArtwork(poster: nil, backdrop: URL(string: "https://example.com/\(id).jpg"), thumbnail: nil, logo: nil)
        }
        return item
    }

    private func titles(_ prefix: String, _ count: Int) -> [MediaItem] { (0..<count).map { title("\(prefix)\($0)") } }

    private func ids(_ picks: [TopShelfSlides.Pick]) -> [String] { picks.map(\.item.ref.itemID) }

    func testWatchingLeadsThenNewAndSuggestedInTurn() {
        let picks = TopShelfSlides.pick(continuing: titles("c", 6), new: titles("n", 6), suggested: titles("s", 6))
        XCTAssertEqual(ids(picks), ["c0", "c1", "c2", "n0", "s0", "n1", "s1", "n2"])
        XCTAssertEqual(picks.map(\.reason), [.continuing, .continuing, .continuing, .new, .suggested, .new, .suggested, .new])
    }

    func testShortListsLeaveTheirPlacesToTheOthers() {
        XCTAssertEqual(ids(TopShelfSlides.pick(continuing: titles("c", 5), new: titles("n", 1), suggested: [])),
                       ["c0", "c1", "c2", "n0", "c3", "c4"])
        XCTAssertEqual(ids(TopShelfSlides.pick(continuing: [], new: [], suggested: titles("s", 2))), ["s0", "s1"])
    }

    func testATitleOnTwoServersHasOneSlide() {
        let picks = TopShelfSlides.pick(continuing: [title("a", tmdb: "603")], new: [title("b", on: "plex:b", tmdb: "603"), title("n")], suggested: [title("n")])
        XCTAssertEqual(ids(picks), ["a", "n"])
    }

    func testAShowUnderWayIsNotSuggestedAgain() {
        let picks = TopShelfSlides.pick(continuing: [title("e2", .episode, show: "show")], new: [title("s1", .season, show: "show")],
                                        suggested: [title("show", .show), title("e9", .episode, show: "show")])
        XCTAssertEqual(ids(picks), ["e2"])
    }

    func testWatchedTitlesAndThoseWithoutAPictureAreNotOffered() {
        let picks = TopShelfSlides.pick(continuing: [title("c", backdrop: false)], new: [title("seen", played: true)],
                                        suggested: [title("bare", backdrop: false), title("s")])
        XCTAssertEqual(ids(picks), ["c", "s"])
    }

    func testMusicAndCollectionsStayOut() {
        let picks = TopShelfSlides.pick(continuing: [], new: [title("box", .collection)], suggested: [title("s")])
        XCTAssertEqual(ids(picks), ["s"])
    }

    func testASuggestedEpisodeStandsForItsShow() {
        let episode = title("e2", .episode, show: "show")
        XCTAssertEqual(TopShelfSlides.Pick(item: episode, reason: .suggested).subject.itemID, "show")
        XCTAssertEqual(TopShelfSlides.Pick(item: episode, reason: .continuing).subject.itemID, "e2")
        let slide = TopShelfSlides.slide(for: .init(item: episode, reason: .suggested), server: "emby:a")
        XCTAssertEqual(slide.type, "show")
        XCTAssertNil(slide.episodeNumber)
    }

    func testFactsComeFromThePage() {
        var detail = MediaItemDetail(
            item: MediaFixtures.item("m", on: "emby:a"), tagline: nil, genres: ["Drama", "Crime", "War"], studios: [],
            cast: ["A", "B", "C", "D"].map { MediaPerson(id: $0, name: $0, role: nil, imageURL: nil) }, directors: [], writers: [], chapters: [],
            mediaSources: [], trailerURL: nil, contentRating: "TV-MA", nextEpisode: nil, collections: [])
        detail.ratings = [MediaRating(7.6, source: .unknown)].compactMap { $0 }
        let facts = TopShelfSlides.facts(from: detail)
        XCTAssertEqual(facts.genres, ["Drama", "Crime"])
        XCTAssertEqual(facts.cast, ["A", "B", "C"])
        XCTAssertEqual(facts.ageRating, "TV-MA")
        XCTAssertEqual(facts.score?.hasPrefix("7.6"), true)
    }

    func testItemsSavedByAnOlderVersionStillOpen() throws {
        let old = """
        {"ratingKey":"1","title":"Dune","imageURL":"","wideImageURL":"","logoImageURL":"","progress":0.3,"type":"movie",
         "lastWatched":"2026-12-01T10:00:00Z","serverIdentifier":"emby:a"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let item = try decoder.decode(TopShelfItem.self, from: Data(old.utf8))
        XCTAssertNil(item.reason)
        XCTAssertNil(item.facts)
    }

    func testFullScreenUnlessPostersWereChosen() {
        let defaults = UserDefaults(suiteName: "group.com.bain.Rivulet")
        let saved = defaults?.object(forKey: "topShelfFullScreen")
        defer { defaults?.set(saved, forKey: "topShelfFullScreen") }
        defaults?.removeObject(forKey: "topShelfFullScreen")
        XCTAssertTrue(TopShelfCache.shared.fullScreen)
        defaults?.set(false, forKey: "topShelfFullScreen")
        XCTAssertFalse(TopShelfCache.shared.fullScreen)
    }
}
