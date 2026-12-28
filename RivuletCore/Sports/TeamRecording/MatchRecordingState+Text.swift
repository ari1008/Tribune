// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// What is said of a recorded match, the same in every app.
extension MatchRecordingState {
    nonisolated var text: String {
        switch self {
        case .booked(let booking):
            switch booking.maker {
            case .server: String(localized: "Will be recorded on \(booking.channelName)")
            case .archive: String(localized: "Will be downloaded from \(booking.channelName) once it’s over")
            case .device: String(localized: "Will be recorded on \(booking.channelName), if the app is open")
            }
        case .unlisted: String(localized: "Not in your guide yet")
        case .overlaps(let names, _):
            String(localized: "Overlaps \(names.formatted(.list(type: .and))): the subscription can’t record both")
        case .declined: String(localized: "Won’t be recorded")
        case .failed(let problem): problem
        }
    }

    nonisolated var systemImage: String {
        switch self {
        case .booked: "record.circle"
        case .unlisted: "calendar.badge.clock"
        case .overlaps, .failed: "exclamationmark.triangle"
        case .declined: "circle.slash"
        }
    }

    nonisolated var needsAttention: Bool {
        switch self {
        case .overlaps, .failed: true
        case .booked, .unlisted, .declined: false
        }
    }

    /// What the viewer can change about it.
    enum Action: Sendable { case record, recordInstead, decline }

    nonisolated var actions: [Action] {
        switch self {
        case .booked: [.decline]
        case .overlaps(_, canReplace: true): [.recordInstead, .decline]
        case .overlaps(_, canReplace: false): [.decline]
        case .declined: [.record]
        case .unlisted, .failed: []
        }
    }
}

extension MatchRecordingState.Action {
    nonisolated var title: String {
        switch self {
        case .record: String(localized: "Record This Match")
        case .recordInstead: String(localized: "Record This One Instead")
        case .decline: String(localized: "Don’t Record This Match")
        }
    }

    nonisolated var systemImage: String {
        switch self {
        case .record, .recordInstead: "record.circle"
        case .decline: "xmark.circle"
        }
    }
}

extension TeamRecordings {
    func perform(_ action: MatchRecordingState.Action, on event: SportEvent) async {
        switch action {
        case .record, .recordInstead: await prefer(event)
        case .decline: await decline(event)
        }
    }

    /// The matches that wait for a choice.
    var overlapping: [SportEvent] {
        matches.filter { if case .overlaps(_, canReplace: true) = states[$0.id] { true } else { false } }
    }
}
