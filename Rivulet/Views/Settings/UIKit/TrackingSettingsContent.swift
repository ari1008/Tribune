// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// Settings > Tracking: each person's own Trakt and Simkl, approved on their phone.
extension SettingsContent {

    /// What Settings shows beside Tracking.
    static var trackingStatus: String { TrackingHub.shared.connected.map(\.name).formatted(.list(type: .and)) }

    /// Client IDs typed here, by service. They are saved once a sign-in works.
    private static var typedClientIDs: [TrackingService: String] = [:]

    static var tracking: [SettingsRowItem] {
        TrackingService.allCases.flatMap { [.header(verbatim: $0.name)] + trackingRows($0) }
    }

    private static func trackingRows(_ service: TrackingService) -> [SettingsRowItem] {
        let hub = TrackingHub.shared
        if hub.isConnected(service), !hub.needsSignIn(service) {
            return [
                SettingsRowItem(id: "trackingAccount_\(service.rawValue)", title: "Account",
                                kind: .info(value: { hub.accountName(service) ?? String(localized: "Connected") })),
                SettingsRowItem(id: "trackingDisconnect_\(service.rawValue)", title: "Disconnect", kind: .action(destructive: true, handler: { vc in
                    hub.disconnect(service)
                    (vc as? SettingsPageViewController)?.reloadRows()
                })),
            ]
        }
        let saved = TrackingApps.shared.clientIDs[service]
        let clientID = { TrackingClient.cleaned(typedClientIDs[service] ?? saved ?? "") }
        let connect = clientID().isEmpty ? [] : [
            connectRow(service, title: hub.needsSignIn(service) ? "Sign In Again" : "Connect", clientID: clientID),
        ]
        guard ViewerStore.shared.isManager, !PlexUserProfileManager.shared.isRestrictedProfile else {
            return saved != nil ? connect
                : [SettingsRowItem(id: "trackingMissing_\(service.rawValue)", title: "Not Set Up Yet", kind: .info(value: { "" }))]
        }
        let entry = EntryStep(id: "trackingClientID_\(service.rawValue)", title: "Client ID",
                              message: "Typed once for the whole family. It is easier to connect an iPhone or iPad first: with iCloud sync on, the client ID comes here by itself.",
                              placeholder: "Required", keyboard: .asciiCapable, contentType: .username,
                              value: { typedClientIDs[service] ?? saved ?? "" }, set: { typedClientIDs[service] = $0 })
        // Once it is saved, connecting is what people come for.
        return saved != nil ? connect + [entry.row] : [entry.row] + connect
    }

    private static func connectRow(_ service: TrackingService, title: String.LocalizationValue,
                                   clientID: @escaping () -> String) -> SettingsRowItem {
        SettingsRowItem(id: "trackingConnect_\(service.rawValue)", title: title, kind: .action(destructive: false, handler: { vc in
            let page = TrackingSignInViewController(service: service, clientID: clientID())
            page.onClose = { [weak vc, weak page] in
                let settings = vc as? SettingsPageViewController
                settings?.reloadRows()
                if let failure = page?.failure {
                    fail(nil, page: settings, title: String(localized: "Couldn't Connect"), message: failure)
                }
            }
            vc.present(page, animated: true)
        }))
    }
}

/// The service's code, approved on the phone of the person whose account it is.
private final class TrackingSignInViewController: PhoneSignInViewController {
    private let service: TrackingService
    private let clientID: String
    private(set) var failure: String?

    init(service: TrackingService, clientID: String) {
        self.service = service
        self.clientID = clientID
        super.init(service: service.name)
    }

    override func follow() async {
        do {
            try await TrackingHub.shared.signIn(service, clientID: clientID) { [weak self, service] code in
                self?.show(Step(
                    link: code.page.absoluteString,
                    message: service.pageHasCode
                        ? String(localized: "Scan with the phone of the person whose account it is, then approve.")
                        : String(localized: "Scan with the phone of the person whose account it is, then type this code."),
                    detail: code.page.absoluteString, code: code.userCode))
            }
        } catch {
            if Task.isCancelled || isCancellationError(error) { return }
            failure = error.localizedDescription
        }
        dismiss(animated: true)
    }
}
