// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class ShellTopBarModelTests: XCTestCase {
    private func items(_ tabs: SidebarTab...) -> [ShellTopBarItem] {
        ShellTopBarModel.items(from: [ShellSidebarSection(title: nil, items: tabs.map { ShellSidebarItem(tab: $0, title: "", icon: "") })])
    }

    func test_places_comeInTheirOwnOrder_eachOnce() {
        let bar = items(.account, .search, .home, .library(key: "1"), .library(key: "2"), .page(.channels), .page(.sport), .page(.tonight),
                        .discover, .liveTV(sourceId: nil), .settings)
        XCTAssertEqual(bar.map(\.kind), [.home, .liveTV, .sport, .discover, .mySpace, .tonight, .search])
        XCTAssertEqual(bar.map(\.tab), [.home, .liveTV(sourceId: nil), .page(.sport), .discover, .mySpace, .page(.tonight), .search])
    }

    /// Hidden from the sidebar, hidden from the bar.
    func test_aPlaceTheSidebarDoesNotHave_isLeftOut() {
        XCTAssertEqual(items(.search, .home, .library(key: "1")).map(\.kind), [.home, .mySpace, .search])
    }

    func test_oneSinglePlace_makesNoBar() {
        XCTAssertEqual(items(.account, .liveTV(sourceId: nil), .settings), [])
    }

    func test_theChannelsPage_neverStandsForLiveTV() {
        XCTAssertEqual(items(.home, .page(.channels), .search).map(\.kind), [.home, .search])
    }

    func test_theBar_showsOnThePagesItLeadsTo() {
        let bar = items(.search, .home, .library(key: "1"), .liveTV(sourceId: nil))
        XCTAssertTrue(ShellTopBarModel.shows(on: .home, items: bar))
        XCTAssertTrue(ShellTopBarModel.shows(on: .page(.channels), items: bar))
        XCTAssertTrue(ShellTopBarModel.shows(on: .providerLibrary(providerID: "a", libraryID: "b"), items: bar))
        XCTAssertFalse(ShellTopBarModel.shows(on: .search, items: bar))
        XCTAssertFalse(ShellTopBarModel.shows(on: .settings, items: bar))
        XCTAssertFalse(ShellTopBarModel.shows(on: .page(.sport), items: bar))
        XCTAssertFalse(ShellTopBarModel.shows(on: .home, items: []))
    }

    func test_back_goesUpOneLevel() {
        let bar = items(.home, .library(key: "1"), .page(.sport), .search, .settings)
        func parent(_ tab: SidebarTab, after last: SidebarTab = .home) -> SidebarTab? {
            ShellTopBarModel.parent(of: tab, lastMainTab: last, items: bar)
        }
        // From a main page to the bar, from a library to My Space, from a page without the bar to the one before it.
        XCTAssertNil(parent(.page(.sport)))
        XCTAssertNil(parent(.mySpace))
        XCTAssertEqual(parent(.library(key: "1")), .mySpace)
        XCTAssertEqual(parent(.settings, after: .page(.sport)), .page(.sport))
        XCTAssertEqual(parent(.search, after: .mySpace), .mySpace)
    }

    func test_theLibraryList_leavesOutWhatHasAPlaceOfItsOwn() {
        let rows = [.home, .library(key: "1"), .watchlist, .page(.collections), .playlists(providerID: "p"), .settings,
                    .liveTV(sourceId: "a"), .liveTV(sourceId: "b")].map { (tab: SidebarTab) in ShellSidebarItem(tab: tab, title: "", icon: "") }
        XCTAssertEqual(LibraryListViewController.items(from: [ShellSidebarSection(title: "Server", items: rows)]).map(\.tab),
                       [.library(key: "1"), .playlists(providerID: "p"), .liveTV(sourceId: "b")])
    }
}
