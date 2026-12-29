// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import UIKit

/// Settings > Servers > Tailscale: this app's own way into the person's private network, and which of its machines to use.
extension SettingsContent {

    static var tailnetRow: [SettingsRowItem] {
        guard TailnetNode.isAvailable else { return [] }
        return [SettingsRowItem(id: "tailnetServer", verbatim: "Tailscale",
                                kind: .navigationAction(.tailnet, value: { TailnetPage.state }, prepare: {}))]
    }

    /// Asks the node how it is each time the page opens: it may have connected since.
    static func prepareTailnet(_ onDone: @escaping () -> Void) {
        Task { @MainActor in
            await TailnetNode.shared.refresh()
            onDone()
        }
    }

    private static func signIn(over vc: UIViewController) {
        let page = TailnetSignInViewController()
        page.onClose = { [weak vc] in (vc as? SettingsPageViewController)?.reloadRows() }
        vc.present(page, animated: true)
    }

    static var tailnet: [SettingsRowItem] {
        let node = TailnetNode.shared
        guard node.isOn else {
            return [SettingsRowItem(id: "tailnetConnect", title: "Connect", kind: .action(destructive: false, handler: { vc in
                node.turnOn()
                signIn(over: vc)
            }))]
        }
        var rows = [SettingsRowItem(id: "tailnetStatus", title: "Status", kind: .info(value: { TailnetPage.state }))]
        if !node.status.isRunning {
            rows.append(SettingsRowItem(id: "tailnetSignIn", title: "Sign In to Tailscale", kind: .action(destructive: false, handler: { vc in
                signIn(over: vc)
            })))
        }
        let machines = TailnetPage.machines
        if !machines.isEmpty {
            rows.append(.header("Through Tailscale"))
            rows += machines.map { machine in
                SettingsRowItem(id: "tailnetMachine_\(machine.id)", verbatim: machine.machine.name,
                                kind: .toggle(get: { machine.isOn }, set: { TailnetPage.set(machine, isOn: $0) }))
            }
        }
        rows.append(SettingsRowItem(id: "tailnetDisconnect", title: "Disconnect", kind: .action(destructive: true, handler: { vc in
            Task { @MainActor in
                await node.turnOff()
                (vc as? SettingsPageViewController)?.reloadRows()
            }
        })))
        return rows
    }
}

/// The sign-in link as a QR code for the phone, as a television has no browser. It closes by itself once connected.
final class TailnetSignInViewController: PhoneSignInViewController {
    init() { super.init(service: "Tailscale") }

    override func follow() async {
        while !Task.isCancelled {
            await TailnetNode.shared.refresh()
            let status = TailnetNode.shared.status
            if status.isRunning { return dismiss(animated: true) }
            show(status.signIn.map {
                Step(link: $0, message: String(localized: "Scan with your phone, then sign in to Tailscale."), detail: $0)
            })
            try? await Task.sleep(for: .seconds(1))
        }
    }
}
