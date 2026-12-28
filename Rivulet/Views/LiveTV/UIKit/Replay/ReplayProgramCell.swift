// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// A programme a channel kept: when it started, its title, what it is, and its picture when it has one.
final class ReplayProgramCell: UICollectionViewCell {
    static let reuseID = "ReplayProgramCell"
    static let height: CGFloat = 132

    private let timeLabel = UILabel()
    private let titleLabel = UILabel()
    private let summaryLabel = UILabel()
    private let badge = LiveBadgeLabel()
    private let symbol = UIImageView()
    private let picture = UIImageView()
    private var pictureTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 20
        contentView.layer.cornerCurve = .continuous
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 28, weight: .semibold)
        titleLabel.font = .systemFont(ofSize: 28, weight: .bold)
        summaryLabel.font = .systemFont(ofSize: 22, weight: .medium)
        summaryLabel.numberOfLines = 2
        symbol.contentMode = .center
        symbol.preferredSymbolConfiguration = .init(pointSize: 24, weight: .semibold)
        picture.contentMode = .scaleAspectFill
        picture.layer.cornerRadius = 12
        picture.layer.cornerCurve = .continuous
        picture.clipsToBounds = true
        badge.setContentHuggingPriority(.required, for: .horizontal)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)

        let top = UIStackView(arrangedSubviews: [titleLabel, badge])
        top.alignment = .center
        top.spacing = 16
        let texts = UIStackView(arrangedSubviews: [top, summaryLabel])
        texts.axis = .vertical
        texts.spacing = 4
        let line = UIStackView(arrangedSubviews: [timeLabel, texts, picture, symbol])
        line.alignment = .center
        line.spacing = 24
        line.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(line)
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            line.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),
            line.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            timeLabel.widthAnchor.constraint(equalToConstant: 120),
            symbol.widthAnchor.constraint(equalToConstant: 40),
            picture.widthAnchor.constraint(equalToConstant: 176),
            picture.heightAnchor.constraint(equalToConstant: 99),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        applyFocus(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ program: UnifiedProgram, now: Date) {
        let isAiring = program.isAiring(at: now)
        timeLabel.text = program.startTime.formatted(date: .omitted, time: .shortened)
        titleLabel.text = program.displayTitle
        summaryLabel.text = [isAiring ? program.untilText : nil, program.description].compactMap(\.self)
            .filter { !$0.isEmpty }.joined(separator: " · ")
        summaryLabel.isHidden = summaryLabel.text?.isEmpty != false
        badge.isHidden = !isAiring
        symbol.image = UIImage(systemName: isAiring ? "backward.end.fill" : "play.fill")
        accessibilityLabel = [timeLabel.text, program.displayTitle, summaryLabel.text].compactMap(\.self).joined(separator: ", ")
        accessibilityHint = isAiring ? String(localized: "Watch from the Start") : String(localized: "Watch Again")
        showPicture(EPGImageClassifier.shared.wideArt(for: program))
        applyFocus(isFocused)
    }

    private func showPicture(_ url: URL?) {
        pictureTask?.cancel()
        picture.image = nil
        picture.isHidden = url == nil
        guard let url else { return }
        pictureTask = Task { [weak self] in
            let image = await ImageCacheManager.shared.image(for: url, quality: .thumb)
            guard let self, !Task.isCancelled else { return }
            picture.image = image
            picture.isHidden = image == nil
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        pictureTask?.cancel()
        picture.image = nil
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = context.nextFocusedView === self
        coordinator.addCoordinatedAnimations { self.applyFocus(focused) }
    }

    private func applyFocus(_ focused: Bool) {
        contentView.backgroundColor = focused ? AppColors.prominent : AppColors.surface
        let text = focused ? AppColors.onProminent : AppColors.text
        titleLabel.textColor = text
        symbol.tintColor = text
        let secondary = focused ? text.withAlphaComponent(0.65) : AppColors.secondaryText
        timeLabel.textColor = secondary
        summaryLabel.textColor = secondary
    }
}
