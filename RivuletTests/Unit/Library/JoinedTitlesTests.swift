// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import XCTest
@testable import Rivulet

@MainActor
final class JoinedTitlesTests: XCTestCase {
    private let big = "emby:big", small = "emby:small"
    private var servers: [String] { [big, small] }

    private func item(_ id: String, _ server: String, _ kind: MediaKind = .movie, tmdb: String? = nil, played: Bool = false,
                      added: Date? = nil) -> MediaItem {
        MediaFixtures.item(id, on: server, kind, tmdb: tmdb, played: played, added: added)
    }

    // MARK: Once per title

    func test_aFilmOnBothShowsOnceAsThePreferredServersCopy() {
        let shown = JoinedTitles.oncePerTitle([item("s", small, tmdb: "1", played: true), item("b", big, tmdb: "1")], servers: servers)
        XCTAssertEqual(shown.map(\.ref.itemID), ["b"])
        XCTAssertTrue(shown[0].userState.isPlayed, "watched on either is watched")
    }

    func test_anyCommonIDJoins() {
        let a = MediaFixtures.item("a", on: big, ids: ["tmdb": "1", "imdb": "tt1"]), b = MediaFixtures.item("b", on: small, ids: ["imdb": "tt1"])
        XCTAssertEqual(JoinedTitles.oncePerTitle([a, b], servers: servers).map(\.ref.itemID), ["a"])
    }

    func test_aTitleAloneNeverJoins() {
        let a = MediaFixtures.item("a", on: big, tmdb: "1", title: "Hamlet"), b = MediaFixtures.item("b", on: small, tmdb: "2", title: "Hamlet")
        let c = MediaFixtures.item("c", on: small, title: "Hamlet")
        XCTAssertEqual(JoinedTitles.oncePerTitle([a, b, c], servers: servers).count, 3)
    }

    func test_aFilmAndAShowWithOneNumberStayApart() {
        XCTAssertEqual(JoinedTitles.oncePerTitle([item("a", big, tmdb: "1"), item("b", small, .show, tmdb: "1")], servers: servers).count, 2)
    }

    func test_twoCopiesOnOneServerAndOtherServersAreLeftAlone() {
        XCTAssertEqual(JoinedTitles.oncePerTitle([item("a", big, tmdb: "1"), item("b", big, tmdb: "1")], servers: servers).count, 2)
        XCTAssertEqual(JoinedTitles.oncePerTitle([item("a", big, tmdb: "1"), item("b", "iptv:x", tmdb: "1")], servers: servers).count, 2)
        XCTAssertEqual(JoinedTitles.oncePerTitle([item("a", big, tmdb: "1"), item("b", small, tmdb: "1")], servers: []).count, 2)
    }

    func test_plexAndEmbyShareAFilmByAnyID_andAnOldAgentsTitleStaysApart() {
        let mixed = ["plex:x", big, small]
        let plex = MediaFixtures.item("p", on: "plex:x", ids: ["plex": "plex://movie/1", "imdb": "tt1"])
        let emby = MediaFixtures.item("e", on: big, ids: ["tmdb": "1", "imdb": "tt1"])
        XCTAssertEqual(JoinedTitles.oncePerTitle([emby, plex], servers: mixed).map(\.ref.itemID), ["p"])
        XCTAssertEqual(JoinedTitles.oncePerTitle([plex, emby], servers: [big, "plex:x"]).map(\.ref.itemID), ["e"], "the preferred one's")
        let old = MediaFixtures.item("old", on: "plex:x", ids: ["plex": "com.plexapp.agents.none://1"])
        XCTAssertEqual(JoinedTitles.oncePerTitle([old, emby], servers: mixed).count, 2)
    }

    // MARK: Recently added

    /// Plex lists the season that was added, Emby the show.
    func test_aSeasonOnPlexIsItsShowOnEmby() {
        var season = MediaFixtures.item("ps", on: "plex:x", .season, show: "p-show", season: 2, added: Date(timeIntervalSince1970: 2))
        let show = item("e-show", big, .show, tmdb: "9", added: Date(timeIntervalSince1970: 1))
        func shown(_ season: MediaItem) -> [CachedHomeHub] {
            JoinedTitles.recentlyAdded([row("hub:tv.recentlyadded.2", [season]), row("\(big)|2.recentlyAdded", [show])],
                                       servers: ["plex:x", big], server: { $0.items[0].ref.providerID }, id: \.id, items: \.items) {
                CachedHomeHub(id: $1, title: $2, isContinueWatching: false, hubKey: nil, hubIdentifier: $1, totalSize: nil, items: $3)
            }
        }
        XCTAssertEqual(shown(season).first?.items.count, 2, "the show's ids are not known yet")
        season.externalIDs = [JoinedTitles.showPrefix + "tmdb": "9"]
        XCTAssertEqual(shown(season).count, 1)
        XCTAssertEqual(shown(season)[0].items.map(\.ref.itemID), ["ps"])
    }

