// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation
import Network
import Observation
#if canImport(Tailnet)
import Tailnet
#endif

/// The app's own Tailscale node. It lives inside the app, so there is no VPN on the device and no other app is
/// concerned. `TailnetRoutes` says what goes through it. Built from `Tailnet/` by `Tailnet/build-apple.sh`; without that
/// library the app builds all the same and `isAvailable` is false.
@MainActor @Observable
final class TailnetNode {
    static let shared = TailnetNode()

    nonisolated struct Status: Decodable, Equatable, Sendable {
        nonisolated struct Machine: Decodable, Equatable, Sendable {
            let name: String
            let address: String
            let online: Bool
            /// False while Tailscale relays the traffic, which is slow.
            let direct: Bool
        }
        var state = "Stopped"
        var signIn: String?
        var address: String?
        var error: String?
        var machines: [Machine] = []

        var isRunning: Bool { state == "Running" }
        var needsApproval: Bool { state == "NeedsMachineAuth" }
    }

    private(set) var status = Status()
    /// The person connected this device to their network, or is doing so.
    private(set) var isOn = UserDefaults.standard.bool(forKey: onKey)

    private static let onKey = "tailnet.on"
    private static let keysName = "keys"
    nonisolated private static let keysService = "com.rivulet.tailnet"
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var foreground: (any NSObjectProtocol)?
    @ObservationIgnored private var hasStarted = false

    static var isAvailable: Bool {
        #if canImport(Tailnet)
        true
        #else
        false
        #endif
    }

    /// At launch, before anything asks a server: costs nothing unless the person uses it.
    func startIfOn() {
        if isOn { start() }
    }

    func turnOn() {
        isOn = true
        UserDefaults.standard.set(true, forKey: Self.onKey)
        start()
    }

    /// This device leaves the network, and nothing of it stays here.
    func turnOff() async {
        isOn = false
        UserDefaults.standard.set(false, forKey: Self.onKey)
        TailnetRoutes.shared.use(nil)
        TailnetRoutes.shared.forgetAll()
        pathMonitor?.cancel()
        pathMonitor = nil
        hasStarted = false
        await Task.detached { Self.signOut() }.value
        KeychainHelper.delete(Self.keysName, service: Self.keysService)
        status = Status()
    }

    func refresh() async {
        guard hasStarted else { return }
        let now = await Task.detached { Self.readStatus() }.value
        if hasStarted, now != status { status = now }
    }

    private func start() {
        guard !hasStarted, Self.isAvailable else { return }
        hasStarted = true
        let folder = URL.cachesDirectory.appending(path: "Tailnet", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var control = ""
        #if DEBUG
        control = ProcessInfo.processInfo.environment["TAILNET_CONTROL"] ?? ""
        #endif
        // The model ("ipad16"), never the name its owner gave it.
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 && $0 != UInt8(ascii: ",") }, as: UTF8.self) }
        let name = "tribune-" + model.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        Self.start(folder: folder.path, name: name, control: control,
                   keys: KeychainHelper.get(Self.keysName, service: Self.keysService) ?? "")
        TailnetRoutes.shared.use({ Self.openDoor($0, $1, $2) }, isHome: { Self.isHome($0) })
        followKeys()
        // What the settings say of it, until it is in.
        Task {
            for _ in 0..<30 where !status.isRunning {
                await refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }

        if foreground == nil {
            foreground = NotificationCenter.default.addObserver(forName: HostPlatform.willEnterForeground, object: nil, queue: .main) { _ in
                Self.wake()
            }
        }
        let monitor = NWPathMonitor()
        // Its first word is the path the node has just started on.
        nonisolated(unsafe) var isFirst = true
        monitor.pathUpdateHandler = { _ in
            if isFirst { isFirst = false } else { Self.wake() }
        }
        monitor.start(queue: DispatchQueue(label: "rivulet.tailnet-path"))
        pathMonitor = monitor
    }

    /// The node's keys change on their own from time to time: each time, they go to the Keychain.
    private func followKeys() {
        #if canImport(Tailnet)
        Thread.detachNewThread {
            var seen: Int32 = 0
            while let text = TailnetNextKeys(&seen) {
                let keys = String(cString: text)
                TailnetFree(text)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard TailnetNode.shared.isOn else { return }
                        KeychainHelper.set(keys, forKey: Self.keysName, service: Self.keysService)
                    }
                }
            }
        }
        #endif
    }

    // MARK: - The library

    #if canImport(Tailnet)
    nonisolated private static func text(_ given: UnsafeMutablePointer<CChar>?) -> String {
        guard let given else { return "" }
        defer { TailnetFree(given) }
        return String(cString: given)
    }

    nonisolated private static func start(folder: String, name: String, control: String, keys: String) {
        _ = folder.withCString { folder in name.withCString { name in control.withCString { control in keys.withCString { keys in
            text(TailnetStart(UnsafeMutablePointer(mutating: folder), UnsafeMutablePointer(mutating: name),
                              UnsafeMutablePointer(mutating: control), UnsafeMutablePointer(mutating: keys)))
        } } } }
    }

    nonisolated private static func readStatus() -> Status {
        (try? JSONDecoder().decode(Status.self, from: Data(text(TailnetStatus()).utf8))) ?? Status()
    }

    nonisolated private static func openDoor(_ host: String, _ port: Int, _ wanted: Int) -> Int? {
        let given = host.withCString { TailnetOpen(UnsafeMutablePointer(mutating: $0), Int32(port), Int32(wanted)) }
        return given == 0 ? nil : Int(given)
    }

    nonisolated private static func isHome(_ door: Int) -> Bool { TailnetIsHome(Int32(door)) != 0 }
    nonisolated private static func wake() { TailnetWake() }
    nonisolated private static func signOut() { _ = text(TailnetSignOut()); TailnetStop() }
    #else
    nonisolated private static func start(folder: String, name: String, control: String, keys: String) {}
    nonisolated private static func readStatus() -> Status { Status() }
    nonisolated private static func openDoor(_ host: String, _ port: Int, _ wanted: Int) -> Int? { nil }
    nonisolated private static func isHome(_ door: Int) -> Bool { false }
    nonisolated private static func wake() {}
    nonisolated private static func signOut() {}
    #endif
}
