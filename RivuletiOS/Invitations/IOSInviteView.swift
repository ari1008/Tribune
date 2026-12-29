// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import SwiftUI

/// People or Manage > Invite With a QR Code: someone scans it with Rivulet on their phone and only signs in.
struct IOSInviteView: View {
    @State private var draft: InvitationDraft

    init(_ draft: InvitationDraft) { _draft = State(wrappedValue: draft) }

    var body: some View {
        // Someone else can come back to the app with this page still open.
        if InvitationDraft.isOffered {
            Form {
                codeSection
                ForEach($draft.rows) { serverSection($0) }
            }
            .navigationTitle("Invite")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder private var codeSection: some View {
        Section {
            if let link = draft.invitation?.link, let code = Self.picture(of: link) {
                Image(uiImage: code)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .frame(maxWidth: 280)
                    .clipShape(.rect(cornerRadius: 16, style: .continuous))
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Invitation QR code")
                let title = Text("App Invitation")
                ShareLink(item: Image(uiImage: code), preview: SharePreview(title, image: Image(uiImage: code))) {
                    Label("Send the Code", systemImage: "square.and.arrow.up")
                }
            } else {
                Text("Nothing to put in the code yet. Check the username and the address.").foregroundStyle(.secondary)
            }
        } footer: {
            Text("They install the app and choose Scan an Invitation under Account. The code says which servers to sign in to and with which name, never a password.")
        }
    }

    private func serverSection(_ row: Binding<InvitationDraft.Row>) -> some View {
        Section {
            if row.wrappedValue.isPlex {
                Toggle("In the Code", isOn: row.isIncluded)
                let machines = InvitationDraft.machines
                if row.wrappedValue.isIncluded, !machines.isEmpty {
                    Picker(selection: row.machine) {
                        Text("No").tag(String?.none)
                        ForEach(machines, id: \.self) { Text(verbatim: $0).tag(Optional($0)) }
                    } label: {
                        Text("Through Tailscale")
                    }
                }
            } else {
                IOSFormField("Username", text: row.user, prompt: "None", kind: .username)
                IOSFormField("Address", text: Binding(get: { row.wrappedValue.address }, set: { draft.setAddress($0, of: row.id) }), prompt: "Required", kind: .url)
            }
        } header: {
            Text(verbatim: row.wrappedValue.serverName)
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: draft.note(for: row.wrappedValue))
                if !row.wrappedValue.isPlex, draft.rows.count > 1 { Text("Leave the username empty to leave this server out.") }
            }
        }
    }

    /// On white with a margin: a camera needs both, in dark mode and in a message too.
    private static func picture(of link: String) -> UIImage? {
        guard let code = QRCode.image(link, side: 840) else { return nil }
        let side = CGFloat(code.width), margin: CGFloat = 48
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side + 2 * margin, height: side + 2 * margin), format: format).image { context in
            UIColor.white.setFill()
            context.fill(context.format.bounds)
            UIImage(cgImage: code).draw(in: CGRect(x: margin, y: margin, width: side, height: side))
        }
    }
}
