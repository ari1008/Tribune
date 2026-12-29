// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation

/// A machine of the person's private Tailscale network.
nonisolated struct TailnetMachine: Codable, Hashable, Identifiable, Sendable {
    let name: String
    let address: String
    var id: String { address }

    /// By its short name, its full Tailscale name or its private address.
    func isNamed(_ host: String) -> Bool {
        let host = host.lowercased()
        return host == address || host == name.lowercased() || (host.hasSuffix(".ts.net") && host.hasPrefix(name.lowercased() + "."))
    }
}

/// Which addresses leave through the app's own Tailscale node, and how: a request for a chosen machine goes to a
/// "door", a port of this device's loopback that leads there. Players, posters and downloads need nothing else than
/// the door's address. Everything else is untouched: no machine is chosen until the person chooses one, and live TV
/// channels never ask for a door.
nonisolated final class TailnetRoutes: @unchecked Sendable {
    static let shared = TailnetRoutes()

    private let defaults: UserDefaults
    private let lock = NSLock()
    private static let machinesKey = "tailnet.machines"
    private static let doorsKey = "tailnet.doors"
    private var _machines: [TailnetMachine]
    /// The door of each "address:port", kept so that an address saved by the last run still leads there.
    private var doors: [String: Int]
    /// Set while the node runs: the machine's address, its port and the door wanted, for the door given.
    private var openDoor: ((String, Int, Int) -> Int?)?
    private var opened: Set<String> = []
    /// Set while the node runs: whether the machine behind this door answers over the home network.
    private var isHomeDoor: ((Int) -> Bool)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        _machines = defaults.data(forKey: Self.machinesKey).flatMap { try? JSONDecoder().decode([TailnetMachine].self, from: $0) } ?? []
        doors = defaults.dictionary(forKey: Self.doorsKey) as? [String: Int] ?? [:]
    }

    /// The machines the person chose to reach through Tailscale.
    var machines: [TailnetMachine] { lock.withLock { _machines } }

    func set(_ machine: TailnetMachine, isOn: Bool) {
        lock.withLock {
            _machines.removeAll { $0.address == machine.address }
            if isOn { _machines.append(machine) }
            defaults.set(try? JSONEncoder().encode(_machines), forKey: Self.machinesKey)
        }
    }

    func forgetAll() {
        lock.withLock {
            _machines = []
            doors = [:]
            opened = []
            defaults.removeObject(forKey: Self.machinesKey)
            defaults.removeObject(forKey: Self.doorsKey)
        }
    }

    /// The node started (or stopped, with nil).
    func use(_ open: ((String, Int, Int) -> Int?)?, isHome: ((Int) -> Bool)? = nil) {
        lock.withLock {
            openDoor = open
            isHomeDoor = isHome
            opened = []
            // The addresses saved by the last run work from the first request on.
            for (target, _) in doors { _ = door(target) }
        }
    }

    /// `url`, or the same through the door of a chosen machine. Only plain http: the network encrypts it already, and no
    /// certificate would match the door's name.
    func route(_ url: URL) -> URL {
        guard url.scheme?.lowercased() == "http", let host = url.host() else { return url }
        return lock.withLock {
            guard let machine = _machines.first(where: { $0.isNamed(host) }),
                  let door = door("\(machine.address):\(url.port ?? 80)"),
                  var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
            parts.host = "127.0.0.1"
            parts.port = door
            return parts.url ?? url
        }
    }

    /// The address behind a door, to save or to show; any other comes back as it is.
    func original(_ url: URL) -> URL {
        guard let target = target(of: url), let parts = URLComponents(string: "http://" + target),
              var result = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        result.host = parts.host
        result.port = parts.port
        return result.url ?? url
    }

    func isDoor(_ url: URL) -> Bool { target(of: url) != nil }
    func isDoor(_ url: String) -> Bool { URL(string: url).map(isDoor) ?? false }

    /// The door leads to a machine of the network this device is on, so nothing leaves the home.
    func isHome(_ url: URL) -> Bool {
        guard isDoor(url), let port = url.port, let isHome = lock.withLock({ isHomeDoor }) else { return false }
        return isHome(port)
    }

    /// Where a chosen machine may serve Plex.
    var plexCandidates: [String] {
        machines.compactMap { machine in
            guard let url = URL(string: "http://\(machine.address):32400") else { return nil }
            let routed = route(url)
            return routed == url ? nil : routed.absoluteString
        }
    }

    private func target(of url: URL) -> String? {
        guard url.host() == "127.0.0.1", let port = url.port else { return nil }
        return lock.withLock { doors.first { $0.value == port }?.key }
    }

    /// Under the lock.
    private func door(_ target: String) -> Int? {
        if opened.contains(target) { return doors[target] }
        guard let openDoor, let colon = target.lastIndex(of: ":"), let port = Int(target[target.index(after: colon)...]),
              let given = openDoor(String(target[..<colon]), port, doors[target] ?? 0) else { return nil }
        opened.insert(target)
        if doors[target] != given {
            doors[target] = given
            defaults.set(doors, forKey: Self.doorsKey)
        }
        return given
    }
}
