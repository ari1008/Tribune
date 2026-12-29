// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import SwiftUI

/// Account > Tailscale: this app's own way into the person's private network, and which of its machines to use.
struct IOSTailnetView: View {
    private let node = TailnetNode.shared
    @State private var confirmingDisconnect = false
    /// The routes are not observable: a flip redraws the page.
    @State private var flips = 0

    var body: some View {
        Form {
            if node.isOn { connected } else { invitation }
        }
        .navigationTitle(Text(verbatim: "Tailscale"))
        .task {
            while !Task.isCancelled {
                await node.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var invitation: some View {
        Section {
            Button("Connect") { node.turnOn() }
        } footer: {
            Text("Reach your own servers away from home, without opening them to the internet. Only this app uses it: there is no VPN on the device.")
        }
    }

    @ViewBuilder private var connected: some View {
        Section {
            LabeledContent("Status", value: TailnetPage.state)
            if let link = node.status.signIn.flatMap(URL.init(string:)) {
                Link("Sign In to Tailscale", destination: link)
            }
        }
        let _ = flips
        let machines = TailnetPage.machines
        if !machines.isEmpty {
            Section {
                ForEach(machines) { machine in
                    Toggle(isOn: Binding(get: { machine.isOn }, set: { TailnetPage.set(machine, isOn: $0); flips += 1 })) {
                        VStack(alignment: .leading) {
                            Text(verbatim: machine.machine.name)
                            Text(verbatim: machine.detail).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Through Tailscale")
            } footer: {
                Text("Turn on the machines whose servers you want to reach this way. Everything else, live TV included, goes straight to the internet as before.")
            }
        }
        Section {
            Button("Disconnect", role: .destructive) { confirmingDisconnect = true }
                .confirmationDialog("Disconnect", isPresented: $confirmingDisconnect) {
                    Button("Disconnect", role: .destructive) { Task { await node.turnOff() } }
                }
        }
    }
}
