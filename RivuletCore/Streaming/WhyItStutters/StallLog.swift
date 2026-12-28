// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The playback's pauses for lack of data, so a test opened just after one still knows of it.
@MainActor
final class StallLog {
    static let shared = StallLog()
    /// Older pauses say little about now.
    nonisolated static let memory: TimeInterval = 300

    private var starts: [Date] = []
    private var hasPlayed = false
    private var isWaiting = false

    /// Another title or channel: its own pauses count, not the last one's.
    func beginPlay() {
        starts = []
        hasPlayed = false
        isWaiting = false
    }

    /// The first wait of a play is its start, not a pause.
    func note(waiting: Bool, at date: Date = Date()) {
        defer { isWaiting = waiting }
        guard waiting else { hasPlayed = true; return }
        if hasPlayed, !isWaiting { starts.append(date) }
    }

    func pauses(at date: Date = Date()) -> Int {
        starts = starts.filter { date.timeIntervalSince($0) < Self.memory }
        return starts.count
    }
}
