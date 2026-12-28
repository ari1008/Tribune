// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// What the "Why Is It Stuttering?" test found out, each part nil when it could not be read.
nonisolated struct StutterFacts: Equatable, Sendable {
    enum Network: String, Sendable {
        case wifi, ethernet, cellular, other, offline
    }

    /// One of the person's own media servers. An IPTV provider is never one.
    struct Server: Equatable, Sendable {
        let name: String
        let location: ServerLocation
        /// How long a small question took; nil when nothing came back.
        var answerSeconds: TimeInterval?
        /// How fast the server's data reaches this device.
        var kbps: Int?
    }

    struct Conversion: Equatable, Sendable {
        /// Times real time: under 1, the server falls behind the picture.
        var speed: Double?
        /// The server paused because it is far enough ahead.
        var isThrottled = false
        var isHardware = false
    }

    struct Playback: Equatable, Sendable {
        enum Origin: Equatable, Sendable { case server, subscription, device }
        let origin: Origin
        let isLive: Bool
        /// What has to arrive for the picture to go on.
        var neededKbps: Int?
        /// What arrived while the test looked.
        var arrivingKbps: Int?
        /// The picture stood still, waiting for data, while the test looked.
        var isWaiting = false
        /// The pauses of the last minutes, before and during the test.
        var pauses = 0
        var droppedPerSecond: Double?
    }

    var network: Network
    var servers: [Server] = []
    var conversion: Conversion?
    var playback: Playback?
}
