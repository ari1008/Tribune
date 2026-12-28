// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

extension IPTVProvider {
    /// What `channel` showed since `start`, and what it shows now, oldest first. A panel is asked for the channel's own
    /// listings; elsewhere the past is in the guide file, which keeps it for these channels (`replayGuideStart`).
    func pastPrograms(on channel: UnifiedChannel, since start: Date, now: Date = Date()) async throws -> [UnifiedProgram] {
        guard listsPast(of: channel), let stream = channel.streamURL.flatMap(XtreamStream.init) else {
            return guidePrograms(on: channel, from: start, to: now)
        }
        do {
            let listed = try await (xtreamService ?? XtreamService(account: stream.account))
                .fetchListings(streamId: stream.id, channelId: channel.id)
                .filter { $0.endTime > start && $0.startTime < now }
            return listed.isEmpty ? guidePrograms(on: channel, from: start, to: now) : listed
        } catch {
            let known = guidePrograms(on: channel, from: start, to: now)
            guard known.isEmpty else { return known }
            throw error
        }
    }

    /// How far back the guide file is read for a channel; nil for the usual hour.
    nonisolated func replayGuideStart(of channel: UnifiedChannel, now: Date) -> Date? {
        guard let archive = channel.archive, !listsPast(of: channel) else { return nil }
        return now.addingTimeInterval(-TimeInterval(min(archive.days, Self.longestPast)) * 86_400)
    }

    /// Guide files hold their days in memory and on the device.
    private static let longestPast = 14

    /// Whether a panel answers for this channel.
    private nonisolated func listsPast(of channel: UnifiedChannel) -> Bool {
        guard let archive = channel.archive, channel.streamURL.flatMap(XtreamStream.init) != nil else { return false }
        if case .xtream = archive.style { return true }
        return xtreamLogin != nil
    }
}
