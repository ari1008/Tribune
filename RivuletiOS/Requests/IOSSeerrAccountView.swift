// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Account > Requests, for a Seerr or a Silo. Signed out: the address, then the account to use. Signed in: the server, the user and Sign Out.
struct IOSSeerrAccountView: View {
    private let session = SeerrSession.shared
    @State private var address = ""
    @State private var method = SeerrSession.SignInMethod.mediaServer
    @State private var user = ""
    @State private var secret = ""
    @State private var isSigningIn = false
    /// Waiting for plex.tv: with a code to approve, or without while the account here approves by itself.
    @State private var plexCode: PlexApproval.Code?
    @State private var signingInWithPlex: Task<Void, Never>?
    @State private var failure: String?
    @Environment(\.openURL) private var openURL
    @State private var confirmingSignOut = false
    @AppStorage(RequestTarget.key) private var requestTarget = ""

    /// The home's server, for anyone but the first person: they only have an account of their own to give.
    private var homeServer: URL? { ViewerStore.shared.isManager ? nil : session.homeServer }

    var body: some View {
        Form {
            if let account = session.account {
                Section {
                    LabeledContent("Server", value: account.serverName)
                    LabeledContent("User", value: account.userName)
                } footer: {
                    Text("Requests is in the sidebar on iPad, and in Library on iPhone.")
                }
                targetSection
                let synced = session.isShareable && ViewerStore.shared.isManager && CloudSync.shared.isSynced(accountID: SeerrSession.syncID)
                Section {
                    Button("Sign Out", role: .destructive) { confirmingSignOut = true }
                        .confirmationDialog("Sign out of \(account.serverName)?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
                            if synced {
                                Button("This Device Only") { session.signOut() }
                                Button("All Devices", role: .destructive) { session.signOut(scope: .everywhere) }
                            } else {
                                Button("Sign Out", role: .destructive) { session.signOut() }
                            }
                        } message: {
                            if synced {
                                Text("Your \("Seerr") sign-in is shared through iCloud. Sign out of this device only, or of every device?")
                            } else {
                                Text("You can sign back in at any time.")
                            }
                        }
                }
            } else if let plexCode {
                approval(plexCode)
            } else {
                signInSections
            }
        }
        .navigationTitle("Requests")
        .onAppear {
            guard address.isEmpty else { return }
            address = homeServer?.absoluteString ?? ""
            method = session.suggestedMethod
        }
        .onDisappear(perform: cancelPlex)
        .disabled(isSigningIn)
        .alert("Couldn't Sign In", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    /// Which server's gaps can be asked for, once there are several.
    @ViewBuilder private var targetSection: some View {
        let choices = RequestTarget.choices()
        if !choices.isEmpty {
            Section {
                Picker("Request What's Missing From", selection: Binding(get: { choices.contains { $0.id == requestTarget } ? requestTarget : "" },
                                                                        set: { RequestTarget.choose($0.isEmpty ? nil : $0) })) {
                    Text("All Servers").tag("")
                    ForEach(choices) { Text(verbatim: $0.name).tag($0.id) }
                }
            } footer: {
                Text("Choose the server your requests arrive on. What it doesn't have can be requested, even when another server has it.")
            }
        }
    }

    @ViewBuilder private var signInSections: some View {
        if homeServer == nil {
            Section {
                IOSFormField("Address", text: $address, prompt: "Required", kind: .url)
            } header: {
                Text("Server")
            } footer: {
                Text("Your Seerr server's address, with its port. Overseerr and Jellyseerr work too. For Silo, the address you open it at in a browser.")
            }
        }
        Section {
            Picker("Sign In With", selection: $method) {
                Text("Plex Account").tag(SeerrSession.SignInMethod.plex)
                Text("Emby or Jellyfin Account").tag(SeerrSession.SignInMethod.mediaServer)
                Text("Seerr Account").tag(SeerrSession.SignInMethod.seerr)
                Text("\(MediaProviderKind.silo.displayName) Account").tag(SeerrSession.SignInMethod.silo)
                if homeServer == nil { Text("API Key").tag(SeerrSession.SignInMethod.apiKey) }
            }
            switch method {
            case .plex:
                EmptyView()
            case .mediaServer, .silo:
                IOSFormField("Username", text: $user, prompt: "Required", kind: .username)
                IOSFormField("Password", text: $secret, prompt: "None", kind: .password)
            case .seerr:
                IOSFormField("Email", text: $user, prompt: "Required", kind: .username)
                IOSFormField("Password", text: $secret, prompt: "Required", kind: .password)
            case .apiKey:
                IOSFormField("API Key", text: $secret, prompt: "Required", kind: .password)
            }
        } footer: {
            if method == .apiKey {
                Text("In Seerr, open Settings > General. The key acts as the server's owner.")
            } else if method == .silo {
                Text("If your account has several profiles, write the profile after the username, like name#Profile.")
            } else if method == .plex {
                Text("Each person signs in with their own Plex account. Seerr gets an access of its own to it, as on its web page, and no password.")
            } else if homeServer != nil {
                Text("Sign in with your own account, so your requests are in your name.")
            }
        }
        .onChange(of: method) { secret = "" }
        if method == .plex { plexButtons } else { signInButton }
        if RequestLinks.isRequestingOffered { targetSection }
    }

    @ViewBuilder private var plexButtons: some View {
        Section {
            if let account = session.plexAccount {
                Button { signInWithPlex(account.token) } label: {
                    progressLabel { if let name = account.name { Text("Continue as \(name)") } else { Text("Continue") } }
                }
                Button { signInWithPlex(nil) } label: { Text("Use Another Plex Account").frame(maxWidth: .infinity) }
            } else {
                Button { signInWithPlex(nil) } label: { progressLabel { Text("Sign In with Plex") } }
            }
        }
        .disabled(address.isEmpty)
    }

    private func approval(_ code: PlexApproval.Code) -> some View {
        Section {
            IOSApprovalCode(code: code.text, page: code.page)
            Button("Open plex.tv/link") { openURL(code.page) }
            Button("Cancel", role: .cancel, action: cancelPlex)
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Scan with the phone of the person whose account it is, or open \("Plex") here if this device is theirs.")
                Label { Text("Waiting for you to approve on \("Plex")…") } icon: { ProgressView() }
            }
        }
    }

    private func progressLabel(@ViewBuilder _ title: () -> some View) -> some View {
        HStack(spacing: 8) {
            if isSigningIn {
                ProgressView()
                Text("Signing In…")
            } else {
                title()
            }
        }
        .frame(maxWidth: .infinity)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    private var signInButton: some View {
        Section {
            Button(action: signIn) { progressLabel { Text("Sign In") } }
            .disabled(address.isEmpty || (method == .apiKey ? secret.isEmpty : user.isEmpty))
        }
    }

    /// `account` is the one signed in here; without it, a code is shown.
    private func signInWithPlex(_ account: String?) {
        isSigningIn = true
        signingInWithPlex = Task {
            do {
                try await session.signInWithPlex(address: address, account: account) { code in
                    plexCode = code
                    isSigningIn = false
                }
            } catch {
                if Task.isCancelled || isCancellationError(error) { return }
                failure = error.localizedDescription
            }
            plexCode = nil
            signingInWithPlex = nil
            isSigningIn = false
        }
    }

    private func cancelPlex() {
        guard signingInWithPlex != nil else { return }
        signingInWithPlex?.cancel()
        signingInWithPlex = nil
        plexCode = nil
        isSigningIn = false
    }

    private func signIn() {
        isSigningIn = true
        Task {
            defer { isSigningIn = false }
            do {
                try await session.signIn(address: address, method: method,
                                         user: user.trimmingCharacters(in: .whitespacesAndNewlines), secret: secret)
                secret = ""
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
