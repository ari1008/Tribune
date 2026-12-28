// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//
//  EmbySettingsContent.swift
//  Rivulet
//
//  Settings > Servers > Emby Server. Signed out: the Jellyfin page's form
//  (shared draft and failure popup) without Quick Connect, which Emby lacks,
//  and Emby Connect on a page of its own (EmbyConnectSettingsContent.swift).
//  Signed in: the server, the user, Refresh and Sign Out.
//

import Combine
import Foundation
import UIKit

extension SettingsContent {

    private static var embyName: String { MediaProviderKind.emby.displayName }

    /// Which server the Emby pages are about.
    enum OpenedEmby: Equatable {
        /// The first one, or the form that signs in to it.
        case first
        case server(String)
        /// The form that adds one more.
        case another
    }
    static var openedEmby = OpenedEmby.first

    private static var openedEmbyAccount: EmbySession.Account? {
        switch openedEmby {
        case .first: EmbySession.account
        case .server(let id): EmbySession.account(on: id)
        case .another: nil
        }
    }

    /// Settings > Servers: a row per signed-in Emby server, then the form that adds another.
    static var embyServerRows: [SettingsRowItem] {
        let accounts = EmbySession.accounts
        func row(_ id: String, _ title: String.LocalizationValue, _ opened: OpenedEmby, value: @escaping () -> String) -> SettingsRowItem {
            SettingsRowItem(id: id, title: title, kind: .navigationAction(.emby, value: value, prepare: {
                openedEmby = opened
                addSourceDraft = AddSourceDraft()
            }))
        }
        let first = row("embyServer", "Emby Server", .first, value: { EmbySession.account?.serverName ?? "" })
        guard !accounts.isEmpty else { return [first] }
        return [first] + accounts.dropFirst().map { account in
            row("embyServer_\(account.providerID)", "Emby Server", .server(account.providerID), value: { account.serverName })
        } + [row("embyAddServer", "Add Another \(embyName) Server", .another, value: { "" })]
    }

    /// Settings > Servers, after them: whose copy of a title comes first, once there are several.
    static var preferredServerRows: [SettingsRowItem] {
        guard !PreferredServer.choices().isEmpty else { return [] }
        return [SettingsRowItem(id: "preferredServer", title: "Play First From", kind: .cycle(
            value: { PreferredServer.current(among: PreferredServer.choices())?.name ?? "" },
            next: {
                let choices = PreferredServer.choices()
                guard let current = PreferredServer.current(among: choices).flatMap(choices.firstIndex(of:)) else { return }
                PreferredServer.choose(choices[(current + 1) % choices.count].id)
            }))]
    }

    static var emby: [SettingsRowItem] {
        if let account = openedEmbyAccount {
            let hasLiveTV = EmbyLiveTVProvider.hiddenSources.contains { $0.id == account.providerID }
                || LiveTVDataStore.shared.sources.contains { $0.id == account.providerID }
            return [
                SettingsRowItem(id: "embyServerInfo", title: "Server",
                                kind: .info(value: { account.serverName }))
            ] + (hasLiveTV ? [embyLiveTVToggle(id: "embyLiveTV")] : []) + [
            ] + embyUserRows(active: account) + [
                embyRequestLinkRow(account.providerID),
                SettingsRowItem(id: "embyRefresh", title: "Refresh",
                                kind: .action(destructive: false, handler: { vc in
                    let page = vc as? SettingsPageViewController
                    // Every surface repaints from the server, favorites rows included (ServerDataStore reloads on it).
                    NotificationCenter.default.post(name: .plexDataNeedsRefresh, object: nil)
                    page?.reloadRows()
                    Task { @MainActor [weak page] in
                        for await loading in ServerDataStore.shared.$isLoading.values where !loading { break }
                        page?.reloadRows()
                    }
                }), isBusy: { ServerDataStore.shared.isLoading }),
                SettingsRowItem(id: "embySignOut", title: "Sign Out",
                                kind: .action(destructive: true, handler: { vc in
                    func signOut(_ scope: SignOutScope?) {
                        Task { @MainActor in
                            await EmbySession.signOut(on: account.providerID, scope: scope)
                            addSourceDraft = AddSourceDraft()
                            let page = vc as? SettingsPageViewController
                            // With others left there is no form to show in its place.
                            if EmbySession.account == nil { openedEmby = .first; page?.reloadRows() } else { page?.onPop?() }
                        }
                    }
                    if CloudSync.shared.isSynced(accountID: account.providerID) {
                        presentSignOutChoice(
                            on: vc, title: String(localized: "Sign Out of Emby?"),
                            message: String(localized: "Your Emby sign-in is shared through iCloud. Sign out of this device only, or of every device?"),
                            thisDevice: { signOut(.thisDevice) }, everywhere: { signOut(.everywhere) })
                    } else {
                        signOut(nil)
                    }
                }))
            ]
        }

        guard let draft = addSourceDraft else { return [] }
        return [embyConnectRow] + embySteps(draft).map(\.row) + [
            showPasswordRow(draft),
            SettingsRowItem(id: "embySignIn",
                            title: draft.status == .checking ? "Signing In…" : "Sign In",
                            kind: .action(destructive: false, handler: { vc in
                                signInEmby(draft, on: vc)
                            }))
        ]
    }

