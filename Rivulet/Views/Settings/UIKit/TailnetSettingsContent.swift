// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import UIKit

/// Settings > Servers > Tailscale: this app's own way into the person's private network, and which of its machines to use.
extension SettingsContent {

    static var tailnetRow: [SettingsRowItem] {
        guard TailnetNode.isAvailable else { return [] }
        return [SettingsRowItem(id: "tailnetServer", verbatim: "Tailscale",
                                kind: .navigationAction(.tailnet, value: { TailnetPage.state }, prepare: {}))]
    }

    /// Asks the node how it is each time the page opens: it may have connected since.
    static func prepareTailnet(_ onDone: @escaping () -> Void) {
        Task { @MainActor in
            await TailnetNode.shared.refresh()
            onDone()
        }
    }

    private static func signIn(over vc: UIViewController) {
        let page = TailnetSignInViewController()
        page.onClose = { [weak vc] in (vc as? SettingsPageViewController)?.reloadRows() }
        vc.present(page, animated: true)
    }

    static var tailnet: [SettingsRowItem] {
        let node = TailnetNode.shared
        guard node.isOn else {
            return [SettingsRowItem(id: "tailnetConnect", title: "Connect", kind: .action(destructive: false, handler: { vc in
                node.turnOn()
                signIn(over: vc)
            }))]
        }
        var rows = [SettingsRowItem(id: "tailnetStatus", title: "Status", kind: .info(value: { TailnetPage.state }))]
        if !node.status.isRunning {
            rows.append(SettingsRowItem(id: "tailnetSignIn", title: "Sign In to Tailscale", kind: .action(destructive: false, handler: { vc in
                signIn(over: vc)
            })))
        }
        let machines = TailnetPage.machines
        if !machines.isEmpty {
            rows.append(.header("Through Tailscale"))
            rows += machines.map { machine in
                SettingsRowItem(id: "tailnetMachine_\(machine.id)", verbatim: machine.machine.name,
                                kind: .toggle(get: { machine.isOn }, set: { TailnetPage.set(machine, isOn: $0) }))
            }
        }
        rows.append(SettingsRowItem(id: "tailnetDisconnect", title: "Disconnect", kind: .action(destructive: true, handler: { vc in
            Task { @MainActor in
                await node.turnOff()
                (vc as? SettingsPageViewController)?.reloadRows()
            }
        })))
        return rows
    }
}

/// The sign-in link as a QR code for the phone, as a television has no browser. It closes by itself once connected.
final class TailnetSignInViewController: UIViewController {
    private let stack = UIStackView()
    private var shown: String?
    private var following: Task<Void, Never>?
    var onClose: (() -> Void)?

    init() {
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .blurOverFullScreen
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 32
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 1100),
        ])
        show(nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        following = Task { [weak self] in
            while !Task.isCancelled {
                await TailnetNode.shared.refresh()
                guard let self else { return }
                let status = TailnetNode.shared.status
                if status.isRunning { return self.dismiss(animated: true) }
                if status.signIn != self.shown { self.show(status.signIn) }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        following?.cancel()
        onClose?()
    }

    private func show(_ link: String?) {
        shown = link
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        stack.addArrangedSubview(label("Tailscale", size: 48, weight: .bold))
        if let link {
            let code = UIImageView(image: QRCodeImage.make(link, side: 320, scale: traitCollection.displayScale))
            code.backgroundColor = .white
            code.contentMode = .center
            code.layer.cornerRadius = 16
            code.clipsToBounds = true
            code.translatesAutoresizingMaskIntoConstraints = false
            code.widthAnchor.constraint(equalToConstant: 360).isActive = true
            code.heightAnchor.constraint(equalToConstant: 360).isActive = true
            stack.addArrangedSubview(code)
            stack.addArrangedSubview(label(String(localized: "Scan with your phone, then sign in to Tailscale."), size: 28))
            stack.addArrangedSubview(label(link, size: 22))
        } else {
            let spinner = UIActivityIndicatorView(style: .large)
            spinner.startAnimating()
            stack.addArrangedSubview(spinner)
        }
        let cancel = PopupPillButton(title: String(localized: "Cancel"), destructive: false, onPress: { [weak self] in self?.dismiss(animated: true) })
        stack.addArrangedSubview(cancel)
        setNeedsFocusUpdate()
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
