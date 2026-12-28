// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// Servers > Joined Libraries: which libraries of several servers are shown as one, as on iPhone and iPad.
extension SettingsContent {
    /// The library whose page is open. The page follows it from one group to the next.
    static var openedLibrary: MediaLibrary?

    private static var joinableGroups: [LibraryGroup] { DeviceCatalog.shared.libraryGroups.filter(\.canBeJoined) }

    static var openedGroup: LibraryGroup? {
        guard let openedLibrary else { return nil }
        return joinableGroups.first { $0.libraries.contains { isSame($0, openedLibrary) } }
    }

    /// Offered with a second server, to whoever sets up the home.
    static var joinedLibrariesRow: [SettingsRowItem] {
        guard !MediaProviderRegistry.shared.joinedServers.isEmpty, ViewerStore.shared.isManager, !joinableGroups.isEmpty else { return [] }
        return [SettingsRowItem(id: "joinedLibraries", title: "Joined Libraries", kind: .navigation(.joinedLibraries))]
    }

    static var joinedLibraries: [SettingsRowItem] {
        let groups = joinableGroups
        let joined = groups.filter(\.isJoined), alone = groups.filter { !$0.isJoined }
        var rows: [SettingsRowItem] = []
        if !joined.isEmpty { rows += [.header("Joined")] + joined.map(row) }
        if !alone.isEmpty { rows += [.header("On Their Own")] + alone.map(row) }
        if !LibraryGroupStore.shared.choices.isEmpty {
            rows += [.header(verbatim: ""), SettingsRowItem(id: "joinedAutomatic", title: "Join Automatically Again", kind: .action(destructive: true) { vc in
                presentConfirm(on: vc, title: "Join Automatically Again?",
                               message: "The libraries you joined, separated or renamed go back to the automatic choice, on all your devices.",
                               confirmTitle: "Join Automatically Again", destructive: true) {
                    LibraryGroupStore.shared.useAutomaticForAll()
                    reload(vc)
                }
            })]
        }
        return rows
    }

    static var joinedLibrary: [SettingsRowItem] {
        guard let group = openedGroup else { return [] }
        let store = LibraryGroupStore.shared
        var rows: [SettingsRowItem] = []
        if group.isJoined {
            rows.append(SettingsRowItem(id: "joinedName", title: "Name", kind: .textEntry(
                value: { openedGroup?.title ?? "" }, placeholder: String(localized: "Name"), hint: nil, suggestions: [],
                keyboardType: .default, set: { name in openedGroup.map { store.rename($0, to: name) } })))
            rows += [.header("Joined Libraries")] + group.libraries.map { member in
                SettingsRowItem(id: "joinedMember_\(member.settingsKey)", title: "Separate \(member.title), \(server(member))",
                                kind: .action(destructive: false) { vc in
                    if let openedLibrary, isSame(member, openedLibrary) { self.openedLibrary = group.libraries.first { !isSame($0, member) } ?? member }
                    store.separate(member)
                    reload(vc)
                })
            }
        }
        let others = joinableGroups.filter { $0.id != group.id && $0.kind == group.kind }.flatMap(\.libraries)
        if !others.isEmpty {
            rows += [.header("Join With")] + others.map { other in
                SettingsRowItem(id: "joinWith_\(other.settingsKey)", verbatim: "\(other.title) (\(server(other)))",
                                kind: .action(destructive: false) { vc in
                    if let group = openedGroup { store.join(other, to: group) }
                    reload(vc)
                })
            }
        }
        if group.isChosen || group.isNamed {
            rows += [.header(verbatim: ""), SettingsRowItem(id: "joinedAutomatic", title: "Use the Automatic Choice", kind: .action(destructive: false) { vc in
                if let group = openedGroup { store.useAutomatic(group) }
                reload(vc)
            })]
        }
        return rows
    }

    private static func row(_ group: LibraryGroup) -> SettingsRowItem {
        // Once each: two libraries can be on one server.
        let servers = group.libraries.map(server).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return SettingsRowItem(id: "joined_\(group.id)", verbatim: group.title,
                               kind: .navigationAction(.joinedLibrary, value: { servers.formatted(.list(type: .and)) },
                                                       prepare: { openedLibrary = group.libraries.first }))
    }

    private static func reload(_ vc: UIViewController) { (vc as? SettingsPageViewController)?.reloadRows() }

    private static func isSame(_ a: MediaLibrary, _ b: MediaLibrary) -> Bool { a.providerID == b.providerID && a.id == b.id }

    private static func server(_ library: MediaLibrary) -> String {
        ServerLabels(providers: PersonalHomeRows.providers).badge(providerID: library.providerID) ?? ""
    }
}
