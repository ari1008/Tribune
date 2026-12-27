// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//
//  JellyfinSettingsContent.swift
//  Rivulet
//
//  Settings > Servers > Jellyfin Server, and Silo Server, which signs in the same way
//  (`JellyfinSession.silo`): each row's id starts with the server's kind. Signed out: a form built from the
//  same rows as the Live TV "My Own Server" page, sharing its draft and its
//  failure popup. Signed in: the server, the user, Refresh and Sign Out.
//

import Combine
import Foundation
import UIKit

extension SettingsContent {

    static var jellyfin: [SettingsRowItem] { jellyfinAPI(.jellyfin) }
    static var jellyfinAddUser: [SettingsRowItem] { jellyfinAPIAddUser(.jellyfin) }
    static var jellyfinRemoveUser: [SettingsRowItem] { jellyfinAPIRemoveUser(.jellyfin) }
    static var silo: [SettingsRowItem] { jellyfinAPI(.silo) }
    static var siloAddUser: [SettingsRowItem] { jellyfinAPIAddUser(.silo) }
    static var siloRemoveUser: [SettingsRowItem] { jellyfinAPIRemoveUser(.silo) }

    private static func jellyfinAPI(_ session: JellyfinSession) -> [SettingsRowItem] {
        let id = session.kind.rawValue
        if let account = session.account {
            let name = session.kind.displayName
            let hasLiveTV = session.kind == .jellyfin && (JellyfinLiveTVProvider.hiddenSource != nil
                || LiveTVDataStore.shared.sources.contains { $0.sourceType == .jellyfin })
            return [
                SettingsRowItem(id: "\(id)ServerInfo", title: "Server",
                                kind: .info(value: { account.serverName })),
            ] + (hasLiveTV ? [jellyfinLiveTVToggle(id: "jellyfinLiveTV")] : []) + [
            ] + jellyfinUserRows(session, active: account) + [
                SettingsRowItem(id: "\(id)Refresh", title: "Refresh",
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
                SettingsRowItem(id: "\(id)SignOut", title: "Sign Out",
                                kind: .action(destructive: true, handler: { vc in
                    func signOut(_ scope: SignOutScope?) {
                        Task { @MainActor in
                            await session.signOut(scope: scope)
                            addSourceDraft = AddSourceDraft()
                            (vc as? SettingsPageViewController)?.reloadRows()
                        }
                    }
                    if CloudSync.shared.isSynced(accountID: account.providerID) {
                        presentSignOutChoice(
                            on: vc, title: String(localized: "Sign Out of \(name)?"),
                            message: String(localized: "Your \(name) sign-in is shared through iCloud. Sign out of this device only, or of every device?"),
                            thisDevice: { signOut(.thisDevice) }, everywhere: { signOut(.everywhere) })
                    } else {
                        signOut(nil)
                    }
                }))
            ]
        }

        guard let draft = addSourceDraft else { return [] }
        return jellyfinSteps(session, draft).map(\.row) + [
            showPasswordRow(draft),
            SettingsRowItem(id: "\(id)SignIn",
                            title: draft.status == .checking ? "Signing In…" : "Sign In",
                            kind: .action(destructive: false, handler: { vc in
                                signInJellyfin(session, draft, on: vc)
                            })),
            SettingsRowItem(id: "\(id)QuickConnect", title: "Quick Connect",
                            kind: .action(destructive: false, handler: { vc in
                                quickConnectJellyfin(session, draft, on: vc)
                            }))
        ]
    }

    /// One row per signed-in user, the active one checked, when there is more than one;
    /// then Add User, and Remove User once there is someone to remove.
    private static func jellyfinUserRows(_ session: JellyfinSession, active: JellyfinSession.Account) -> [SettingsRowItem] {
        let id = session.kind.rawValue
        let users = session.users
        let userRows: [SettingsRowItem] = users.count > 1
            ? users.sorted { $0.userName.localizedStandardCompare($1.userName) == .orderedAscending }.map { user in
                SettingsRowItem(id: "\(id)User_\(user.userID)", verbatim: user.userName, kind: .selectable(
                    isSelected: { session.account?.userID == user.userID },
                    value: { nil },
                    handler: { vc in
                        Task { @MainActor in
                            let result = await session.switchUser(to: user.userID)
                            let page = vc as? SettingsPageViewController
                            if let message = result.message(userName: user.userName) {
                                fail(nil, page: page, title: ServerUserSwitchResult.failureTitle, message: message)
                            } else {
                                reloadAfterServerLoad(page)
                            }
                        }
                    }))
            }
            : [SettingsRowItem(id: "\(id)UserInfo", title: "User", kind: .info(value: { active.userName }))]
        return userRows + [
            SettingsRowItem(id: "\(id)AddUser", title: "Add User",
                            kind: .navigationAction(session.kind == .silo ? .siloAddUser : .jellyfinAddUser, value: nil, prepare: { addSourceDraft = AddSourceDraft() }))
        ] + (session.savedUsers.isEmpty ? [] : [
            SettingsRowItem(id: "\(id)RemoveUser", title: "Remove User", kind: .navigation(session.kind == .silo ? .siloRemoveUser : .jellyfinRemoveUser))
        ])
    }

    /// Settings > Jellyfin or Silo Server > Add User: another user of the same server, signed in beside the active one.
    private static func jellyfinAPIAddUser(_ session: JellyfinSession) -> [SettingsRowItem] {
        let id = session.kind.rawValue
        guard session.account != nil, let draft = addSourceDraft else { return [] }
        return Array(jellyfinSteps(session, draft).dropFirst()).map(\.row) + [
            showPasswordRow(draft),
            SettingsRowItem(id: "\(id)SignIn",
                            title: draft.status == .checking ? "Signing In…" : "Sign In",
                            kind: .action(destructive: false, handler: { vc in
                                addJellyfinUser(session, draft, on: vc)
                            })),
            SettingsRowItem(id: "\(id)QuickConnect", title: "Quick Connect",
                            kind: .action(destructive: false, handler: { vc in
                                addJellyfinUserWithQuickConnect(session, draft, on: vc)
                            }))
        ]
    }

    /// Settings > Jellyfin or Silo Server > Remove User: the users added beside the first one.
    private static func jellyfinAPIRemoveUser(_ session: JellyfinSession) -> [SettingsRowItem] {
        session.savedUsers.map { user in
            SettingsRowItem(id: "\(session.kind.rawValue)Remove_\(user.userID)", verbatim: user.userName,
                            kind: .action(destructive: true, handler: { vc in
                Task { @MainActor in
                    await session.removeUser(user.userID)
                    let page = vc as? SettingsPageViewController
                    if session.savedUsers.isEmpty { page?.onPop?() } else { reloadAfterServerLoad(page) }
                }
            }))
        }
    }

    private static func addJellyfinUser(_ session: JellyfinSession, _ draft: AddSourceDraft, on vc: UIViewController) {
        guard draft.status != .checking else { return }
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
                try await session.addUser(username: username, password: draft.password)
                finish(page, draft: draft)
            } catch {
                fail(draft, page: page, title: String(localized: "Couldn't Sign In"), message: session.failureMessage(for: error))
            }
        }
    }

    /// Quick Connect for Add User: the code is approved on a device signed in as the user to add.
    private static func addJellyfinUserWithQuickConnect(_ session: JellyfinSession, _ draft: AddSourceDraft, on vc: UIViewController) {
        guard draft.status != .checking else { return }
        let page = vc as? SettingsPageViewController
        draft.status = .checking
        page?.reloadRows()
        let attempt = QuickConnectAttempt()
        attempt.task = Task { @MainActor in
            var popup: UIViewController?
            do {
                try await session.addUserWithQuickConnect { code in
                    let codePopup = ConfirmationPopupViewController(
                        title: code,
                        message: OtherServerKind.entry(for: session.kind)?.quickConnectStepsToAddUser ?? "",
                        confirmTitle: String(localized: "Cancel"), cancelTitle: nil,
                        onConfirm: { attempt.task?.cancel() }, onCancel: { attempt.task?.cancel() })
                    popup = codePopup
                    vc.present(codePopup, animated: true)
                }
                popup?.dismiss(animated: true)
                finish(page, draft: draft)
            } catch where isCancellationError(error) {
                draft.status = .idle
                page?.reloadRows()
            } catch {
                popup?.dismiss(animated: true)
                fail(draft, page: page, title: String(localized: "Couldn't Sign In"), message: session.quickConnectFailureMessage(for: error))
            }
        }
    }

    /// The sign-in form's fields. Each row opens its own entry page.
    private static func jellyfinSteps(_ session: JellyfinSession, _ draft: AddSourceDraft) -> [EntryStep] {
        let id = session.kind.rawValue, name = session.kind.displayName
        return [
            EntryStep(id: "\(id)URL", title: "Server Address",
                      message: "Enter your \(name) server's address, with its port.",
                      note: OtherServerKind.entry(for: session.kind)?.addressNote,
                      placeholder: "Required", keyboard: .URL, contentType: .URL,
                      value: { draft.serverURL }, set: { draft.serverURL = $0; draft.status = .idle }),
            EntryStep(id: "\(id)Username", title: "Username",
                      message: "Enter your \(name) username.",
                      placeholder: "Required", keyboard: .asciiCapable, contentType: .username,
                      value: { draft.username }, set: { draft.username = $0; draft.status = .idle }),
            // Not required: a user can have no password.
            EntryStep(id: "\(id)Password", title: "Password",
                      message: "Enter the password for this \(name) user. Leave it empty if the user has none.",
                      placeholder: "None", keyboard: .asciiCapable, contentType: .password, isSecure: !draft.showsPassword,
                      value: { draft.password }, set: { draft.password = $0; draft.status = .idle })
        ]
    }

    /// An empty password is allowed: Jellyfin users can have none.
    private static func signInJellyfin(_ session: JellyfinSession, _ draft: AddSourceDraft, on vc: UIViewController) {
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
                _ = try await session.signIn(serverURL: url, username: username, password: draft.password)
                finish(page, draft: draft)
            } catch {
                fail(draft, page: page, title: String(localized: "Couldn't Sign In"), message: session.failureMessage(for: error))
            }
        }
    }

    /// Shows the code in a popup while the session polls; leaving the popup cancels the sign-in.
    private static func quickConnectJellyfin(_ session: JellyfinSession, _ draft: AddSourceDraft, on vc: UIViewController) {
        guard draft.status != .checking else { return }
        let page = vc as? SettingsPageViewController
        guard let url = URL(string: sanitizeURL(draft.serverURL)) else {
            fail(draft, page: page, title: String(localized: "Couldn't Sign In"),
                 message: String(localized: "Enter your server's address."))
            return
        }
        draft.status = .checking
        page?.reloadRows()

        let attempt = QuickConnectAttempt()
        attempt.task = Task { @MainActor in
            var popup: UIViewController?
            do {
                _ = try await session.signInWithQuickConnect(serverURL: url) { code in
                    let codePopup = ConfirmationPopupViewController(
                        title: code,
                        message: OtherServerKind.entry(for: session.kind)?.quickConnectSteps ?? "",
                        confirmTitle: String(localized: "Cancel"), cancelTitle: nil,
                        onConfirm: { attempt.task?.cancel() }, onCancel: { attempt.task?.cancel() })
                    popup = codePopup
                    vc.present(codePopup, animated: true)
                }
                popup?.dismiss(animated: true)
                finish(page, draft: draft)
            } catch where isCancellationError(error) {
                draft.status = .idle
                page?.reloadRows()
            } catch {
                popup?.dismiss(animated: true)
                fail(draft, page: page, title: String(localized: "Couldn't Sign In"), message: session.quickConnectFailureMessage(for: error))
            }
        }
    }

    /// Lets the code popup cancel the task that presented it.
    @MainActor private final class QuickConnectAttempt {
        var task: Task<Void, Never>?
    }
}
