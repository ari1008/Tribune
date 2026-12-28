// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Finds the channels of matches days away. The loaded guide goes a day ahead until a Live TV page has been opened;
/// past it, the sources are asked for the hours of each match alone.
@MainActor
final class MatchFinder {
    struct Guide {
        var channels: () -> [UnifiedChannel]
        /// How far the loaded guide goes.
        var loadedThrough: () -> Date?
        var loaded: ([SportEvent]) async -> [String: [Broadcast]]
        var listings: (_ from: Date, _ to: Date) async -> [String: [UnifiedProgram]]
    }

    private let guide: Guide
    /// What later hours showed, by kick-off: a pass runs each time the app comes back.
    private var read: [Date: (finder: BroadcastFinder, at: Date)] = [:]
    private static let lifetime: TimeInterval = 1800
    /// Around a kick-off: a programme often opens before it, and one that runs then is enough to find it.
    private static let lead: TimeInterval = 3600, length: TimeInterval = 7200

    init(guide: Guide = .app) { self.guide = guide }

    func broadcasts(of events: [SportEvent]) async -> [String: [Broadcast]] {
        let through = guide.loadedThrough() ?? .distantPast
        let later = events.filter { $0.start.addingTimeInterval(Self.length) > through }
        var found = await guide.loaded(events)
        for (kickOff, events) in Dictionary(grouping: later, by: \.start) {
            let finder = await finder(for: kickOff)
            let listed = await Task.detached { finder.broadcasts(of: events) }.value
            // The guide tells more than a channel's name does.
            for (id, broadcasts) in listed where !broadcasts.isEmpty {
                let ids = Set(broadcasts.map(\.id))
                found[id] = (broadcasts + (found[id] ?? []).filter { !ids.contains($0.id) }).bestFirst
            }
        }
        return found
    }

    private func finder(for kickOff: Date) async -> BroadcastFinder {
        let now = Date()
        read = read.filter { now.timeIntervalSince($0.value.at) < Self.lifetime }
        if let known = read[kickOff] { return known.finder }
        let span = DateInterval(start: kickOff.addingTimeInterval(-Self.lead), end: kickOff.addingTimeInterval(Self.length))
        let channels = guide.channels(), listings = await guide.listings(span.start, span.end)
        let finder = await Task.detached { BroadcastFinder(channels: channels, guide: listings, during: span) }.value
        // Nothing at all is a source that did not answer: ask again next time.
        if !listings.isEmpty { read[kickOff] = (finder, now) }
        return finder
    }
}

extension MatchFinder.Guide {
    static var app: Self {
        let live = LiveTVDataStore.shared
        return Self(channels: { live.channels }, loadedThrough: { live.epgLoadedThrough },
                    loaded: { await BroadcastGuide.shared.broadcasts(of: $0) }, listings: { await live.listings(from: $0, to: $1) })
    }
}
