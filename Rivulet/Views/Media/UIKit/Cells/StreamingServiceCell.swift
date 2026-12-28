// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import UIKit

/// A streaming service on Home: its square logo, its name under it. The name stands in for a logo that is missing.
final class StreamingServiceCell: UICollectionViewCell {
    static let reuseID = "StreamingServiceCell"
    static let captionHeight: CGFloat = 44

    private let plate = UIView()
    private let logoView = UIImageView()
    private let nameLabel = UILabel()
    private let captionLabel = UILabel()
    private var platform: StreamingPlatform?
    private var logosObserver: AnyCancellable?
    private var logoTask: Task<Void, Never>?
    private var logo: URL?

    override init(frame: CGRect) {
        super.init(frame: frame)
        plate.backgroundColor = AppColors.surface
        plate.layer.cornerRadius = 32
        plate.layer.cornerCurve = .continuous
        plate.layer.borderWidth = 1
        plate.layer.borderColor = Self.restingRim
        plate.clipsToBounds = true
        logoView.contentMode = .scaleAspectFill
        nameLabel.font = .systemFont(ofSize: 27, weight: .bold)
        nameLabel.textColor = AppColors.text
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 2
        nameLabel.adjustsFontSizeToFitWidth = true
        nameLabel.minimumScaleFactor = 0.7
        captionLabel.font = .systemFont(ofSize: 24, weight: .medium)
        captionLabel.textColor = AppColors.secondaryText
        captionLabel.textAlignment = .center
        // The light a focused tile gives off.
        contentView.layer.shadowColor = UIColor.white.cgColor
        contentView.layer.shadowOpacity = 0
        contentView.layer.shadowRadius = 22
        contentView.layer.shadowOffset = .zero

        [plate, captionLabel].forEach(contentView.addSubview)
        [nameLabel, logoView].forEach(plate.addSubview)
        [plate, captionLabel, nameLabel, logoView].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            plate.topAnchor.constraint(equalTo: contentView.topAnchor),
            plate.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            plate.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            plate.heightAnchor.constraint(equalTo: plate.widthAnchor),
            logoView.topAnchor.constraint(equalTo: plate.topAnchor),
            logoView.bottomAnchor.constraint(equalTo: plate.bottomAnchor),
            logoView.leadingAnchor.constraint(equalTo: plate.leadingAnchor),
            logoView.trailingAnchor.constraint(equalTo: plate.trailingAnchor),
            nameLabel.centerYAnchor.constraint(equalTo: plate.centerYAnchor),
            nameLabel.leadingAnchor.constraint(equalTo: plate.leadingAnchor, constant: 14),
            nameLabel.trailingAnchor.constraint(equalTo: plate.trailingAnchor, constant: -14),
            captionLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            captionLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            captionLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static let restingRim = UIColor.white.withAlphaComponent(0.12).cgColor

    func configure(_ collection: SmartCollection) {
        nameLabel.text = collection.title
        captionLabel.text = collection.title
        accessibilityLabel = collection.title
        accessibilityValue = String(localized: "\(collection.count) items")
        if case .platform(let platform) = collection.kind { self.platform = platform } else { platform = nil }
        logosObserver = StreamingLogos.shared.$urls.sink { [weak self] in self?.showLogo($0) }
    }

    private func showLogo(_ urls: [StreamingPlatform: URL]) {
        let url = platform.flatMap { urls[$0] }
        guard url != logo || logoView.image == nil else { return }
        logo = url
        logoTask?.cancel()
        logoView.image = nil
        nameLabel.isHidden = false
        guard let url else { return }
        logoTask = Task { [weak self] in
            guard let image = await ImageCacheManager.shared.image(for: url, quality: .thumb), !Task.isCancelled, let self else { return }
            logoView.image = image
            nameLabel.isHidden = true
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        contentView.layer.shadowPath = UIBezierPath(roundedRect: plate.frame, cornerRadius: plate.layer.cornerRadius).cgPath
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = context.nextFocusedView === self
        layer.zPosition = focused ? 1 : 0
        coordinator.addCoordinatedAnimations {
            self.transform = focused ? CGAffineTransform(scaleX: 1.1, y: 1.1) : .identity
            self.contentView.layer.shadowOpacity = focused ? 0.45 : 0
            self.plate.layer.borderWidth = focused ? 3 : 1
            self.plate.layer.borderColor = focused ? UIColor.white.withAlphaComponent(0.85).cgColor : Self.restingRim
            self.captionLabel.textColor = focused ? AppColors.text : AppColors.secondaryText
        }
    }
}
