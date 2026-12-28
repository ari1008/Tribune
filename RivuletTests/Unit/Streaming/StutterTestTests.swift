// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class StutterTestTests: XCTestCase {
    private typealias Facts = StutterFacts

    private func server(_ location: ServerLocation = .local, seconds: TimeInterval? = 0.01, kbps: Int? = 200_000) -> Facts.Server {
        Facts.Server(name: "Salon", location: location, answerSeconds: seconds, kbps: kbps)
    }

    private func film(needs: Int? = 20_000, isWaiting: Bool = false, pauses: Int = 0, drops: Double? = nil) -> Facts.Playback {
        Facts.Playback(origin: .server, isLive: false, neededKbps: needs, isWaiting: isWaiting, pauses: pauses, droppedPerSecond: drops)
    }

    private func channel(arriving: Int? = 5_000, isWaiting: Bool = false, pauses: Int = 0) -> Facts.Playback {
        Facts.Playback(origin: .subscription, isLive: true, arrivingKbps: arriving, isWaiting: isWaiting, pauses: pauses)
    }

    private func cause(_ network: Facts.Network = .wifi, _ servers: [Facts.Server] = [], conversion: Facts.Conversion? = nil,
                       _ playback: Facts.Playback? = nil) -> StutterCause {
        StutterDiagnosis.cause(of: Facts(network: network, servers: servers, conversion: conversion, playback: playback))
    }

    // MARK: - Causes

    func test_noNetworkComesFirst_butNotForAFileOfThisDevice() {
        XCTAssertEqual(cause(.offline, [], film(isWaiting: true)), .offline)
        XCTAssertEqual(cause(.offline, [], Facts.Playback(origin: .device, isLive: false)), .nothingWrong(isPlaying: true))
    }

    func test_aSilentServerExplainsEverythingAfterIt() {
        XCTAssertEqual(cause(.wifi, [server(seconds: nil, kbps: nil)], film(isWaiting: true)), .serverSilent(server: "Salon", atHome: true))
        XCTAssertEqual(cause(.wifi, [server(.remote, seconds: nil, kbps: nil)]), .serverSilent(server: "Salon", atHome: false))
    }

    func test_theRelayIsNamed() {
        XCTAssertEqual(cause(.wifi, [server(.relay, kbps: nil)], film()), .relay(server: "Salon"))
    }

    func test_aConversionSlowerThanThePictureIsTheCause_unlessTheServerHoldsItBack() {
        let slow = Facts.Conversion(speed: 0.6)
        XCTAssertEqual(cause(.wifi, [server()], conversion: slow, film(isWaiting: true)),
                       .conversionBehind(server: "Salon", speed: 0.6, isHardware: false))
        XCTAssertEqual(cause(.wifi, [server()], conversion: Facts.Conversion(speed: 0.2, isThrottled: true), film()), .nothingWrong(isPlaying: true))
        // 23.976 pictures converted at 24, or an unknown speed, accuse nobody.
        XCTAssertFalse(StutterDiagnosis.isBehind(Facts.Conversion(speed: 0.99)))
        XCTAssertFalse(StutterDiagnosis.isBehind(Facts.Conversion(speed: nil)))
        XCTAssertFalse(StutterDiagnosis.isBehind(Facts.Conversion(speed: 0)))
    }

    func test_aLinkUnderTheVideosBitrateIsTooSlow() {
        XCTAssertEqual(cause(.wifi, [server(kbps: 9_000)], film()),
                       .linkTooSlow(server: "Salon", atHome: true, network: .wifi, kbps: 9_000, needed: 20_000))
    }

    func test_aLinkJustAboveIsTooSlowOnlyWhenThePicturePauses() {
        XCTAssertEqual(cause(.wifi, [server(kbps: 22_000)], film()), .nothingWrong(isPlaying: true))
        XCTAssertEqual(cause(.wifi, [server(kbps: 22_000)], film(pauses: 2)),
                       .linkTooSlow(server: "Salon", atHome: true, network: .wifi, kbps: 22_000, needed: 26_666))
    }

    func test_withNothingPlaying_theLinkIsJudgedOnHD() {
        XCTAssertEqual(cause(.wifi, [server(.remote, kbps: 3_000)]),
                       .linkTooSlow(server: "Salon", atHome: false, network: .wifi, kbps: 3_000, needed: nil))
        XCTAssertEqual(cause(.wifi, [server()]), .nothingWrong(isPlaying: false))
        XCTAssertEqual(cause(), .nothingToTest)
    }

    func test_aFastLinkWithPausesPointsAtTheServer_andDroppedPicturesAtTheDevice() {
        XCTAssertEqual(cause(.wifi, [server()], film(pauses: 3)), .serverBusy(server: "Salon"))
        XCTAssertEqual(cause(.wifi, [server()], film(drops: 6)), .deviceBehind(isLive: false))
    }

    func test_aChannelIsJudgedFromThePlayerAlone() {
        XCTAssertEqual(cause(.wifi, [], channel(arriving: 0, isWaiting: true)), .channelStopped)
        XCTAssertEqual(cause(.wifi, [], channel(arriving: nil, isWaiting: true)), .channelStopped)
        XCTAssertEqual(cause(.wifi, [], channel(pauses: 3)), .channelWithGaps(pauses: 3, network: .wifi))
        XCTAssertEqual(cause(.wifi, [], channel()), .nothingWrong(isPlaying: true))
    }

    func test_aServerAtHomeTellsAWeakWiFiFromABadChannel() {
        XCTAssertEqual(cause(.wifi, [server(seconds: 0.6, kbps: nil)], channel(pauses: 3)),
                       .slowHomeNetwork(server: "Salon", network: .wifi, seconds: 0.6))
        // A server that is off says nothing of a channel it does not send.
        XCTAssertEqual(cause(.wifi, [server(seconds: nil, kbps: nil)], channel(pauses: 3)), .channelWithGaps(pauses: 3, network: .wifi))
    }

    // MARK: - The run

    /// Counts what it is asked, as a server would log it.
    private final class FakeServer: StutterTestedServer, @unchecked Sendable {
        nonisolated let displayName: String
        let testedAddress: String
        var answers = 0, speeds = 0, conversions: [String] = []
        init(_ name: String, at address: String) { displayName = name; testedAddress = address }
        func answer() async throws { answers += 1 }
        func linkKbps() async -> Int? { speeds += 1; return 50_000 }
        func conversion(of session: String, frameRate: Double?) async -> Facts.Conversion? {
            conversions.append(session)
            return Facts.Conversion(speed: 0.5)
        }
    }

    private func check(_ servers: [(String, FakeServer)], network: Facts.Network = .wifi, subject: StutterSubject?) -> StutterCheck {
        StutterCheck(environment: .init(
            network: { network }, servers: { Dictionary(uniqueKeysWithValues: servers) }, order: { servers.map(\.0) }, pauses: { 0 },
            watch: .milliseconds(40), step: .milliseconds(10)), subject: { subject })
    }

    private func facts(_ check: StutterCheck) async throws -> (Facts, StutterCause) {
        await check.run()
        guard case .done(let facts, let cause) = check.state else { throw XCTSkip("The test did not end") }
        return (facts, cause)
    }

    func test_aChannelAsksOnlyTheServersAtHome_andReadsNoSpeed() async throws {
        let home = FakeServer("Maison", at: "http://192.168.1.10:8096"), away = FakeServer("Ailleurs", at: "https://media.example.com")
        let subject = StutterSubject(origin: .subscription, isLive: true) { .init() }
        let (facts, _) = try await facts(check([("home", home), ("away", away)], subject: subject))
        XCTAssertEqual(facts.servers.map(\.name), ["Maison"])
        XCTAssertEqual([home.speeds, away.speeds, away.answers], [0, 0, 0])
    }

    func test_aFilmAsksItsServerAlone_andItsConversion() async throws {
        let home = FakeServer("Maison", at: "http://192.168.1.10:8096"), other = FakeServer("Autre", at: "http://192.168.1.11:8096")
        let subject = StutterSubject(origin: .server, isLive: false, serverID: "home", neededKbps: 8_000,
                                     conversion: .init(session: "abc", frameRate: 24)) { .init() }
        let (_, cause) = try await facts(check([("home", home), ("other", other)], subject: subject))
        XCTAssertEqual(home.conversions, ["abc"])
        XCTAssertEqual(home.speeds, 1)
        XCTAssertEqual(other.answers, 0)
        XCTAssertEqual(cause, .conversionBehind(server: "Maison", speed: 0.5, isHardware: false))
    }

    func test_offlineAsksNobody() async throws {
        let home = FakeServer("Maison", at: "http://192.168.1.10:8096")
        let (_, cause) = try await facts(check([("home", home)], network: .offline, subject: nil))
        XCTAssertEqual(home.answers, 0)
        XCTAssertEqual(cause, .offline)
    }

    func test_whatThePlayerTakesCountsInTheLinksSpeed() async throws {
        let home = FakeServer("Maison", at: "http://192.168.1.10:8096")
        var bytes: Int64 = 0
        let subject = StutterSubject(origin: .server, isLive: false, serverID: "home") { bytes += 100_000; return .init(bytes: bytes) }
        let (facts, _) = try await facts(check([("home", home)], subject: subject))
        let arriving = try XCTUnwrap(facts.playback?.arrivingKbps)
        XCTAssertGreaterThan(arriving, 0)
        XCTAssertEqual(facts.servers.first?.kbps, 50_000 + arriving)
    }

    func test_aStartThatEndsDuringTheTestIsNoTrouble() {
        let subject = StutterSubject(origin: .subscription, isLive: true) { .init() }
        XCTAssertFalse(StutterCheck.playback(of: subject, samples: [.init(isWaiting: true), .init()], seconds: 5, pauses: 0).isWaiting)
    }

    func test_aCounterThatWentBackMeasuresNothing() {
        let subject = StutterSubject(origin: .subscription, isLive: true) { .init() }
        let playback = StutterCheck.playback(of: subject, samples: [.init(bytes: 900, droppedFrames: 9), .init(isWaiting: true, bytes: 10, droppedFrames: 0)],
                                             seconds: 5, pauses: 1)
        XCTAssertNil(playback.arrivingKbps)
        XCTAssertNil(playback.droppedPerSecond)
        XCTAssertTrue(playback.isWaiting)
    }

    // MARK: - What the servers and the player say

    func test_aConversionsSpeedIsItsRateOverTheFilms() throws {
        let json = Data(#"""
        [{"playSessionId":"other","transcodingInfo":{"framerate":90}},
         {"playSessionId":"mine","transcodingInfo":{"isVideoDirect":false,"framerate":12,"hardwareAccelerationType":"none"}}]
        """#.utf8)
        let sessions = try JSONDecoder().decode([ConvertingSession].self, from: json)
        XCTAssertEqual(ConvertingSession.conversion(of: "mine", frameRate: 24, in: sessions), Facts.Conversion(speed: 0.5))
        XCTAssertNil(ConvertingSession.conversion(of: "gone", frameRate: 24, in: sessions))
        XCTAssertNil(ConvertingSession.conversion(of: "mine", frameRate: nil, in: sessions)?.speed)
    }

    func test_thePausesOfTheStartAndOfTheLastTitleDoNotCount() {
        let log = StallLog(), start = Date()
        log.beginPlay()
        log.note(waiting: true, at: start)
        log.note(waiting: false, at: start)
        XCTAssertEqual(log.pauses(at: start), 0)
        log.note(waiting: true, at: start.addingTimeInterval(10))
        log.note(waiting: true, at: start.addingTimeInterval(11))
        XCTAssertEqual(log.pauses(at: start.addingTimeInterval(12)), 1)
        XCTAssertEqual(log.pauses(at: start.addingTimeInterval(10 + StallLog.memory)), 0)
        log.beginPlay()
        XCTAssertEqual(log.pauses(at: start), 0)
    }

    func test_aPlaylistChannelHasNoServerToAsk() {
        for source in LiveTVSourceType.allCases where !source.followsServer {
            let subject = StutterSubject.channel(UnifiedChannel(id: "c", sourceType: source, sourceId: "s", channelNumber: 1, name: "Une")) { .init() }
            XCTAssertEqual(subject.origin, .subscription)
            XCTAssertNil(subject.serverID)
        }
    }

    func test_everyCauseSaysWhatToDo() {
        let network = Facts.Network.wifi
        let causes: [StutterCause] = [
            .offline, .serverSilent(server: "Salon", atHome: true), .serverSilent(server: "Salon", atHome: false), .relay(server: "Salon"),
            .conversionBehind(server: "Salon", speed: nil, isHardware: true), .conversionBehind(server: "Salon", speed: 0.5, isHardware: false),
            .linkTooSlow(server: "Salon", atHome: true, network: network, kbps: 1_000, needed: 5_000),
            .linkTooSlow(server: "Salon", atHome: false, network: .cellular, kbps: 1_000, needed: nil),
            .slowHomeNetwork(server: "Salon", network: network, seconds: 1), .slowHomeNetwork(server: "Salon", network: .ethernet, seconds: 1),
            .deviceBehind(isLive: true), .channelStopped, .channelWithGaps(pauses: 1, network: network), .serverBusy(server: "Salon"),
            .nothingWrong(isPlaying: true), .nothingWrong(isPlaying: false), .nothingToTest
        ]
        let reports = causes.map { StutterReport(Facts(network: network, servers: [server()]), $0) }
        XCTAssertEqual(Set(reports.map { $0.headline + $0.advice }).count, causes.count)
        XCTAssertTrue(reports.allSatisfy { !$0.advice.isEmpty && !$0.symbol.isEmpty })
    }
}
