// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// The Replay page: the channels that keep their programmes, and what the chosen one kept, by day.
@MainActor
final class ReplayPageModel: ObservableObject {
    enum Listing: Equatable {
        case loading
        /// `days` is empty when nothing tells what the channel showed. Its copies may differ: `channel` is the one listed.
        case ready(channel: UnifiedChannel, days: [ReplayDay])
        case failed
    }

    /// Nil until the lineup has been read.
    @Published private(set) var sections: [ChannelSection]?
    @Published private(set) var station: Station?
    @Published private(set) var listing = Listing.loading
    /// The day on screen, by its first moment.
    @Published var day: Date?

    private let store: LiveTVDataStore
    private var changes = Set<AnyCancellable>()
    private var building: Task<Void, Never>?
    private var reading: Task<Void, Never>?
    /// What was read lately, by station.
    private var known: [String: (readAt: Date, listing: Listing)] = [:]

    private static let lifetime: TimeInterval = 600
    /// Copies asked in turn while none tells what the station showed.
    private static let copiesAsked = 3

    init(store: LiveTVDataStore = .shared) {
        self.store = store
        // Each fires before its new value is in place: the wait lets it land.
        Publishers.MergeMany(store.$channels.map { _ in }.eraseToAnyPublisher(), store.$favoriteIds.map { _ in }.eraseToAnyPublisher(),
                             store.$unfavoritedIds.map { _ in }.eraseToAnyPublisher())
            .debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.rebuild() }
            .store(in: &changes)
        // The guide has come in: a channel it said nothing about may now have a past.
        store.$isLoadingEPG.removeDuplicates().filter { !$0 }
            .debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, case .ready(_, let days) = listing, days.isEmpty else { return }
                reload()
            }
            .store(in: &changes)
    }

    /// The day on screen; the latest until one is picked.
    var shownDay: ReplayDay? {
        guard case .ready(_, let days) = listing else { return nil }
        return days.first { $0.start == day } ?? days.first
    }

    /// `delay` lets a sweep down the list pass without asking for every channel. The day stays: the same evening on
    /// another channel is a usual thing to look for.
    func open(_ station: Station, after delay: Duration = .zero) {
        guard station != self.station else { return }
        self.station = station
        if let known = known[station.id], Date().timeIntervalSince(known.readAt) < Self.lifetime {
            reading?.cancel()
            listing = known.listing
        } else {
            read(station, after: delay)
        }
    }

    func reload() {
        if let station { read(station) }
    }

    /// What plays `program`. Made when asked for: what is on now has aired a little more since it was listed.
    func replay(of program: UnifiedProgram) -> ChannelReplay? {
        guard case .ready(let channel, _) = listing else { return nil }
        return ChannelReplay(program: program, on: channel)
    }

    private func read(_ station: Station, after delay: Duration = .zero) {
        reading?.cancel()
        listing = .loading
        reading = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let listing = await self?.listing(of: station), !Task.isCancelled else { return }
            self?.listing = listing
            if case .ready(_, let days) = listing, !days.isEmpty { self?.known[station.id] = (Date(), listing) }
        }
    }

    private func listing(of station: Station) async -> Listing {
        var hasFailed = false
        for channel in station.copiesByReach.prefix(Self.copiesAsked) {
            guard let archive = channel.archive, !Task.isCancelled else { continue }
            do {
                let now = Date()
                let days = ReplayDay.days(of: try await store.replayablePrograms(on: channel, now: now), archive: archive, now: now)
                if !days.isEmpty { return .ready(channel: channel, days: days) }
            } catch { hasFailed = true }
        }
        return hasFailed ? .failed : .ready(channel: station.channel, days: [])
    }

    private func rebuild() {
        building?.cancel()
        building = Task { [weak self, store] in
            let sections = await ReplayLineup.sections(of: store.channels, favoriteIds: store.favoriteIds, unfavoritedIds: store.unfavoritedIds)
            guard let self, !Task.isCancelled, sections != self.sections else { return }
            self.sections = sections
        }
    }
}
