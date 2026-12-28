// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// The collections only shows make, and the choice between films and shows.
@MainActor
final class ShowCollectionsTests: XCTestCase {
    private typealias Fixtures = CatalogFixtures
    private let ten = ChildProgress(played: 0, total: 10)

    private func titles(_ group: ShowGroup, _ entries: [CatalogEntry], facts: [String: ShowFacts] = [:]) -> [String]? {
        SmartCollections(entries, facts: facts).collection(.shows(group))?.items.map(\.title)
    }

    func test_unknownFacts_makeNoCollection() {
        XCTAssertEqual(SmartCollections([Fixtures.entry("Show", kind: .show, episodes: ten), Fixtures.entry("Film")]).shows.count, 0)
    }

    func test_status_isTheServers_untilTMDBAnswers() {
        let entries = [
            Fixtures.entry("Over", kind: .show, show: ShowFacts(isEnded: true)),
            Fixtures.entry("On", kind: .show, show: ShowFacts(isEnded: false)),
            Fixtures.entry("Ended since", kind: .show, tmdb: "1", show: ShowFacts(isEnded: false))
        ]
        let facts = ["tv/1": ShowFacts(isEnded: true, isMiniseries: true)]
        XCTAssertEqual(titles(.ended, entries, facts: facts), ["Ended since", "Over"])
        XCTAssertEqual(titles(.airing, entries, facts: facts), ["On"])
        XCTAssertEqual(titles(.miniseries, entries, facts: facts), ["Ended since"])
        XCTAssertNil(titles(.miniseries, entries))
    }

    func test_statusWords() {
        XCTAssertEqual(["Ended", "Canceled", "Continuing", "Returning Series", "Unreleased", nil].map(ShowFacts.isEnded),
                       [true, true, false, false, nil, nil])
        XCTAssertEqual(ShowFacts.isMiniseries(genres: ["Drama", "Mini-Series"]), true)
        XCTAssertNil(ShowFacts.isMiniseries(genres: ["Drama"]))
    }

    func test_toStart_needsEpisodes_noneWatched_onAnyServer() {
        let entries = [
            Fixtures.entry("New", kind: .show, episodes: ten, isStarted: false),
            Fixtures.entry("Begun", kind: .show, episodes: ten, isStarted: true),
            Fixtures.entry("Unknown", kind: .show, episodes: ten),
            Fixtures.entry("Empty", kind: .show, isStarted: false),
            Fixtures.entry("Begun elsewhere", kind: .show, tmdb: "5", episodes: ten, isStarted: false),
            Fixtures.entry("Begun elsewhere", kind: .show, providerID: "plex:srv", tmdb: "5", episodes: ten, isStarted: true)
        ]
        XCTAssertEqual(titles(.toStart, entries), ["New"])
    }

    func test_titleInTwoLibraries_countsOnce() {
        let copies = ["1", "2"].map { Fixtures.entry("Over", kind: .show, libraryID: $0, show: ShowFacts(isEnded: true)) }
        XCTAssertEqual(titles(.ended, copies), ["Over"])
    }

    func test_choices_needBothKinds() {
        func library(_ kind: MediaLibrary.LibraryKind) -> MediaLibrary { MediaLibrary(id: "\(kind)", providerID: "p", title: "", kind: kind) }
        XCTAssertEqual(CollectionScope.choices(in: [library(.movies)]), [.all])
        XCTAssertEqual(CollectionScope.choices(in: [library(.movies), library(.shows)]), [.all, .movies, .shows])
        XCTAssertEqual(CollectionScope.choices(in: [library(.mixed)]), [.all, .movies, .shows])
    }
}
