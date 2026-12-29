// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import UIKit

/// Settings > People > Invite: a QR code someone scans with Rivulet on their phone, which only leaves them to sign in.
extension SettingsContent {
    private static var openInvitation: InvitationDraft?

    /// Leads to the page, where there is a server to invite someone to.
    static func inviteRow(_ draft: @escaping () -> InvitationDraft) -> [SettingsRowItem] {
        guard InvitationDraft.isOffered else { return [] }
        return [SettingsRowItem(id: "invitePerson", title: "Invite With a QR Code",
                                kind: .navigationAction(.invite, value: nil, prepare: { openInvitation = draft() }))]
    }

    static var invite: [SettingsRowItem] {
        guard let draft = openInvitation else { return [] }
        return [SettingsRowItem(id: "inviteShow", title: "Show the QR Code", kind: .action(destructive: false, handler: { show(draft, on: $0) }))]
            + draft.rows.flatMap { row in
                row.isPlex ? plexRows(row, of: draft) : [
                    .header(verbatim: row.serverName),
                    SettingsRowItem(id: "inviteUser_\(row.id)", title: "Username", kind: .textEntry(
                        value: { draft.rows.first { $0.id == row.id }?.user ?? "" }, placeholder: String(localized: "None"), hint: nil,
                        suggestions: row.users.map { ($0, $0) }, keyboardType: .asciiCapable, contentType: .username) { typed in
                            if let index = draft.rows.firstIndex(where: { $0.id == row.id }) { draft.rows[index].user = typed }
                        }),
                    SettingsRowItem(id: "inviteAddress_\(row.id)", title: "Address", kind: .textEntry(
                        value: { draft.rows.first { $0.id == row.id }?.address ?? "" }, placeholder: String(localized: "Required"), hint: nil,
                        suggestions: [], keyboardType: .URL) { draft.setAddress($0, of: row.id) }),
                ]
            }
    }

    private static func plexRows(_ row: InvitationDraft.Row, of draft: InvitationDraft) -> [SettingsRowItem] {
        guard let index = draft.rows.firstIndex(where: { $0.id == row.id }) else { return [] }
        var rows: [SettingsRowItem] = [
            .header(verbatim: row.serverName),
            SettingsRowItem(id: "invitePlex", title: "In the Code", kind: .toggle(
                get: { draft.rows[index].isIncluded }, set: { draft.rows[index].isIncluded = $0 })),
        ]
        let choices = [nil] + InvitationDraft.machines.map(Optional.some)
        if choices.count > 1 {
            rows.append(SettingsRowItem(id: "invitePlexTailscale", title: "Through Tailscale", kind: .cycle(
                value: { draft.rows[index].machine ?? String(localized: "No") },
                next: { draft.rows[index].machine = choices[((choices.firstIndex(of: draft.rows[index].machine) ?? 0) + 1) % choices.count] })))
        }
        return rows
    }

    private static func show(_ draft: InvitationDraft, on vc: UIViewController) {
        guard let invitation = draft.invitation else {
            let alert = UIAlertController(title: String(localized: "Nothing to put in the code yet. Check the username and the address."), message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
            return vc.present(alert, animated: true)
        }
        let notes = invitation.servers.compactMap { server in draft.rows.first { $0.id == server.providerID }.map(draft.note) }
        vc.present(InvitationCodeViewController(invitation, notes: notes), animated: true)
    }
}

/// The code across the room: large, on white, with what to do with it.
private final class InvitationCodeViewController: UIViewController {
    private let invitation: Invitation
    private let notes: [String]

    init(_ invitation: Invitation, notes: [String]) {
        self.invitation = invitation
        self.notes = notes
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .blurOverFullScreen
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let code = UIImageView(image: QRCodeImage.make(invitation.link, side: 480, scale: traitCollection.displayScale))
        code.backgroundColor = .white
        code.contentMode = .center
        code.layer.cornerRadius = 24
        code.clipsToBounds = true
        code.isAccessibilityElement = true
        code.accessibilityLabel = String(localized: "Invitation QR code")
        let title = invitation.name.map { String(localized: "Invitation for \($0)") } ?? String(localized: "Invitation")
        let who = invitation.servers.map { [$0.name, $0.user].compactMap { $0 }.joined(separator: " · ") }.joined(separator: "\n")
        let stack = UIStackView(arrangedSubviews: [
            label(title, size: 48, weight: .bold),
            code,
            label(who, size: 28, weight: .semibold),
            label(String(localized: "On their phone: open the app, then Account, then Scan an Invitation."), size: 28),
            label(Array(Set(notes)).sorted().joined(separator: "\n"), size: 24),
            PopupPillButton(title: String(localized: "Done"), destructive: false, onPress: { [weak self] in self?.dismiss(animated: true) }),
        ])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 28
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            code.widthAnchor.constraint(equalToConstant: 540),
            code.heightAnchor.constraint(equalToConstant: 540),
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 1300),
        ])
    }

    private func label(_ text: String, size: CGFloat, weight: UIFont.Weight = .regular) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = .white
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }
}
