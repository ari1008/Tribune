// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// The full screen slides: which titles, in what order, and what each one says.
@MainActor
enum TopShelfSlides {
    static let limit = 8
    /// What is under way leads, without taking every place.
    static let continuingFirst = 3

    struct Pick: Equatable {
        let item: MediaItem
        let reason: TopShelfItem.Reason

        /// The title the slide is about: a season stands for its show, and so does an episode that is only a suggestion.
        var subject: MediaItemRef {
            switch item.kind {
            case .season: item.parentRef ?? item.ref
            case .episode where reason == .suggested: item.grandparentRef ?? item.ref
            default: item.ref
            }
        }
    }

    // MARK: - Which titles

    /// What is under way, then new titles and suggestions in turn. A film or a show has one slide at most.
    static func pick(continuing: [MediaItem], new: [MediaItem], suggested: [MediaItem]) -> [Pick] {
        func picks(_ items: [MediaItem], _ reason: TopShelfItem.Reason) -> [Pick] {
            items.filter { isShown($0, as: reason) }.map { Pick(item: $0, reason: reason) }
        }
        let underWay = picks(continuing, .continuing)
        let others = HomeHero.roundRobin([picks(new, .new), picks(suggested, .suggested)])
        var seen = Set<String>()
        var chosen: [Pick] = []
        for pick in underWay.prefix(continuingFirst) + others + underWay.dropFirst(continuingFirst) where chosen.count < limit {
            let keys = keys(of: pick.item)
            guard seen.isDisjoint(with: keys) else { continue }
            seen.formUnion(keys)
            chosen.append(pick)
        }
        return chosen
    }

    private static func isShown(_ item: MediaItem, as reason: TopShelfItem.Reason) -> Bool {
        guard [.movie, .show, .season, .episode].contains(item.kind), item.isMusic != true else { return false }
        return reason == .continuing || !item.isFullyWatched && backdrop(of: item) != nil
    }

    /// The film or the show: its reference here, and the ids it shares with its copies on other servers.
    private static func keys(of item: MediaItem) -> [String] {
        let show = item.kind == .episode ? item.grandparentRef : item.kind == .season ? item.parentRef : nil
        let ref = show ?? item.ref
        return JoinedTitles.showKeys(of: item) + ["\(ref.providerID)|\(ref.itemID)"]
    }

    /// The show's picture for an episode: its own still is a small frame of the video.
    static func backdrop(of item: MediaItem) -> URL? {
        switch item.kind {
        case .episode: item.grandparentArtwork?.backdrop ?? item.artwork.backdrop
        case .season: item.parentArtwork?.backdrop ?? item.artwork.backdrop
        default: item.artwork.backdrop
        }
    }

    // MARK: - What they say

    /// Slides ready for their artwork. A server that does not answer leaves what its list said.
    static func items(for picks: [Pick], plexServerURL: String?) async -> [TopShelfItem] {
        let known = Dictionary(TopShelfCache.shared.readSlides().map { ("\($0.serverIdentifier)|\($0.ratingKey)", $0) }, uniquingKeysWith: { a, _ in a })
        let slides = await BoundedFanOut.map(Array(picks.enumerated())) { index, pick in
            (index, await item(for: pick, plexServerURL: plexServerURL, known: known))
        }
        return slides.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// What is written about a title rarely changes.
    private static let factsLifetime: TimeInterval = 24 * 3600

    private static func item(for pick: Pick, plexServerURL: String?, known: [String: TopShelfItem]) async -> TopShelfItem {
        let item = pick.item, subject = pick.subject
        // A link to the selected Plex server names its address: its provider id can change between launches.
        let server = subject.isPlex ? plexServerURL ?? subject.providerID : subject.providerID
        var slide = slide(for: pick, server: server)
        if let last = known["\(server)|\(subject.itemID)"], let facts = last.facts, Date().timeIntervalSince(facts.readAt) < factsLifetime {
            slide.facts = facts
            slide.logoImageURL = last.logoImageURL
            return slide
        }
        guard let provider = MediaProviderRegistry.shared.provider(for: subject.providerID) else { return slide }
        async let logo = WatchTogetherSession.within(.seconds(10)) { await provider.logoURL(for: item) }
        let detail = await WatchTogetherSession.within(.seconds(10)) { try? await provider.fullDetail(for: subject) }
        if let logo = await logo { slide.logoImageURL = logo.absoluteString }
        guard let detail else { return slide }
        var facts = facts(from: detail)
        // An episode's genres, actors and score are its show's.
        if subject == item.ref, let show = item.grandparentRef,
           let shown = await WatchTogetherSession.within(.seconds(10), { try? await provider.fullDetail(for: show) }) {
            let shared = Self.facts(from: shown)
            (facts.genres, facts.cast) = (shared.genres, shared.cast)
            facts.score = shared.score ?? facts.score
            facts.ageRating = facts.ageRating ?? shared.ageRating
        }
        slide.facts = facts
        return slide
    }

    /// The slide as the list alone tells it.
    static func slide(for pick: Pick, server: String) -> TopShelfItem {
        let item = pick.item
        let isEpisode = item.kind == .episode && pick.subject == item.ref
        let show = item.kind == .season ? item.parentArtwork : item.grandparentArtwork
        var facts = TopShelfItem.Facts()
        if pick.subject == item.ref {
            facts.summary = item.overview
            facts.genres = item.genres ?? []
            facts.duration = item.runtime
            facts.released = date(item)
            facts.ageRating = item.contentRating
        }
        return TopShelfItem(
            ratingKey: pick.subject.itemID,
            title: isEpisode ? item.title : item.seriesTitle ?? item.title,
            subtitle: isEpisode ? item.seriesTitle : nil,
            seasonNumber: isEpisode ? item.seasonNumber : nil,
            episodeNumber: isEpisode ? item.episodeNumber : nil,
            imageURL: (show?.poster ?? item.artwork.poster)?.absoluteString ?? "",
            wideImageURL: (backdrop(of: item) ?? item.artwork.thumbnail)?.absoluteString ?? "",
            logoImageURL: (show?.logo ?? item.artwork.logo)?.absoluteString ?? "",
            compositeFileName: nil,
            progress: pick.reason == .continuing ? item.watchProgress ?? 0 : 0,
            type: isEpisode ? "episode" : item.kind == .movie ? "movie" : "show",
            lastWatched: item.userState.lastViewedAt ?? .distantPast,
            serverIdentifier: server,
            reason: pick.reason,
            facts: facts)
    }

    static func facts(from detail: MediaItemDetail, now: Date = Date()) -> TopShelfItem.Facts {
        TopShelfItem.Facts(
            summary: detail.item.overview,
            genres: Array(detail.genres.prefix(2)),
            duration: detail.item.runtime,
            released: date(detail.item),
            ageRating: detail.contentRating ?? detail.item.contentRating,
            score: MediaRating.detailRating(in: detail.ratings).map { $0.badgeText + ($0.scale ?? "") },
            cast: Array(detail.cast.prefix(3).map(\.name)),
            badges: detail.mediaSources.first?.detailBadges ?? [],
            readAt: now)
    }

    /// The day it came out, or its year when the server only knows that.
    private static func date(_ item: MediaItem) -> Date? {
        let day = item.releaseDate.flatMap { try? Date(String($0.prefix(10)), strategy: .iso8601.year().month().day()) }
        // Midyear, so no time zone moves it to another year.
        return day ?? item.year.flatMap { Calendar(identifier: .gregorian).date(from: DateComponents(year: $0, month: 7, day: 1)) }
    }
}
