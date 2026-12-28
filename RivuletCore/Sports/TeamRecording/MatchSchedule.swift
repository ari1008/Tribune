// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A match set to record because one of its teams is recorded.
nonisolated struct MatchBooking: Codable, Hashable, Identifiable, Sendable {
    /// What records it.
    enum Maker: Codable, Hashable, Sendable {
        /// This device, live: the app has to be open.
        case device(planId: String)
        /// This device, from the channel's archive once the match is over: the app can be closed.
        case archive(planId: String)
        case server(sourceId: String)
    }

    /// The event's id.
    let id: String
    let name: String
    let teamIds: [String]
    let kickOff: Date
    let channelId: String
    let channelName: String
    let sourceId: String
    /// The programme's hours, as the guide gave them.
    let start: Date
    let end: Date
    let maker: Maker

    var span: DateInterval { DateInterval(start: start, end: max(start, end)) }

    /// Whether the guide has moved the programme since.
    func isMoved(from program: UnifiedProgram) -> Bool {
        abs(start.timeIntervalSince(program.startTime)) > 120 || abs(end.timeIntervalSince(program.endTime)) > 120
    }
}

/// What becomes of a recorded team's coming match.
nonisolated enum MatchRecordingState: Equatable, Sendable {
    case booked(MatchBooking)
    /// No channel of the guide shows it yet.
    case unlisted
    /// Others have the subscription's streams at that time. `canReplace`: they are matches too, so this one can take their place.
    case overlaps(with: [String], canReplace: Bool)
    /// The viewer doesn't want this one.
    case declined
    case failed(String)
}

/// Which matches can be recorded when a subscription gives few streams at a time.
nonisolated enum MatchSchedule {
    struct Entry: Sendable {
        enum Rank: Int, Comparable, Sendable {
            /// The viewer picked it over the others, it was already set, or neither.
            case preferred, booked, found
            static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
        }

        let id: String
        let name: String
        let span: DateInterval
        let sourceId: String
        /// How many streams its source gives at a time.
        let limit: Int
        /// False when it is fetched later, from an archive.
        var usesStream = true
        var rank = Rank.found
        /// What else is set to record around it.
        var others: [Other] = []
    }

    /// A recording that isn't a team's match. `sourceId` is nil when unknown: it may be any.
    struct Other: Hashable, Sendable {
        let name: String
        let span: DateInterval
        let sourceId: String?
    }

    enum Verdict: Equatable, Sendable {
        case record
        case overlaps(with: [String], canReplace: Bool)
    }

    static func verdicts(on entries: [Entry]) -> [String: Verdict] {
        var verdicts: [String: Verdict] = [:]
        var taken: [Other] = []
        for entry in entries.sorted(by: { ($0.rank, $0.span.start, $0.id) < ($1.rank, $1.span.start, $1.id) }) {
            guard entry.usesStream else {
                verdicts[entry.id] = .record
                continue
            }
            let fixed = rivals(of: entry, among: entry.others), matches = rivals(of: entry, among: taken)
            if peak(of: fixed + matches, during: entry.span) < entry.limit {
                verdicts[entry.id] = .record
                taken.append(Other(name: entry.name, span: entry.span, sourceId: entry.sourceId))
            } else {
                verdicts[entry.id] = .overlaps(with: (matches + fixed).map(\.name),
                                               canReplace: peak(of: fixed, during: entry.span) < entry.limit)
            }
        }
        return verdicts
    }

    private static func rivals(of entry: Entry, among recordings: [Other]) -> [Other] {
        recordings.filter { ($0.sourceId == nil || $0.sourceId == entry.sourceId) && overlap($0.span, entry.span) }
    }

    /// One that ends as the other starts is no trouble.
    static func overlap(_ first: DateInterval, _ second: DateInterval) -> Bool {
        first.start < second.end && second.start < first.end
    }

    /// The most that run at once. It is reached when one of them starts, or at the start of `span`.
    private static func peak(of others: [Other], during span: DateInterval) -> Int {
        ([span.start] + others.map(\.span.start).filter { $0 > span.start && $0 < span.end })
            .map { moment in others.count { $0.span.start <= moment && moment < $0.span.end } }.max() ?? 0
    }

    /// How much longer than its programme a match may record: matches run late. Less when another follows.
    static func margin(after span: DateInterval, before starts: [Date]) -> TimeInterval {
        let next = starts.filter { $0 >= span.end }.min().map { $0.timeIntervalSince(span.end) }
        return min(latest, next ?? latest)
    }

    private static let latest: TimeInterval = 15 * 60
}
