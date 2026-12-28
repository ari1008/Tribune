// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Titles nobody asked for: those of the libraries that are popular now, else a few drawn from them for the day.
@MainActor
final class TopShelfSuggestions {
    static let shared = TopShelfSuggestions()

    private static let enough = 5
    private var drawn: (key: String, items: [MediaItem])?

    /// `trending` holds one list per library.
    func items(trending: [[MediaItem]], libraries: [MediaLibrary], person: String, now: Date = Date()) async -> [MediaItem] {
        let popular = HomeHero.roundRobin(trending)
        guard popular.count < Self.enough, !libraries.isEmpty else { return popular }
        // The same ones all day: the row must not change each time a server is asked.
        let day = Calendar.current.startOfDay(for: now).timeIntervalSince1970
        let key = ([person, "\(day)"] + libraries.map(\.settingsKey)).joined(separator: "|")
        if let drawn, drawn.key == key { return popular + drawn.items }
        let lists = await BoundedFanOut.map(Array(libraries.enumerated())) { index, library in
            let provider = await MediaProviderRegistry.shared.provider(for: library.providerID)
            let picked = await WatchTogetherSession.within(.seconds(10)) {
                try? await provider?.shuffledItems(in: library, unwatchedOnly: true, limit: 4)
            }
            return (index, picked)
        }
        let items = HomeHero.roundRobin(lists.sorted { $0.0 < $1.0 }.map { $0.1 ?? [] })
        // A server that did not answer is asked again next time.
        if lists.allSatisfy({ $0.1 != nil }) { drawn = (key, items) }
        return popular + items
    }
}
