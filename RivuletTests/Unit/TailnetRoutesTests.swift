// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import XCTest
@testable import Rivulet

final class TailnetRoutesTests: XCTestCase {
    private let suite = "tailnet-tests"
    private var defaults: UserDefaults!
    private let nas = TailnetMachine(name: "nas", address: "100.64.0.1")

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    private func routes(chosen: Bool = true, open: ((String, Int, Int) -> Int?)? = { _, port, wanted in wanted == 0 ? 20000 + port : wanted }) -> TailnetRoutes {
        let routes = TailnetRoutes(defaults: defaults)
        routes.use(open)
        if chosen { routes.set(nas, isOn: true) }
        return routes
    }

    private func routed(_ url: String, _ routes: TailnetRoutes) -> String { routes.route(URL(string: url)!).absoluteString }

    func testNothingGoesThroughUntilAMachineIsChosen() {
        let routes = routes(chosen: false)
        XCTAssertEqual(routed("http://nas:5055/api", routes), "http://nas:5055/api")
        XCTAssertEqual(routes.plexCandidates, [])
    }

    func testOnlyTheChosenMachineGoesThrough() {
        let routes = routes()
        XCTAssertEqual(routed("http://NAS:5055/api?a=b%20c", routes), "http://127.0.0.1:25055/api?a=b%20c")
        XCTAssertEqual(routed("http://100.64.0.1:9191", routes), "http://127.0.0.1:29191")
        XCTAssertEqual(routed("http://nas.renard.ts.net/", routes), "http://127.0.0.1:20080/")
        for direct in ["http://big-server.example:8096/x", "http://nas.example.com:80/live/a/b/1.ts", "http://100.64.0.2:32400", "https://nas:5055/", "http://192.168.1.20:32400"] {
            XCTAssertEqual(routed(direct, routes), direct)
        }
        XCTAssertEqual(routes.plexCandidates, ["http://127.0.0.1:52400"])
    }

    func testADoorIsKnownAndLeadsBack() {
        let routes = routes()
        let door = routes.route(URL(string: "http://nas:5055/api/v1")!)
        XCTAssertTrue(routes.isDoor(door))
        XCTAssertEqual(routes.original(door).absoluteString, "http://100.64.0.1:5055/api/v1")
        XCTAssertFalse(routes.isDoor("http://127.0.0.1:8096"))
        XCTAssertFalse(routes.isDoor("http://nas:5055"))
    }

    /// At home, Tailscale stays inside the home network: such a server is not a distant one.
    func testAServerBehindADoorIsAtHomeWhenTheNodeSaysSo() {
        let routes = routes()
        let door = routes.route(URL(string: "http://nas:5055/api/v1")!)
        XCTAssertFalse(routes.isHome(door))
        var isHome = true
        routes.use({ _, port, _ in 20000 + port }, isHome: { port in port == 25055 && isHome })
        XCTAssertTrue(routes.isHome(door))
        XCTAssertFalse(routes.isHome(URL(string: "http://127.0.0.1:8096")!))
        XCTAssertFalse(routes.isHome(URL(string: "http://nas:5055")!))
        isHome = false
        XCTAssertFalse(routes.isHome(door))
        routes.use(nil)
        XCTAssertFalse(routes.isHome(door))
    }

    func testTheNextRunAsksForTheSameDoors() {
        _ = routes().route(URL(string: "http://nas:5055")!)
        var asked: [[Int]] = []
        let next = routes(chosen: false, open: { _, port, wanted in asked.append([port, wanted]); return wanted })
        XCTAssertEqual(asked, [[5055, 25055]])
        XCTAssertTrue(next.isDoor("http://127.0.0.1:25055"))
        XCTAssertEqual(routed("http://nas:5055", next), "http://127.0.0.1:25055")
    }

    func testWithoutTheNodeAddressesAreAsTyped() {
        XCTAssertEqual(routed("http://nas:5055", routes(open: nil)), "http://nas:5055")
    }

    func testTurningAMachineOffPutsItBackOnTheInternet() {
        let routes = routes()
        routes.set(nas, isOn: false)
        XCTAssertEqual(routed("http://nas:5055", routes), "http://nas:5055")
    }

    /// The playlist names channels by the address it was asked at: only the recordings may use a door.
    func testLiveChannelsNeverUseADoor() async {
        TailnetRoutes.shared.use { _, port, _ in 20000 + port }
        TailnetRoutes.shared.set(nas, isOn: true)
        defer { TailnetRoutes.shared.use(nil); TailnetRoutes.shared.forgetAll() }
        let service = DispatcharrService(baseURL: URL(string: "http://nas:9191")!, apiToken: "k")
        let live = await service.baseURL, recordings = await service.forRecordings.baseURL
        let file = await service.forRecordings.recordingFile(id: 4)
        XCTAssertEqual(live.host(), "nas")
        XCTAssertEqual(file.url?.host(), "127.0.0.1")
        XCTAssertEqual(ServerLocation.classify(recordings), .remote)
    }
}
