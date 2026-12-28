// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import UIKit

/// "Your Movie Is Ready", at the top of the main screen for a few seconds. An Apple TV shows no notifications, so the app
/// looks for arrivals when it opens or comes back, and now and then while it stays open. Never takes focus or touches.
/// A player or a title's page covers the shell: the message waits until it is seen.
final class ReadyNoticeView: UIView {
    private static let interval: Duration = .seconds(15 * 60)
    private static let reading: Duration = .seconds(8)

    /// Whether the main screen is what the viewer sees.
    var isInView: () -> Bool = { false }

    private let ready: ReadyRequests
    private let glass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let title = UILabel()
    private let body = UILabel()
    private var observations = Set<AnyCancellable>()
    private var watching: Task<Void, Never>?

    init(ready: ReadyRequests? = nil) {
        self.ready = ready ?? .shared
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        alpha = 0
        isHidden = true
        build()
        let center = NotificationCenter.default
        center.publisher(for: UIApplication.willResignActiveNotification)
            .sink { [weak self] _ in self?.stop() }
            .store(in: &observations)
        // Someone else is here: a message for the last person goes at once.
        center.publisher(for: UIApplication.didBecomeActiveNotification).map { _ in () }
            .merge(with: ViewerStore.shared.$activeID.dropFirst().removeDuplicates().map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.start() }
            .store(in: &observations)
        start()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { watching?.cancel() }

    private func build() {
        glass.translatesAutoresizingMaskIntoConstraints = false
        glass.clipsToBounds = true
        glass.layer.cornerRadius = 32
        glass.layer.cornerCurve = .continuous
        addSubview(glass)

        let icon = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
        icon.tintColor = .white
        icon.preferredSymbolConfiguration = .init(pointSize: 40, weight: .semibold)
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        title.font = .systemFont(ofSize: 29, weight: .semibold)
        title.textColor = AppColors.text
        body.font = .systemFont(ofSize: 25)
        body.textColor = AppColors.secondaryText
        body.numberOfLines = 2
        let words = UIStackView(arrangedSubviews: [title, body])
        words.axis = .vertical
        words.spacing = 4
        let row = UIStackView(arrangedSubviews: [icon, words])
        row.spacing = 22
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(row)

        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: glass.contentView.topAnchor, constant: 22),
            row.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor, constant: -22),
            row.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: 32),
            row.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -36),
            widthAnchor.constraint(lessThanOrEqualToConstant: 900),
        ])
    }

    // MARK: Watching

    private func stop() {
        watching?.cancel()
        watching = nil
        alpha = 0
        isHidden = true
    }

    private func start() {
        stop()
        watching = Task { [weak self] in
            while !Task.isCancelled {
                await self?.look()
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    private func look() async {
        // Not over "Who's Watching?": nobody has said who they are yet.
        guard await isSeen() else { return }
        let arrivals = await ready.check()
        guard !arrivals.isEmpty else { return }
        for message in ReadyRequests.messages(for: arrivals) {
            guard await isSeen() else { return }
            await show(message)
        }
        // Told once it was on screen: one cut short comes back.
        if !Task.isCancelled { ready.markTold(arrivals) }
    }

    /// Waits until the main screen is in view; false when the wait was called off.
    private func isSeen() async -> Bool {
        while !Task.isCancelled, !(DeepLinkHandler.shared.isShellReady && isInView()) { try? await Task.sleep(for: .seconds(1)) }
        return !Task.isCancelled
    }

    private func show(_ message: PlannedAlert) async {
        title.text = message.title
        body.text = message.body
        isHidden = false
        UIView.animate(withDuration: 0.3) { self.alpha = 1 }
        UIAccessibility.post(notification: .announcement, argument: "\(message.title). \(message.body)")
        try? await Task.sleep(for: Self.reading)
        guard !Task.isCancelled else { return }
        UIView.animate(withDuration: 0.3) { self.alpha = 0 }
        try? await Task.sleep(for: .milliseconds(400))
        if !Task.isCancelled { isHidden = true }
    }
}
