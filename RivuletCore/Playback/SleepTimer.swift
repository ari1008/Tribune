// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// Closes playback by itself: after half an hour, or when what plays now ends. One for each playback, never saved.
/// The player that owns it closes for good in `onStop`, which frees the server and the subscription's stream.
@MainActor
final class SleepTimer: ObservableObject {
    enum Choice: Hashable, CaseIterable {
        case off, halfHour, end
    }

    /// What plays now, which names the "end" choice.
    enum Playing: Equatable {
        case episode, movie, video
        /// A live channel never ends, so its programme gives the time.
        case programme(endsAt: Date)
        /// A live channel with no guide.
        case channel

        var choices: [Choice] { self == .channel ? [.off, .halfHour] : Choice.allCases }
    }

    @Published private(set) var choice = Choice.off
    /// Nil while off, and for the end of a title, which has no fixed time: it can be paused.
    @Published private(set) var stopsAt: Date?
    /// The last minute has begun.
    @Published private(set) var isAboutToStop = false

    var onStop: () -> Void = {}

    static let warning: TimeInterval = 60
    private let halfHour: TimeInterval
    private var countdown: Task<Void, Never>?

    init(halfHour: TimeInterval = SleepTimer.defaultHalfHour) {
        self.halfHour = halfHour
    }

    /// Playback must close when the title on screen ends, in place of going on to the next.
    var stopsAtEndOfTitle: Bool { choice == .end && stopsAt == nil }

    func choose(_ choice: Choice, playing: Playing) {
        cancel()
        guard playing.choices.contains(choice) else { return }
        self.choice = choice
        switch (choice, playing) {
        case (.off, _), (.end, .episode), (.end, .movie), (.end, .video), (.end, .channel): break
        case (.halfHour, _): stop(at: Date().addingTimeInterval(halfHour))
        case (.end, .programme(let end)): stop(at: end)
        }
    }

    /// Goes on with the same choice after the player was changed for another, such as a TV for this device.
    func resume(_ choice: Choice, stopsAt: Date?) {
        cancel()
        self.choice = choice
        if let stopsAt { stop(at: stopsAt) }
    }

    func cancel() {
        countdown?.cancel()
        countdown = nil
        choice = .off
        stopsAt = nil
        isAboutToStop = false
    }

    private func stop(at date: Date) {
        stopsAt = date
        let left = max(0, date.timeIntervalSinceNow)
        countdown = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, left - Self.warning)))
            guard !Task.isCancelled else { return }
            self?.isAboutToStop = true
            try? await Task.sleep(for: .seconds(min(left, Self.warning)))
            guard !Task.isCancelled, let self else { return }
            cancel()
            onStop()
        }
    }

    nonisolated static var defaultHalfHour: TimeInterval {
        #if DEBUG
        // `-debugSleepTimerSeconds 90` at launch, to see it end without waiting.
        let seconds = UserDefaults.standard.double(forKey: "debugSleepTimerSeconds")
        if seconds > 0 { return seconds }
        #endif
        return 30 * 60
    }
}

// MARK: - Words

extension SleepTimer {
    static func title(of choice: Choice, playing: Playing) -> String {
        switch (choice, playing) {
        case (.off, _): String(localized: "Off")
        case (.halfHour, _): String(localized: "In 30 Minutes")
        case (.end, .episode): String(localized: "At the End of the Episode")
        case (.end, .movie): String(localized: "At the End of the Movie")
        case (.end, .video): String(localized: "At the End of the Video")
        case (.end, .programme), (.end, .channel): String(localized: "At the End of the Programme")
        }
    }

    /// The hour playback stops, for the row of `choice`: known before a programme's end is picked.
    func detail(of choice: Choice, playing: Playing) -> String? {
        if choice == self.choice, let stopsAt { return Self.time(stopsAt) }
        if choice == .end, case .programme(let end) = playing { return Self.time(end) }
        return nil
    }

    /// The choice in force, in one line.
    func summary(playing: Playing) -> String {
        stopsAt.map(Self.time) ?? Self.title(of: choice, playing: playing)
    }

    var symbol: String { choice == .off ? "moon.zzz" : "moon.zzz.fill" }

    private static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    static var lastMinuteNotice: PlaybackNotice {
        PlaybackNotice(title: String(localized: "Playback Stops in One Minute"), symbol: "moon.zzz.fill")
    }
}
