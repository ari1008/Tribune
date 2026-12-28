// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

final class MatchScheduleTests: XCTestCase {
    private let evening = Date(timeIntervalSince1970: 1_800_000_000)

    private func span(_ from: Double, _ to: Double) -> DateInterval {
        DateInterval(start: evening.addingTimeInterval(from * 3600), end: evening.addingTimeInterval(to * 3600))
    }

    private func entry(_ id: String, _ from: Double, _ to: Double, source: String = "s", limit: Int = 1, usesStream: Bool = true,
                       rank: MatchSchedule.Entry.Rank = .found, others: [MatchSchedule.Other] = []) -> MatchSchedule.Entry {
        .init(id: id, name: id, span: span(from, to), sourceId: source, limit: limit, usesStream: usesStream, rank: rank, others: others)
    }

    func test_oneAfterTheOther_bothRecord() {
        XCTAssertEqual(MatchSchedule.verdicts(on: [entry("a", 0, 2), entry("b", 2, 4)]), ["a": .record, "b": .record])
    }

    func test_twoAtOnce_theFirstRecords_andTheOtherIsSaid() {
        XCTAssertEqual(MatchSchedule.verdicts(on: [entry("b", 1, 3), entry("a", 0, 2)]),
                       ["a": .record, "b": .overlaps(with: ["a"], canReplace: true)])
    }

    func test_theOneAlreadySetStays_unlessTheOtherIsPicked() {
        XCTAssertEqual(MatchSchedule.verdicts(on: [entry("a", 0, 2), entry("b", 1, 3, rank: .booked)])["a"], .overlaps(with: ["b"], canReplace: true))
        XCTAssertEqual(MatchSchedule.verdicts(on: [entry("a", 0, 2, rank: .preferred), entry("b", 1, 3, rank: .booked)]),
                       ["a": .record, "b": .overlaps(with: ["a"], canReplace: true)])
    }

    func test_twoStreams_takeTwoMatches_notThree() {
        let verdicts = MatchSchedule.verdicts(on: [entry("a", 0, 2, limit: 2), entry("b", 0, 2, limit: 2), entry("c", 1, 3, limit: 2)])
        XCTAssertEqual(verdicts["b"], .record)
        XCTAssertEqual(verdicts["c"], .overlaps(with: ["a", "b"], canReplace: true))
        // One then the other around it never make two at once.
        let around = MatchSchedule.verdicts(on: [entry("a", 0, 1, limit: 2), entry("b", 2, 3, limit: 2), entry("c", 0.5, 2.5, limit: 2)])
        XCTAssertEqual(around["c"], .record)
    }

    func test_anotherSource_orAnArchive_isNoRival() {
        XCTAssertEqual(MatchSchedule.verdicts(on: [entry("a", 0, 2), entry("b", 0, 2, source: "t")])["b"], .record)
        XCTAssertEqual(MatchSchedule.verdicts(on: [entry("a", 0, 2), entry("b", 0, 2, usesStream: false)])["b"], .record)
    }

    func test_aRecordingMadeByHandIsNotReplaced() {
        let film = MatchSchedule.Other(name: "Film", span: span(1, 3), sourceId: nil)
        XCTAssertEqual(MatchSchedule.verdicts(on: [entry("a", 0, 2, rank: .preferred, others: [film])]),
                       ["a": .overlaps(with: ["Film"], canReplace: false)])
    }

    func test_aMatchRunsLate_butNotIntoTheNext() {
        let match = span(0, 2)
        XCTAssertEqual(MatchSchedule.margin(after: match, before: [match.start]), 900)
        XCTAssertEqual(MatchSchedule.margin(after: match, before: [match.end.addingTimeInterval(300)]), 300)
        XCTAssertEqual(MatchSchedule.margin(after: match, before: [match.end]), 0)
    }
}
