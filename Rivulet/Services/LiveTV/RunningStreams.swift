// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

@MainActor
protocol RunningStream: AnyObject {
    func stop()
}

extension AetherPlayer: RunningStream {}

extension Notification.Name {
    static let runningStreamsStopped = Notification.Name("runningStreamsStopped")
}

/// The channels and replays playing now: full screen, in the corner of the guide or in multiview. An IPTV subscription
/// often gives one stream at a time, so a film of one stops them all before it opens its own (`SubscriptionLine`).
@MainActor
final class RunningStreams {
    static let shared = RunningStreams()

    /// How long a panel may still count a stream that was closed.
    static let settling: TimeInterval = 1

    /// Weak, so a player that went away without a word is not kept.
    private let running = NSHashTable<AnyObject>.weakObjects()
    private var lastStop: Date?

    func started(_ stream: any RunningStream) { running.add(stream) }

    func stopped(_ stream: any RunningStream) {
        guard running.contains(stream) else { return }
        running.remove(stream)
        lastStop = Date()
    }

    /// Stops them all. True when one was playing, or was until a moment ago.
    func stopAll() -> Bool {
        let streams = running.allObjects
        running.removeAllObjects()
        if !streams.isEmpty {
            lastStop = Date()
            // The corner of the guide lets go of its channel, or a still picture stays there.
            NotificationCenter.default.post(name: .runningStreamsStopped, object: nil)
        }
        streams.forEach { ($0 as? any RunningStream)?.stop() }
        return lastStop.map { Date().timeIntervalSince($0) < Self.settling } ?? false
    }
}
