// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The teams whose matches this device records, what it set for them, and what the viewer chose match by match.
/// It stays on the device: two of them recording the same match would take two streams.
@MainActor
final class TeamRecordingStore {
    nonisolated static let storageKey = "sportTeamRecordings"

    nonisolated enum Choice: String, Codable, Sendable { case preferred, declined }

    private nonisolated struct Saved: Codable {
        struct Chosen: Codable {
            let choice: Choice
            let kickOff: Date
        }

        var teams: [SportTeam] = []
        var bookings: [MatchBooking] = []
        var choices: [String: Chosen] = [:]
    }

    private var saved: Saved {
        didSet { defaults.set(try? JSONEncoder().encode(saved), forKey: Self.storageKey) }
    }
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saved = defaults.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    var teams: [SportTeam] { saved.teams }
    var bookings: [MatchBooking] { saved.bookings }

    func records(_ team: SportTeam) -> Bool { saved.teams.contains(team) }

    func set(_ team: SportTeam, isRecorded: Bool) {
        guard records(team) != isRecorded else { return }
        if isRecorded { saved.teams.append(team) } else { saved.teams.removeAll { $0 == team } }
    }

    func add(_ booking: MatchBooking) { saved.bookings = saved.bookings.filter { $0.id != booking.id } + [booking] }
    func remove(_ booking: MatchBooking) { saved.bookings.removeAll { $0.id == booking.id } }

    func choice(for eventId: String) -> Choice? { saved.choices[eventId]?.choice }

    func choose(_ choice: Choice?, for event: SportEvent) { choose(choice, for: event.id, kickOff: event.start) }

    func choose(_ choice: Choice?, for eventId: String, kickOff: Date) {
        saved.choices[eventId] = choice.map { .init(choice: $0, kickOff: kickOff) }
    }

    /// Forgets the matches that are over.
    func prune(at now: Date) {
        let day: TimeInterval = 86_400
        if saved.bookings.contains(where: { $0.end < now }) { saved.bookings.removeAll { $0.end < now } }
        let old = saved.choices.filter { $0.value.kickOff < now.addingTimeInterval(-day) }
        if !old.isEmpty { old.keys.forEach { saved.choices[$0] = nil } }
    }
}
