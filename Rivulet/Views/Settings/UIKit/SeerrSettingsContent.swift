// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// Settings > Servers > Requests. Signed out: the address, then the account to use.
/// Signed in: the server, the user and Sign Out.
extension SettingsContent {

    /// How the form signs in. Its fields live in the shared draft.
    private static var seerrMethod = SeerrSession.SignInMethod.mediaServer

    /// The home's server, for anyone but the first person: they only have an account of their own to give.
    private static var seerrHome: URL? { ViewerStore.shared.isManager ? nil : SeerrSession.shared.homeServer }

    /// Before the page opens, from Servers or from Requests, for someone who has no Servers page.
    static func prepareSeerr() {
        let draft = AddSourceDraft()
        draft.serverURL = seerrHome?.absoluteString ?? ""
        seerrMethod = SeerrSession.shared.suggestedMethod
        addSourceDraft = draft
    }

    static var seerr: [SettingsRowItem] {
        if let account = SeerrSession.shared.account {
            return [
                SettingsRowItem(id: "seerrServerInfo", title: "Server", kind: .info(value: { account.serverName })),
                SettingsRowItem(id: "seerrUserInfo", title: "User", kind: .info(value: { account.userName })),
                SettingsRowItem(id: ReadyRequests.enabledKey, title: "Tell Me When It's Ready", kind: .toggle(
                    get: { ReadyRequests.shared.isEnabled }, set: { UserDefaults.standard.set($0, forKey: ReadyRequests.enabledKey) })),
            ] + requestTargetRows + [
                SettingsRowItem(id: "seerrSignOut", title: "Sign Out", kind: .action(destructive: true, handler: { vc in
                    let popup = ConfirmationPopupViewController(
                        title: String(localized: "Sign Out of \(account.serverName)?"), message: String(localized: "You can sign back in at any time."),
                        confirmTitle: String(localized: "Sign Out"), destructive: true) {
                            SeerrSession.shared.signOut()
                            addSourceDraft = AddSourceDraft()
                            (vc as? SettingsPageViewController)?.reloadRows()
                        }
                    vc.present(popup, animated: true)
                }))
            ]
        }
        guard let draft = addSourceDraft else { return [] }
        return (seerrHome == nil ? [seerrAddress(draft).row] : []) + [.header("Sign In With")] + seerrMethods(draft)
            + (seerrMethod == .plex ? seerrPlex(draft) : seerrAccount(draft).map(\.row) + [seerrSignIn(draft)])
            + (RequestLinks.isRequestingOffered ? requestTargetRows : [])
    }

    /// Which server's gaps can be asked for, once there are several.
    private static var requestTargetRows: [SettingsRowItem] {
        guard !RequestTarget.choices().isEmpty else { return [] }
        return [SettingsRowItem(id: RequestTarget.key, title: "Request What's Missing From", kind: .cycle(
            value: { RequestTarget.current(among: RequestTarget.choices())?.name ?? String(localized: "All Servers") },
            next: {
                // All the servers, then each of them.
                let ids: [String?] = [nil] + RequestTarget.choices().map { Optional($0.id) }
                let current = ids.firstIndex(of: RequestTarget.id) ?? 0
                RequestTarget.choose(ids[(current + 1) % ids.count])
            }))]
    }

    private static func seerrSignIn(_ draft: AddSourceDraft) -> SettingsRowItem {
        SettingsRowItem(id: "seerrSignIn", title: draft.status == .checking ? "Signing In…" : "Sign In",
                        kind: .action(destructive: false, handler: { vc in signInSeerr(draft, on: vc) }))
    }

    /// One press with the Plex account signed in here, or a code to approve on a phone.
    private static func seerrPlex(_ draft: AddSourceDraft) -> [SettingsRowItem] {
        func row(_ id: String, _ title: String.LocalizationValue, account: String?) -> SettingsRowItem {
            SettingsRowItem(id: id, title: title, kind: .action(destructive: false, handler: { vc in signInSeerrWithPlex(draft, account: account, on: vc) }))
        }
        guard let account = SeerrSession.shared.plexAccount else { return [row("seerrPlex", "Sign In with Plex", account: nil)] }
        return [
            account.name.map { row("seerrPlexHere", "Continue as \($0)", account: account.token) } ?? row("seerrPlexHere", "Continue", account: account.token),
            row("seerrPlex", "Use Another Plex Account", account: nil),
        ]
    }

    private static func signInSeerrWithPlex(_ draft: AddSourceDraft, account: String?, on vc: UIViewController) {
        let settings = vc as? SettingsPageViewController
        guard !draft.serverURL.isEmpty else {
            return fail(draft, page: settings, title: String(localized: "Couldn't Sign In"), message: String(localized: "Enter your server's address."))
        }
        let page = SeerrPlexSignInViewController(address: draft.serverURL, account: account)
        page.onClose = { [weak settings, weak page] in
            if let failure = page?.failure {
                fail(draft, page: settings, title: String(localized: "Couldn't Sign In"), message: failure)
            } else if page?.isDone == true {
                finish(settings, draft: draft)
            }
        }
        vc.present(page, animated: true)
    }

