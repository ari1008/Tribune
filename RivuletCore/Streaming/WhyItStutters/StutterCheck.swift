// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Observation

/// Runs the "Why Is It Stuttering?" test: looks at the network, asks the person's servers, watches what plays.
///
/// An IPTV stream is only watched. Its subscription may allow a single stream, so a second one, opened to
/// measure the first, would cut it: nothing here takes the channel's address.
@Observable @MainActor
final class StutterCheck {
    enum State: Equatable {
        case testing
        case done(StutterFacts, StutterCause)
    }

    struct Environment {
        var network: () -> StutterFacts.Network
        /// By provider id.
        var servers: () -> [String: any StutterTestedServer]
        /// In the order to show them.
        var order: () -> [String]
        var pauses: () -> Int
        /// How long what plays is watched, and how often.
        var watch: Duration = .seconds(5)
        var step: Duration = .milliseconds(500)
        var patience: Duration = .seconds(6)

        static var live: Environment {
            Environment(
                network: { StutterFacts.Network(interfaceKind: NetworkPathMonitor.shared.interfaceKind) },
                servers: { MediaProviderRegistry.shared.testedServers },
                order: { MediaProviderRegistry.shared.mediaServers.map(\.id) },
                pauses: { StallLog.shared.pauses() })
        }
    }

    private(set) var state = State.testing
    /// Read again at each test: another title may play by then.
    private let subject: () -> StutterSubject?
    private let environment: Environment

    init(environment: Environment? = nil, subject: @escaping () -> StutterSubject?) {
        self.environment = environment ?? .live
        self.subject = subject
    }

    func run() async {
        state = .testing
        let facts = await gather()
        guard !Task.isCancelled else { return }
        state = .done(facts, StutterDiagnosis.cause(of: facts))
    }

    private func gather() async -> StutterFacts {
        let subject = subject()
        var facts = StutterFacts(network: environment.network())
        // A file of this device needs nobody, and with no network nobody answers.
        let asksServers = facts.network != .offline && subject?.origin != .device
        async let watched = watch(subject)
        async let servers = asksServers ? ask(serversToAsk(for: subject), readsSpeed: subject?.origin != .subscription && subject?.isLive != true) : []
        async let conversion = asksServers ? conversion(of: subject) : nil
        (facts.playback, facts.servers, facts.conversion) = await (watched, servers, conversion)
        addWhatThePlayerTook(to: &facts)
        return facts
    }

    /// What plays from a server concerns that one alone. For an IPTV channel, the servers at home tell how the
    /// home network does, and the others say nothing.
    private func serversToAsk(for subject: StutterSubject?) -> [any StutterTestedServer] {
        let known = environment.servers()
        switch subject?.origin {
        case .server:
            return [subject?.serverID.flatMap { known[$0] }].compactMap(\.self)
        case .subscription:
            return environment.order().compactMap { known[$0] }.filter { ServerLocation.classify($0.testedAddress) == .local }
        case .device: return []
        case nil: return environment.order().compactMap { known[$0] }
        }
    }

    private func ask(_ servers: [any StutterTestedServer], readsSpeed: Bool) async -> [StutterFacts.Server] {
        var answers: [StutterFacts.Server] = []
        // One after the other: two speeds read at once would share the link.
        for server in servers {
            var answer = StutterFacts.Server(name: server.displayName, location: ServerLocation.classify(server.testedAddress))
            answer.answerSeconds = await answerTime(of: server)
            // Plex's relay refuses files, and its speed is known to be low.
            if readsSpeed, answer.answerSeconds != nil, answer.location != .relay { answer.kbps = await server.linkKbps() }
            answers.append(answer)
        }
        return answers
    }

    /// The middle of three answers, so one hiccup does not pass for a slow network. The first opens the connection and is not timed.
    private func answerTime(of server: any StutterTestedServer) async -> TimeInterval? {
        let patience = environment.patience
        func ask() async -> TimeInterval? {
            let start = ContinuousClock.now
            guard (try? await PlaybackReportTimeout.run(for: patience, operation: { try await server.answer() })) != nil else { return nil }
            return start.duration(to: .now) / .seconds(1)
        }
        guard await ask() != nil else { return nil }
        var times: [TimeInterval] = []
        for _ in 0..<3 { if let time = await ask() { times.append(time) } }
        return times.isEmpty ? nil : times.sorted()[times.count / 2]
    }

    private func conversion(of subject: StutterSubject?) async -> StutterFacts.Conversion? {
        guard let asked = subject?.conversion, let server = subject?.serverID.flatMap({ environment.servers()[$0] }) else { return nil }
        return try? await PlaybackReportTimeout.run(for: environment.patience) {
            await server.conversion(of: asked.session, frameRate: asked.frameRate)
        }
    }

    // MARK: - What plays

    private func watch(_ subject: StutterSubject?) async -> StutterFacts.Playback? {
        guard let subject else { return nil }
        let start = ContinuousClock.now
        var samples = [subject.sample()]
        while start.duration(to: .now) < environment.watch, !Task.isCancelled {
            try? await Task.sleep(for: environment.step)
            samples.append(subject.sample())
        }
        return Self.playback(of: subject, samples: samples, seconds: start.duration(to: .now) / .seconds(1), pauses: environment.pauses())
    }

    static func playback(of subject: StutterSubject, samples: [StutterSubject.Sample], seconds: TimeInterval, pauses: Int) -> StutterFacts.Playback {
        var playback = StutterFacts.Playback(origin: subject.origin, isLive: subject.isLive)
        playback.neededKbps = subject.neededKbps ?? samples.last?.bitrateKbps
        // A wait that ended meanwhile is a pause, or the start: `pauses` tells one from the other.
        playback.isWaiting = samples.last?.isWaiting == true
        playback.pauses = pauses
        guard seconds > 0, let first = samples.first, let last = samples.last else { return playback }
        // A counter that went back belongs to another stream.
        if let from = first.bytes, let to = last.bytes, to >= from { playback.arrivingKbps = Int(Double(to - from) * 8 / seconds / 1000) }
        if let from = first.droppedFrames, let to = last.droppedFrames, to >= from { playback.droppedPerSecond = Double(to - from) / seconds }
        return playback
    }

    /// The player reads the same server meanwhile, so the link carries both.
    private func addWhatThePlayerTook(to facts: inout StutterFacts) {
        guard facts.playback?.origin == .server, let arriving = facts.playback?.arrivingKbps,
              let kbps = facts.servers.first?.kbps else { return }
        facts.servers[0].kbps = kbps + arriving
    }
}

extension StutterFacts.Network {
    /// `NetworkPathMonitor.interfaceKind`; "unknown", before its first update, is not a cut.
    nonisolated init(interfaceKind: String) { self = Self(rawValue: interfaceKind) ?? .other }
}
