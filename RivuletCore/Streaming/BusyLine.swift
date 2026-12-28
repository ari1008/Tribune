// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Why nothing plays when every stream a source allows is in use, and what the viewer can do about it.
nonisolated struct BusyLine: Equatable, Sendable {
    /// What has the streams, as far as this device can tell.
    enum Holder: Equatable, Sendable {
        case recordingHere
        case recordingOnServer(title: String, until: Date)
        case anotherDevice
    }

    var title = String(localized: "The Line Is Taken")
    let message: String

    /// The source refused a stream.
    init(source: String, limit: Int, holder: Holder) {
        message = switch holder {
        case .recordingHere:
            String(localized: "A recording on this device is using \(source). Wait for it to end or stop it, then try again.")
        case .recordingOnServer(let title, let end):
            String(localized: "Dispatcharr is recording \(title) with \(source) until \(end.formatted(.dateTime.hour().minute())). Wait for it to end or stop it, then try again.")
        case .anotherDevice where limit == 1:
            String(localized: "\(source) plays on one device at a time, and it is in use. Stop it on the other device, then try again. If you have just closed a channel, wait a few seconds.")
        case .anotherDevice:
            String(localized: "\(source) allows \(limit) streams at a time, and all are in use. Stop one of them, then try again. If you have just closed a channel, wait a few seconds.")
        }
    }

    /// Nothing was started: that may stop what plays on another device.
    init(source: String, beforeStarting title: String) {
        message = String(localized: "\(source) is already playing on another device, and that is all it allows. Starting \(title) may stop it there.")
    }

    /// A tuner box or Dispatcharr has none free.
    private init(tuners message: String) {
        title = String(localized: "Couldn't Play")
        self.message = message
    }

    static var tuners: BusyLine { BusyLine(tuners: String(localized: "All tuners are busy. Stop another stream and try again.")) }

    /// Asked once `url` has failed to play: nil when a full line is not the reason. `address` is the title's own address,
    /// which names the panel. A panel can still count a stream closed a moment ago, so a full one is asked again.
    static func refusing(_ url: URL, headers: [String: String], panel address: URL?, source: String, holder: Holder,
                         settling: Duration = .seconds(2), session: URLSession = .shared) async -> BusyLine? {
        switch await LiveTunerBusy.refusal(of: url, headers: headers, session: session) {
        case nil: return nil
        case .noTuner: return .tuners
        case .other: break
        }
        guard let account = address.flatMap(XtreamStream.init)?.account else { return nil }
        let service = XtreamService(account: account, session: session)
        guard let use = await service.streamsInUse(), use.isFull else { return nil }
        try? await Task.sleep(for: settling)
        guard !Task.isCancelled, let use = await service.streamsInUse(), use.isFull else { return nil }
        return BusyLine(source: source, limit: use.limit, holder: holder)
    }
}

/// How many streams of a subscription are open, on every device.
nonisolated struct StreamsInUse: Equatable, Sendable {
    let open: Int
    let limit: Int
    var isFull: Bool { open >= limit }
}

nonisolated extension XtreamService {
    /// Asked each time. A panel slow to answer holds nothing up: nil then, as when it does not say.
    func streamsInUse() async -> StreamsInUse? {
        let info = await withTaskGroup(of: XtreamAccountInfo?.self) { group in
            group.addTask { try? await self.verify() }
            group.addTask {
                try? await Task.sleep(for: .seconds(3))
                return nil
            }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
        guard let info, let open = info.activeConnections, let limit = info.maxConnections, limit > 0 else { return nil }
        return StreamsInUse(open: open, limit: limit)
    }
}
