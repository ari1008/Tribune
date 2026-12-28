// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

final class ReplayTests: XCTestCase {
    /// 2026-12-22 20:45 UTC.
    private let now = Date(timeIntervalSince1970: 1_797_972_300)
    private let hour: TimeInterval = 3600
    private let archive = ChannelArchive(days: 3, style: .xtream(timeZone: nil))
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    // MARK: Days

    func test_theLatestDayAndProgrammeComeFirst() {
        let days = ReplayDay.days(of: [program("Yesterday", -25), program("Morning", -10), program("On now", -0.5), program("Later", 1)],
                                  archive: archive, now: now, calendar: calendar)
        XCTAssertEqual(days.map { $0.programs.map(\.title) }, [["On now", "Morning"], ["Yesterday"]])
        XCTAssertEqual(days.map(\.start), [calendar.startOfDay(for: now), calendar.startOfDay(for: now.addingTimeInterval(-25 * hour))])
    }

    func test_whatTheArchiveLostIsLeftOut() {
        XCTAssertTrue(ReplayDay.days(of: [program("Old", -73)], archive: archive, now: now, calendar: calendar).isEmpty)
    }

    // MARK: Channels

    func test_eachStationOnce_favoritesFirst_andOnlyThoseThatKeepTheirProgrammes() {
        let tf1 = channel("FR| TF1 HD"), tf1Kept = channel("FR| TF1 FHD", days: 7), m6 = channel("FR| M6 HD", days: 2)
        let bbc = channel("UK| BBC ONE HD", days: 1), arte = channel("FR| ARTE HD")
        // The favorite copy keeps nothing, and another copy of the station does.
        let sections = ReplayLineup.sections([tf1, tf1Kept, m6, bbc, arte], favorites: [tf1, arte], home: ["fr"])
        XCTAssertEqual(sections.map(\.scope), [.mine, .country(id: "fr"), .country(id: "gb")])
        XCTAssertEqual(sections[0].channels, [tf1Kept])
        XCTAssertEqual(Set(sections[1].channels), [tf1Kept, m6])
        XCTAssertEqual(sections[0].stations.first?.replayDays, 7)
    }

    func test_theCopyThatGoesBackTheFurthestIsAskedFirst() {
        let short = channel("FR| TF1 FHD", days: 2), long = channel("FR| TF1 HD", days: 7), alike = channel("FR| TF1 SD", days: 7)
        let station = Station(id: "tf1", name: "TF1", copies: [short, long, alike], logos: [])
        XCTAssertEqual(station.copiesByReach, [long, alike, short])
        XCTAssertEqual(station.copiesByReach.first?.archive?.days, station.replayDays, "the days told are the days listed")
    }

    func test_noChannelKeepsAnything() {
        XCTAssertTrue(ReplayLineup.sections([channel("FR| TF1 HD")], favorites: [], home: ["fr"]).isEmpty)
    }

    // MARK: A panel's listings

    func test_aLiveAddressGivesThePanelAndTheChannel() throws {
        let stream = try XCTUnwrap(XtreamStream(live: URL(string: "http://host:8080/live/user/p%2Fss/42.ts")!))
        XCTAssertEqual(stream, XtreamStream(live: URL(string: "http://host:8080/user/p%2Fss/42")!))
        XCTAssertEqual(stream.id, "42")
        XCTAssertEqual(stream.account, XtreamAccount(server: URL(string: "http://host:8080")!, username: "user", password: "p/ss"))
        XCTAssertNil(XtreamStream(live: URL(string: "http://host/42.ts")!))
    }

    func test_listingsAreReadAsPanelsSendThem() {
        let start = Int(now.timeIntervalSince1970)
        func entry(_ title: String, _ from: Int, archived: Any) -> [String: Any] {
            ["title": Data(title.utf8).base64EncodedString(), "description": "", "start_timestamp": "\(start + from)",
             "stop_timestamp": start + from + 1800, "has_archive": archived]
        }
        let listed = XtreamService.listings(from: ["epg_listings": [
            entry("Été", -7200, archived: 1), entry("On now", -600, archived: 0), entry("Lost", -90_000, archived: "0"),
            entry("Été", -7200, archived: 1), ["title": "broken"],
        ]], channelId: "c", now: now)
        XCTAssertEqual(listed.map(\.title), ["Été", "On now"])
        XCTAssertNil(listed[0].description)
        XCTAssertTrue(XtreamService.listings(from: [Any](), channelId: "c").isEmpty)
    }

    func test_aPanelThatMarksNothingKeepsAll() {
        let start = Int(now.timeIntervalSince1970) - 7200
        let listed = XtreamService.listings(from: ["epg_listings": [
            ["title": "Le journal !", "start_timestamp": start, "stop_timestamp": start + 60, "has_archive": 0],
        ]], channelId: "c", now: now)
        XCTAssertEqual(listed.map(\.title), ["Le journal !"])
    }

    // MARK: The guide file

    func test_theGuideKeepsThePastOfChannelsThatReplay_andNoOther() async throws {
        let xml = """
        <tv>
          <channel id="a"><display-name>A</display-name></channel><channel id="b"><display-name>B</display-name></channel>
          <programme start="20261221100000 +0000" stop="20261221110000 +0000" channel="a"><title>Kept</title></programme>
          <programme start="20261201100000 +0000" stop="20261201110000 +0000" channel="a"><title>Too old</title></programme>
          <programme start="20261221100000 +0000" stop="20261221110000 +0000" channel="b"><title>Past</title></programme>
          <programme start="20261222200000 +0000" stop="20261222220000 +0000" channel="b"><title>Now</title></programme>
        </tv>
        """
        let filter = XMLTVParser.GuideFilter(candidates: ["1": ["a"], "2": ["b"]], notBefore: now.addingTimeInterval(-hour),
                                             replayedSince: ["1": now.addingTimeInterval(-72 * hour)])
        let programs = try await XMLTVParser().parse(data: Data(xml.utf8), filter: filter).programs
        XCTAssertEqual(programs["a"]?.map(\.title), ["Kept"])
        XCTAssertEqual(programs["b"]?.map(\.title), ["Now"])
    }

    func test_theGuideFileIsReadBackOnlyWhereNoPanelAnswers() throws {
        let playlist = IPTVProvider(m3uURL: URL(string: "http://tv.test/list.m3u")!, epgURL: nil, sourceId: "s", displayName: "")
        let shift = channel("A", archive: ChannelArchive(days: 30, style: .append("?utc={utc}")))
        XCTAssertEqual(playlist.replayGuideStart(of: shift, now: now), now.addingTimeInterval(-14 * 24 * hour))
        XCTAssertNil(playlist.replayGuideStart(of: channel("A", days: 3), now: now), "a panel lists its own past")
        XCTAssertNil(playlist.replayGuideStart(of: channel("A"), now: now))
    }

    // MARK: Helpers

    private func program(_ title: String, _ hours: Double) -> UnifiedProgram {
        let start = now.addingTimeInterval(hours * hour)
        return UnifiedProgram(id: title, channelId: "c", title: title, startTime: start, endTime: start.addingTimeInterval(hour))
    }

    private func channel(_ name: String, days: Int) -> UnifiedChannel {
        channel(name, archive: ChannelArchive(days: days, style: .xtream(timeZone: nil)))
    }

    private func channel(_ name: String, archive: ChannelArchive? = nil) -> UnifiedChannel {
        UnifiedChannel(id: name, sourceType: .genericM3U, sourceId: "s", name: name,
                       streamURL: URL(string: "http://host/live/u/p/1.ts"), groupTitle: String(name.prefix(3)), archive: archive)
    }
}
