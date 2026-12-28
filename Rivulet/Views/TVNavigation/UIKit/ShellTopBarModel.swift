// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// One place in the bar on top of the main pages.
struct ShellTopBarItem: Hashable {
    enum Kind: Hashable {
        case home, liveTV, sport, discover
        /// The evening on one page.
        case tonight
        /// Every library, list and request page.
        case mySpace
        case search

        /// The place `tab` belongs to; nil for a page only the account menu leads to.
        init?(_ tab: SidebarTab) {
            switch tab {
            case .home: self = .home
            case .liveTV, .page(.channels): self = .liveTV
            case .page(.sport): self = .sport
            case .page(.tonight): self = .tonight
            case .discover: self = .discover
            case .mySpace, .library, .providerLibrary, .playlists, .watchlist, .favorites, .page(.collections), .page(.requests):
                self = .mySpace
            case .search: self = .search
            case .account, .settings, .nowPlaying, .watchTogether: return nil
            }
        }
    }

    let kind: Kind
    /// Where it goes.
    let tab: SidebarTab

    var title: String {
        switch kind {
        case .home: String(localized: "Home")
        case .liveTV: String(localized: "Live TV")
        case .sport: String(localized: "Sport")
        case .discover: String(localized: "Discover")
        case .mySpace: String(localized: "My Space")
        case .tonight: String(localized: "Tonight for You")
        case .search: String(localized: "Search")
        }
    }

    /// The places that are their symbol alone in the bar.
    var symbol: String? {
        switch kind {
        case .search: "magnifyingglass"
        case .tonight: "moon.stars.fill"
        case .home, .liveTV, .sport, .discover, .mySpace: nil
        }
    }
}

/// Builds the bar from the sidebar's rows, so what the viewer hides there is hidden here too.
enum ShellTopBarModel {
    /// Empty when there is nowhere else to go: the pages then keep the sidebar's pill.
    static func items(from sections: [ShellSidebarSection]) -> [ShellTopBarItem] {
        let tabs = sections.flatMap(\.items).map(\.tab)
        let items = [ShellTopBarItem.Kind.home, .liveTV, .sport, .discover, .mySpace, .tonight, .search].compactMap { kind -> ShellTopBarItem? in
            // The Channels page is part of Live TV, but Live TV itself is where its place leads.
            guard let tab = tabs.first(where: { ShellTopBarItem.Kind($0) == kind && $0 != .page(.channels) }) else { return nil }
            return ShellTopBarItem(kind: kind, tab: kind == .mySpace ? .mySpace : tab)
        }
        return items.count > 1 ? items : []
    }

    /// Whether `tab` shows the bar. Search has its own field in the bar's place.
    static func shows(on tab: SidebarTab, items: [ShellTopBarItem]) -> Bool {
        guard let kind = ShellTopBarItem.Kind(tab), kind != .search else { return false }
        return items.contains { $0.kind == kind }
    }

    /// What Back opens on `tab` once focus has left its content: My Space from one of its pages, the last main page
    /// from one without the bar; nil where Back goes to the bar.
    static func parent(of tab: SidebarTab, lastMainTab: SidebarTab, items: [ShellTopBarItem]) -> SidebarTab? {
        guard shows(on: tab, items: items) else { return tab == lastMainTab ? items.first?.tab : lastMainTab }
        return ShellTopBarItem.Kind(tab) == .mySpace && tab != .mySpace ? .mySpace : nil
    }
}
