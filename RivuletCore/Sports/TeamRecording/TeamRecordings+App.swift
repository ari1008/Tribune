// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The team recordings of the app itself: the guide's channels, a server that records, and this device where it can.
extension TeamRecordings.Environment {
    /// Set at launch by an app that records by itself. An Apple TV keeps no such file.
    @MainActor static var recordsHere = false

    static var app: Self {
        let makers = MatchMakers()
        return Self(
            matches: { team in
                guard let competition = team.competition else { return [] }
                return ((try? await SportsDirectory().schedule(of: team, in: competition)) ?? []).filter { $0.involves(team.id) }
            },
            broadcasts: { await BroadcastGuide.shared.broadcasts(of: $0) },
            way: makers.way,
            limit: makers.limit,
            others: makers.others,
            book: makers.book,
            cancel: makers.cancel,
            isStillSet: makers.isStillSet,
            update: { await LiveTVDataStore.shared.refreshScheduledRecordings() })
    }
}

/// Sets matches to record on a server when one can, else on this device.
@MainActor
private final class MatchMakers {
    private let live = LiveTVDataStore.shared
    private let recorder = DeviceRecorder.shared
    /// What each channel's archive answered, by channel: asking takes a stream for a moment.
    private var archives: [String: (source: String?, askedAt: Date)] = [:]
    private static let archiveAge: TimeInterval = 86_400

    func limit(ofChannel id: String) async -> Int {
        guard let channel = live.channel(withId: id) else { return 1 }
        if let limit = await live.streamLimit(ofSource: channel.sourceId), limit > 0 { return limit }
        // A subscription that doesn't say most often gives one; a server or a free list has no such limit.
        return channel.sourceType == .xtream || channel.xtreamStreamId != nil ? 1 : .max
    }

    // MARK: How

    func way(_ broadcast: Broadcast) async -> TeamRecordings.Way? {
        if live.canRecord(broadcast.program, on: broadcast.channel) { return .server }
        guard TeamRecordings.Environment.recordsHere else { return nil }
        return await archive(of: broadcast.channel).map { .archive(channelId: $0) } ?? .live
    }

    private func archive(of channel: UnifiedChannel) async -> String? {
        if let known = archives[channel.id], Date().timeIntervalSince(known.askedAt) < Self.archiveAge { return known.source }
        guard !channel.archiveCopies(in: live.channels).isEmpty else { return nil }
        // Asking would cut what plays. The next pass can ask; until then the match is set to record live.
        guard !SubscriptionLine.shared.isTaken, !live.isPlayingNow(channel.sourceId), !(await live.isTakenElsewhere(channel)) else { return nil }
        let source = await ArchiveCheck.source(for: channel, in: live.channels)?.id
        archives[channel.id] = (source, Date())
        return source
    }

    // MARK: What else records

    func others(during span: DateInterval, on channelId: String, besides bookings: [MatchBooking]) -> [MatchSchedule.Other] {
        let ours = Set(bookings.compactMap(\.planId))
        let here = recorder.plans.filter { !ours.contains($0.id) && $0.archiveChannelId == nil }.compactMap { plan -> MatchSchedule.Other? in
            guard let window = plan.window(openOrNextAt: span.start), !(plan.channelId == channelId && window.start <= span.start && window.end >= span.end),
                  MatchSchedule.overlap(window, span) else { return nil }
            return .init(name: plan.title, span: window, sourceId: live.channel(withId: plan.channelId)?.sourceId)
        }
        let servers = live.scheduledRecordings.filter { recording in
            recording.isActive && recording.startTime < span.end && recording.endTime > span.start
                && !recording.isMade(on: channelId, from: span.start) && !bookings.contains { recording.records($0) }
        }
        return here + servers.map { recording in
            .init(name: recording.title, span: DateInterval(start: recording.startTime, end: max(recording.startTime, recording.endTime)),
                  sourceId: recording.channelId.flatMap(live.channel(withId:))?.sourceId)
        }
    }

    // MARK: Setting

    func book(_ broadcast: Broadcast, _ event: SportEvent, _ way: TeamRecordings.Way, margin: TimeInterval) async throws -> MatchBooking.Maker {
        switch way {
        case .server:
            do {
                return try await bookOnServer(broadcast, margin: margin)
            } catch DispatcharrDVRError.streamNotFound where TeamRecordings.Environment.recordsHere {
                // Dispatcharr reads other playlists than this one.
                return bookHere(broadcast, event, archive: await archive(of: broadcast.channel), margin: margin)
            }
        case .archive(let channelId): return bookHere(broadcast, event, archive: channelId, margin: margin)
        case .live: return bookHere(broadcast, event, archive: nil, margin: margin)
        }
    }

    private func bookOnServer(_ broadcast: Broadcast, margin: TimeInterval) async throws -> MatchBooking.Maker {
        let channel = broadcast.channel
        // Dispatcharr records the hours it is given. The others know the programme by itself.
        let isDispatcharr = channel.sourceType == .dispatcharr || live.recordsElsewhere(channel)
        let program = isDispatcharr ? broadcast.program.clipped(from: broadcast.program.startTime, to: broadcast.program.endTime.addingTimeInterval(margin)) : broadcast.program
        // Set by hand already: it is the same recording.
        if live.activeRecording(for: broadcast.program) == nil {
            guard let once = try await live.recordOptions(for: program, on: channel).first(where: { $0.scope == .single }) else {
                throw LiveTVRecordingError.notSupported
            }
            try await live.record(once, program: program, on: channel)
        }
        return .server(sourceId: live.recordsElsewhere(channel) ? live.sharedRecorder?.sourceId ?? channel.sourceId : channel.sourceId)
    }

    private func bookHere(_ broadcast: Broadcast, _ event: SportEvent, archive: String?, margin: TimeInterval) -> MatchBooking.Maker {
        let program = broadcast.program, minutes = Int((program.endTime.timeIntervalSince(program.startTime) / 60).rounded(.up))
        let plan = recorder.plan(for: program) ?? DeviceRecordingPlan(
            channelId: broadcast.channel.id, channelName: broadcast.channel.plainName, title: event.name,
            start: program.startTime, minutes: max(minutes, 1), endLateMinutes: Int(margin / 60), archiveChannelId: archive)
        recorder.schedule(plan)
        return plan.archiveChannelId == nil ? .device(planId: plan.id) : .archive(planId: plan.id)
    }

    func cancel(_ booking: MatchBooking) async {
        if let planId = booking.planId {
            if let plan = recorder.plans.first(where: { $0.id == planId }) { recorder.cancel(plan) }
        } else if let recording = live.scheduledRecordings.first(where: { $0.isActive && $0.records(booking) }) {
            try? await live.cancel(recording)
        }
    }

    func isStillSet(_ booking: MatchBooking) -> Bool? {
        if let planId = booking.planId { return recorder.plans.contains { $0.id == planId } }
        guard case .server(let sourceId) = booking.maker, live.hasSource(id: sourceId), live.recordingsIssue == nil else { return nil }
        return live.scheduledRecordings.contains { $0.isActive && $0.records(booking) }
    }
}

private extension MatchBooking {
    nonisolated var planId: String? {
        switch maker {
        case .device(let id), .archive(let id): id
        case .server: nil
        }
    }
}

private extension LiveTVScheduledRecording {
    nonisolated func isMade(on channelId: String, from start: Date) -> Bool {
        self.channelId == channelId && abs(startTime.timeIntervalSince(start)) < 120
    }

    nonisolated func records(_ booking: MatchBooking) -> Bool { isMade(on: booking.channelId, from: booking.start) }
}
