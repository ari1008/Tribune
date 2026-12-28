// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class BusyLineTests: XCTestCase {
    private let stream = URL(string: "http://panel.test/live/me/pass/7.ts")!

    func test_aRefusalOnAFullLine_saysSoAndWhatToDo() async throws {
        serve(stream: 403, open: 1, limit: 1)
        let line = await line()
        XCTAssertEqual(line, BusyLine(source: "Essai", limit: 1, holder: .anotherDevice))
        XCTAssertTrue(try XCTUnwrap(line?.message).contains("Essai"))
    }

    func test_aRefusalWithAStreamLeft_isAnotherProblem() async {
        serve(stream: 403, open: 0, limit: 1)
        let line = await line()
        XCTAssertNil(line)
    }

    func test_aStreamThatOpens_asksThePanelNothing() async {
        serve(stream: 200, open: 1, limit: 1)
        let line = await line()
        XCTAssertNil(line)
    }

    func test_aPanelThatDoesNotCount_saysNothing() async {
        serve(stream: 403, open: nil, limit: 1)
        let line = await line()
        XCTAssertNil(line)
    }

    func test_eachHolderHasItsOwnWay() {
        let holders: [BusyLine.Holder] = [.recordingHere, .recordingOnServer(title: "Match", until: Date()), .anotherDevice]
        let messages = holders.map { BusyLine(source: "Essai", limit: 1, holder: $0).message } + [BusyLine(source: "Essai", limit: 3, holder: .anotherDevice).message]
        XCTAssertEqual(Set(messages).count, 4)
        XCTAssertTrue(messages.allSatisfy { $0.contains("Essai") })
        XCTAssertTrue(messages[3].contains("3"))
    }

    func test_aFilmAddressNamesItsPanel() {
        for kind in ["movie", "series", "live"] {
            let panel = XtreamStream(live: URL(string: "http://panel.test/\(kind)/me/pass/7.mkv")!)
            XCTAssertEqual(panel?.account, XtreamAccount(server: URL(string: "http://panel.test")!, username: "me", password: "pass"))
        }
    }

    func test_aStreamJustClosedHere_isNotTakenForSomeoneElse() async {
        let line = SubscriptionLine(settling: .zero), player = NSObject()
        XCTAssertFalse(line.mayBeOurs())
        await line.take(for: player)
        XCTAssertTrue(line.mayBeOurs())
        line.release(player)
        XCTAssertTrue(line.mayBeOurs())
        XCTAssertFalse(line.mayBeOurs(at: Date().addingTimeInterval(60)))
    }

    func test_aPlaylistFromAPanel_tellsItsStreamLimit() async {
        serve(stream: 200, open: 0, limit: 1)
        let playlist = URL(string: "http://panel.test/get.php?username=me&password=pass&type=m3u_plus")!
        let source = IPTVProvider(m3uURL: playlist, epgURL: nil, sourceId: "test", displayName: "Essai", session: stubbed)
        let limit = await source.streamLimit()
        XCTAssertEqual(limit, 1)
    }

    private var stubbed: URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PanelStub.self]
        return URLSession(configuration: config)
    }

    private func line() async -> BusyLine? {
        await BusyLine.refusing(stream, headers: [:], panel: stream, source: "Essai", holder: .anotherDevice,
                                settling: .zero, session: stubbed)
    }

    private func serve(stream status: Int, open: Int?, limit: Int) {
        let count = open.map { #","active_cons":"\#($0)""# } ?? ""
        PanelStub.account = #"{"user_info":{"auth":1,"status":"Active","max_connections":"\#(limit)"\#(count)}}"#
        PanelStub.streamStatus = status
    }
}

/// A panel that answers its account, and every stream with one status.
private final class PanelStub: URLProtocol {
    nonisolated(unsafe) static var account = ""
    nonisolated(unsafe) static var streamStatus = 200

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let isPanel = url.lastPathComponent == "player_api.php"
        let response = HTTPURLResponse(url: url, statusCode: isPanel ? 200 : Self.streamStatus, httpVersion: nil, headerFields: nil)
        if let response { client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed) }
        client?.urlProtocol(self, didLoad: Data((isPanel ? Self.account : "stream").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