    private func rows(_ rows: [CachedHomeHub]) -> [CachedHomeHub] {
        JoinedTitles.recentlyAdded(rows, servers: servers, server: \.providerID, id: \.id, items: \.items) {
            CachedHomeHub(id: $1, title: $2, isContinueWatching: false, hubKey: nil, hubIdentifier: $1, totalSize: nil, items: $3)
        }
    }

    private func row(_ id: String, _ items: [MediaItem]) -> CachedHomeHub {
        CachedHomeHub(id: id, title: id, isContinueWatching: false, hubKey: nil, hubIdentifier: id, totalSize: nil, items: items)
    }

    func test_recentlyAddedIsOneRowNewestFirst() {
        func day(_ day: Double) -> Date { Date(timeIntervalSince1970: day * 86_400) }
        let shown = rows([
            row("\(big)|1.recentlyAdded", [item("b3", big, tmdb: "3", added: day(3)), item("b1", big, tmdb: "1", added: day(1))]),
            row("other:x|9.recentlyAdded", [item("p", "other:x")]),
            row("\(small)|7.recentlyAdded", [item("s2", small, tmdb: "2", added: day(2)), item("s1", small, tmdb: "1", added: day(4))]),
        ])
        XCTAssertEqual(shown.count, 2)
        XCTAssertEqual(shown[0].items.map(\.ref.itemID), ["b1", "b3", "s2"], "the shared film came last, on the small one")
        XCTAssertEqual(shown[0].providerID, JoinedTitles.providerID)
        XCTAssertEqual(shown[1].id, "other:x|9.recentlyAdded", "a server that is not one of them keeps its row")
    }

    func test_aTitleInTwoLibrariesOfItsServerIsThereOnce() {
        let shown = rows([row("\(big)|1.recentlyAdded", [item("a", big, tmdb: "1")]),
                          row("\(small)|7.recentlyAdded", [item("s", small, tmdb: "2"), item("n", small)]),
                          row("\(small)|8.recentlyAdded", [item("s", small, tmdb: "2"), item("n", small)])])
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(shown[0].items.map(\.ref.itemID).sorted(), ["a", "n", "s"])
    }

    func test_aKindOneServerHasKeepsItsRows() {
        let own = [row("\(big)|1.recentlyAdded", [item("a", big)]), row("\(big)|2.recentlyAdded", [item("b", big)]),
                   row("\(small)|3.recentlyAdded", [item("c", small, .show)])]
        XCTAssertEqual(rows(own).map(\.id), own.map(\.id))
    }

    // MARK: Seasons and episodes

    func test_splitSeasonsAreOneList() {
        func season(_ number: Int, _ server: String, played: Bool = false) -> MediaItem {
            MediaFixtures.item("\(server)-\(number)", on: server, .season, show: "show", season: number, played: played)
        }
        let joined = JoinedTitles.byNumber([season(0, big), season(1, big), season(3, big)], [season(1, small, played: true), season(2, small)])
        XCTAssertEqual(joined.map(\.seasonNumber), [1, 2, 3, 0])
        XCTAssertEqual(joined.map(\.ref.providerID), [big, small, big, big])
        XCTAssertTrue(joined[0].userState.isPlayed)
    }

    func test_whatComesNextIsReadOverAllServers() {
        func episode(_ number: Int, _ server: String, played: Bool = false, offset: TimeInterval = 0) -> MediaItem {
            MediaFixtures.item("e\(number)", on: server, .episode, show: "show", season: 1, episode: number, played: played, offset: offset,
                               seen: played || offset > 0 ? Date(timeIntervalSince1970: Double(number)) : nil)
        }
        XCTAssertEqual(JoinedTitles.next(in: [episode(1, big), episode(2, small)])?.ref.itemID, "e1")
        XCTAssertEqual(JoinedTitles.next(in: [episode(1, big, played: true), episode(2, small)])?.ref, MediaItemRef(providerID: small, itemID: "e2"))
        XCTAssertEqual(JoinedTitles.next(in: [episode(1, big, played: true), episode(2, small, offset: 60), episode(3, big)])?.ref.itemID, "e2")
        XCTAssertNil(JoinedTitles.next(in: [episode(1, big, played: true)]))
    }

    func test_theLatestResumePointWins() {
        let old = MediaUserState(isPlayed: false, viewOffset: 900, isFavorite: true, lastViewedAt: Date(timeIntervalSince1970: 1))
        let new = MediaUserState(isPlayed: false, viewOffset: 60, isFavorite: false, lastViewedAt: Date(timeIntervalSince1970: 2))
        let joined = JoinedTitles.state(old, new)
        XCTAssertEqual(joined.viewOffset, 60)
        XCTAssertTrue(joined.isFavorite)
    }

