// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Whether someone is still there. Once three episodes have played in a row without a touch, the next one waits for an
/// answer; without one, playback closes.
nonisolated struct StillWatching {
    static let episodesBeforeAsking = 3
    static let timeToAnswer: Duration = .seconds(120)

    /// Episodes that started by themselves since the last touch.
    private var startedAlone = 0

    /// Asked when an episode ends, which counts with those before it.
    var mustAsk: Bool { startedAlone + 1 >= Self.episodesBeforeAsking }

    mutating func touched() { startedAlone = 0 }
    mutating func episodeStartedAlone() { startedAlone += 1 }

    static var question: String { String(localized: "Are You Still Watching?") }
    static var explanation: String { String(localized: "Without an answer, playback stops in two minutes.") }
    static var yes: String { String(localized: "Keep Watching") }
    static var no: String { String(localized: "Stop Playback") }
}
