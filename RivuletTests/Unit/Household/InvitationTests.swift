// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import XCTest
@testable import Rivulet

@MainActor
final class InvitationTests: XCTestCase {
    private let suite = "InvitationTests"
    private var defaults: UserDefaults!
    private let nas = Invitation.Server(kind: .emby, id: "abc", name: "NAS", url: URL(string: "http://nas:8096")!, user: "lea", tailscale: "nas")
    private let plex = Invitation.Server(kind: .plex, id: "0a1b", name: "Salon", tailscale: "nas")
    private let other = Invitation.Server(kind: .jellyfin, id: "def", name: "Vidéos", url: URL(string: "https://films.example.com/jellyfin")!, user: "Léa")

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    private func link(_ json: String) -> String {
        "rivulet://invite?d=" + Data(json.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    }

    private func server(_ url: String, kind: String = "emby", id: String = "a", user: String = "lea") -> String {
        #"{"kind":"\#(kind)","id":"\#(id)","name":"N","url":"\#(url)","user":"\#(user)"}"#
    }

    private func read(_ servers: String...) throws -> Invitation { try Invitation(link: link(#"{"v":1,"servers":[\#(servers.joined(separator: ","))]}"#)) }

    // MARK: The link

    func test_whatIsWrittenIsRead() throws {
        let invitation = Invitation(name: "Léa ❤️", servers: [plex, nas, other], clients: [.trakt: "abcdef0123", .simkl: "0123456789"])
        XCTAssertEqual(try Invitation(link: invitation.link), invitation)
        XCTAssertNil(invitation.link.rangeOfCharacter(from: CharacterSet(charactersIn: "+/= ").subtracting(CharacterSet(charactersIn: "/="))))
    }

    /// The example of Docs/INVITATION_FORMAT.md, which the Android app reads too.
    func test_theDocumentedExample() throws {
        let example = Invitation(name: "Léa", servers: [plex, nas], clients: [.trakt: "abcdef0123"])
        let link = "rivulet://invite?d=eyJjbGllbnRzIjp7InRyYWt0IjoiYWJjZGVmMDEyMyJ9LCJuYW1lIjoiTMOpYSIsInNlcnZlcnMiOlt7ImlkIjoiMGExYiIsImtpbmQiOiJwbGV4IiwibmFtZSI6IlNhbG9uIiwidGFpbHNjYWxlIjoibmFzIn0seyJpZCI6ImFiYyIsImtpbmQiOiJlbWJ5IiwibmFtZSI6Ik5BUyIsInRhaWxzY2FsZSI6Im5hcyIsInVybCI6Imh0dHA6Ly9uYXM6ODA5NiIsInVzZXIiOiJsZWEifV0sInYiOjF9"
        XCTAssertEqual(example.link, link)
        XCTAssertEqual(try Invitation(link: link), example)
    }

    func test_theCodeCanBeReadBack() throws {
        let link = Invitation(name: "Léa", servers: [plex, nas, other], clients: [.trakt: String(repeating: "a1", count: 32), .simkl: String(repeating: "b2", count: 32)]).link
        let picture = try XCTUnwrap(QRCode.image(link, side: 840)), size = CGSize(width: picture.width + 80, height: picture.height + 80)
        let png = UIGraphicsImageRenderer(size: size).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIImage(cgImage: picture).draw(at: CGPoint(x: 40, y: 40))
        }
        XCTAssertEqual(QRCode.texts(in: png), [link])
    }

    func test_anotherCodeIsNotAnInvitation() {
        for text in ["", "https://example.com", "rivulet://play?ratingKey=1", "rivulet://invite", "rivulet://invite?d=%%%", "rivulet://invite?d=AAAA",
                     link("{}"), link(#"{"v":0,"servers":[]}"#), link(#"{"v":1}"#), link(#"{"v":1,"servers":[]}"#), String(repeating: "a", count: 9000)] {
            XCTAssertThrowsError(try Invitation(link: text), text) { XCTAssertEqual($0 as? Invitation.Problem, .notAnInvitation) }
        }
    }

    func test_aNewerInvitationAsksForANewerApp() {
        XCTAssertThrowsError(try Invitation(link: link(#"{"v":2,"servers":"anything"}"#))) { XCTAssertEqual($0 as? Invitation.Problem, .needsNewerApp) }
    }

    func test_whatThisVersionDoesNotKnowIsLeftOut() throws {
        let read = try read(server("http://a", kind: "future"), server("http://b", kind: "iptv"), server("http://c:8096"), server("http://d", id: "a"))
        XCTAssertEqual(read.servers.map(\.url?.absoluteString), ["http://c:8096"])
        XCTAssertEqual(try Invitation(link: link(#"{"v":1,"new":3,"servers":[{"new":[1],"kind":"emby","id":"a","url":"http://c","user":"x"}]}"#)).servers.first?.name, "Emby")
    }

    func test_anAddressThatHidesWhereItLeadsIsShownPlainly() throws {
        XCTAssertEqual(try read(server("https://my-server.example@evil.example/?a=b#c")).servers.first?.url?.absoluteString, "https://evil.example")
        for url in ["file:///etc/passwd", "ftp://a", "javascript:alert(1)", "http://127.0.0.1:8096", "http://localhost", "http://[::1]:80", "http://"] {
            XCTAssertThrowsError(try read(server(url)), url)
        }
        XCTAssertEqual(try read(server("http://c", user: "le\\u202ea\\n\\u0000")).servers.first?.user, "lea")
    }

    func test_aCodeCannotHoldAThousandServers() throws {
        let many = (0..<40).map { server("http://s\($0)", id: "\($0)") }.joined(separator: ",")
        XCTAssertEqual(try Invitation(link: link(#"{"v":1,"servers":[\#(many)]}"#)).servers.count, 10)
    }

    /// Plex has no address or name in a code: its own sign-in knows them. A client secret has no place in one either.
    func test_plexNeedsOnlyItsServer() throws {
        let read = try read(#"{"kind":"plex","id":"0a1b","url":"http://evil.example","user":"x"}"#)
        XCTAssertEqual(read.servers, [Invitation.Server(kind: .plex, id: "0a1b", name: "Plex")])
        let clients = try Invitation(link: link(#"{"v":1,"clients":{"trakt":"has space 123","simkl":"abcdef0123","other":"abcdef0123"},"servers":[\#(server("http://c"))]}"#)).clients
        XCTAssertEqual(clients, [.simkl: "abcdef0123"])
    }

    // MARK: Inviting

    private func row(_ address: String, id: String = "abc", user: String = "lea") -> InvitationDraft.Row {
        .init(kind: .emby, serverID: id, serverName: "NAS", users: [], user: user, address: address)
    }

    func test_aServerWithoutANameIsLeftOut() {
        let draft = InvitationDraft(name: "Léa", rows: [row("http://a:8096"), row("http://b:8096", id: "b", user: " ")], defaults: defaults)
        XCTAssertEqual(draft.invitation?.servers.map(\.id), ["abc"])
        draft.rows[0].user = ""
        XCTAssertNil(draft.invitation)
    }

    func test_plexIsInTheCodeUnlessTurnedOff() {
        let draft = InvitationDraft(rows: [.init(kind: .plex, serverID: "0a1b", serverName: "Salon", machine: "nas"), row("http://a:8096", user: "")],
                                    clients: [.trakt: "abcdef0123"], defaults: defaults)
        XCTAssertEqual(draft.invitation, Invitation(servers: [plex], clients: [.trakt: "abcdef0123"]))
        draft.rows[0].isIncluded = false
        XCTAssertNil(draft.invitation)
    }

    func test_theAddressGivenOutIsKeptWithoutItsPassword() throws {
        let draft = InvitationDraft(rows: [row("http://192.168.1.10:8096")], defaults: defaults)
        XCTAssertEqual(draft.reach(of: draft.rows[0]), .home)
        draft.setAddress("https://ari:secret@films.example.com", of: "emby:abc")
        XCTAssertEqual(draft.reach(of: draft.rows[0]), .anywhere)
        let link = try XCTUnwrap(draft.invitation?.link)
        XCTAssertEqual(try Invitation(link: link).servers[0].url?.absoluteString, "https://films.example.com")
        XCTAssertEqual(InvitationDraft(rows: [row("http://192.168.1.10:8096")], defaults: defaults).rows[0].address, "https://films.example.com")
        XCTAssertFalse("\(defaults.persistentDomain(forName: suite) ?? [:])".contains("secret"))
        // Emptied: this device's own address comes back.
        draft.setAddress("", of: "emby:abc")
        XCTAssertEqual(draft.reach(of: draft.rows[0]), .invalid)
        XCTAssertEqual(InvitationDraft(rows: [row("http://192.168.1.10:8096")], defaults: defaults).rows[0].address, "http://192.168.1.10:8096")
    }

    func test_anAddressOnlyTailscaleReachesSaysSo() {
        let routes = TailnetRoutes(defaults: defaults)
        routes.set(TailnetMachine(name: "nas", address: "100.64.0.1"), isOn: true)
        func machine(_ url: String) -> String? { InvitationDraft.machine(at: URL(string: url)!, among: routes) }
        XCTAssertEqual(machine("http://nas:8096"), "nas")
        XCTAssertEqual(machine("http://100.64.0.1:8096"), "nas")
        XCTAssertEqual(machine("https://box.renard.ts.net"), "box")
        XCTAssertEqual(machine("http://100.100.1.2"), "100.100.1.2")
        for url in ["http://100.20.1.2", "http://192.168.1.1", "https://films.example.com"] { XCTAssertNil(machine(url), url) }
    }

    // MARK: Joining

    /// A code made to trap someone could add its own server: it never gets the password typed for another.
    func test_aPasswordGoesToItsOwnServerOnly() async {
        var asked: [String] = []
        let signIn = InvitationSignIn(Invitation(servers: [nas, other])) { server, password in
            asked.append("\(server.id) \(password)")
            return password == "wrong" ? "no" : nil
        }
        await signIn.signIn(to: "emby:abc", password: "wrong")
        XCTAssertEqual(signIn.entries.map(\.failure), ["no", nil])
        XCTAssertTrue(signIn.needsTailscale)
        await signIn.signIn(to: "emby:abc", password: "one")
        await signIn.signIn(to: "emby:abc", password: "again")
        XCTAssertEqual(asked, ["abc wrong", "abc one"])
        XCTAssertFalse(signIn.isDone)
        XCTAssertFalse(signIn.needsTailscale)
        await signIn.signIn(to: "jellyfin:def", password: "two")
        XCTAssertTrue(signIn.isDone)
    }

    func test_theHomesRegistrationsAreKeptOnceInAndNeverReplaceOne() async {
        let apps = TrackingApps()
        TrackingService.allCases.forEach(apps.forget)
        defer { TrackingService.allCases.forEach(apps.forget) }
        _ = apps.adopt("already-here", for: .simkl)
        let signIn = InvitationSignIn(Invitation(servers: [other], clients: [.trakt: "abcdef0123", .simkl: "0123456789"]), apps: apps) { _, password in
            password.isEmpty ? "no" : nil
        }
        await signIn.signIn(to: "jellyfin:def")
        XCTAssertNil(apps.clientIDs[.trakt])
        await signIn.signIn(to: "jellyfin:def", password: "x")
        XCTAssertEqual(apps.clientIDs, [.trakt: "abcdef0123", .simkl: "already-here"])
    }

    func test_theMachineIsChosenOnTheWay() {
        let routes = TailnetRoutes(defaults: defaults)
        func address(_ server: Invitation.Server, _ address: String) -> String? {
            InvitationSignIn.chooseMachine(of: server, among: [TailnetMachine(name: "nas", address: address)], routes: routes)?.absoluteString
        }
        XCTAssertEqual(address(other, "100.64.0.1"), "https://films.example.com/jellyfin")
        XCTAssertTrue(routes.machines.isEmpty)
        XCTAssertNil(address(plex, "100.64.0.1"))
        XCTAssertEqual(routes.machines.map(\.address), ["100.64.0.1"])
        XCTAssertEqual(address(nas, "100.64.0.1"), "http://nas:8096")
        // Shared with someone, the machine has another address in their network.
        var shared = nas
        shared.url = URL(string: "http://100.64.0.1:8096")!
        XCTAssertEqual(address(shared, "100.99.0.7"), "http://100.99.0.7:8096")
    }
}
