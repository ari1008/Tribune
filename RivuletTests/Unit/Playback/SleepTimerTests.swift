// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class SleepTimerTests: XCTestCase {
    func testStopsOnceTheTimeHasPassed() async {
        let timer = SleepTimer(halfHour: 0.05)
        let stopped = expectation(description: "stopped")
        timer.onStop = { stopped.fulfill() }
        timer.choose(.halfHour, playing: .episode)
        XCTAssertNotNil(timer.stopsAt)
        await fulfillment(of: [stopped], timeout: 2)
        XCTAssertEqual(timer.choice, .off, "The next playback starts without one")
    }

    func testTurnedOffNeverStops() async {
        let timer = SleepTimer(halfHour: 0.05)
        timer.onStop = { XCTFail("Turned off") }
        timer.choose(.halfHour, playing: .movie)
        timer.choose(.off, playing: .movie)
        XCTAssertNil(timer.stopsAt)
        try? await Task.sleep(for: .seconds(0.2))
    }

    func testChoosingAgainStartsOver() async {
        let timer = SleepTimer(halfHour: 0.05)
        var stops = 0
        timer.onStop = { stops += 1 }
        timer.choose(.halfHour, playing: .movie)
        timer.choose(.halfHour, playing: .movie)
        try? await Task.sleep(for: .seconds(0.3))
        XCTAssertEqual(stops, 1)
    }

    func testTheEndOfATitleWaitsForThePlayer() async {
        let timer = SleepTimer(halfHour: 0.05)
        timer.onStop = { XCTFail("The player says when a title ends") }
        for playing in [SleepTimer.Playing.episode, .movie, .video] {
            timer.choose(.end, playing: playing)
            XCTAssertTrue(timer.stopsAtEndOfTitle)
            XCTAssertNil(timer.stopsAt)
        }
        try? await Task.sleep(for: .seconds(0.2))
    }

    func testTheEndOfAProgrammeIsATime() {
        let timer = SleepTimer()
        let end = Date().addingTimeInterval(600)
        timer.choose(.end, playing: .programme(endsAt: end))
        XCTAssertEqual(timer.stopsAt, end)
        XCTAssertFalse(timer.stopsAtEndOfTitle)
        XCTAssertFalse(timer.isAboutToStop)
    }

    func testTheLastMinuteIsAnnounced() async {
        let timer = SleepTimer()
        timer.choose(.end, playing: .programme(endsAt: Date().addingTimeInterval(30)))
        try? await Task.sleep(for: .seconds(0.1))
        XCTAssertTrue(timer.isAboutToStop)
        timer.cancel()
        XCTAssertFalse(timer.isAboutToStop)
    }

    func testAProgrammeAlreadyOverStopsAtOnce() async {
        let timer = SleepTimer()
        let stopped = expectation(description: "stopped")
        timer.onStop = { stopped.fulfill() }
        timer.choose(.end, playing: .programme(endsAt: .distantPast))
        await fulfillment(of: [stopped], timeout: 2)
    }
}

final class StillWatchingTests: XCTestCase {
    func testAsksAfterThreeEpisodesWithoutATouch() {
        var watching = StillWatching()
        XCTAssertFalse(watching.mustAsk, "End of the first")
        watching.episodeStartedAlone()
        XCTAssertFalse(watching.mustAsk, "End of the second")
        watching.episodeStartedAlone()
        XCTAssertTrue(watching.mustAsk, "End of the third")
    }

    func testATouchStartsTheCountAgain() {
        var watching = StillWatching()
        watching.episodeStartedAlone()
        watching.episodeStartedAlone()
        watching.touched()
        XCTAssertFalse(watching.mustAsk)
        watching.episodeStartedAlone()
        XCTAssertFalse(watching.mustAsk)
        watching.episodeStartedAlone()
        XCTAssertTrue(watching.mustAsk)
    }
}
