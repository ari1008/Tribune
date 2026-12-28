// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Speaks up just before a match records over a stream that is in use, while the app is open. With no answer the match
/// is recorded: that is what was asked for.
@MainActor
final class MatchStartWatch {
    enum Use: Sendable { case here, elsewhere }

    struct Environment {
        var bookings: () -> [MatchBooking]
        /// Who has the stream the match needs. Nil when one is free.
        var use: (MatchBooking) async -> Use?
        var ask: (LiveStartQuestion) async -> Bool
        var stopPlaying: () -> Void
        var decline: (MatchBooking) async -> Void
        var now: () -> Date = Date.init
    }

    static let lead: TimeInterval = 120
    private static let step: TimeInterval = 20

    private let environment: Environment
    private var asked: Set<String> = []
    private var clock: Task<Void, Never>?

    init(environment: Environment) { self.environment = environment }

    func start() {
        clock?.cancel()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                await self?.look()
                try? await Task.sleep(for: .seconds(Self.step))
            }
        }
    }

    /// Asks about the match that starts within `lead`, once.
    func look() async {
        let now = environment.now()
        guard let booking = environment.bookings().first(where: {
            $0.needsStreamAtStart && $0.start > now && $0.start.timeIntervalSince(now) <= Self.lead && !asked.contains($0.id)
        }), let use = await environment.use(booking) else { return }
        asked.insert(booking.id)
        let question = LiveStartQuestion(starting: booking.name, isWatchedHere: use == .here)
        let deadline = Task {
            try? await Task.sleep(for: .seconds(max(0, booking.start.timeIntervalSince(environment.now()) - 5)))
            if !Task.isCancelled { question.answer(true) }
        }
        defer { deadline.cancel() }
        if await environment.ask(question) {
            if use == .here { environment.stopPlaying() }
        } else {
            await environment.decline(booking)
        }
    }
}

extension MatchStartWatch.Environment {
    static func app(ask: @escaping (LiveStartQuestion) async -> Bool, stopPlaying: @escaping () -> Void) -> Self {
        let live = LiveTVDataStore.shared
        return Self(
            bookings: { TeamRecordings.shared.store.bookings },
            use: { booking in
                guard let channel = live.channel(withId: booking.channelId), await live.streamLimit(ofSource: booking.sourceId) ?? 1 == 1 else { return nil }
                let isRecording = !DeviceRecorder.shared.runningSources.isEmpty
                if live.isPlayingNow(booking.sourceId) || (SubscriptionLine.shared.isTaken && !isRecording) { return .here }
                return await live.isTakenElsewhere(channel) ? .elsewhere : nil
            },
            ask: ask,
            stopPlaying: stopPlaying,
            decline: { await TeamRecordings.shared.decline($0) })
    }
}

extension MatchBooking {
    /// False when it is fetched once over, or by a server from its own tuners.
    nonisolated var needsStreamAtStart: Bool {
        if case .archive = maker { false } else { true }
    }
}
