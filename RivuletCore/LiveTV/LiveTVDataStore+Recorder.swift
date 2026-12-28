// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Recording an IPTV subscription on a Dispatcharr server. The server opens a stream of the same subscription, and
/// many allow only one at a time: what is recorded and what is watched then get in each other's way.
extension LiveTVDataStore {

    /// For a channel with nothing in the guide: from now, for this long.
    static var durationOptions: [LiveTVRecordOption] {
        [30, 60, 120, 180].map { minutes in
            LiveTVRecordOption(id: "minutes-\(minutes)",
                               title: Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide)),
                               scope: .single, payload: String(minutes))
        }
    }

    /// Whether `channel` is recorded by a server other than the one it is watched from.
    func recordsElsewhere(_ channel: UnifiedChannel) -> Bool {
        guard let sharedRecorder, channel.xtreamStreamId != nil else { return false }
        return sharedRecorder.sourceId != channel.sourceId
    }

    /// The label of `channel`'s Record button.
    func recordTitle(for channel: UnifiedChannel) -> String {
        recordsElsewhere(channel) ? String(localized: "Record on Dispatcharr") : String(localized: "Record")
    }

    /// What to know before recording `program`, or `channel` from now on, over a subscription with one stream.
    func recordingNotice(for program: UnifiedProgram?, on channel: UnifiedChannel, isPlaying: Bool) async -> String? {
        guard recordsElsewhere(channel), await streamLimit(ofSource: channel.sourceId) == 1 else { return nil }
        let now = Date()
        let start = max(program?.startTime ?? now, now)
        let end = program?.endTime ?? now.addingTimeInterval(3 * 3600)
        var lines = [String(localized: "While this records, no other channel, film or series of this subscription can play.")]
        if isPlaying, start <= now {
            lines.append(String(localized: "It starts now: what is playing from this subscription will be cut, or has to be stopped."))
        }
        if let other = scheduledRecordings.first(where: {
            $0.isActive && $0.startTime < end && $0.endTime > start && uses($0, source: channel.sourceType, channel.sourceId)
        }) {
            let time = Date.FormatStyle.dateTime.hour().minute()
            lines.append(String(localized: "\(other.title) is also set to record, from \(other.startTime.formatted(time)) to \(other.endTime.formatted(time)). They can't both record at the same time."))
        }
        return lines.joined(separator: "\n\n")
    }

    /// The recording in progress that watching `channel` may stop. Known recordings answer at once when nothing is
    /// being made; otherwise the server gets a moment to say that it still is.
    func recordingAtRisk(watching channel: UnifiedChannel) async -> LiveTVScheduledRecording? {
        guard recordsElsewhere(channel) else { return nil }
        let asked = Date()
        let isRecent = asked.timeIntervalSince(recordingsCheckedAt) < 15
        if !isRecent { Task { await refreshScheduledRecordings() } }
        guard running(on: channel) != nil else { return nil }
        while !isRecent, recordingsCheckedAt < asked, Date().timeIntervalSince(asked) < 1.5, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard let recording = running(on: channel), !recordingsPutAtRisk.contains(recording.id),
              await streamLimit(ofSource: channel.sourceId) == 1 else { return nil }
        return recording
    }

    /// The recording this device is making that watching `channel` may stop.
    private func recordingHereAtRisk(watching channel: UnifiedChannel) async -> DeviceRecording? {
        let recorder = DeviceRecorder.shared
        guard recorder.runningSources.contains(channel.sourceId),
              let recording = recorder.recordings.first(where: { $0.status == .recording && !recordingsPutAtRisk.contains($0.id) }),
              await streamLimit(ofSource: channel.sourceId) == 1 else { return nil }
        return recording
    }

    /// Whether other devices have every stream of `channel`'s subscription. What this one holds does not count:
    /// a channel it just left, a recording or a download.
    func isTakenElsewhere(_ channel: UnifiedChannel) async -> Bool {
        let source = channel.sourceId, line = SubscriptionLine.shared
        guard !channel.sourceType.followsServer, !isPlayingHere(source), !line.mayBeOurs(),
              let use = await streamsInUse(ofSource: source) else { return false }
        let ours = DeviceRecorder.shared.runningSources.count { $0 == source } + (line.isLent() ? 1 : 0)
        return use.open - ours >= use.limit
    }

    /// Asks before `channel` puts a recording at risk, or cuts someone who is watching the same subscription elsewhere.
    /// False when the viewer would rather not.
    func mayStart(_ channel: UnifiedChannel, ask: (LiveStartQuestion) async -> Bool) async -> Bool {
        if let recording = await recordingHereAtRisk(watching: channel) {
            guard await ask(LiveStartQuestion(riskingRecordingHere: recording.title, watching: channel)) else { return false }
            recordingsPutAtRisk.insert(recording.id)
            return true
        }
        guard let recording = await recordingAtRisk(watching: channel) else {
            guard await isTakenElsewhere(channel) else { return true }
            return await ask(LiveStartQuestion(cutting: BusyLine(source: name(ofSource: channel.sourceId), beforeStarting: channel.plainName)))
        }
        guard await ask(LiveStartQuestion(risking: recording, watching: channel)) else { return false }
        recordingsPutAtRisk.insert(recording.id)
        return true
    }

    /// The same, for a player that shows it in place of the picture: nil when `title` can start at once.
    func lineTaken(before title: String, on channel: UnifiedChannel) async -> BusyLine? {
        guard await isTakenElsewhere(channel) else { return nil }
        return BusyLine(source: name(ofSource: channel.sourceId), beforeStarting: title)
    }

    /// Asked once `url` has failed to play: the reason, when every stream of `channel`'s source is in use.
    func busyLine(refusing url: URL, of channel: UnifiedChannel) async -> BusyLine? {
        guard !channel.sourceType.followsServer else { return nil }
        let holder: BusyLine.Holder = if DeviceRecorder.shared.runningSources.contains(channel.sourceId) {
            .recordingHere
        } else if let recording = running(on: channel) {
            .recordingOnServer(title: recording.title, until: recording.endTime)
        } else {
            .anotherDevice
        }
        return await BusyLine.refusing(url, headers: LiveTVClientIdentity.streamHeaders(for: channel), panel: channel.streamURL,
                                       source: name(ofSource: channel.sourceId), holder: holder)
    }

    /// Before a film or an episode of a subscription: whether another device has the stream it needs. `url` is the
    /// film's own address, which names the panel. What this device holds does not count.
    func lineTaken(beforeFilm title: String, at url: URL, from provider: any MediaProvider, line: SubscriptionLine? = nil,
                   session: URLSession = .shared) async -> BusyLine? {
        let line = line ?? .shared
        guard provider.opensOneStream, !line.mayBeOurs(), !line.isLent(), !hasPlayedHereLately,
              let account = XtreamStream(live: url)?.account,
              await XtreamService(account: account, session: session).streamsInUse()?.isFull == true else { return nil }
        return BusyLine(source: provider.displayName, beforeStarting: title)
    }

    /// Asked once a film has failed to play: the reason, when every stream of its subscription is in use.
    func busyLine(refusingFilm url: URL, headers: [String: String], from provider: any MediaProvider) async -> BusyLine? {
        guard provider.opensOneStream else { return nil }
        return await BusyLine.refusing(url, headers: headers, panel: url, source: provider.displayName,
                                       holder: DeviceRecorder.shared.runningSources.isEmpty ? .anotherDevice : .recordingHere)
    }

    private func name(ofSource id: String) -> String {
        sources.first { $0.id == id }?.displayName ?? String(localized: "This subscription")
    }

    private func running(on channel: UnifiedChannel) -> LiveTVScheduledRecording? {
        scheduledRecordings.first { $0.isRunning() && uses($0, source: channel.sourceType, channel.sourceId) }
    }

    /// Whether the shared recorder makes `recording` from this source. One whose channel isn't known may.
    private func uses(_ recording: LiveTVScheduledRecording, source type: LiveTVSourceType, _ sourceId: String) -> Bool {
        guard recording.sourceId == sharedRecorder?.sourceId else { return false }
        return recording.channelId?.hasPrefix(UnifiedChannel.makeId(sourceType: type, sourceId: sourceId, channelId: "")) ?? true
    }
}
