// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// Sets the coming matches of the recorded teams to record, as the guide comes to list them. Nothing is recorded
/// until a team is switched on.
@MainActor
final class TeamRecordings: ObservableObject {
    /// How a programme can be recorded.
    enum Way: Hashable, Sendable {
        case server
        /// From the archive of this channel, once over.
        case archive(channelId: String)
        case live
    }

    /// What a pass needs from the app, replaceable in tests.
    struct Environment {
        /// The matches of a team, in any state.
        var matches: (SportTeam) async -> [SportEvent]
        var broadcasts: ([SportEvent]) async -> [String: [Broadcast]]
        /// Nil when nothing here can record it.
        var way: (Broadcast) async -> Way?
        /// The streams a channel's subscription gives at a time.
        var limit: (_ channelId: String) async -> Int
        /// What else is set to record during a programme's hours, less that programme on that channel and the bookings given.
        var others: (DateInterval, _ channelId: String, [MatchBooking]) -> [MatchSchedule.Other]
        /// Sets it to record, `margin` past its end.
        var book: (Broadcast, SportEvent, Way, _ margin: TimeInterval) async throws -> MatchBooking.Maker
        var cancel: (MatchBooking) async -> Void
        /// Nil when nobody can tell now: a server that is off.
        var isStillSet: (MatchBooking) -> Bool?
        /// Reads again what the servers have.
        var update: () async -> Void = {}
        var now: () -> Date = Date.init
    }

    static let shared = TeamRecordings(store: TeamRecordingStore(), environment: .app)
    /// Guides rarely go further.
    static let horizon: TimeInterval = 7 * 86_400

    /// The coming matches of the recorded teams, soonest first.
    @Published private(set) var matches: [SportEvent] = []
    @Published private(set) var states: [String: MatchRecordingState] = [:]
    @Published private(set) var isRefreshing = false

    let store: TeamRecordingStore
    private let environment: Environment
    private var pass: Task<Void, Never>?
    private var asksAgain = false

    init(store: TeamRecordingStore, environment: Environment) {
        self.store = store
        self.environment = environment
    }

    // MARK: Choices

    func records(_ team: SportTeam) -> Bool { store.records(team) }

    func set(_ team: SportTeam, isRecorded: Bool) async {
        objectWillChange.send()
        store.set(team, isRecorded: isRecorded)
        if !isRecorded {
            let kept = Set(store.teams.map(\.id))
            for booking in store.bookings where booking.start > environment.now() && kept.isDisjoint(with: booking.teamIds) {
                await cancel(booking)
            }
        }
        await refresh()
    }

    func decline(_ event: SportEvent) async { await decline(event.id, kickOff: event.start) }

    func decline(_ booking: MatchBooking) async { await decline(booking.id, kickOff: booking.kickOff) }

    private func decline(_ eventId: String, kickOff: Date) async {
        store.choose(.declined, for: eventId, kickOff: kickOff)
        if let booking = store.bookings.first(where: { $0.id == eventId }) { await cancel(booking) }
        states[eventId] = .declined
        await refresh()
    }

    /// Records `event` whatever other match it overlaps, or takes back a refusal.
    func prefer(_ event: SportEvent) async {
        if case .overlaps = states[event.id] {
            // Of two that were picked, the last one counts.
            for other in matches where other.id != event.id && store.choice(for: other.id) == .preferred {
                store.choose(nil, for: other)
            }
            store.choose(.preferred, for: event)
        } else {
            store.choose(nil, for: event)
        }
        await refresh()
    }

    // MARK: Pass

    /// Looks for new matches, and drops what has moved. Asked during a pass, another follows it.
    func refresh() async {
        if let pass {
            asksAgain = true
            return await pass.value
        }
        let task = Task {
            repeat {
                asksAgain = false
                await run()
            } while asksAgain
            pass = nil
        }
        pass = task
        await task.value
    }

