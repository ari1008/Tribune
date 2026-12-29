// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Lets another app, such as a Seerr server, use someone's Plex account, as "Sign in with Plex" does on that app's own page.
/// It gets a token of its own from plex.tv. The app's token is never handed over: it would stop working there at the
/// next sign-out of Plex here.
nonisolated struct PlexApproval: Sendable {
    /// Who asks, as plex.tv lists it among the account's devices.
    struct App: Sendable {
        let clientIdentifier: String
        let name: String
    }

    /// What the person types on plex.tv, or finds filled in behind the QR code.
    struct Code: Equatable, Sendable {
        let text: String
        var page: URL { PlexAuthManager.linkURL(code: text) }
    }

    enum Failure: LocalizedError {
        case expired

        var errorDescription: String? { String(localized: "PIN expired. Please try again.") }
    }

    let app: App
    var requestPin: @Sendable (App) async throws -> (code: String, id: Int) = {
        let pin = try await PlexNetworkManager.shared.requestPin(for: $0)
        return (pin.pinCode, pin.pinId)
    }
    var approve: @Sendable (_ code: String, _ accountToken: String) async throws -> Void = {
        try await PlexNetworkManager.shared.approvePin(code: $0, authToken: $1)
    }
    /// Nil until someone approves.
    var token: @Sendable (App, _ id: Int) async throws -> String? = {
        try await PlexNetworkManager.shared.checkPinAuthentication(pinId: $1, for: $0)
    }
    var pause: @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(3)) }
    /// Ten minutes: plex.tv keeps a code for fifteen.
    var tries = 200

    /// The app's own token. An account signed in here approves by itself; `ask` shows the code for any other, and also when
    /// plex.tv doesn't take that approval.
    func grant(from accountToken: String?, ask: @Sendable (Code) async -> Void) async throws -> String {
        let pin = try await requestPin(app)
        if let accountToken, let token = try await approved(pin, by: accountToken) { return token }
        await ask(Code(text: pin.code))
        for _ in 0..<tries {
            try await pause()
            do {
                if let token = try await token(app, pin.id) { return token }
            } catch let error as URLError where error.code != .cancelled {
                // The phone was on plex.tv's page, or the network blinked: ask again.
            }
        }
        throw Failure.expired
    }

    private func approved(_ pin: (code: String, id: Int), by accountToken: String) async throws -> String? {
        do {
            try await approve(pin.code, accountToken)
            return try await token(app, pin.id)
        } catch {
            try Task.checkCancellation()
            return nil
        }
    }
}
