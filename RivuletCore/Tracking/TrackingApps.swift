// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation
import Observation

/// The app registrations the home signs in with. One person makes them, once; everyone else only approves a code
/// with their own account. A client ID opens nothing by itself, but it stays out of the source, the logs and the IPAs.
@Observable @MainActor
final class TrackingApps {
    static let shared = TrackingApps(found: TrackingHub.firstPersonClients)
    nonisolated static let syncKind = "trackingApp"

    private(set) var clientIDs: [TrackingService: String]

    /// `found`: the client IDs accounts were connected with before the home had any.
    init(found: [TrackingService: String] = [:]) {
        clientIDs = [:]
        for service in TrackingService.allCases {
            if let id = KeychainHelper.get(Self.key(service)) {
                clientIDs[service] = id
            } else if let id = found[service] {
                keep(id, for: service)
            }
        }
    }

    /// Called once a sign-in went through, which is the proof the client ID works.
    func save(_ clientID: String, for service: TrackingService) {
        guard clientIDs[service] != clientID, keep(clientID, for: service) else { return }
        CloudSync.shared.accountsChanged()
    }

    /// Takes the client ID another device signed in with. A wrong one could only be told by asking for a code nobody wants.
    func adopt(_ clientID: String, for service: TrackingService) -> AdoptOutcome {
        let id = TrackingClient.cleaned(clientID)
        guard !id.isEmpty else { return .refused }
        return keep(id, for: service) ? .adopted : .unavailable
    }

    func forget(_ service: TrackingService) {
        KeychainHelper.delete(Self.key(service))
        clientIDs[service] = nil
    }

    @discardableResult
    private func keep(_ clientID: String, for service: TrackingService) -> Bool {
        guard KeychainHelper.set(clientID, forKey: Self.key(service)) else { return false }
        clientIDs[service] = clientID
        return true
    }

    private static func key(_ service: TrackingService) -> String { "\(syncKind).\(service.rawValue)" }
}

extension SyncedAccountKind {
    static var trackingApps: SyncedAccountKind { .trackingApps(.shared) }

    static func trackingApps(_ apps: TrackingApps) -> SyncedAccountKind {
        SyncedAccountKind(
            kind: TrackingApps.syncKind, updatesInPlace: true,
            export: {
                apps.clientIDs.map { service, clientID in
                    AccountExport(id: syncID(service), kind: TrackingApps.syncKind, identity: nil, body: SyncBodies.encode(["clientID": clientID]))
                }
            },
            adopt: { entry in
                guard let service = trackingService(entry.id),
                      let clientID = SyncBodies.decode([String: String].self, entry.body)?["clientID"] else { return .refused }
                return apps.adopt(clientID, for: service)
            },
            remove: { entry in trackingService(entry.id).map(apps.forget) })
    }

    private static func syncID(_ service: TrackingService) -> String { "\(TrackingApps.syncKind).\(service.rawValue)" }
    private static func trackingService(_ syncID: String) -> TrackingService? {
        TrackingService.allCases.first { self.syncID($0) == syncID }
    }
}
