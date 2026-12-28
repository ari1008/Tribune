// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Testing
import UIKit
@testable import Rivulet

/// A series' whole page, opened on an episode far in its rail, with a server that answers fast, slowly, and in either order.
@MainActor
@Suite(.serialized)
struct SeriesPageRailTests {
    private let providerID = UUID().uuidString

    private struct Try: CustomStringConvertible {
        var target = "", episodesAfter = 0, detailAfter = 0, downAfter = 0, losesFrames = false
        var focused = "", places: [CGFloat] = []
        var description: String {
            "\(target) episodes \(episodesAfter) detail \(detailAfter) down \(downAfter) lost \(losesFrames) -> \(focused) at \(places)"
        }
    }

    @Test func opensOnTheEpisodeToResumeWheneverTheServerAnswers() async throws {
        for target in ["s5e7", "s6e11", "s1e2"] {
            for (episodes, detail) in [(0, 0), (0, 400), (400, 0), (60, 30)] {
                for (down, losesFrames) in [(0, false), (450, false), (120, true)] {
                    let seen = try await open(target, episodes: episodes, detail: detail, down: down, losesFrames: losesFrames)
                    #expect(seen.focused == target, "\(seen)")
                    // On the margin, except near the end of the rail, which stops there.
                    let place: CGFloat = target == "s6e11" ? 1185 : 285
                    #expect(seen.places.allSatisfy { abs($0 - place) < 2 }, "\(seen)")
                }
            }
        }
    }

    private func open(_ target: String, episodes: Int, detail: Int, down: Int, losesFrames: Bool) async throws -> Try {
        var seen = Try(target: target, episodesAfter: episodes, detailAfter: detail, downAfter: down, losesFrames: losesFrames)
        let provider = makeProvider(onDeck: target)
        provider.episodesGate = { try? await Task.sleep(for: .milliseconds(episodes)) }
        provider.detailGate = { try? await Task.sleep(for: .milliseconds(detail)) }
        MediaProviderRegistry.shared.register(provider)
        defer { MediaProviderRegistry.shared.unregister(providerID: provider.id) }
        let page = PreviewCarouselViewController(items: [item("show", .show)], selectedIndex: 0, sourceFrame: .zero, sourceTarget: nil,
                                                 standaloneDetail: true, onDismiss: { _ in })
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert
        window.rootViewController = page
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKey() }
        let details = try #require(page.view.subviews.compactMap { $0 as? ExpandedDetailContainerView }.first)
        let rows = details.belowFoldCollection
        let grid = try #require(rows.subviews.compactMap { $0 as? FocusScrollControlledCollectionView }.first)
        try await Task.sleep(for: .milliseconds(down))
        // Down does nothing before there are rows: the viewer presses again.
        try await waitUntil { page.enterBelowFold(); return grid.isScrollEnabled == false || grid.focusedEpisodeIndexPath != nil }
        // A busy Apple TV: the whole slide in one frame.
        if losesFrames { rows.advanceSlide(at: CACurrentMediaTime() + 0.05); rows.advanceSlide(at: CACurrentMediaTime() + 5) }
        try await waitUntil { grid.focusedEpisodeIndexPath != nil }
        for _ in 0..<12 {
            if let path = grid.focusedEpisodeIndexPath, let cell = grid.cellForItem(at: path) {
                seen.places.append(cell.convert(cell.bounds, to: window).midX.rounded())
            }
            try await Task.sleep(for: .milliseconds(70))
        }
        let path = try #require(grid.focusedEpisodeIndexPath)
        let source = try #require(grid.dataSource as? UICollectionViewDiffableDataSource<BelowFoldSectionKind, BelowFoldItem>)
        if case .episode(let id)? = source.itemIdentifier(for: path) { seen.focused = id }
        return seen
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition() {
            try #require(ContinuousClock.now < deadline, "timed out")
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func makeProvider(onDeck: String) -> StubMediaProvider {
        let provider = StubMediaProvider(id: providerID)
        provider.childrenByParent["show"] = (1...6).map { (number: Int) in item("s\(number)", .season, parent: "show", season: number) }
        for season in 1...6 {
            provider.childrenByParent["s\(season)"] = (1...12).map { (number: Int) in
                item("s\(season)e\(number)", .episode, parent: "s\(season)", season: season, episode: number)
            }
        }
        let all = (1...6).flatMap { provider.childrenByParent["s\($0)"] ?? [] }
        provider.episodesByShow["show"] = all
        provider.detailResult = MediaItemDetail(
            item: item("show", .show), tagline: nil, genres: [], studios: [], cast: [], directors: [],
            writers: [], chapters: [], mediaSources: [], trailerURL: nil, contentRating: nil,
            nextEpisode: all.first { $0.ref.itemID == onDeck }, collections: [])
        return provider
    }

    private func item(_ id: String, _ kind: MediaKind, parent: String? = nil, season: Int? = nil, episode: Int? = nil) -> MediaItem {
        MediaItem(
            ref: MediaItemRef(providerID: providerID, itemID: id), kind: kind, title: id,
            sortTitle: nil, overview: nil, year: nil, runtime: nil,
            parentRef: parent.map { MediaItemRef(providerID: providerID, itemID: $0) },
            grandparentRef: kind == .episode ? MediaItemRef(providerID: providerID, itemID: "show") : nil,
            episodeNumber: episode, seasonNumber: season, childProgress: nil,
            userState: MediaUserState(isPlayed: false, viewOffset: 0, isFavorite: false, lastViewedAt: nil),
            artwork: MediaArtwork(poster: nil, backdrop: nil, thumbnail: nil, logo: nil),
            parentArtwork: nil, grandparentArtwork: nil)
    }
}
