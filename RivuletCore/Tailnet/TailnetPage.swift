// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation

/// What the Tailscale page shows, on iPhone, iPad and Apple TV alike.
@MainActor
enum TailnetPage {
    struct Machine: Identifiable {
        let machine: TailnetMachine
        let detail: String
        var id: String { machine.address }
        var isOn: Bool { TailnetRoutes.shared.machines.contains { $0.address == machine.address } }
    }

    static var state: String {
        let node = TailnetNode.shared
        guard node.isOn else { return "" }
        if node.status.isRunning { return String(localized: "Connected") }
        if node.status.needsApproval { return String(localized: "Waiting for Approval") }
        if node.status.signIn != nil { return String(localized: "Sign-In Needed") }
        if let error = node.status.error { return error }
        return String(localized: "Connecting…")
    }

    /// The network's machines, then those chosen before that are not in the list now.
    static var machines: [Machine] {
        let status = TailnetNode.shared.status
        let listed = status.machines.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map { machine in
            Machine(machine: TailnetMachine(name: machine.name, address: machine.address),
                    detail: !machine.online ? String(localized: "Offline")
                        : machine.direct ? String(localized: "Direct") : machine.address)
        }
        let missing = TailnetRoutes.shared.machines.filter { chosen in !listed.contains { $0.id == chosen.address } }
        return listed + missing.map { Machine(machine: $0, detail: status.isRunning ? String(localized: "Not Found") : "") }
    }

    static func set(_ machine: Machine, isOn: Bool) {
        TailnetRoutes.shared.set(machine.machine, isOn: isOn)
        // Servers already open hold the address they were opened with.
        MediaProviderRegistry.shared.populateFromCurrentAuth()
        Task { await PlexAuthManager.shared.verifyAndFixConnection() }
    }
}
