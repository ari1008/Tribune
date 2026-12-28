// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

//  The "Why Is It Stuttering?" test on a card over the player or the settings, in the family of
//  `ConfirmationPopupViewController`. What plays goes on behind it.

import UIKit

final class StutterTestViewController: UIViewController {
    private enum Metrics {
        static let width: CGFloat = 1000
        static let padding: CGFloat = 56
        static let radius: CGFloat = 38
        static let markWidth: CGFloat = 60
        static let buttonHeight: CGFloat = 72
    }

    private let check: StutterCheck
    private var running: Task<Void, Never>?

    private let spinner = UIActivityIndicatorView(style: .large)
    private let symbol = UIImageView()
    private let headline = StutterTestViewController.label(size: 34, weight: .bold, alpha: 1)
    private let advice = StutterTestViewController.label(size: 27, weight: .regular, alpha: 0.85)
    private let note = StutterTestViewController.label(size: 22, weight: .regular, alpha: 0.6)
    private let rows = UIStackView()
    private lazy var againButton = PopupPillButton(title: String(localized: "Test Again"), destructive: false) { [weak self] in self?.run() }
    private lazy var doneButton = PopupPillButton(title: String(localized: "Done"), destructive: false) { [weak self] in self?.close() }

    init(subject: @escaping () -> StutterSubject?) {
        check = StutterCheck(subject: subject)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.4)
        layOut()
        let menu = UITapGestureRecognizer(target: self, action: #selector(menuPressed))
        menu.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
        view.addGestureRecognizer(menu)
        run()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        running?.cancel()
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { [doneButton] }

    @objc private func menuPressed() { close() }

    private func close() { dismiss(animated: true) }

    // MARK: - Test

    private func run() {
        running?.cancel()
        showTesting()
        running = Task { [weak self, check] in
            await check.run()
            guard !Task.isCancelled, case .done(let facts, let cause) = check.state else { return }
            self?.show(StutterReport(facts, cause), isSubscription: facts.playback?.origin == .subscription)
        }
    }

    private func showTesting() {
        spinner.startAnimating()
        symbol.image = nil
        headline.text = StutterReport.title
        advice.text = StutterReport.testing
        rows.isHidden = true
        note.isHidden = true
    }

    private func show(_ report: StutterReport, isSubscription: Bool) {
        spinner.stopAnimating()
        symbol.image = UIImage(systemName: report.symbol)
        symbol.tintColor = report.isTrouble ? .systemOrange : .systemGreen
        headline.text = report.headline
        advice.text = report.advice
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for row in report.rows { rows.addArrangedSubview(Self.rowView(row)) }
        rows.isHidden = false
        note.text = StutterReport.channelNote
        note.isHidden = !isSubscription
        UIAccessibility.post(notification: .announcement, argument: "\(report.headline) \(report.advice)")
    }

    // MARK: - Layout

    private func layOut() {
        let card = UIVisualEffectView(effect: Self.glass)
        card.layer.cornerRadius = Metrics.radius
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true

        let mark = UIView()
        symbol.contentMode = .scaleAspectFit
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 40, weight: .semibold)
        [spinner, symbol].forEach {
            mark.addSubview($0)
            $0.translatesAutoresizingMaskIntoConstraints = false
        }

        let sentences = UIStackView(arrangedSubviews: [headline, advice])
        sentences.axis = .vertical
        sentences.spacing = 12
        let top = UIStackView(arrangedSubviews: [mark, sentences])
        top.spacing = 28
        top.alignment = .top

        rows.axis = .vertical
        rows.spacing = 10
        let buttons = UIStackView(arrangedSubviews: [againButton, doneButton])
        buttons.distribution = .fillEqually
        buttons.spacing = 24

        let content = UIStackView(arrangedSubviews: [top, rows, note, buttons])
        content.axis = .vertical
        content.spacing = 32
        content.setCustomSpacing(40, after: note)

        view.addSubview(card)
        card.contentView.addSubview(content)
        [card, content].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: Metrics.width),
            content.topAnchor.constraint(equalTo: card.contentView.topAnchor, constant: Metrics.padding),
            content.bottomAnchor.constraint(equalTo: card.contentView.bottomAnchor, constant: -Metrics.padding),
            content.leadingAnchor.constraint(equalTo: card.contentView.leadingAnchor, constant: Metrics.padding),
            content.trailingAnchor.constraint(equalTo: card.contentView.trailingAnchor, constant: -Metrics.padding),
            mark.widthAnchor.constraint(equalToConstant: Metrics.markWidth),
            mark.heightAnchor.constraint(equalToConstant: Metrics.markWidth),
            spinner.centerXAnchor.constraint(equalTo: mark.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: mark.centerYAnchor),
            symbol.topAnchor.constraint(equalTo: mark.topAnchor),
            symbol.centerXAnchor.constraint(equalTo: mark.centerXAnchor),
            symbol.widthAnchor.constraint(equalTo: mark.widthAnchor),
            buttons.heightAnchor.constraint(equalToConstant: Metrics.buttonHeight)
        ])
    }

    private static var glass: UIVisualEffect {
        if #available(tvOS 26.0, *) { UIGlassEffect() } else { UIBlurEffect(style: .regular) }
    }

    private static func rowView(_ row: StutterReport.Row) -> UIView {
        let name = label(size: 25, weight: .regular, alpha: 0.7)
        name.text = row.label
        let value = label(size: 25, weight: .semibold, alpha: 1)
        value.text = row.value
        value.textAlignment = .right
        if row.mark == .bad { value.textColor = .systemOrange }
        value.setContentCompressionResistancePriority(.required, for: .horizontal)
        let line = UIStackView(arrangedSubviews: [name, value])
        line.spacing = 24
        line.alignment = .firstBaseline
        return line
    }

    private static func label(size: CGFloat, weight: UIFont.Weight, alpha: CGFloat) -> UILabel {
        let label = UILabel()
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = .white.withAlphaComponent(alpha)
        label.numberOfLines = 0
        return label
    }
}
