// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import UIKit

/// Where a server's owner takes requests, as a code to scan: an Apple TV opens neither Discord nor a web page.
final class RequestPlaceViewController: UIViewController {
    private let place: RequestLinks.Place
    private let request: String?

    /// `request` is what to ask for there.
    init(place: RequestLinks.Place, request: String?) {
        self.place = place
        self.request = request
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .blurOverFullScreen
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let code = UIImageView(image: QRCodeImage.make(place.url.absoluteString, side: 360, scale: traitCollection.displayScale))
        code.backgroundColor = .white
        code.contentMode = .center
        code.layer.cornerRadius = 24
        code.clipsToBounds = true
        code.isAccessibilityElement = true
        code.accessibilityLabel = place.url.absoluteString
        let close = UIButton(configuration: .filled(), primaryAction: UIAction(title: String(localized: "Close")) { [weak self] _ in
            self?.dismiss(animated: true)
        })
        let stack = UIStackView(arrangedSubviews: [
            label(place.title, .title2),
            code,
            label(String(localized: "Scan this code with your phone to open the place where this server's owner takes requests."), .body),
        ] + (request.map { [label(String(localized: "Ask for: \($0)"), .headline)] } ?? []) + [close])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 36
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            code.widthAnchor.constraint(equalToConstant: 420),
            code.heightAnchor.constraint(equalToConstant: 420),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 1100),
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    private func label(_ text: String, _ style: UIFont.TextStyle) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: style)
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }
}
