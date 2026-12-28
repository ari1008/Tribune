// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class SmartShowTests: XCTestCase {
    private let big = SmartShow.Copy(providerID: "emby:big", accountID: "lea", itemID: "500")
    private let small = SmartShow.Copy(providerID: "emby:small", accountID: "lea2", itemID: "9")

    private func episode(_ season: Int?, _ number: Int?, watched: Bool = false) -> MediaItem {
        MediaItem(
            ref: MediaItemRef(providerID: "emby:big", itemID: "\(season ?? -1)x\(number ?? -1)"), kind: .episode, title: "",
            sortTitle: nil, overview: nil, year: nil, runtime: nil, parentRef: nil,
            grandparentRef: MediaItemRef(providerID: "emby:big", itemID: "500"),
            episodeNumber: number, seasonNumber: season, childProgress: nil,
            userState: MediaUserState(isPlayed: watched, viewOffset: 0, isFavorite: false, lastViewedAt: nil),
            artwork: MediaArtwork(poster: nil, backdrop: nil, thumbnail: nil, logo: nil),
            parentArtwork: nil, grandparentArtwork: nil)
    }

    private func show(watched: [(Int, Int)] = []) -> SmartShow {
        var show = SmartShow(title: "Show", profileID: nil, copies: [big])
        for (season, number) in watched { show.watched(.init(season: season, episode: number), on: big) }
        return show
    }

    private func next(_ show: SmartShow, _ episodes: [MediaItem], onDevice: [(Int, Int)] = []) -> [String] {
        show.next(in: episodes, onDevice: Set(onDevice.map { .init(season: $0.0, episode: $0.1) })).map(\.ref.itemID)
    }

    // MARK: - What comes next

    func test_next_isTheFirstOneNotOnTheDeviceAndCrossesSeasons() {
        let episodes = [episode(2, 1), episode(1, 1), episode(1, 2), episode(1, 3)]
        XCTAssertEqual(next(show(watched: [(1, 1)]), episodes), ["1x2"])
        XCTAssertEqual(next(show(watched: [(1, 1)]), episodes, onDevice: [(1, 2), (1, 3)]), ["2x1"])
    }

    func test_next_bringsOneForEachWatchedOffline() {
        let episodes = (1...6).map { episode(1, $0) }
        // The server doesn't know yet that 1 to 3 were seen.
        XCTAssertEqual(next(show(watched: [(1, 1), (1, 3), (1, 2)]), episodes), ["1x4", "1x5", "1x6"])
    }

    func test_next_leavesOutWhatWasSeenElsewhereSpecialsAndUnnumbered() {
        let episodes = [episode(0, 5), episode(1, 1), episode(1, 2, watched: true), episode(nil, 9), episode(1, nil), episode(1, 3)]
        XCTAssertEqual(next(show(watched: [(1, 1)]), episodes), ["1x3"])
    }

    func test_next_isNothingBeforeAnythingIsWatched() {
        XCTAssertEqual(next(show(), [episode(1, 1)]), [])
    }

    func test_lastEpisode_keepsWaitingForTheOneNotOutYet() {
        var show = show(watched: [(1, 1), (1, 2)])
        show.replaced(show.next(in: [episode(1, 1), episode(1, 2), episode(1, 3)], onDevice: []).count)
        XCTAssertEqual(show.watched, [.init(season: 1, episode: 2)])
        XCTAssertEqual(next(show, [episode(1, 2), episode(1, 3)], onDevice: [(1, 3)]), [])
        XCTAssertEqual(next(show, [episode(1, 2), episode(1, 3), episode(1, 4)], onDevice: [(1, 3)]), ["1x4"])
    }

    func test_watched_countsAnEpisodeOnceAndNoSpecial() {
        XCTAssertEqual(show(watched: [(1, 1), (1, 1), (0, 3)]).watched, [.init(season: 1, episode: 1)])
    }

    // MARK: - Which downloads it is about

    func test_holds_onlyItsProfileAccountAndShow() {
        let show = show()
        XCTAssertTrue(show.holds(big, profileID: nil))
        XCTAssertFalse(show.holds(big, profileID: "2"))
        XCTAssertFalse(show.holds(.init(providerID: "emby:big", accountID: "tom", itemID: "500"), profileID: nil))
        XCTAssertFalse(show.holds(.init(providerID: "emby:big", accountID: "lea", itemID: "501"), profileID: nil))
        XCTAssertFalse(show.holds(small, profileID: nil))
    }

    func test_joinedLibrary_followsBothCopiesAndAsksTheLastWatchedFirst() {
        var show = show()
        show.add(small)
        show.add(small)
        XCTAssertEqual(show.copies, [big, small])
        show.watched(.init(season: 1, episode: 1), on: small)
        XCTAssertEqual(show.copies, [small, big])
    }

    func test_iptvShow_staysHiddenUntilItsPlaceIsKnown() {
        let iptv = SmartShow(title: "Show", profileID: nil, copies: [.init(providerID: "iptv:1", accountID: nil, itemID: "show:1")])
        var shield = AdultShield()
        XCTAssertFalse(iptv.isHidden(by: shield))
        shield.isUp = true
        XCTAssertTrue(iptv.isHidden(by: shield))
        XCTAssertFalse(show().isHidden(by: shield))
    }

    // MARK: - Records

    private func record(_ item: MediaItem, wifiOnly: Bool? = nil) -> DownloadRecord {
        DownloadRecord(providerID: "emby:big", accountID: "lea", itemID: item.ref.itemID, quality: "original", state: .completed,
                       item: item, metadata: PlexMetadata(ratingKey: item.ref.itemID), wifiOnly: wifiOnly)
    }

    func test_record_belongsToItsShowAndAMovieToNone() {
        XCTAssertEqual(record(episode(1, 1)).showCopy, big)
        XCTAssertNil(record(DownloadFixtures.item("1", kind: .movie, providerID: "emby:big")).showCopy)
    }

    func test_cellular_neverForWhatTheAppFetchedItself() {
        XCTAssertTrue(record(episode(1, 1)).mayUseCellular(true))
        XCTAssertFalse(record(episode(1, 1)).mayUseCellular(false))
        XCTAssertFalse(record(episode(1, 1), wifiOnly: true).mayUseCellular(true))
    }

    func test_record_keepsWifiOnlyAndReadsOldFilesWithoutIt() throws {
        let kept = try JSONDecoder().decode(DownloadRecord.self, from: JSONEncoder().encode(record(episode(1, 1), wifiOnly: true)))
        XCTAssertEqual(kept.wifiOnly, true)
        let old = try JSONEncoder().encode(record(episode(1, 1)))
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("wifiOnly"))
        XCTAssertNil(try JSONDecoder().decode(DownloadRecord.self, from: old).wifiOnly)
    }

    func test_smartShow_survivesARelaunch() throws {
        let show = show(watched: [(1, 2)])
        XCTAssertEqual(try JSONDecoder().decode(SmartShow.self, from: JSONEncoder().encode(show)), show)
    }
}
