// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// Beside the list: what a channel shows now, and what follows on it. It never plays the channel by itself.
final class LiveProgrammePaneView: UIView {
    var onOpen: ((UnifiedProgram, UnifiedChannel, _ frame: CGRect) -> Void)?
    var onWatch: ((UnifiedChannel) -> Void)?
    var onRecord: ((UnifiedProgram?, UnifiedChannel, _ frame: CGRect) -> Void)?

    private let badge = LiveBadgeLabel()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let progress = UIProgressView(progressViewStyle: .default)
    private let summaryLabel = UILabel()
    private let watch = FocusableActionButton.pill(title: String(localized: "Watch"), systemImage: "play.fill")
    private let record = FocusableActionButton.pill(title: "", systemImage: "record.circle")
    private let favorite = FocusableActionButton.pill(title: String(localized: "Favorite"), systemImage: "star")
    private var shown: (channel: UnifiedChannel, program: UnifiedProgram?)?
    private let nextLabel = UILabel()
    private let cards = (0..<3).map { _ in LiveNextProgrammeCard() }
    private let store = LiveTVDataStore.shared
    /// Leads Right to Watch from any line of the list.
    private let bridge = UIFocusGuide()

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.font = .systemFont(ofSize: 68, weight: .heavy)
        titleLabel.textColor = AppColors.text
        titleLabel.numberOfLines = 2
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.7
        detailLabel.font = .systemFont(ofSize: 28, weight: .medium)
        detailLabel.textColor = AppColors.text
        progress.progressTintColor = AppColors.progress
        progress.trackTintColor = AppColors.progressTrack
        nextLabel.font = .systemFont(ofSize: 30, weight: .bold)
        nextLabel.textColor = AppColors.text
        summaryLabel.font = .systemFont(ofSize: 27)
        summaryLabel.textColor = AppColors.secondaryText
        summaryLabel.numberOfLines = 2
        // White is for focus here: the channel in focus is white already.
        [watch, record, favorite].forEach { $0.button.isProminent = false }
        watch.button.onPrimaryAction = { [weak self] in self?.shown.map { self?.onWatch?($0.channel) } }
        record.button.onPrimaryAction = { [weak self] in
            guard let self, let shown else { return }
            onRecord?(shown.program, shown.channel, record.button.convert(record.button.bounds, to: nil))
        }
        favorite.button.onPrimaryAction = { [weak self] in
            guard let self, let channel = shown?.channel else { return }
            store.toggleFavorite(channel)
            showButtons()
        }
        let details = UIStackView(arrangedSubviews: [badge, detailLabel])
        details.alignment = .center
        details.spacing = 18
        let buttons = UIStackView(arrangedSubviews: [watch.button, record.button, favorite.button])
        buttons.spacing = 20

        let row = UIStackView(arrangedSubviews: cards)
        row.distribution = .fillEqually
        row.spacing = 24
        [titleLabel, details, progress, buttons, summaryLabel, nextLabel, row].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        addLayoutGuide(bridge)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            nextLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            nextLabel.bottomAnchor.constraint(equalTo: row.topAnchor, constant: -18),
            progress.leadingAnchor.constraint(equalTo: leadingAnchor),
            progress.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.78),
            progress.heightAnchor.constraint(equalToConstant: 8),
            progress.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -28),
            buttons.leadingAnchor.constraint(equalTo: leadingAnchor),
            buttons.bottomAnchor.constraint(equalTo: summaryLabel.topAnchor, constant: -20),
            summaryLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            summaryLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            // Kept without a summary too, so that nothing moves from one channel to the next.
            summaryLabel.heightAnchor.constraint(equalToConstant: 68),
            summaryLabel.bottomAnchor.constraint(equalTo: nextLabel.topAnchor, constant: -32),
            details.leadingAnchor.constraint(equalTo: leadingAnchor),
            details.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            details.bottomAnchor.constraint(equalTo: progress.topAnchor, constant: -24),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            titleLabel.bottomAnchor.constraint(equalTo: details.topAnchor, constant: -12),

            bridge.topAnchor.constraint(equalTo: topAnchor),
            bridge.trailingAnchor.constraint(equalTo: leadingAnchor, constant: -24),
            bridge.widthAnchor.constraint(equalToConstant: 2),
            bridge.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        bridge.preferredFocusEnvironments = [watch.button]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// `match` is the one the channel was put forward for.
    func show(_ station: Station, match: SportEvent?, at now: Date) {
        let channel = station.channel
        let program = store.program(on: station, at: now)
        titleLabel.text = match?.name ?? program?.displayTitle ?? channel.plainName
        detailLabel.text = program.map { program in
            [channel.plainName, program.timeRange].joined(separator: " · ")
        } ?? String(localized: "No Guide")
        progress.isHidden = program == nil
        badge.isHidden = program == nil
        progress.progress = Float(program?.progress(at: now) ?? 0)

        summaryLabel.text = program?.description
        shown = (channel, program)
        showButtons()

        let next = store.programs(on: station, after: now, limit: cards.count)
        nextLabel.isHidden = next.isEmpty
        nextLabel.text = String(localized: "Next on \(channel.plainName)")
        for (index, card) in cards.enumerated() {
            card.alpha = index < next.count ? 1 : 0
            card.isUserInteractionEnabled = index < next.count
            guard index < next.count else { continue }
            card.show(next[index], on: channel)
            card.onOpen = { [weak self] in self?.onOpen?($0, channel, $1) }
        }
    }

    private func showButtons() {
        guard let shown else { return }
        record.button.isHidden = !store.canRecord(shown.program, on: shown.channel)
        let recording = store.activeRecording(for: shown.program, on: shown.channel)
        record.title.text = switch recording?.status {
        case nil: String(localized: "Record")
        case .recording: String(localized: "Recording")
        default: String(localized: "Scheduled")
        }
        record.icon.image = UIImage(systemName: recording == nil ? "record.circle" : "record.circle.fill")
        let isFavorite = store.isFavorite(shown.channel)
        favorite.icon.image = UIImage(systemName: isFavorite ? "star.fill" : "star")
        favorite.button.accessibilityLabel = isFavorite ? String(localized: "Remove from Favorites") : String(localized: "Add to Favorites")
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        // It would catch Left on the way back to the list.
        bridge.isEnabled = context.nextFocusedView?.isDescendant(of: self) != true
    }
}
