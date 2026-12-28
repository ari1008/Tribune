// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Account > Library > Joined Libraries: which libraries of several servers are shown as one.
struct IOSJoinedLibrariesSettingsView: View {
    @EnvironmentObject private var browse: BrowseStore
    @ObservedObject private var store = LibraryGroupStore.shared
    @State private var isResetting = false

    /// Offered with a second server, to whoever sets up the home.
    static func isOffered(_ browse: BrowseStore) -> Bool {
        !MediaProviderRegistry.shared.joinedServers.isEmpty && ViewerStore.shared.isManager && browse.libraryGroups.contains(where: \.canBeJoined)
    }

    var body: some View {
        let groups = browse.libraryGroups.filter(\.canBeJoined)
        let joined = groups.filter(\.isJoined), alone = groups.filter { !$0.isJoined }
        Form {
            if !joined.isEmpty {
                Section { ForEach(joined) { row($0) } } header: { Text("Joined") } footer: {
                    Text("Each title shows once, whichever server it is on. Nothing changes on your servers.")
                }
            }
            if !alone.isEmpty {
                Section { ForEach(alone) { row($0) } } header: { Text("On Their Own") } footer: {
                    Text("Libraries with the same content and an equivalent name join by themselves. Open one to join it with another.")
                }
            }
            if !store.choices.isEmpty {
                Section {
                    Button("Join Automatically Again") { isResetting = true }
                        .confirmationDialog("Join Automatically Again?", isPresented: $isResetting, titleVisibility: .visible) {
                            Button("Join Automatically Again", role: .destructive) { store.useAutomaticForAll() }
                        } message: {
                            Text("The libraries you joined, separated or renamed go back to the automatic choice, on all your devices.")
                        }
                }
            }
        }
        .navigationTitle("Joined Libraries")
    }

    /// Once each: two libraries can be on one server.
    private func servers(of group: LibraryGroup) -> [String] {
        group.libraries.reduce(into: []) { names, library in
            if let name = browse.labels.badge(providerID: library.providerID), !names.contains(name) { names.append(name) }
        }
    }

    private func row(_ group: LibraryGroup) -> some View {
        NavigationLink {
            IOSJoinedLibrarySettingsView(library: group.libraries[0])
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: group.title)
                    Text(verbatim: servers(of: group).formatted(.list(type: .and)))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: group.libraries[0].iosIcon)
            }
        }
    }
}

/// One group, or one library on its own: what it holds, its name, and what it can be joined with.
private struct IOSJoinedLibrarySettingsView: View {
    /// The page follows this library from one group to the next.
    @State var library: MediaLibrary
    @EnvironmentObject private var browse: BrowseStore
    @ObservedObject private var store = LibraryGroupStore.shared
    @State private var name = ""

    private func isSame(_ a: MediaLibrary, _ b: MediaLibrary) -> Bool { a.providerID == b.providerID && a.id == b.id }

    var body: some View {
        let groups = browse.libraryGroups.filter(\.canBeJoined)
        if let group = groups.first(where: { $0.libraries.contains { isSame($0, library) } }) {
            Form {
                if group.isJoined {
                    Section {
                        TextField("Name", text: $name)
                            .submitLabel(.done)
                            .onSubmit { store.rename(group, to: name) }
                    } header: { Text("Name") } footer: { Text("Leave it empty to use the name from your server.") }
                }
                Section(group.isJoined ? "Joined Libraries" : "Library") {
                    ForEach(group.libraries, id: \.self) { member in
                        HStack {
                            label(member)
                            Spacer()
                            if group.isJoined {
                                Button("Separate") { separate(member, from: group) }
                                    .buttonStyle(.bordered).controlSize(.small)
                                    .accessibilityLabel(Text("Separate \(member.title), \(server(member))"))
                            }
                        }
                    }
                }
                let others = groups.filter { $0.id != group.id && $0.kind == group.kind }
                if !others.isEmpty {
                    Section("Join With") {
                        ForEach(others.flatMap(\.libraries), id: \.self) { other in
                            Button { store.join(other, to: group) } label: {
                                HStack {
                                    label(other)
                                    Spacer()
                                    Image(systemName: "plus.circle").accessibilityHidden(true)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if group.isChosen || group.isNamed {
                    Section {
                        Button("Use the Automatic Choice") { store.useAutomatic(group) }
                    }
                }
            }
            .navigationTitle(group.title)
            .onChange(of: group.title, initial: true) { name = group.title }
            .onDisappear { if group.isJoined { store.rename(group, to: name) } }
        } else {
            ContentUnavailableView("No Libraries", systemImage: "film.stack")
        }
    }

    private func separate(_ member: MediaLibrary, from group: LibraryGroup) {
        if isSame(member, library), let other = group.libraries.first(where: { !isSame($0, member) }) { library = other }
        store.separate(member)
    }

    private func label(_ library: MediaLibrary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: library.title)
            Text(verbatim: server(library)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func server(_ library: MediaLibrary) -> String { browse.labels.badge(providerID: library.providerID) ?? "" }
}
