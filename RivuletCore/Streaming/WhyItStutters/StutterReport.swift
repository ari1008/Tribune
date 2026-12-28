// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// What the test says: one sentence for the cause, one for what to do.
struct StutterReport: Equatable {
    struct Row: Equatable, Identifiable {
        enum Mark: Equatable { case good, bad, neutral }
        let label: String
        let value: String
        let mark: Mark
        var id: String { "\(label)/\(value)" }
    }

    let symbol: String
    let isTrouble: Bool
    let headline: String
    let advice: String
    let rows: [Row]

    static let title = String(localized: "Why Is It Stuttering?")
    static let testing = String(localized: "Testing… This takes a few seconds.")
    /// Said under a channel's results.
    static let channelNote = String(localized: "The channel is not opened a second time: the test reads the stream already playing.")

    init(_ facts: StutterFacts, _ cause: StutterCause) {
        isTrouble = switch cause {
        case .nothingWrong, .nothingToTest: false
        default: true
        }
        symbol = Self.symbol(for: cause)
        headline = Self.headline(for: cause)
        advice = Self.advice(for: cause)
        rows = Self.rows(for: facts, cause: cause)
    }

    // MARK: - Sentences

    private static func symbol(for cause: StutterCause) -> String {
        switch cause {
        case .offline: "wifi.slash"
        case .serverSilent, .relay, .serverBusy: "server.rack"
        case .conversionBehind: "gearshape.2"
        case .linkTooSlow(_, _, let network, _, _), .slowHomeNetwork(_, let network, _): symbol(for: network)
        case .deviceBehind: "tv"
        case .channelStopped, .channelWithGaps: "antenna.radiowaves.left.and.right.slash"
        case .nothingWrong: "checkmark.circle"
        case .nothingToTest: "questionmark.circle"
        }
    }

    private static func symbol(for network: StutterFacts.Network) -> String {
        switch network {
        case .wifi: "wifi.exclamationmark"
        case .cellular: "antenna.radiowaves.left.and.right"
        case .ethernet, .other, .offline: "network"
        }
    }

    private static func headline(for cause: StutterCause) -> String {
        switch cause {
        case .offline:
            String(localized: "This device is not connected to any network.")
        case .serverSilent(let server, _):
            String(localized: "\(server) is not answering.")
        case .relay(let server):
            String(localized: "\(server) can only be reached through Plex's relay, which is slow.")
        case .conversionBehind(let server, let speed, _):
            if let speed {
                String(localized: "\(server) converts this video more slowly than it plays (\(StutterFormat.times(speed))).")
            } else {
                String(localized: "\(server) converts this video more slowly than it plays.")
            }
        case .linkTooSlow(let server, let atHome, let network, let kbps, let needed):
            slowLink(server: server, atHome: atHome, network: network, speed: StutterFormat.speed(kbps), needed: needed.map(StutterFormat.speed))
        case .slowHomeNetwork(_, .wifi, _):
            String(localized: "The Wi-Fi is weak here.")
        case .slowHomeNetwork(let server, _, _):
            String(localized: "\(server) takes a long time to answer.")
        case .deviceBehind:
            String(localized: "This device struggles to show the video.")
        case .channelStopped:
            String(localized: "The channel has stopped sending pictures.")
        case .channelWithGaps(let pauses, _):
            pauses > 1 ? String(localized: "The channel arrives with gaps: \(pauses) pauses in the last few minutes.")
                : String(localized: "The channel arrives with gaps.")
        case .serverBusy(let server):
            String(localized: "\(server) sends the video in bursts, although the connection is fast enough.")
        case .nothingWrong(let isPlaying):
            isPlaying ? String(localized: "Everything is fine right now.") : String(localized: "The network and the servers are doing well.")
        case .nothingToTest:
            String(localized: "There is nothing to test yet.")
        }
    }

    private static func slowLink(server: String, atHome: Bool, network: StutterFacts.Network, speed: String, needed: String?) -> String {
        guard let needed else { return String(localized: "The connection to \(server) is too slow for HD: \(speed).") }
        return switch network {
        case .cellular: String(localized: "The mobile connection is too slow for this video: \(speed), and it takes \(needed) to play well.")
        case .wifi where atHome: String(localized: "The Wi-Fi is too slow for this video: \(speed), and it takes \(needed) to play well.")
        case .wifi, .ethernet, .other, .offline:
            String(localized: "The connection to \(server) is too slow for this video: \(speed), and it takes \(needed) to play well.")
        }
    }

