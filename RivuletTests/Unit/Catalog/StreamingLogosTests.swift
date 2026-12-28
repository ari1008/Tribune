// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class StreamingLogosTests: XCTestCase {
    private let reply = Data(#"""
    {"results":[
      {"provider_name":"Netflix Standard with Ads","logo_path":"/ads.jpg"},
      {"provider_name":"Netflix","logo_path":"/netflix.jpg"},
      {"provider_name":"Disney Plus","logo_path":"/disney.jpg"},
      {"provider_name":"Hulu","logo_path":null},
      {"provider_name":"Somewhere Else","logo_path":"/else.jpg"}]}
    """#.utf8)
    private var file: URL!

    override func setUp() {
        file = .temporaryDirectory.appending(path: "logos-\(UUID().uuidString).json")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: file) }

    func test_theServiceItselfComesBeforeItsPlans() throws {
        XCTAssertEqual(try StreamingLogos.paths(in: reply), [.netflix: "/netflix.jpg", .disney: "/disney.jpg"])
    }

    func test_theListIsAskedOnce_andKept() async {
        let calls = Counter()
        let reply = reply
        let fetch: StreamingLogos.Fetch = { await calls.add(); return reply }
        let logos = StreamingLogos(file: file, available: { true }, fetch: fetch)
        await logos.load()
        await logos.load()
        XCTAssertEqual(logos.urls[.netflix]?.lastPathComponent, "netflix.jpg")

        let next = StreamingLogos(file: file, available: { true }, fetch: fetch)
        await next.load()
        XCTAssertEqual(next.urls, logos.urls)
        let count = await calls.value
        XCTAssertEqual(count, 1)
    }

    func test_nothingIsAskedWithoutAKey_andAFailureIsTriedAgain() async {
        let calls = Counter()
        let off = StreamingLogos(file: file, available: { false }, fetch: { await calls.add(); return Data() })
        await off.load()
        var count = await calls.value
        XCTAssertEqual(count, 0)

        let failing = StreamingLogos(file: file, available: { true }, fetch: { await calls.add(); throw URLError(.timedOut) })
        await failing.load()
        await failing.load()
        count = await calls.value
        XCTAssertEqual(count, 2)
        XCTAssertTrue(failing.urls.isEmpty)
    }

    private actor Counter {
        private(set) var value = 0
        func add() { value += 1 }
    }
}
