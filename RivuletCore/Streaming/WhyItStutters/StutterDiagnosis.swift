// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Where the trouble comes from, as far as `StutterFacts` can tell.
nonisolated enum StutterCause: Equatable, Sendable {
    typealias Network = StutterFacts.Network

    case offline
    case serverSilent(server: String, atHome: Bool)
    /// Plex's relay is the only way to the server, and it carries little.
    case relay(server: String)
    case conversionBehind(server: String, speed: Double?, isHardware: Bool)
    /// `needed` is what the video takes to play well, nil when nothing plays and the link would not carry HD.
    case linkTooSlow(server: String, atHome: Bool, network: Network, kbps: Int, needed: Int?)
    /// A server at home takes its time to answer.
    case slowHomeNetwork(server: String, network: Network, seconds: TimeInterval)
    /// The data is there; drawing it takes too long.
    case deviceBehind(isLive: Bool)
    case channelStopped
    case channelWithGaps(pauses: Int, network: Network)
    /// The link is fast enough, and yet the file comes in fits and starts.
    case serverBusy(server: String)
    case nothingWrong(isPlaying: Bool)
    case nothingToTest
}

nonisolated enum StutterDiagnosis {
    /// What a film in HD takes, for a link judged with nothing playing.
    static let hdKbps = 8_000
    /// A server at home answers in a few milliseconds; past this the network between struggles.
    static let slowAnswer: TimeInterval = 0.25
    static let visibleDrops = 2.0
    private static let conversionMargin = 0.95

    /// The first cause that fits, from the one that explains everything after it to the vaguest.
    static func cause(of facts: StutterFacts) -> StutterCause {
        let playback = facts.playback
        if playback?.origin == .device {
            return struggles(playback) || drops(playback) ? .deviceBehind(isLive: false) : .nothingWrong(isPlaying: true)
        }
        if facts.network == .offline { return .offline }
        switch playback?.origin {
        case .subscription: return subscriptionCause(facts)
        case .server: return serverCause(facts) ?? .nothingWrong(isPlaying: true)
        case .device, nil:
            guard !facts.servers.isEmpty else { return .nothingToTest }
            return serverCause(facts) ?? .nothingWrong(isPlaying: false)
        }
    }

    /// Nobody asks the provider anything: the player's own numbers and a server at home say what they can.
    private static func subscriptionCause(_ facts: StutterFacts) -> StutterCause {
        guard let playback = facts.playback else { return .nothingToTest }
        if struggles(playback) {
            if let slow = slowHomeNetwork(facts) { return slow }
            // A channel that never started has no counter at all.
            if playback.isWaiting, (playback.arrivingKbps ?? 0) == 0 { return .channelStopped }
            return .channelWithGaps(pauses: playback.pauses, network: facts.network)
        }
        return drops(playback) ? .deviceBehind(isLive: playback.isLive) : .nothingWrong(isPlaying: true)
    }

    private static func serverCause(_ facts: StutterFacts) -> StutterCause? {
        let playback = facts.playback
        if let silent = facts.servers.first(where: { $0.answerSeconds == nil }) {
            return .serverSilent(server: silent.name, atHome: silent.location == .local)
        }
        if let relayed = facts.servers.first(where: { $0.location == .relay }) { return .relay(server: relayed.name) }
        if let conversion = facts.conversion, let server = facts.servers.first, isBehind(conversion) {
            return .conversionBehind(server: server.name, speed: conversion.speed, isHardware: conversion.isHardware)
        }
        if let slow = slowLink(facts) ?? slowHomeNetwork(facts) { return slow }
        if struggles(playback), let server = facts.servers.first { return .serverBusy(server: server.name) }
        return drops(playback) ? .deviceBehind(isLive: playback?.isLive == true) : nil
    }

    private static func slowLink(_ facts: StutterFacts) -> StutterCause? {
        let needed = facts.playback.map(\.neededKbps) ?? hdKbps
        guard let needed else { return nil }
        // A film's rate is an average: a picture that already pauses needs room for its busy scenes.
        let comfortable = struggles(facts.playback) ? Int(Double(needed) / QualityDecision.headroom) : needed
        guard let server = facts.servers.first(where: { $0.kbps.map { $0 < comfortable } == true }), let kbps = server.kbps else { return nil }
        return .linkTooSlow(server: server.name, atHome: server.location == .local, network: facts.network, kbps: kbps,
                            needed: facts.playback == nil ? nil : comfortable)
    }

    private static func slowHomeNetwork(_ facts: StutterFacts) -> StutterCause? {
        for server in facts.servers where server.location == .local {
            if let seconds = server.answerSeconds, seconds >= slowAnswer {
                return .slowHomeNetwork(server: server.name, network: facts.network, seconds: seconds)
            }
        }
        return nil
    }

    static func isBehind(_ conversion: StutterFacts.Conversion) -> Bool {
        guard !conversion.isThrottled, let speed = conversion.speed, speed > 0 else { return false }
        return speed < conversionMargin
    }

    private static func struggles(_ playback: StutterFacts.Playback?) -> Bool {
        guard let playback else { return false }
        return playback.isWaiting || playback.pauses > 0
    }

    private static func drops(_ playback: StutterFacts.Playback?) -> Bool {
        (playback?.droppedPerSecond ?? 0) >= visibleDrops
    }
}
