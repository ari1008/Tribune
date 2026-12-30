// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import PhotosUI
import SwiftUI

/// Account > People: who shares the app, and when to ask who is watching. For the first person.
struct IOSViewersView: View {
    @ObservedObject private var store = ViewerStore.shared
    @ObservedObject private var profiles = PlexUserProfileManager.shared
    @State private var isAdding = false
    @State private var name = ""
    @State private var added: Viewer?

    var body: some View {
        List {
            Section {
                ForEach(store.viewers) { viewer in
                    NavigationLink { IOSViewerPage(id: viewer.id) } label: { row(viewer) }
                }
                Button("Add a Person", systemImage: "plus") {
                    name = ""
                    isAdding = true
                }
                if InvitationDraft.isOffered {
                    NavigationLink { IOSInviteView(InvitationDraft(for: nil)) } label: { Label("Invite With a QR Code", systemImage: "qrcode") }
                }
            } footer: {
                Text("Each person has their own teams, favorite channels, channel lists, hidden scores, languages and tracking accounts. Give them their own Plex, Jellyfin or Emby user to keep what they watch apart too.")
            }
            if store.isShared {
                Section {
                    Picker("Ask Who’s Watching", selection: Binding(get: { profiles.asksAfter }, set: { profiles.profilePickerAfter = $0 })) {
                        ForEach(PlexUserProfileManager.profilePickerChoices, id: \.self) { Text(Self.title($0)).tag($0) }
                    }
                } footer: {
                    Text("Asked when Rivulet opens after this long. Turn it off on a phone only you use. This choice stays on this device.")
                }
            }
        }
        .navigationTitle("People")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $added) { IOSViewerPage(id: $0.id) }
        .alert("Add a Person", isPresented: $isAdding) {
            TextField("Name", text: $name)
            Button("Add") { added = store.add(name) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func row(_ viewer: Viewer) -> some View {
        HStack(spacing: 12) {
            IOSViewerBadge(viewer: viewer)
            Text(verbatim: viewer.name)
            Spacer()
            if let age = viewer.childAge { Text("Child, \(age) and Under").font(.subheadline).foregroundStyle(.secondary) }
            if viewer.code != nil { Image(systemName: "lock.fill").foregroundStyle(.secondary).accessibilityLabel("Has a code") }
        }
    }

    private static func title(_ after: TimeInterval?) -> String {
        switch after {
        case nil: String(localized: "Never")
        case 0: String(localized: "Every Time")
        case let seconds? where seconds < 60: String(localized: "After \(Int(seconds)) Seconds")
        case let seconds?: String(localized: "After \(Int(seconds / 60)) Minutes")
        }
    }
}

/// One person: their name, photo, code and server users. Everyone has theirs; the first person has everyone's.
struct IOSViewerPage: View {
    let id: String
    @ObservedObject private var store = ViewerStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var picked: PhotosPickerItem?
    @State private var isChoosingCode = false
    @State private var isDeleting = false
    /// Bumped when a server user was added, to read the lists again.
    @State private var revision = 0

    private var viewer: Viewer? { store.viewers.first { $0.id == id } }

    var body: some View {
        Form {
            if let viewer {
                identity(viewer)
                if store.childAge == nil { codeSection(viewer) }
                if store.isManager {
                    accessSection(viewer)
                    plexSection(viewer)
                    serverSection(viewer)
                    inviteSection(viewer)
                }
                if store.isManager, !viewer.isFirst {
                    Section { Button("Delete This Person", role: .destructive) { isDeleting = true } }
                }
            }
        }
        .navigationTitle(viewer?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { name = viewer?.name ?? "" }
        .onDisappear { store.rename(id, to: name) }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let photo = Viewer.photo(from: data) { store.setPhoto(photo, of: id) }
                picked = nil
            }
        }
        .sheet(isPresented: $isChoosingCode) {
            IOSCodeSheet(title: String(localized: "New Code"), length: ViewerCode.length...ViewerCode.length,
                         newCodeNote: String(localized: "Four digits, asked before this profile opens.")) { code in
                store.setCode(code, of: id)
                return nil
            }
        }
        .alert("Delete this person?", isPresented: $isDeleting, presenting: viewer) { viewer in
            Button("Delete", role: .destructive) {
                store.delete(viewer)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: { viewer in
            Text("The teams, favorites, lists and tracking accounts of \(viewer.name) will be removed.")
        }
    }

    private func identity(_ viewer: Viewer) -> some View {
        Section {
            HStack(spacing: 16) {
                IOSViewerBadge(viewer: viewer, size: 64)
                PhotosPicker(selection: $picked, matching: .images) { Text(viewer.photo == nil ? "Choose a Photo" : "Change Photo") }
                    .buttonStyle(.borderless)
                if viewer.photo != nil {
                    Spacer()
                    Button("Remove", role: .destructive) { store.setPhoto(nil, of: id) }.buttonStyle(.borderless)
                }
            }
            TextField("Name", text: $name)
                .submitLabel(.done)
                .onSubmit { store.rename(id, to: name) }
        }
    }

    private func codeSection(_ viewer: Viewer) -> some View {
        Section {
            Button(viewer.code == nil ? "Choose a Code" : "Change the Code") { isChoosingCode = true }
            if viewer.code != nil {
                Button("Remove the Code", role: .destructive) { store.setCode(nil, of: id) }.disabled(store.isNeeded(codeOf: viewer))
            }
        } header: {
            Text("Code")
        } footer: {
            Text(store.isNeeded(codeOf: viewer) ? "This code also keeps a child in their own profile." : "Without a code, anyone who has this device can open this profile.")
        }
    }

    /// What the first person gives someone: a child's films, and Live TV.
    @ViewBuilder private func accessSection(_ viewer: Viewer) -> some View {
        if !viewer.isFirst {
            Section {
                Picker("Child", selection: Binding(get: { viewer.childAge }, set: { store.setChildAge($0, of: id) })) {
                    Text("No").tag(Int?.none)
                    ForEach(AgeRating.choices, id: \.self) { Text("\($0) and Under").tag(Optional($0)) }
                }
                .disabled(store.first?.code == nil)
            } footer: {
                Text(store.first?.code == nil
                     ? "Choose a code for your own profile first. It is asked to leave a child’s profile."
                     : "A child sees only the movies and shows rated for their age, without settings or requests. Titles without a rating are hidden.")
            }
            Section {
                Toggle("Live TV and IPTV", isOn: Binding(get: { viewer.seesLiveTV }, set: { store.setSeesLiveTV($0, of: id) }))
            } footer: {
                Text(viewer.isChild
                     ? "Channels have no age rating: a child sees all of them but the adult ones, and no IPTV movies."
                     : "Off, Live TV and the IPTV movies are not shown to this person. They can still add a subscription of their own.")
            }
        }
    }

    @ViewBuilder private func inviteSection(_ viewer: Viewer) -> some View {
        if !viewer.isFirst, InvitationDraft.isOffered {
            Section {
                NavigationLink { IOSInviteView(InvitationDraft(for: viewer)) } label: { Label("Invite With a QR Code", systemImage: "qrcode") }
            } footer: {
                Text(viewer.isChild
                     ? "For the app on their own phone. The age chosen here stays on this device: set the limits of their account on the server too."
                     : "For the app on their own phone: they scan the code and sign in.")
            }
        }
    }

    /// Their own Plex account. Not for a child, who never sees Plex.
    @ViewBuilder private func plexSection(_ viewer: Viewer) -> some View {
        let _ = revision
        if !viewer.isFirst, !viewer.isChild, PlexAuthManager.shared.hasCredentials {
            let plexID = store.plexAccountID(of: viewer), account = PlexPeople.shared.account(plexID)
            Section {
                NavigationLink {
                    IOSPersonPlexView(viewer: viewer) { revision += 1 }
                } label: {
                    LabeledContent("Plex Account") {
                        if let account { Text(verbatim: account.name) } else { Text(plexID == nil ? "This App’s Account" : "Not on This Device") }
                    }
                }
                if plexID != nil {
                    Button("Remove Their Plex Account", role: .destructive) {
                        store.setPlexAccount(nil, of: id)
                        revision += 1
                    }
                }
            } footer: {
                Text("With their own Plex account, in a Plex Home or not, this person has their own Continue Watching, watched titles and watchlist. They approve a code once on each device.")
            }
        }
    }

    /// Which user of each signed-in server this person is.
    @ViewBuilder private func serverSection(_ viewer: Viewer) -> some View {
        let _ = revision
        let servers = OtherServerKind.all.filter { $0.account() != nil }
        if !viewer.isFirst, !servers.isEmpty {
            Section {
                ForEach(servers) { server in
                    let choices = ServerUserChoice.all(on: server, for: viewer, in: store)
                    let name = OtherServerKind.isOneOfSeveral(server) ? server.account()?.name ?? "" : server.kind.displayName
                    Picker(selection: Binding(get: { ServerUserChoice.current(on: server, for: viewer, in: store) },
                                              set: { store.setServerUser($0, on: server.kind, server: server.serverID, of: id) })) {
                        ForEach(choices) { Text(verbatim: $0.title).tag($0.userID) }
                    } label: {
                        Text(verbatim: name)
                    }
                    NavigationLink("Add a User of \(name)") {
                        let known = Set(server.users().map(\.id))
                        IOSServerAddUserView(server: server) {
                            revision += 1
                            // Added from here: it is this person's.
                            if let new = server.users().first(where: { !known.contains($0.id) }) { store.setServerUser(new.id, on: server.kind, server: server.serverID, of: id) }
                        }
                    }
                }
            } header: {
                Text("Server User")
            } footer: {
                if viewer.isChild, servers.contains(where: OtherServerKind.isOneOfSeveral) {
                    Text("With several servers, a child sees only those you choose a user for. A movie one of them rates too old for the child stays hidden on all of them.")
                } else {
                    Text("With their own user, this person has their own Continue Watching, watched titles and favorites.")
                }
            }
        }
    }
}
