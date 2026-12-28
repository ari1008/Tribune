// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// Beside the channels: the days the open one kept, as chips, and the programmes of the day picked, the latest first.
final class ReplayDaysView: UIView {
    private enum Metrics {
        static let gap: CGFloat = 12
        static let chipsTop: CGFloat = 76
        static let gridTop: CGFloat = chipsTop + ChipBarView<Date>.height + 24
    }

    var onDay: ((Date) -> Void)?
    var onPlay: ((UnifiedProgram) -> Void)?
    var onRetry: (() -> Void)?

    private let nameLabel = UILabel()
    private let chips = ChipBarView<Date>()
    private let layout = UICollectionViewFlowLayout()
    private let grid: UICollectionView
    private let messageLabel = UILabel()
    private let retry = FocusableActionButton.pill(title: String(localized: "Try Again"), systemImage: "arrow.clockwise")
    private let spinner = UIActivityIndicatorView(style: .large)
    /// Leads Right from any line of the list to what is here.
    private let bridge = UIFocusGuide()
    private var programs: [UnifiedProgram] = []

    override init(frame: CGRect) {
        grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        nameLabel.font = .systemFont(ofSize: 44, weight: .bold)
        nameLabel.textColor = AppColors.text
        messageLabel.font = .systemFont(ofSize: 30, weight: .medium)
        messageLabel.textColor = AppColors.secondaryText
        messageLabel.numberOfLines = 0
        spinner.color = .white
        layout.minimumLineSpacing = Metrics.gap
        grid.backgroundColor = .clear
        grid.contentInsetAdjustmentBehavior = .never
        grid.contentInset.bottom = 60
        grid.showsVerticalScrollIndicator = false
        grid.remembersLastFocusedIndexPath = true
        grid.dataSource = self
        grid.delegate = self
        grid.register(ReplayProgramCell.self, forCellWithReuseIdentifier: ReplayProgramCell.reuseID)
        chips.onSelect = { [weak self] in self?.onDay?($0) }
        retry.button.onPrimaryAction = { [weak self] in self?.onRetry?() }

        [nameLabel, grid, chips, messageLabel, retry.button, spinner].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        addLayoutGuide(bridge)
        NSLayoutConstraint.activate([
            nameLabel.topAnchor.constraint(equalTo: topAnchor),
            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            chips.topAnchor.constraint(equalTo: topAnchor, constant: Metrics.chipsTop),
            chips.leadingAnchor.constraint(equalTo: leadingAnchor),
            chips.trailingAnchor.constraint(equalTo: trailingAnchor),
            grid.topAnchor.constraint(equalTo: topAnchor, constant: Metrics.gridTop),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor),
            messageLabel.topAnchor.constraint(equalTo: chips.topAnchor),
            messageLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            messageLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            retry.button.topAnchor.constraint(equalTo: messageLabel.bottomAnchor, constant: 32),
            retry.button.leadingAnchor.constraint(equalTo: leadingAnchor),
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),

            bridge.topAnchor.constraint(equalTo: topAnchor),
            bridge.trailingAnchor.constraint(equalTo: leadingAnchor, constant: -24),
            bridge.widthAnchor.constraint(equalToConstant: 2),
            bridge.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        bridge.preferredFocusEnvironments = [self]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = CGSize(width: grid.bounds.width, height: ReplayProgramCell.height)
        if layout.itemSize != size, size.width > 0 { layout.itemSize = size }
    }

    // MARK: Content

    func show(_ listing: ReplayPageModel.Listing, day: ReplayDay?, of station: Station?) {
        nameLabel.text = station?.name
        var days: [ReplayDay] = []
        if case .ready(_, let kept) = listing { days = kept }
        let isLoading = listing == .loading && station != nil
        if isLoading { spinner.startAnimating() } else { spinner.stopAnimating() }
        messageLabel.text = switch listing {
        case .loading: nil
        case .failed: String(localized: "Couldn't Load")
        case .ready: days.isEmpty ? String(localized: "Your source does not say what this channel showed.") : nil
        }
        retry.button.isHidden = listing != .failed
        chips.isHidden = days.isEmpty
        if let day { chips.show(days.map(\.start), titles: days.map { $0.title() }, selected: day.start) }
        show(day?.programs ?? [])
    }

    private func show(_ programs: [UnifiedProgram]) {
        guard programs != self.programs else { return }
        self.programs = programs
        // Another day or channel starts from its top.
        grid.remembersLastFocusedIndexPath = false
        grid.reloadData()
        grid.setContentOffset(.zero, animated: false)
        grid.remembersLastFocusedIndexPath = true
    }

    // MARK: Focus

    /// Nothing here takes focus while a channel loads.
    var hasFocusableContent: Bool { !programs.isEmpty || !retry.button.isHidden }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { programs.isEmpty ? [retry.button] : [grid] }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        // It would catch Left on the way back to the list.
        bridge.isEnabled = context.nextFocusedView?.isDescendant(of: self) != true
    }
}

extension ReplayDaysView: UICollectionViewDataSource, UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { programs.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ReplayProgramCell.reuseID, for: indexPath) as! ReplayProgramCell
        cell.configure(programs[indexPath.item], now: Date())
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        onPlay?(programs[indexPath.item])
    }
}
