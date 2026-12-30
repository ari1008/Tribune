// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Links a person to their own Plex account: a code to approve on plex.tv, on their phone or here.
struct IOSPersonPlexView: View {
    let viewer: Viewer
    let linked: () -> Void
    @State private var code: PlexApproval.Code?
    @State private var failure: String?
    /// Bumped to ask for a new code.
    @State private var attempt = 0
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            if let failure {
                Section {
                    Text(verbatim: failure)
                    Button("Try Again") { attempt += 1 }
                }
            } else if let code {
                Section {
                    IOSApprovalCode(code: code.text, page: code.page)
                    Button("Open plex.tv/link") { openURL(code.page) }
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Scan with the phone of the person whose account it is, or open \("Plex") here if this device is theirs.")
                        Label { Text("Waiting for you to approve on \("Plex")…") } icon: { ProgressView() }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Plex Account")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) { await link() }
    }

    private func link() async {
        failure = nil
        code = nil
        do {
            let account = try await PlexPeople.shared.link { code = $0 }
            ViewerStore.shared.setPlexAccount(account, of: viewer.id)
            linked()
            dismiss()
        } catch {
            if Task.isCancelled || isCancellationError(error) { return }
            failure = error.localizedDescription
        }
    }
}
