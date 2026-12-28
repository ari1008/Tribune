// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class TeamRecordingsTests: XCTestCase {
    private let suite = "TeamRecordingsTests"
    private var defaults: UserDefaults!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var events: [SportEvent] = []
    private var shown: [String: [Broadcast]] = [:]
    private var ways: [String: TeamRecordings.Way] = [:]
    private var set: [String] = []
    private var cancelled: [String] = []
    private var problem: Error?

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func recordings() -> TeamRecordings {
        TeamRecordings(store: TeamRecordingStore(defaults: defaults), environment: .init(
            matches: { [unowned self] team in events.filter { $0.involves(team.id) } },
            broadcasts: { [unowned self] _ in shown },
            way: { [unowned self] in ways[$0.channel.id] ?? .live },
            limit: { _ in 1 },
            others: { _, _, _ in [] },
            book: { [unowned self] _, event, way, _ in
                if let problem { throw problem }
                set.append(event.id)
                return if case .archive = way { .archive(planId: event.id) } else { .device(planId: event.id) }
            },
            cancel: { [unowned self] booking in
                set.removeAll { $0 == booking.id }
                cancelled.append(booking.id)
            },
            isStillSet: { [unowned self] in set.contains($0.id) },
            now: { [unowned self] in now }))
    }

    private func team(_ name: String) -> SportTeam {
        SportTeam(id: name, competitionId: "ligue-1", name: name, shortName: name, logo: nil, color: nil)
    }

    /// A match in `hours`, on a channel of its own unless `isListed` is false.
    private func add(_ home: String, _ away: String, in hours: Double, state: SportEvent.State = .scheduled,
                     origin: Broadcast.Origin = .guide, isListed: Bool = true) {
        let id = "\(home)-\(away)", start = now.addingTimeInterval(hours * 3600)
        let event = SportEvent(id: id, competitionId: "ligue-1", title: nil, stage: nil, start: start, state: state, clock: nil,
                               sides: [home, away].map { .init(team: team($0)) }, isRace: false)
        events = events.filter { $0.id != id } + [event]
        let channel = UnifiedChannel(id: "on \(id)", sourceType: .xtream, sourceId: "s", name: "FR| \(id)")
        let program = UnifiedProgram(id: id, channelId: channel.id, title: id, startTime: start, endTime: start.addingTimeInterval(7200))
        shown[id] = isListed ? [Broadcast(channel: channel, program: program, language: .french, origin: origin)] : nil
    }

    private func isBooked(_ state: MatchRecordingState?) -> Bool { if case .booked = state { true } else { false } }

    func test_nothingIsRecordedUntilATeamIsSwitchedOn() async {
        add("PSG", "OM", in: 24)
        let recordings = recordings()
        await recordings.refresh()
        XCTAssertEqual(set, [])
        await recordings.set(team("PSG"), isRecorded: true)
        XCTAssertEqual(set, ["PSG-OM"])
        XCTAssertTrue(isBooked(recordings.states["PSG-OM"]))
    }

    func test_eachMatchIsSetOnce_andNewOnesAsTheGuideListsThem() async {
        add("PSG", "OM", in: 24)
        add("Lens", "PSG", in: 96, isListed: false)
        let recordings = recordings()
        await recordings.set(team("PSG"), isRecorded: true)
        XCTAssertEqual(recordings.states["Lens-PSG"], .unlisted)
        add("Lens", "PSG", in: 96)
        await recordings.refresh()
        XCTAssertEqual(set, ["PSG-OM", "Lens-PSG"])
    }

    func test_startedFarOrOnlyAnnouncedMatchesAreNotSet() async {
        add("PSG", "OM", in: -1, state: .live)
        add("PSG", "Lens", in: 24 * 9)
        add("PSG", "Lyon", in: 24, origin: .announced)
        await recordings().set(team("PSG"), isRecorded: true)
        XCTAssertEqual(set, [])
    }

    func test_twoAtOnce_oneIsSet_andTheViewerCanSwap() async throws {
        add("PSG", "OM", in: 24)
        add("Lens", "Lyon", in: 25)
        let recordings = recordings()
        await recordings.set(team("PSG"), isRecorded: true)
        await recordings.set(team("Lens"), isRecorded: true)
        XCTAssertEqual(recordings.states["Lens-Lyon"], .overlaps(with: ["PSG – OM"], canReplace: true))
        XCTAssertEqual(recordings.overlapping.map(\.id), ["Lens-Lyon"])
        await recordings.perform(.recordInstead, on: try XCTUnwrap(events.last))
        XCTAssertEqual(set, ["Lens-Lyon"])
        XCTAssertEqual(recordings.states["PSG-OM"], .overlaps(with: ["Lens – Lyon"], canReplace: true))
        // And back again.
        await recordings.perform(.recordInstead, on: try XCTUnwrap(events.first))
        XCTAssertEqual(set, ["PSG-OM"])
    }

    func test_anArchivedMatchTakesNoPlace() async {
        add("PSG", "OM", in: 24)
        add("PSG", "Lyon", in: 25)
        ways["on PSG-Lyon"] = .archive(channelId: "a")
        await recordings().set(team("PSG"), isRecorded: true)
        XCTAssertEqual(set.sorted(), ["PSG-Lyon", "PSG-OM"])
    }

    func test_oneCancelledByHandIsNotSetAgain_untilAsked() async throws {
        add("PSG", "OM", in: 24)
        let recordings = recordings()
        await recordings.set(team("PSG"), isRecorded: true)
        set = []
        await recordings.refresh()
        XCTAssertEqual(set, [])
        XCTAssertEqual(recordings.states["PSG-OM"], .declined)
        await recordings.perform(.record, on: try XCTUnwrap(events.first))
        XCTAssertEqual(set, ["PSG-OM"])
    }

    func test_aMovedMatchIsSetAgain_aPostponedOneDropped() async {
        add("PSG", "OM", in: 24)
        let recordings = recordings()
        await recordings.set(team("PSG"), isRecorded: true)
        add("PSG", "OM", in: 27)
        await recordings.refresh()
        XCTAssertEqual(cancelled, ["PSG-OM"])
        XCTAssertEqual(set, ["PSG-OM"])
        XCTAssertEqual(recordings.store.bookings.first?.start, now.addingTimeInterval(27 * 3600))
        add("PSG", "OM", in: 27, state: .postponed)
        await recordings.refresh()
        XCTAssertEqual(set, [])
    }

    func test_aSourceThatDoesNotAnswerChangesNothing() async {
        add("PSG", "OM", in: 24)
        let recordings = recordings()
        await recordings.set(team("PSG"), isRecorded: true)
        (events, shown) = ([], [:])
        await recordings.refresh()
        XCTAssertEqual(set, ["PSG-OM"])
    }

    func test_switchedOff_itsMatchesAreCancelled_butNotTheOtherTeams() async {
        add("PSG", "OM", in: 24)
        add("PSG", "Lens", in: 48)
        let recordings = recordings()
        await recordings.set(team("PSG"), isRecorded: true)
        await recordings.set(team("Lens"), isRecorded: true)
        await recordings.set(team("PSG"), isRecorded: false)
        XCTAssertEqual(set, ["PSG-Lens"])
    }

    func test_aFailureIsSaid_andTriedAgain() async {
        add("PSG", "OM", in: 24)
        problem = DispatcharrDVRError.unreachable
        let recordings = recordings()
        await recordings.set(team("PSG"), isRecorded: true)
        XCTAssertEqual(recordings.states["PSG-OM"], .failed(DispatcharrDVRError.unreachable.localizedDescription))
        problem = nil
        await recordings.refresh()
        XCTAssertEqual(set, ["PSG-OM"])
    }

    func test_choicesOutliveTheApp() async {
        add("PSG", "OM", in: 24)
        await recordings().set(team("PSG"), isRecorded: true)
        let later = recordings()
        XCTAssertTrue(later.records(team("PSG")))
        await later.refresh()
        XCTAssertEqual(set, ["PSG-OM"])
    }

    // MARK: Days ahead

    func test_aMatchPastTheLoadedGuideIsLookedForInTheSources_once() async throws {
        add("Lens", "Lyon", in: 72)
        let event = try XCTUnwrap(events.first), start = event.start
        let channel = UnifiedChannel(id: "c", sourceType: .xtream, sourceId: "s", name: "FR| Arena")
        let program = UnifiedProgram(id: "p", channelId: "c", title: "Football : Lens - Lyon", startTime: start, endTime: start.addingTimeInterval(7200))
        var asked: [DateInterval] = []
        let finder = MatchFinder(guide: .init(channels: { [channel] }, loadedThrough: { [now] in now.addingTimeInterval(86_400) },
                                              loaded: { _ in [:] }, listings: { asked.append(DateInterval(start: $0, end: $1)); return ["c": [program]] }))
        for _ in 0..<2 {
            let found = await finder.broadcasts(of: [event])
            XCTAssertEqual(found[event.id]?.map(\.program.id), ["p"])
        }
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(try XCTUnwrap(asked.first).contains(start))
        // The loaded guide is enough for a near one.
        add("PSG", "OM", in: 3)
        _ = await finder.broadcasts(of: [try XCTUnwrap(events.last)])
        XCTAssertEqual(asked.count, 1)
    }

    // MARK: The start

    private func booking(in seconds: TimeInterval, maker: MatchBooking.Maker = .device(planId: "p")) -> MatchBooking {
        MatchBooking(id: "m", name: "PSG – OM", teamIds: [], kickOff: now, channelId: "c", channelName: "C", sourceId: "s",
                     start: now.addingTimeInterval(seconds), end: now.addingTimeInterval(seconds + 7200), maker: maker)
    }

    /// What happened, in order.
    private func look(at booking: MatchBooking, use: MatchStartWatch.Use?, answer: Bool, times: Int = 1) async -> [String] {
        var log: [String] = []
        let watch = MatchStartWatch(environment: .init(
            bookings: { [booking] }, use: { _ in use },
            ask: { _ in log.append("asked"); return answer },
            stopPlaying: { log.append("stopped") }, decline: { _ in log.append("declined") },
            now: { [now] in now }))
        for _ in 0..<times { await watch.look() }
        return log
    }

    func test_aMatchAboutToStartAsksOnce_whoeverHasTheStream() async {
        let match = booking(in: 60)
        let taken = await look(at: match, use: .here, answer: true, times: 2)
        XCTAssertEqual(taken, ["asked", "stopped"])
        let kept = await look(at: match, use: .here, answer: false)
        XCTAssertEqual(kept, ["asked", "declined"])
        let elsewhere = await look(at: match, use: .elsewhere, answer: true)
        XCTAssertEqual(elsewhere, ["asked"])
        let free = await look(at: match, use: nil, answer: true)
        XCTAssertEqual(free, [])
    }

    func test_aFarMatch_orAnArchivedOne_asksNothing() async {
        let far = await look(at: booking(in: 600), use: .here, answer: true)
        XCTAssertEqual(far, [])
        let archived = await look(at: booking(in: 60, maker: .archive(planId: "p")), use: .here, answer: true)
        XCTAssertEqual(archived, [])
    }

    func test_withNoAnswerTheMatchTakesTheStream() async {
        var stopped = false
        let watch = MatchStartWatch(environment: .init(
            bookings: { [match = booking(in: 5.1)] in [match] }, use: { _ in .here },
            ask: { await $0.ask {} }, stopPlaying: { stopped = true }, decline: { _ in }, now: { [now] in now }))
        await watch.look()
        XCTAssertTrue(stopped)
    }
}