    /// Where this server's owner takes requests, when it is not Seerr.
    private static func embyRequestLinkRow(_ server: String) -> SettingsRowItem {
        SettingsRowItem(id: "embyRequestLink", title: "Request Link", kind: .textEntry(
            value: { RequestLinks.shared.link(for: server)?.absoluteString ?? "" }, placeholder: String(localized: "None"),
            hint: String(localized: "The Discord invitation or web page where this server's owner takes requests, or nothing to remove it."),
            suggestions: [], keyboardType: .URL) { RequestLinks.shared.set($0, for: server) })
    }

    /// One row per signed-in user, the active one checked, when there is more than one;
    /// then Add User, and Remove User once there is someone to remove.
    private static func embyUserRows(active: EmbySession.Account) -> [SettingsRowItem] {
        let server = active.providerID
        let users = EmbySession.users(on: server)
        let userRows: [SettingsRowItem] = users.count > 1
            ? users.sorted { $0.userName.localizedStandardCompare($1.userName) == .orderedAscending }.map { user in
                SettingsRowItem(id: "embyUser_\(user.userID)", verbatim: user.userName, kind: .selectable(
                    isSelected: { EmbySession.account(on: server)?.userID == user.userID },
                    value: { nil },
                    handler: { vc in
                        Task { @MainActor in
                            let result = await EmbySession.switchUser(to: user.userID, on: server)
                            let page = vc as? SettingsPageViewController
                            if let message = result.message(userName: user.userName) {
                                fail(nil, page: page, title: ServerUserSwitchResult.failureTitle, message: message)
                            } else {
                                reloadAfterServerLoad(page)
                            }
                        }
                    }))
            }
            : [SettingsRowItem(id: "embyUserInfo", title: "User", kind: .info(value: { active.userName }))]
        return userRows + [
            SettingsRowItem(id: "embyAddUser", title: "Add User",
                            kind: .navigationAction(.embyAddUser, value: nil, prepare: { addSourceDraft = AddSourceDraft() }))
        ] + (EmbySession.savedUsers(on: server).isEmpty ? [] : [
            SettingsRowItem(id: "embyRemoveUser", title: "Remove User", kind: .navigation(.embyRemoveUser))
        ])
    }

    /// Redraws `page` now and again once the server rows stop loading, as Refresh does, so its
    /// spinner stops: a user switch reloads them, and the first redraw lands while they load.
    static func reloadAfterServerLoad(_ page: SettingsPageViewController?) {
        page?.reloadRows()
        Task { @MainActor [weak page] in
            for await loading in ServerDataStore.shared.$isLoading.values where !loading { break }
            page?.reloadRows()
        }
    }

