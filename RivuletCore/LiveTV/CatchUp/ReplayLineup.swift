// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The channels that keep their programmes: the viewer's own first, then by country, each station once.
nonisolated enum ReplayLineup {
    @concurrent static func sections(of channels: [UnifiedChannel], favoriteIds: [String], unfavoritedIds: Set<String>) async -> [ChannelSection] {
        sections(channels, favorites: LiveTVDataStore.favorites(in: channels, order: favoriteIds, unfavorited: unfavoritedIds))
    }

    static func sections(_ channels: [UnifiedChannel], favorites: [UnifiedChannel], home: [String] = CountryLineup.homeCountries()) -> [ChannelSection] {
        // A favorite with no archive may have a copy that has one.
        let favoriteIds = Set(favorites.map(\.id))
        let countries = CountryLineup(channels: channels.filter { $0.canReplay || favoriteIds.contains($0.id) }, home: home).countries
        var stations: [String: Station] = [:]
        let byCountry = countries.compactMap { country -> ChannelSection? in
            let kept = country.stations.compactMap { station -> Station? in
                let copies = station.copies.filter(\.canReplay)
                guard !copies.isEmpty else { return nil }
                let kept = Station(id: station.id, name: station.name, copies: copies, logos: station.logos)
                for copy in station.copies { stations[copy.id] = kept }
                return kept
            }
            return kept.isEmpty ? nil : ChannelSection(scope: .country(id: country.id), title: country.title, stations: kept)
        }
        var seen = Set<String>()
        let own = favorites.compactMap { stations[$0.id] }.filter { seen.insert($0.id).inserted }
        return (own.isEmpty ? [] : [ChannelSection(scope: .mine, title: String(localized: "My Channels"), stations: own)]) + byCountry
    }
}

nonisolated extension UnifiedChannel {
    var canReplay: Bool { archive != nil && streamURL != nil }
}

nonisolated extension Station {
    /// The longest any copy goes back, in days.
    var replayDays: Int { copies.compactMap(\.archive?.days).max() ?? 0 }

    /// The copy that goes back the furthest first, as `replayText` tells its days; then the best picture.
    var copiesByReach: [UnifiedChannel] {
        copies.enumerated()
            .sorted { ($1.element.archive?.days ?? 0, $0.offset) < ($0.element.archive?.days ?? 0, $1.offset) }
            .map(\.element)
    }

    /// "Last 7 days"
    var replayText: String {
        replayDays > 1 ? String(localized: "Last \(replayDays) days") : String(localized: "Last 24 hours")
    }
}

/// What marks a channel or a programme that can be played again, on every page.
nonisolated enum ReplayMark {
    static let symbol = "clock.arrow.circlepath"
}