    private static func advice(for cause: StutterCause) -> String {
        switch cause {
        case .offline:
            String(localized: "Check the Wi-Fi or the network cable, then test again.")
        case .serverSilent(_, atHome: true):
            String(localized: "Check that the server is on, and that this device is on the same network.")
        case .serverSilent(_, atHome: false):
            String(localized: "Check that the server is on and connected to the Internet.")
        case .relay:
            String(localized: "Turn on Remote Access in the server's settings, or choose a lower quality.")
        case .conversionBehind(_, _, isHardware: true):
            String(localized: "Choose Original quality, which needs no conversion, or a lower one.")
        case .conversionBehind(_, _, isHardware: false):
            String(localized: "Choose Original quality, which needs no conversion, or a lower one. Hardware acceleration on the server helps too.")
        case .linkTooSlow(_, _, .cellular, _, _):
            String(localized: "Switch to Wi-Fi, or choose a lower quality.")
        case .linkTooSlow(_, atHome: true, .wifi, _, _), .slowHomeNetwork(_, .wifi, _):
            String(localized: "Move closer to the router, use a network cable, or choose a lower quality.")
        case .linkTooSlow(_, atHome: true, _, _, _):
            String(localized: "Check the network cables and the router, or choose a lower quality.")
        case .linkTooSlow:
            String(localized: "Choose a lower quality. The limit is often the upload speed where the server is.")
        case .slowHomeNetwork, .serverBusy:
            String(localized: "The server is probably busy. Let it finish its other tasks, or restart it.")
        case .deviceBehind(isLive: true):
            String(localized: "Choose another quality of this channel, or restart the device.")
        case .deviceBehind(isLive: false):
            String(localized: "Choose a lower quality, or restart the device.")
        case .channelStopped:
            String(localized: "This most likely comes from the provider. Choose another quality of this channel, or another channel.")
        case .channelWithGaps(_, .cellular):
            String(localized: "Try on Wi-Fi. If nothing changes, choose another quality of this channel.")
        case .channelWithGaps:
            String(localized: "Try another channel. If it is fine, the problem is this channel. If not, it is the Internet connection or the provider.")
        case .nothingWrong(isPlaying: true):
            String(localized: "Run the test again while the picture stutters.")
        case .nothingWrong(isPlaying: false), .nothingToTest:
            String(localized: "Play the film or channel that stutters, and run the test from the player.")
        }
    }

    // MARK: - What was looked at

    private static func rows(for facts: StutterFacts, cause: StutterCause) -> [Row] {
        var rows = [Row(label: String(localized: "Network"), value: name(of: facts.network), mark: facts.network == .offline ? .bad : .good)]
        for server in facts.servers { rows.append(row(for: server, cause: cause)) }
        if let conversion = facts.conversion { rows.append(row(for: conversion)) }
        guard let playback = facts.playback else { return rows }
        if let needed = playback.neededKbps, needed > 0 {
            rows.append(Row(label: String(localized: "Bitrate of This Video"), value: StutterFormat.speed(needed), mark: .neutral))
        }
        if playback.origin == .subscription, let arriving = playback.arrivingKbps {
            rows.append(Row(label: String(localized: "Arriving Now"), value: StutterFormat.speed(arriving), mark: .neutral))
        }
        rows.append(Row(label: String(localized: "Recent Pauses"), value: playback.pauses.formatted(),
                        mark: playback.pauses > 0 ? .bad : .good))
        if let dropped = playback.droppedPerSecond {
            rows.append(Row(label: String(localized: "Skipped Pictures per Second"), value: dropped.formatted(.number.precision(.fractionLength(0...1))),
                            mark: dropped >= StutterDiagnosis.visibleDrops ? .bad : .good))
        }
        return rows
    }

    private static func row(for server: StutterFacts.Server, cause: StutterCause) -> Row {
        guard let seconds = server.answerSeconds else {
            return Row(label: server.name, value: String(localized: "No answer"), mark: .bad)
        }
        let answers = String(localized: "Answers in \(Int((seconds * 1000).rounded(.up))) ms")
        let isBlamed = switch cause {
        case .linkTooSlow(let name, _, _, _, _), .slowHomeNetwork(let name, _, _), .relay(let name): name == server.name
        default: false
        }
        return Row(label: server.name, value: [server.kbps.map(StutterFormat.speed), answers].compactMap(\.self).joined(separator: " · "),
                   mark: isBlamed ? .bad : .good)
    }

    private static func row(for conversion: StutterFacts.Conversion) -> Row {
        let speed = conversion.isThrottled ? String(localized: "Ahead of the picture") : conversion.speed.map(StutterFormat.times)
        return Row(label: String(localized: "Video Conversion"), value: speed ?? String(localized: "In progress"),
                   mark: StutterDiagnosis.isBehind(conversion) ? .bad : .good)
    }

    private static func name(of network: StutterFacts.Network) -> String {
        switch network {
        case .wifi: String(localized: "Wi-Fi")
        case .ethernet: String(localized: "Ethernet")
        case .cellular: String(localized: "Cellular")
        case .other: String(localized: "Connected")
        case .offline: String(localized: "None")
        }
    }
}

nonisolated enum StutterFormat {
    static func speed(_ kbps: Int) -> String {
        let mbps = Double(kbps) / 1000
        return String(localized: "\(mbps.formatted(.number.precision(.fractionLength(mbps < 10 ? 0...1 : 0...0)))) Mbps")
    }

    static func times(_ speed: Double) -> String { speed.formatted(.number.precision(.fractionLength(1))) + "×" }
}
