// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// A sign-in that ends on the phone: the television has no browser, so it shows a QR code and waits.
/// A subclass says what to show and closes the page once it is done.
class PhoneSignInViewController: UIViewController {
    struct Step: Equatable {
        /// Behind the QR code.
        let link: String
        let message: String
        /// Under the message, for a phone that can't scan.
        let detail: String
        /// Typed on the page the link opens, when it doesn't have it already.
        var code: String?

        /// An approval on plex.tv.
        static func plex(_ code: PlexApproval.Code) -> Step {
            Step(link: code.page.absoluteString, message: String(localized: "Scan with the phone of the person whose account it is, then approve."),
                 detail: "plex.tv/link", code: code.text)
        }
    }

    private let service: String
    private let stack = UIStackView()
    private var shown: Step?
    private var following: Task<Void, Never>?
    var onClose: (() -> Void)?

    init(service: String) {
        self.service = service
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .blurOverFullScreen
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// Runs while the page is up, and is cancelled when it goes.
    func follow() async {}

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
        draw()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        following = Task { [weak self] in await self?.follow() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        following?.cancel()
        onClose?()
    }

    /// Nil while there is no link yet: a spinner.
    func show(_ step: Step?) {
        guard step != shown else { return }
        shown = step
        draw()
    }

    private func draw() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        stack.addArrangedSubview(label(service, size: 48, weight: .bold))
        if let shown {
            let code = UIImageView(image: QRCodeImage.make(shown.link, side: 320, scale: traitCollection.displayScale))
            code.backgroundColor = .white
            code.contentMode = .center
            code.layer.cornerRadius = 16
            code.clipsToBounds = true
            code.translatesAutoresizingMaskIntoConstraints = false
            code.widthAnchor.constraint(equalToConstant: 360).isActive = true
            code.heightAnchor.constraint(equalToConstant: 360).isActive = true
            stack.addArrangedSubview(code)
            stack.addArrangedSubview(label(shown.message, size: 28))
            if let typed = shown.code {
                let label = label(typed, size: 56, weight: .bold)
                label.font = .monospacedSystemFont(ofSize: 56, weight: .bold)
                label.accessibilityAttributedLabel = NSAttributedString(string: typed, attributes: [.accessibilitySpeechSpellOut: true])
                stack.addArrangedSubview(label)
            }
            stack.addArrangedSubview(label(shown.detail, size: 22))
        } else {
            let spinner = UIActivityIndicatorView(style: .large)
            spinner.startAnimating()
            stack.addArrangedSubview(spinner)
        }
        stack.addArrangedSubview(PopupPillButton(title: String(localized: "Cancel"), destructive: false,
                                                 onPress: { [weak self] in self?.dismiss(animated: true) }))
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
