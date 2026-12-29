// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import PhotosUI
import SwiftUI

/// Scan an Invitation: the camera or a picture of the code, then what is left to sign in with.
struct IOSInvitationSheet: View {
    /// An invitation already opened, from the phone's camera or a message.
    var link: String?
    @ObservedObject private var viewers = ViewerStore.shared
    @ObservedObject private var profiles = PlexUserProfileManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var signIn: InvitationSignIn?
    @State private var problem: String?
    @State private var picked: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            Group {
                if !viewers.isManager || profiles.isRestrictedProfile {
                    ContentUnavailableView("Servers are added in the first person's profile.", systemImage: "person.2.circle")
                } else if let signIn {
                    IOSInvitationSignInView(signIn: signIn) { dismiss() }
                } else {
                    scanner
                }
            }
            .navigationTitle("Invitation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } }
            }
        }
        .task(id: link) { if let link { open(link) } }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                defer { picked = nil }
                guard let data = try? await item.loadTransferable(type: Data.self) else { return }
                let texts = await Task.detached { QRCode.texts(in: data) }.value
                if let text = texts.first { open(text) } else { problem = String(localized: "There is no QR code in this picture.") }
            }
        }
    }

    private var scanner: some View {
        VStack(spacing: 20) {
            IOSQRScanner { open($0) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(.rect(cornerRadius: 24, style: .continuous))
            Text(verbatim: problem ?? String(localized: "Point the camera at the code shown by the person who invites you."))
                .foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                .multilineTextAlignment(.center)
            PhotosPicker(selection: $picked, matching: .images) { Label("Choose a Picture of the Code", systemImage: "photo") }
        }
        .padding(20)
    }

    private func open(_ text: String) {
        guard signIn == nil else { return }
        do throws(Invitation.Problem) {
            signIn = InvitationSignIn(try Invitation(link: text))
        } catch {
            problem = switch error {
            case .notAnInvitation: String(localized: "This code isn't an invitation.")
            case .needsNewerApp: String(localized: "This invitation needs a newer version of the app.")
            }
        }
    }
}

/// Where the invitation leads, and what is left to do: a password for each server, or the person's own Plex sign-in.
private struct IOSInvitationSignInView: View {
    let signIn: InvitationSignIn
    let done: () -> Void
    @EnvironmentObject private var plex: PlexSession
    @State private var passwords: [String: String] = [:]
    /// The Plex server being joined, while plex.tv signs the person in.
    @State private var joining: String?
    private let node = TailnetNode.shared

    var body: some View {
        Form {
            Section {} header: {
                if let name = signIn.name { Text("Invitation for \(name)") }
            } footer: {
                Text("Go on only if you know who invited you.")
            }
            if signIn.needsTailscale { tailscaleSection }
            ForEach(signIn.entries) { serverSection($0) }
        }
        .disabled(signIn.checking != nil)
        .onChange(of: signIn.isDone) { _, isDone in if isDone { done() } }
        .sheet(isPresented: Binding(get: { joining != nil }, set: { if !$0 { plexSheetClosed() } })) {
            IOSPlexConnectionSheet().iosSessionObjects(plex)
        }
    }

    private func serverSection(_ entry: InvitationSignIn.Entry) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(verbatim: entry.server.name).font(.headline)
                    Spacer()
                    if entry.isDone { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Signed In") }
                }
                if let url = entry.server.url { Text(verbatim: url.absoluteString).font(.subheadline).foregroundStyle(.secondary) }
                if let user = entry.server.user { Label { Text(verbatim: user) } icon: { Image(systemName: "person") }.font(.subheadline) }
                if let failure = entry.failure { Text(verbatim: failure).font(.subheadline).foregroundStyle(.red) }
            }
            .accessibilityElement(children: .combine)
            if !entry.isDone {
                if entry.server.kind != .plex {
                    IOSFormField("Password", text: Binding(get: { passwords[entry.id] ?? "" }, set: { passwords[entry.id] = $0 }), prompt: "None", kind: .password)
                        .onSubmit { go(entry) }
                }
                Button { go(entry) } label: {
                    HStack(spacing: 8) {
                        if signIn.checking == entry.id {
                            ProgressView()
                            Text("Signing In…")
                        } else {
                            Text(entry.server.kind == .plex ? "Sign In to Plex" : "Sign In")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        } header: {
            Text(verbatim: entry.server.kind.displayName)
        } footer: {
            if !entry.isDone {
                Text(entry.server.kind == .plex
                     ? "Accept the invitation Plex sent by email first, then sign in with your own Plex account."
                     : "The password is sent to this address only. Leave it empty if the user has none.")
            }
        }
    }

    @ViewBuilder private var tailscaleSection: some View {
        Section {
            if TailnetNode.isAvailable {
                LabeledContent { Text(verbatim: TailnetPage.state) } label: { Text(verbatim: "Tailscale") }
                if !node.isOn {
                    Button("Connect") { node.turnOn() }
                } else if let link = node.status.signIn.flatMap(URL.init(string:)) {
                    Link("Sign In to Tailscale", destination: link)
                }
            }
        } footer: {
            Text(TailnetNode.isAvailable
                 ? "Away from home, this invitation goes through Tailscale. Accept the invitation to that network first, then connect here."
                 : "Away from home, this invitation goes through Tailscale. Install the Tailscale app on this device and connect it first.")
        }
        .task {
            while !Task.isCancelled {
                await node.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func go(_ entry: InvitationSignIn.Entry) {
        if entry.server.kind == .plex, PlexAuthManager.shared.authToken == nil {
            // Chosen before plex.tv answers: the server is looked for as soon as the person is in.
            InvitationSignIn.chooseMachine(of: entry.server, among: node.status.machines.map { TailnetMachine(name: $0.name, address: $0.address) })
            PlexAuthManager.shared.invitedServerID = entry.server.id
            joining = entry.id
        } else {
            Task {
                await signIn.signIn(to: entry.id, password: passwords[entry.id] ?? "")
                passwords[entry.id] = nil
            }
        }
    }

    private func plexSheetClosed() {
        guard let id = joining else { return }
        joining = nil
        PlexAuthManager.shared.invitedServerID = nil
        // Closed without signing in: nothing to say.
        if PlexAuthManager.shared.authToken != nil { Task { await signIn.signIn(to: id) } }
    }
}
