// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI
import UIKit

/// Settings > Appearance > People: who shares the app. For the first person.
extension SettingsContent {
    /// The person whose page is open.
    private static var openedViewerID: String?

    /// Hands the app to someone else, once several people share it.
    static var viewerRows: [SettingsRowItem] {
        let store = ViewerStore.shared
        guard store.isShared else { return [] }
        let plex = PlexUserProfileManager.shared
        return [SettingsRowItem(id: "viewer", title: "Person", kind: .selectable(
            isSelected: { false }, value: { store.active?.name ?? "" }, handler: { present(.people, on: $0) }))]
            // The sidebar asks for people, so the profiles of the app's own Plex Home are chosen here.
            + (plex.hasMultipleProfiles && store.hasPlexAccounts ? [SettingsRowItem(id: "plexHomeProfile", title: "Plex Home Profile", kind: .selectable(
                isSelected: { false }, value: { plex.selectedUser?.displayName ?? "" }, handler: { present(.plexUsers, on: $0) }))] : [])
    }

    private static func present(_ choice: ProfilePickerOverlay.Choice, on vc: UIViewController) {
        let host = UIHostingController(rootView: ProfilePickerOverlay(
            isPresented: Binding(get: { true }, set: { [weak vc] shown in if !shown { vc?.dismiss(animated: true) } }),
            shows: choice, canCancel: true))
        host.modalPresentationStyle = .fullScreen
        vc.present(host, animated: true)
    }

    static var people: [SettingsRowItem] {
        ViewerStore.shared.viewers.map { viewer in
            SettingsRowItem(id: "person_\(viewer.id)", verbatim: viewer.name, kind: .navigationAction(
                .person, value: { viewer.code == nil ? "" : String(localized: "Has a code") }, prepare: { openedViewerID = viewer.id }))
        } + [
            // Not a .textEntry, which would show "Not set" beside a button.
            SettingsRowItem(id: "addPerson", title: "Add a Person", kind: .action(destructive: false, handler: presentNewPerson)),
        ] + inviteRow { InvitationDraft(for: nil) }
    }

    private static func presentNewPerson(on vc: UIViewController) {
        vc.present(TextEntryViewController(title: String(localized: "Add a Person"), message: nil, initialText: "") { [weak vc] name in
            ViewerStore.shared.add(name)
            (vc as? SettingsPageViewController)?.reloadRows()
        }, animated: true)
    }

    static var person: [SettingsRowItem] {
        let store = ViewerStore.shared
        guard let id = openedViewerID, let viewer = store.viewers.first(where: { $0.id == id }) else { return [] }
        let current = { store.viewers.first { $0.id == id } }
        var rows = [
            SettingsRowItem(id: "personName", title: "Name", kind: .textEntry(
                value: { current()?.name ?? "" }, placeholder: "", hint: nil, suggestions: [], keyboardType: .default) { store.rename(id, to: $0) }),
            SettingsRowItem(id: "personCode", title: "Code", kind: .textEntry(
                value: { current()?.code == nil ? "" : "set" }, placeholder: String(localized: "None"),
                hint: String(localized: "Four digits, or nothing to remove the code."), suggestions: [], keyboardType: .numberPad, isSecure: true) { typed in
                    if typed.isEmpty || ViewerCode.isValid(typed) { store.setCode(typed.isEmpty ? nil : typed, of: id) }
                }),
        ]
        guard !viewer.isFirst else { return rows }
        rows += [
            SettingsRowItem(id: "personChild", title: "Child", kind: .cycle(
                value: { current()?.childAge.map { String(localized: "\($0) and Under") } ?? String(localized: "No") },
                next: {
                    let ages = [nil] + AgeRating.choices.map(Optional.some)
                    store.setChildAge(ages[((ages.firstIndex(of: current()?.childAge) ?? 0) + 1) % ages.count], of: id)
                })),
            SettingsRowItem(id: "personLiveTV", title: "Live TV and IPTV", kind: .toggle(
                get: { current()?.seesLiveTV ?? true }, set: { store.setSeesLiveTV($0, of: id) })),
        ]
        if !viewer.isChild { rows += plexAccount(of: viewer) }
        rows += OtherServerKind.all.filter { $0.account() != nil }.map { server in
            let name = OtherServerKind.isOneOfSeveral(server) ? server.account()?.name ?? "" : server.kind.displayName
            let mine = { current().flatMap { ServerUserChoice.current(on: server, for: $0, in: store) } }
            let choices = { current().map { ServerUserChoice.all(on: server, for: $0, in: store) } ?? [] }
            return SettingsRowItem(id: "personUser_\(server.id)", title: "\(name) User", kind: .cycle(
                value: { choices().first { $0.userID == mine() }?.title ?? "" },
                next: {
                    let choices = choices().map(\.userID)
                    guard !choices.isEmpty else { return }
                    let next = (choices.firstIndex(of: mine()) ?? -1) + 1
                    store.setServerUser(choices[next % choices.count], on: server.kind, server: server.serverID, of: id)
                }))
        }
        rows += inviteRow { InvitationDraft(for: current()) }
        rows.append(SettingsRowItem(id: "deletePerson", title: "Delete This Person", kind: .action(destructive: true) { vc in
            presentConfirm(on: vc, title: "Delete this person?",
                           message: "The teams, favorites, lists and tracking accounts of \(viewer.name) will be removed.",
                           confirmTitle: "Delete", destructive: true) {
                store.delete(viewer)
                (vc as? SettingsPageViewController)?.onPop?()
            }
        }))
        return rows
    }

    /// Their own Plex account, linked with a code and in place whenever they are here.
    private static func plexAccount(of viewer: Viewer) -> [SettingsRowItem] {
        let store = ViewerStore.shared
        guard PlexAuthManager.shared.hasCredentials else { return [] }
        let id = store.plexAccountID(of: viewer), account = PlexPeople.shared.account(id)
        let state = account?.name ?? (id == nil ? String(localized: "This App’s Account") : String(localized: "Not on This Device"))
        return [SettingsRowItem(id: "personPlex", title: "Plex Account", kind: .selectable(isSelected: { false }, value: { state }, handler: { vc in
            let page = PlexPersonSignInViewController(viewerID: viewer.id)
            page.onClose = { [weak vc, weak page] in
                let settings = vc as? SettingsPageViewController
                guard let failure = page?.failure else { settings?.reloadRows(); return }
                fail(nil, page: settings, title: String(localized: "Couldn't Sign In"), message: failure)
            }
            vc.present(page, animated: true)
        }))] + (id == nil ? [] : [SettingsRowItem(id: "personPlexRemove", title: "Remove Their Plex Account", kind: .action(destructive: true) { vc in
            presentConfirm(on: vc, title: "Remove this Plex account?", message: "\(viewer.name) will share this app’s Plex account again. Nothing changes on Plex.",
                           confirmTitle: "Remove", destructive: true) {
                store.setPlexAccount(nil, of: viewer.id)
                (vc as? SettingsPageViewController)?.reloadRows()
            }
        })])
    }
}

/// The code a person approves with their own Plex account.
private final class PlexPersonSignInViewController: PhoneSignInViewController {
    private let viewerID: String
    private(set) var failure: String?

    init(viewerID: String) {
        self.viewerID = viewerID
        super.init(service: "Plex")
    }

    override func follow() async {
        do {
            let account = try await PlexPeople.shared.link { [weak self] in self?.show(.plex($0)) }
            ViewerStore.shared.setPlexAccount(account, of: viewerID)
        } catch {
            if Task.isCancelled || isCancellationError(error) { return }
            failure = error.localizedDescription
        }
        dismiss(animated: true)
    }
}