    // MARK: Lists

    func test_searchIsOneGroupForTheJoinedServers() {
        let hits = SearchHits(titles: [item("b", big, tmdb: "1"), item("s", small, tmdb: "1"), item("s2", small, tmdb: "2"), item("p", "plex:x")])
        let groups = SearchResults.groups(hits, scope: .all, providerOrder: ["plex:x", big, small], joined: servers)
        XCTAssertEqual(groups.map(\.providerID), ["plex:x", JoinedTitles.providerID])
        XCTAssertEqual(groups[1].items.map(\.ref.itemID), ["b", "s2"])
    }

    func test_searchJoinsPlexWithTheOthers() {
        let hits = SearchHits(titles: [item("p", "plex:x", tmdb: "1"), item("p2", "plex:x"), item("b", big, tmdb: "1"), item("s2", small, tmdb: "2")])
        let mixed = ["plex:x", big, small]
        let groups = SearchResults.groups(hits, scope: .all, providerOrder: mixed, joined: mixed)
        XCTAssertEqual(groups.count, 1, "one group, so it names no server")
        XCTAssertEqual(Set(groups[0].items.map(\.ref.itemID)), ["p", "p2", "s2"])
    }

    // MARK: Apple TV's Home

    func test_plexsRowJoinsOneAlreadyJoined() {
        let plex = row("hub:movie.recentlyadded.1", [item("p", "plex:x", tmdb: "1")])
        let embys = row("\(JoinedTitles.providerID)|movies.recentlyAdded", [item("b", big, tmdb: "1"), item("s", small, tmdb: "2")])
        let genre = row("hub:movie.genre.1", [item("g", "plex:x", tmdb: "3")])
        let rail = PlexHomeViewController.joiningRecentlyAdded([(genre, .plex), (plex, .plex), (embys, .emby)], servers: ["plex:x", big, small])
        XCTAssertEqual(rail.map(\.row.id), ["hub:movie.genre.1", "\(JoinedTitles.providerID)|movies.recentlyAdded"])
        XCTAssertEqual(rail[1].row.items.map(\.ref.itemID), ["p", "s"])
        let apart = PlexHomeViewController.joiningRecentlyAdded([(plex, .plex), (embys, .emby)], servers: [])
        XCTAssertEqual(apart.count, 2)
    }

    // MARK: What Plex leaves out

    func test_plexsMissingIDsAreAskedForTogetherAndOnce() async {
        let ids = PlexSharedIDs()
        let film = MediaFixtures.item("1", on: "plex:x", ids: ["plex": "plex://movie/1"])
        let episode = MediaFixtures.item("2", on: "plex:x", .episode, show: "9", season: 1, episode: 1)
        var asked: [[String]] = []
        let fetch: PlexSharedIDs.Fetch = { keys in
            await MainActor.run { asked.append(keys) }
            return keys.filter { $0 != "2" }.map { key in
                var meta = PlexMetadata(ratingKey: key)
                meta.Guid = [PlexGuid(id: "tmdb://\(key)00")]
                return meta
            }
        }
        let learned = await ids.learn([film, episode], fetch: fetch)
        XCTAssertTrue(learned)
        XCTAssertEqual(asked, [["1", "2", "9"]])
        let filled = ids.filled([film, episode])
        XCTAssertEqual(filled[0].externalIDs, ["plex": "plex://movie/1", "tmdb": "100"])
        XCTAssertEqual(JoinedTitles.showKeys(of: filled[1]), ["show|tmdb|900"])
        let again = await ids.learn([film, episode], fetch: fetch)
        XCTAssertFalse(again)
        XCTAssertEqual(asked.count, 1, "a title without any id is not asked for again")
    }

    func test_alphabeticalListsShowASharedFilmOnce() {
        let page = MergedTitles.page([
            .init(confirmed: [item("a", small, tmdb: "1"), item("c", small, tmdb: "3")], isFinished: true),
            .init(confirmed: [item("a", big, tmdb: "1"), item("b", big, tmdb: "2")], isFinished: true),
        ], sort: .titleAsc, limit: 10, joined: servers)
        XCTAssertEqual(page.titles.map(\.ref.itemID), ["a", "b", "c"])
        XCTAssertEqual(page.titles[0].ref.providerID, big)
    }

    func test_favoritesOnBothShowOnce() {
        let shown = FavoritesPage.arrived([item("s", small, tmdb: "1")], [item("b", big, tmdb: "1"), item("b2", big, tmdb: "2")], joined: servers)
        XCTAssertEqual(shown.map(\.ref.itemID), ["b", "b2"])
    }
}