    private static func seerrMethods(_ draft: AddSourceDraft) -> [SettingsRowItem] {
        func row(_ id: String, _ title: String.LocalizationValue, _ method: SeerrSession.SignInMethod) -> SettingsRowItem {
            SettingsRowItem(id: id, title: title, kind: .selectable(
                isSelected: { seerrMethod == method }, value: { nil }, handler: { vc in
                    guard seerrMethod != method else { return }
                    seerrMethod = method
                    draft.password = ""
                    (vc as? SettingsPageViewController)?.reloadRows()
                }))
        }
        return [
            row("seerrWithPlex", "Plex Account", .plex),
            row("seerrWithMediaServer", "Emby or Jellyfin Account", .mediaServer),
            row("seerrWithAccount", "Seerr Account", .seerr),
            row("seerrWithSilo", "\(MediaProviderKind.silo.displayName) Account", .silo),
        ] + (seerrHome == nil ? [row("seerrWithKey", "API Key", .apiKey)] : [])
    }

    private static func seerrAddress(_ draft: AddSourceDraft) -> EntryStep {
        EntryStep(id: "seerrURL", title: "Server Address",
                  message: "Your Seerr server's address, with its port. Overseerr and Jellyseerr work too. For Silo, the address you open it at in a browser.",
                  placeholder: "Required", keyboard: .URL, contentType: .URL,
                  value: { draft.serverURL }, set: { draft.serverURL = $0; draft.status = .idle })
    }

    private static func seerrAccount(_ draft: AddSourceDraft) -> [EntryStep] {
        func user(_ title: String.LocalizationValue, _ message: String.LocalizationValue) -> EntryStep {
            EntryStep(id: "seerrUsername", title: title, message: message, placeholder: "Required",
                      keyboard: .asciiCapable, contentType: .username,
                      value: { draft.username }, set: { draft.username = $0; draft.status = .idle })
        }
        func secret(_ title: String.LocalizationValue, _ message: String.LocalizationValue,
                    placeholder: String.LocalizationValue = "Required") -> EntryStep {
            EntryStep(id: "seerrPassword", title: title, message: message, placeholder: placeholder,
                      keyboard: .asciiCapable, contentType: .password, isSecure: true,
                      value: { draft.password }, set: { draft.password = $0; draft.status = .idle })
        }
        let silo = MediaProviderKind.silo.displayName
        return switch seerrMethod {
        case .plex: []
        case .mediaServer: [user("Username", "Enter your Emby or Jellyfin username."),
                            secret("Password", "Enter your Emby or Jellyfin password. Leave it empty if you have none.", placeholder: "None")]
        case .seerr: [user("Email", "Enter the email of your Seerr account."),
                      secret("Password", "Enter the password of your Seerr account.")]
        case .silo: [user("Username", "Enter your \(silo) username. If your account has several profiles, write the profile after it, like name#Profile."),
                     secret("Password", "Enter the password for this \(silo) user. Leave it empty if the user has none.", placeholder: "None")]
        case .apiKey: [secret("API Key", "In Seerr, open Settings > General. The key acts as the server's owner.")]
        }
    }

    private static func signInSeerr(_ draft: AddSourceDraft, on vc: UIViewController) {
        guard draft.status != .checking else { return }
        let page = vc as? SettingsPageViewController
        let user = draft.username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.serverURL.isEmpty, seerrMethod == .apiKey ? !draft.password.isEmpty : !user.isEmpty else {
            return fail(draft, page: page, title: String(localized: "Couldn't Sign In"),
                        message: String(localized: "Enter your server's address and your account."))
        }
        draft.status = .checking
        page?.reloadRows()
        Task { @MainActor in
            do {
                try await SeerrSession.shared.signIn(address: draft.serverURL, method: seerrMethod, user: user, secret: draft.password)
                finish(page, draft: draft)
            } catch {
                fail(draft, page: page, title: String(localized: "Couldn't Sign In"), message: error.localizedDescription)
            }
        }
    }
}

/// The Plex account's approval: at once with the account signed in here, else on the phone of the person whose account it is.
private final class SeerrPlexSignInViewController: PhoneSignInViewController {
    private let address: String
    private let account: String?
    private(set) var failure: String?
    private(set) var isDone = false

    init(address: String, account: String?) {
        self.address = address
        self.account = account
        super.init(service: "Plex")
    }

    override func follow() async {
        do {
            try await SeerrSession.shared.signInWithPlex(address: address, account: account) { [weak self] code in
                self?.show(.plex(code))
            }
            isDone = true
        } catch {
            if Task.isCancelled || isCancellationError(error) { return }
            failure = error.localizedDescription
        }
        dismiss(animated: true)
    }
}
