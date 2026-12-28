// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import os

/// A server the test may ask: one the person signed in to. An IPTV provider must never conform, since
/// anything asked of it could take the subscription's only stream.
protocol StutterTestedServer: Sendable {
    nonisolated var displayName: String { get }
    var testedAddress: String { get }
    /// Asks something small; throws when nothing useful comes back.
    func answer() async throws
    /// How fast a few megabytes come from it, without starting a playback there.
    func linkKbps() async -> Int?
    /// How the conversion of `session` goes; nil when the server does not say.
    func conversion(of session: String, frameRate: Double?) async -> StutterFacts.Conversion?
}

extension MediaProviderRegistry {
    /// The person's own servers that can be tested, in their usual order.
    var testedServers: [String: any StutterTestedServer] {
        Dictionary(mediaServers.compactMap { server in (server as? any StutterTestedServer).map { (server.id, $0) } },
                   uniquingKeysWith: { first, _ in first })
    }

    /// A Plex server by its address, which is all its channels and titles carry.
    func testedPlexID(at address: String) -> String? {
        testedServers.first { $0.value is PlexProvider && $0.value.testedAddress == address }?.key
    }
}

/// Emby and Jellyfin send random bytes of the asked size, which is what a speed test needs.
nonisolated enum BitrateTest {
    static let path = "Playback/BitrateTest"
    static let query = [URLQueryItem(name: "Size", value: String(ThroughputProbe.byteLimit))]
}

/// The part of an Emby or Jellyfin `Sessions` entry that tells how a conversion goes.
nonisolated struct ConvertingSession: Decodable, Sendable {
    let playSessionId: String?
    let transcodingInfo: Info?

    nonisolated struct Info: Decodable, Sendable {
        let isVideoDirect: Bool?
        let framerate: Double?
        /// Emby: above 0 while the server holds the conversion back.
        let currentThrottle: Double?
        /// Emby.
        let videoEncoderIsHardware: Bool?
        /// Jellyfin: "none" when the processor does the work.
        let hardwareAccelerationType: String?
    }

    /// The conversion of `session`, or the device's only one: a server may leave the id out.
    static func conversion(of session: String, frameRate: Double?, in sessions: [ConvertingSession]) -> StutterFacts.Conversion? {
        let converting = sessions.filter { $0.transcodingInfo != nil }
        let named = converting.first { $0.playSessionId == session }
        guard let info = (named ?? (converting.count == 1 ? converting.first : nil))?.transcodingInfo else { return nil }
        // Sound alone is always converted fast enough.
        let speed = info.isVideoDirect == true ? nil : info.framerate.flatMap { rate in
            frameRate.flatMap { $0 > 0 && rate > 0 ? rate / $0 : nil }
        }
        return StutterFacts.Conversion(
            speed: speed, isThrottled: (info.currentThrottle ?? 0) > 0,
            isHardware: info.videoEncoderIsHardware ?? info.hardwareAccelerationType.map { $0.lowercased() != "none" } ?? false)
    }
}

extension EmbyProvider: StutterTestedServer {
    var testedAddress: String { baseURL.absoluteString }

    func answer() async throws { let _: EmbyPublicSystemInfo = try await client.get("System/Info/Public") }

    func linkKbps() async -> Int? {
        await ThroughputProbe.measure(url: client.url(BitrateTest.path, BitrateTest.query), headers: ["Authorization": client.authorization])
    }

    func conversion(of session: String, frameRate: Double?) async -> StutterFacts.Conversion? {
        // A conversion runs under the device id its address carries, which may not be ours.
        let device = transcodeSessions.withLock { $0[session] } ?? client.deviceID
        guard let sessions: [ConvertingSession] = try? await client.get("Sessions", [URLQueryItem(name: "DeviceId", value: device)])
        else { return nil }
        return ConvertingSession.conversion(of: session, frameRate: frameRate, in: sessions)
    }
}

extension JellyfinProvider: StutterTestedServer {
    var testedAddress: String { baseURL.absoluteString }

    func answer() async throws { let _: JFPublicSystemInfo = try await client.get("System/Info/Public") }

    func linkKbps() async -> Int? {
        await ThroughputProbe.measure(url: client.url(BitrateTest.path, BitrateTest.query), headers: ["Authorization": client.authorization])
    }

    func conversion(of session: String, frameRate: Double?) async -> StutterFacts.Conversion? {
        guard let sessions: [ConvertingSession] = try? await client.get("Sessions", [URLQueryItem(name: "deviceId", value: client.deviceID)])
        else { return nil }
        return ConvertingSession.conversion(of: session, frameRate: frameRate, in: sessions)
    }
}

extension PlexProvider: StutterTestedServer {
    var testedAddress: String { serverURL }

    func answer() async throws { _ = try await networkManager.getMachineIdentifier(serverURL: serverURL, authToken: authToken) }

    /// Plex has no speed test: the start of a recent file is read, as Auto quality does.
    func linkKbps() async -> Int? {
        let recent = try? await networkManager.getRecentlyAdded(serverURL: serverURL, authToken: authToken, limit: 20)
        guard let key = recent?.lazy.compactMap({ $0.Media?.first?.Part?.first?.key }).first,
              let url = PlexSession.directPlayURL(serverURL: serverURL, token: authToken, partKey: key) else { return nil }
        let network = networkManager
        return await ThroughputProbe.measure(url: url, data: { try await network.openEndedData(for: $0, delegate: $1) })
    }

    func conversion(of session: String, frameRate: Double?) async -> StutterFacts.Conversion? {
        guard let status = await networkManager.transcodeSessionStatus(serverURL: serverURL, authToken: authToken, sessionId: session)
        else { return nil }
        return StutterFacts.Conversion(speed: status.speed, isThrottled: status.throttled, isHardware: status.hardware)
    }
}