    private func run() async {
        let now = environment.now()
        store.prune(at: now)
        guard !store.teams.isEmpty || !store.bookings.isEmpty else {
            (matches, states) = ([], [:])
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        await environment.update()
        let found = await comingMatches(after: now)
        await dropStale(found, now: now)
        let events = found.values.filter { $0.state == .scheduled }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        let broadcasts = await environment.broadcasts(events)
        for booking in store.bookings where booking.start > now && isMoved(booking, in: broadcasts) { await cancel(booking) }
        let states = await settle(events, broadcasts, now: now)
        // A match already under way keeps what is said of it.
        let running = store.bookings.filter { $0.start <= now || states[$0.id] == nil }.map { ($0.id, MatchRecordingState.booked($0)) }
        self.states = states.merging(running) { $1 }
        matches = events
    }

    private func comingMatches(after now: Date) async -> [String: SportEvent] {
        var found: [String: SportEvent] = [:]
        for team in store.teams {
            for event in await environment.matches(team)
            where event.hasTime && event.start > now && event.start < now.addingTimeInterval(Self.horizon) {
                found[event.id] = event
            }
        }
        return found
    }

    /// Follows what changed outside: a recording cancelled by hand, a match put off.
    private func dropStale(_ found: [String: SportEvent], now: Date) async {
        for booking in store.bookings where booking.start > now {
            if environment.isStillSet(booking) == false {
                store.remove(booking)
                store.choose(.declined, for: booking.id, kickOff: booking.kickOff)
            } else if let event = found[booking.id], event.state != .scheduled || abs(event.start.timeIntervalSince(booking.kickOff)) > 900 {
                await cancel(booking)
            }
        }
    }

    private func isMoved(_ booking: MatchBooking, in broadcasts: [String: [Broadcast]]) -> Bool {
        guard let program = broadcasts[booking.id]?.first(where: { $0.channel.id == booking.channelId })?.program else { return false }
        return booking.isMoved(from: program)
    }

    private struct Candidate {
        let event: SportEvent
        let broadcast: Broadcast
        let way: Way

        var span: DateInterval {
            let program = broadcast.program
            return DateInterval(start: program.startTime, end: max(program.startTime, program.endTime))
        }
    }

    private func settle(_ events: [SportEvent], _ broadcasts: [String: [Broadcast]], now: Date) async -> [String: MatchRecordingState] {
        var states: [String: MatchRecordingState] = [:]
        var candidates: [String: Candidate] = [:]
        var entries: [MatchSchedule.Entry] = []
        let bookings = store.bookings
        for booking in bookings {
            // One under way is not stopped for another.
            let isPreferred = booking.start <= now || store.choice(for: booking.id) == .preferred
            var entry = MatchSchedule.Entry(id: booking.id, name: booking.name, span: booking.span, sourceId: booking.sourceId,
                                            limit: await environment.limit(booking.channelId), rank: isPreferred ? .preferred : .booked,
                                            others: environment.others(booking.span, booking.channelId, bookings))
            if case .archive = booking.maker { entry.usesStream = false }
            entries.append(entry)
        }
        for event in events where !bookings.contains(where: { $0.id == event.id }) {
            guard store.choice(for: event.id) != .declined else {
                states[event.id] = .declined
                continue
            }
            guard let candidate = await candidate(for: event, on: broadcasts[event.id] ?? []) else {
                states[event.id] = .unlisted
                continue
            }
            let channel = candidate.broadcast.channel, span = candidate.span
            candidates[event.id] = candidate
            var entry = MatchSchedule.Entry(id: event.id, name: event.name, span: span, sourceId: channel.sourceId,
                                            limit: await environment.limit(channel.id),
                                            rank: store.choice(for: event.id) == .preferred ? .preferred : .found,
                                            others: environment.others(span, channel.id, bookings))
            if case .archive = candidate.way { entry.usesStream = false }
            entries.append(entry)
        }

        let verdicts = MatchSchedule.verdicts(on: entries)
        // What gives way goes first: a server can refuse two at once.
        for booking in bookings where booking.start > now {
            guard case .overlaps(let names, let canReplace) = verdicts[booking.id] else { continue }
            // Beside a recording made by hand it stays set: the viewer decides.
            if canReplace { await cancel(booking) }
            states[booking.id] = .overlaps(with: names, canReplace: canReplace)
        }
        let starts = entries.filter { verdicts[$0.id] == .record }.map(\.span.start) + entries.flatMap(\.others).map(\.span.start)
        for (id, candidate) in candidates.sorted(by: { $0.value.event.start < $1.value.event.start }) {
            switch verdicts[id] {
            case .record: states[id] = await book(candidate, before: starts)
            case .overlaps(let names, let canReplace): states[id] = .overlaps(with: names, canReplace: canReplace)
            case nil: break
            }
        }
        return states
    }

    /// The best channel that can be recorded. One only announced by its broadcaster has no hours to trust.
    private func candidate(for event: SportEvent, on broadcasts: [Broadcast]) async -> Candidate? {
        for broadcast in broadcasts where broadcast.origin != .announced {
            if let way = await environment.way(broadcast) { return Candidate(event: event, broadcast: broadcast, way: way) }
        }
        return nil
    }

    private func book(_ candidate: Candidate, before starts: [Date]) async -> MatchRecordingState {
        let (event, broadcast) = (candidate.event, candidate.broadcast), program = broadcast.program
        do {
            let maker = try await environment.book(broadcast, event, candidate.way, MatchSchedule.margin(after: candidate.span, before: starts))
            let booking = MatchBooking(id: event.id, name: event.name, teamIds: event.sides.map(\.team.id), kickOff: event.start,
                                       channelId: broadcast.channel.id, channelName: broadcast.channel.plainName,
                                       sourceId: broadcast.channel.sourceId, start: program.startTime, end: program.endTime, maker: maker)
            store.add(booking)
            return .booked(booking)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func cancel(_ booking: MatchBooking) async {
        store.remove(booking)
        await environment.cancel(booking)
    }
}
