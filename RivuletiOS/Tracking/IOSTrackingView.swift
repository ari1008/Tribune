// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Account > Tracking: the services what you watch goes to, the question at the end, and the file for Letterboxd.
struct IOSTrackingView: View {
    @Bindable private var hub = TrackingHub.shared

    var body: some View {
        Form {
            Section {
                ForEach(TrackingService.allCases) { service in
                    NavigationLink {
                        IOSTrackingServiceView(service: service)
                    } label: {
                        LabeledContent {
                            if hub.needsSignIn(service) {
                                Text("Sign In Again").foregroundStyle(.orange)
                            } else if hub.isConnected(service) {
                                if let name = hub.accountName(service) { Text(verbatim: name) } else { Text("Connected") }
                            }
                        } label: {
                            // With a plain title and no value, VoiceOver read nothing.
                            Text(verbatim: service.name)
                        }
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("What you watch, your stars and your likes go to every connected service.")
                    // Trakt's terms ask for this sentence.
                    Text("Rivulet uses Trakt but is not endorsed or certified by Trakt.")
                }
            }
            Section {
                Toggle("Ask for Stars at the End", isOn: $hub.asksForRating)
            } footer: {
                Text("After a movie, or a show's last episode.")
            }
            Section {
                if hub.watchedMovies.isEmpty {
                    Text("No movies watched yet").foregroundStyle(.secondary)
                } else {
                    ShareLink(item: LetterboxdFile(csv: letterboxdCSV), preview: SharePreview("Letterboxd.csv")) {
                        Label("Export Movies", systemImage: "square.and.arrow.up")
                    }
                }
                Link("Open Letterboxd Import", destination: URL(string: "https://letterboxd.com/import/")!)
            } header: {
                Text(verbatim: "Letterboxd")
            } footer: {
                Text("Letterboxd doesn't let personal apps connect. Export the movies you finished here with your stars, then import the file.")
            }
        }
        .navigationTitle("Tracking")
    }

    private var letterboxdCSV: String {
        LetterboxdExport.csv(hub.watchedMovies) { hub.opinion(of: $0).score }
    }
}

private struct LetterboxdFile: Transferable {
    let csv: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { Data($0.csv.utf8) }
            .suggestedFileName("Letterboxd.csv")
    }
}

/// Connects one service: a code approved on its site, with each person's own account. The first time, the person who
/// looks after the app also gives the client ID of their app registration, which then serves the whole home.
private struct IOSTrackingServiceView: View {
    let service: TrackingService
    private let hub = TrackingHub.shared
    private let apps = TrackingApps.shared
    @Environment(\.openURL) private var openURL
    @State private var clientID = ""
    @State private var isChangingClientID = false
    @State private var code: TrackingDeviceCode?
    @State private var connecting: Task<Void, Never>?
    @State private var failure: String?

    private var managesApp: Bool { ViewerStore.shared.isManager }

    var body: some View {
        Form {
            if hub.isConnected(service), !hub.needsSignIn(service) {
                Section {
                    LabeledContent("Account", value: hub.accountName(service) ?? String(localized: "Connected"))
                    Button("Disconnect", role: .destructive) { hub.disconnect(service) }
                } footer: {
                    if !service.hasLikes { Text("\(service.name) has stars but no likes.") }
                }
                familySection
            } else if let code {
                approval(code)
            } else if let known = apps.clientIDs[service], !isChangingClientID {
                Section {
                    Button("Connect \(service.name)") { connect(known) }
                        .disabled(connecting != nil)
                } footer: {
                    Text("Each person connects their own \(service.name) account. An account is free.")
                }
                familySection
                if managesApp {
                    Section { Button("Change Client ID") { isChangingClientID = true } }
                }
            } else if managesApp {
                registration
            } else {
                Section {
                    Text("\(service.name) isn't set up yet. The first person of this app does it once, then you only approve a code.")
                }
            }
        }
        .navigationTitle(service.name)
        .onDisappear(perform: cancel)
        .alert("Couldn't Connect", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func approval(_ code: TrackingDeviceCode) -> some View {
        Section {
            VStack(spacing: 16) {
                if let image = QRCode.image(code.page.absoluteString, side: 600) {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.none)
                        .scaledToFit()
                        .frame(width: 200, height: 200)
                        .padding(12)
                        .background(.white, in: .rect(cornerRadius: 16))
                }
                Text(verbatim: code.userCode)
                    .font(.title.monospaced().bold())
                    .textSelection(.enabled)
                    .speechSpellsOutCharacters()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .listRowSeparator(.hidden)
            if service.pageHasCode {
                Button("Open \(service.name)") { openURL(code.page) }
            } else {
                Button("Copy the Code and Open \(service.name)") {
                    UIPasteboard.general.string = code.userCode
                    openURL(code.page)
                }
            }
            Button("Cancel", role: .cancel, action: cancel)
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Scan with the phone of the person whose account it is, or open \(service.name) here if this device is theirs.")
                Label { Text("Waiting for you to approve on \(service.name)…") } icon: { ProgressView() }
            }
        }
    }

    /// Trakt lets nobody else in until they are invited, which only the app's maker can do.
    @ViewBuilder private var familySection: some View {
        if managesApp, service == .trakt {
            Section {
                Link("Invite Someone on Trakt", destination: service.registrationURL)
            } header: {
                Text("Family")
            } footer: {
                Text("Before someone else connects, invite their Trakt account on your app's page. Trakt allows 16 people.")
            }
        }
    }

    @ViewBuilder private var registration: some View {
        Section {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                Label { Text(step) } icon: { Image(systemName: "\(index + 1).circle") }
            }
            Link("Create an App on \(service.name)", destination: service.registrationURL)
        } footer: {
            Text("This is done once for the whole family.")
        }
        Section {
            // Not plain text: that kind adds a capital, which would spoil a typed client ID.
            IOSFormField("Client ID", text: $clientID, prompt: "Required", kind: .username)
            Button("Connect") { connect(clientID) }
                .disabled(TrackingClient.cleaned(clientID).isEmpty || connecting != nil)
            if isChangingClientID {
                Button("Cancel", role: .cancel) { isChangingClientID = false }
            }
        } footer: {
            Text("The client ID isn't a password. The client secret is never needed here.")
        }
    }

    /// What to do on the service's site, in its own words for the choices it offers there.
    private var steps: [LocalizedStringKey] {
        switch service {
        case .trakt: [
            "Sign in on Trakt's developer site and connect a GitHub account. Trakt requires one to create an app.",
            "Create an app. It can stay in Development, and any redirect address will do.",
            "Copy its client ID and paste it below.",
        ]
        case .simkl: [
            "Sign in on Simkl and create a new app with AUTH V2. An older AUTH V1 app doesn't work.",
            "Choose the type “TV, devices & command line”. It can't be changed later.",
            "Copy its client ID and paste it below.",
        ]
        }
    }

    private func connect(_ clientID: String) {
        connecting = Task {
            do {
                try await hub.signIn(service, clientID: clientID) { code = $0 }
                isChangingClientID = false
            } catch {
                if Task.isCancelled || isCancellationError(error) { return }
                failure = error.localizedDescription
            }
            code = nil
            connecting = nil
        }
    }

    private func cancel() {
        connecting?.cancel()
        connecting = nil
        code = nil
    }
}
