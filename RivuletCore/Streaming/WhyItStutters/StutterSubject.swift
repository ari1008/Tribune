// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// What plays when the test is asked for, told by its player.
struct StutterSubject {
    struct Conversion: Equatable {
        let session: String
        /// The film's own pictures per second, to tell the conversion's speed from its rate.
        let frameRate: Double?
    }

    /// One look at the player. The counters only grow; their difference over the test is what counts.
    nonisolated struct Sample: Equatable, Sendable {
        var isWaiting = false
        var bytes: Int64?
        var droppedFrames: Int?
        var bitrateKbps: Int?

        init(isWaiting: Bool = false, bytes: Int64? = nil, droppedFrames: Int? = nil, bitrateKbps: Int? = nil) {
            self.isWaiting = isWaiting
            self.bytes = bytes
            self.droppedFrames = droppedFrames
            self.bitrateKbps = bitrateKbps
        }

        init(_ stats: AetherAdvancedStats?, isWaiting: Bool) {
            // A stream the system plays by itself never goes through the demuxer.
            let demuxed = stats?.demuxerBytesFetched.flatMap { $0 > 0 ? $0 : nil }
            self.init(isWaiting: isWaiting, bytes: demuxed ?? stats?.networkTransferredBytes,
                      droppedFrames: stats?.droppedFrameCount, bitrateKbps: stats?.averageBitrateMbps.map { Int($0 * 1000) })
        }
    }

    let origin: StutterFacts.Playback.Origin
    let isLive: Bool
    /// The media server it comes from. Nil for a subscription, which is never asked anything.
    var serverID: String?
    /// What the file or the asked quality takes, when known beforehand.
    var neededKbps: Int?
    var conversion: Conversion?
    let sample: @MainActor () -> Sample
}

extension StutterSubject {
    /// A channel. Only one of a media server's own Live TV may have its server asked.
    static func channel(_ channel: UnifiedChannel, sample: @escaping @MainActor () -> Sample) -> StutterSubject {
        guard channel.sourceType.followsServer else { return StutterSubject(origin: .subscription, isLive: true, sample: sample) }
        // A Plex source is named after its address, the others after their server.
        let serverID = channel.sourceType == .plex
            ? MediaProviderRegistry.shared.testedPlexID(at: String(channel.sourceId.dropFirst("plex:".count))) : channel.sourceId
        return StutterSubject(origin: .server, isLive: true, serverID: serverID, sample: sample)
    }

    /// A title of a Jellyfin, Emby or IPTV library.
    static func title(_ playback: ProviderPlayback, plan: StreamPlan, sample: @escaping @MainActor () -> Sample) -> StutterSubject {
        if playback.provider.kind == .iptv {
            return StutterSubject(origin: .subscription, isLive: false, sample: sample)
        }
        let source = playback.stream.source
        let isConverted = source.streamKind != .directPlay
        let file = playback.detail.mediaSources.first { $0.id == source.id } ?? source
        return StutterSubject(
            origin: .server, isLive: false, serverID: playback.provider.id,
            neededKbps: plan.step?.kbps ?? file.sourceKbps,
            conversion: isConverted ? playback.stream.playSessionID.map {
                Conversion(session: $0, frameRate: file.videoTracks.first?.frameRate)
            } : nil,
            sample: sample)
    }

    /// A Plex title.
    static func plexTitle(on address: String, metadata: PlexMetadata, plan: StreamPlan, session: String?,
                          sample: @escaping @MainActor () -> Sample) -> StutterSubject {
        let file = metadata.Media?.first
        return StutterSubject(
            origin: .server, isLive: false, serverID: MediaProviderRegistry.shared.testedPlexID(at: address),
            neededKbps: plan.step?.kbps ?? file?.sourceKbps,
            conversion: session.map {
                Conversion(session: $0, frameRate: file?.Part?.first?.Stream?.first { $0.isVideo }?.frameRate)
            },
            sample: sample)
    }

    static func deviceFile(sample: @escaping @MainActor () -> Sample) -> StutterSubject {
        StutterSubject(origin: .device, isLive: false, sample: sample)
    }
}