    /// Settings > Emby Server > Add User: another user of the same server, signed in beside the active one.
    static var embyAddUser: [SettingsRowItem] {
        guard openedEmbyAccount != nil, let draft = addSourceDraft else { return [] }
        return Array(embySteps(draft).dropFirst()).map(\.row) + [
            showPasswordRow(draft),
            SettingsRowItem(id: "embySignIn",
                            title: draft.status == .checking ? "Signing In…" : "Sign In",
                            kind: .action(destructive: false, handler: { vc in
                                addEmbyUser(draft, on: vc)
                            }))
        ]
    }

    /// Settings > Emby Server > Remove User: the users added beside the first one.
    static var embyRemoveUser: [SettingsRowItem] {
        guard let server = openedEmbyAccount?.providerID else { return [] }
        return EmbySession.savedUsers(on: server).map { user in
            SettingsRowItem(id: "embyRemove_\(user.userID)", verbatim: user.userName,
                            kind: .action(destructive: true, handler: { vc in
                Task { @MainActor in
                    await EmbySession.removeUser(user.userID, on: server)
                    let page = vc as? SettingsPageViewController
                    if EmbySession.savedUsers(on: server).isEmpty { page?.onPop?() } else { reloadAfterServerLoad(page) }
                }
            }))
        }
    }

    private static func addEmbyUser(_ draft: AddSourceDraft, on vc: UIViewController) {
        guard draft.status != .checking, let server = openedEmbyAccount?.providerID else { return }
        let page = vc as? SettingsPageViewController
        let username = draft.username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty else {
            fail(draft, page: page, title: String(localized: "Couldn't Sign In"),
                 message: String(localized: "Enter the username."))
            return
        }
        draft.status = .checking
        page?.reloadRows()
        Task { @MainActor in
            do {
                try await EmbySession.addUser(username: username, password: draft.password, on: server)
                finish(page, draft: draft)
            } catch {
                fail(draft, page: page, title: String(localized: "Couldn't Sign In"), message: EmbySession.failureMessage(for: error))
            }
        }
    }

    /// The sign-in form's fields. Each row opens the keyboard.
    static func embySteps(_ draft: AddSourceDraft) -> [EntryStep] {
        let name = embyName
        return [
            EntryStep(id: "embyURL", title: "Server Address",
                      message: "Enter your \(name) server's address, with its port.",
                      placeholder: "Required", keyboard: .URL, contentType: .URL,
                      value: { draft.serverURL }, set: { draft.serverURL = $0; draft.status = .idle }),
            EntryStep(id: "embyUsername", title: "Username",
                      message: "Enter your \(name) username.",
                      placeholder: "Required", keyboard: .asciiCapable, contentType: .username,
                      value: { draft.username }, set: { draft.username = $0; draft.status = .idle }),
            // Not required: an Emby user can have no password.
            EntryStep(id: "embyPassword", title: "Password",
                      message: "Enter the password for this \(name) user. Leave it empty if the user has none.",
                      placeholder: "None", keyboard: .asciiCapable, contentType: .password, isSecure: !draft.showsPassword,
                      value: { draft.password }, set: { draft.password = $0; draft.status = .idle })
        ]
    }

    private static func signInEmby(_ draft: AddSourceDraft, on vc: UIViewController) {
        guard draft.status != .checking else { return }
        let page = vc as? SettingsPageViewController
        let username = draft.username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: sanitizeURL(draft.serverURL)), !username.isEmpty else {
            fail(draft, page: page, title: String(localized: "Couldn't Sign In"),
                 message: String(localized: "Enter your server's address and your username."))
            return
        }
        draft.status = .checking
        page?.reloadRows()

        Task { @MainActor in
            do {
                _ = try await EmbySession.signIn(serverURL: url, username: username, password: draft.password)
                finish(page, draft: draft)
            } catch {
                fail(draft, page: page, title: String(localized: "Couldn't Sign In"), message: EmbySession.failureMessage(for: error))
            }
        }
    }
}
