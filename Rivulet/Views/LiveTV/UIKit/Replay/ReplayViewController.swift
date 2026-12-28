// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import UIKit

/// The channels that keep their programmes on the left, and what the focused one kept on the right, by day. Select on a
/// programme plays it.
final class ReplayViewController: UIViewController {
    private enum Metrics {
        static let side = MediaRowMetrics.rowLeading
        static let titleTop: CGFloat = 60
        static let contentTop: CGFloat = 150
        static let listWidth: CGFloat = 560
        static let daysLeading: CGFloat = side + listWidth + 60
    }

    private let model = ReplayPageModel()
    private let titleLabel = UILabel()
    private let list = LiveChannelListView()
    private let days = ReplayDaysView()
    private let messageLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)
    private var cancellables = Set<AnyCancellable>()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppColors.background
        setUpViews()
        list.detail = \.replayText
        // Resting on a line shows what it kept; a sweep down the list does not ask for every channel.
        list.onFocus = { [model] in model.open($0, after: .milliseconds(300)) }
        list.onSelect = { [weak self] in self?.enter($0) }
        days.onDay = { [model] in model.day = $0 }
        days.onRetry = { [model] in model.reload() }
        days.onPlay = { [weak self] program in
            guard let self, let replay = model.replay(of: program) else { return }
            ReplayPlayerViewController.present(replay, from: self)
        }

        spinner.startAnimating()
        // Published values change just before they are stored, so these read them a turn later.
        model.$sections.compactMap(\.self).receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.show($0) }
            .store(in: &cancellables)
        Publishers.CombineLatest3(model.$listing, model.$day, model.$station).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.showDays() }
            .store(in: &cancellables)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Again on each appear: handlers are asked newest first.
        MenuPressInterceptor.register(self)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        MenuPressInterceptor.resign(self)
    }

    private func setUpViews() {
        titleLabel.text = String(localized: "Replay")
        titleLabel.font = .systemFont(ofSize: 48, weight: .bold)
        titleLabel.textColor = AppColors.text
        messageLabel.text = String(localized: "None of your channels keeps its past programs.")
        messageLabel.font = .systemFont(ofSize: 30, weight: .medium)
        messageLabel.textColor = AppColors.secondaryText
        messageLabel.isHidden = true
        spinner.color = .white
        list.clipsToBounds = true
        [list, days, titleLabel, messageLabel, spinner].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: Metrics.titleTop),
            titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Metrics.side),
            list.topAnchor.constraint(equalTo: view.topAnchor, constant: Metrics.contentTop),
            list.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            list.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Metrics.side),
            list.widthAnchor.constraint(equalToConstant: Metrics.listWidth),
            days.topAnchor.constraint(equalTo: titleLabel.topAnchor),
            days.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            days.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Metrics.daysLeading),
            days.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Metrics.side),
            messageLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            messageLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    // MARK: Content

    private func show(_ sections: [ChannelSection]) {
        spinner.stopAnimating()
        messageLabel.isHidden = !sections.isEmpty
        let hadLines = !list.list.isEmpty
        list.show(LiveChannelList(sections, featured: nil, sourceId: nil), isNewPage: !hadLines)
        guard !hadLines, let first = sections.first?.stations.first else { return }
        model.open(first)
        setNeedsFocusUpdate()
    }

    private func showDays() {
        let heldFocus = isFocusInDays
        days.show(model.listing, day: model.shownDay, of: model.station)
        // What had focus is gone, as when a listing is read again.
        if heldFocus, !days.hasFocusableContent { setNeedsFocusUpdate() }
    }

    private func enter(_ station: Station) {
        model.open(station)
        guard days.hasFocusableContent else { return }
        aimsAtDays = true
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        aimsAtDays = false
    }

    // MARK: Focus

    /// Read by `preferredFocusEnvironments` during one focus update.
    private var aimsAtDays = false

    override var preferredFocusEnvironments: [UIFocusEnvironment] { aimsAtDays ? [days] : [list] }

    private var isFocusInDays: Bool {
        (UIFocusSystem.focusSystem(for: view)?.focusedItem as? UIView)?.isDescendant(of: days) == true
    }
}

extension ReplayViewController: MenuBackHandling {
    /// From the programmes to the channels; from there it declines, so the page closes.
    func handleMenuBack() -> Bool {
        guard isViewLoaded, isFocusInDays else { return false }
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        return true
    }
}
