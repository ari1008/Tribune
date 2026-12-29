// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// A code to approve on a service's page, and that page as a QR code for someone else's phone.
struct IOSApprovalCode: View {
    let code: String
    let page: URL

    var body: some View {
        VStack(spacing: 16) {
            if let image = QRCode.image(page.absoluteString, side: 600) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .frame(width: 200, height: 200)
                    .padding(12)
                    .background(.white, in: .rect(cornerRadius: 16))
            }
            Text(verbatim: code)
                .font(.title.monospaced().bold())
                .textSelection(.enabled)
                .speechSpellsOutCharacters()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .listRowSeparator(.hidden)
    }
}
