// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//  The detail pages' action buttons: the white main one, and the others as an icon over its word.
//  Select fires `.primaryActionTriggered`.

import UIKit

final class FocusableActionButton: UIControl {
    /// Images and labels that go dark while the button is white. Set by the builder after adding content.
    var invertOnFocus: [UIView] = [] { didSet { applyLook(focused: false) } }

    /// The row's one main action: white, except while another button of the row holds focus.
    var isProminent = false { didSet { applyLook(focused: false) } }

    /// Invoked on Select (`.primaryActionTriggered`).
    var onPrimaryAction: (() -> Void)?

    /// `.pill` turns white under focus; `.panel` keeps its colors, for large targets like the bio panel.
    enum FocusStyle { case pill, panel }
    var focusStyle: FocusStyle = .pill

    static let captionWidth: CGFloat = 116
    /// What a row leaves under its buttons for their words.
    static let captionSpace: CGFloat = 38
    private let caption = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppColors.surface
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.white.cgColor
        layer.shadowRadius = 22
        layer.shadowOffset = .zero
        addTarget(self, action: #selector(primary), for: .primaryActionTriggered)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func primary() { fireOnce() }

    // A bare UIControl's primaryActionTriggered misses Select on tvOS, so presses fire
    // too, debounced against double-firing.
    private var lastFireTime: CFTimeInterval = 0
    private func fireOnce() {
        let now = CACurrentMediaTime()
        guard now - lastFireTime > 0.3 else { return }
        lastFireTime = now
        onPrimaryAction?()
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.type == .select }) { return }
        super.pressesBegan(presses, with: event)
    }
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.type == .select }) { fireOnce(); return }
        super.pressesEnded(presses, with: event)
    }

    override var canBecomeFocused: Bool { true }

    /// The detail pages' main button: icon and title. `content` can take more.
    static func pill(title: String, systemImage: String?) -> (button: FocusableActionButton, title: UILabel, icon: UIImageView, content: UIStackView) {
        let pill = FocusableActionButton()
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.layer.cornerRadius = HeroPillButton.cornerRadius
        pill.setContentHuggingPriority(.required, for: .horizontal)
        pill.setContentCompressionResistancePriority(.required, for: .horizontal)
        let icon = UIImageView(image: systemImage.flatMap { UIImage(systemName: $0) })
        icon.contentMode = .scaleAspectFit
        let label = UILabel()
        label.font = HeroPillButton.titleFont
        label.text = title
        let content = UIStackView(arrangedSubviews: [icon, label])
        content.translatesAutoresizingMaskIntoConstraints = false
        content.alignment = .center
        content.spacing = HeroPillButton.iconGap
        pill.addSubview(content)
        let restingWidth = pill.widthAnchor.constraint(equalToConstant: HeroPillButton.pillWidth)
        restingWidth.priority = .defaultLow
        NSLayoutConstraint.activate([
            pill.heightAnchor.constraint(equalToConstant: HeroPillButton.buttonHeight),
            pill.widthAnchor.constraint(greaterThanOrEqualToConstant: HeroPillButton.pillWidth),
            restingWidth,
            icon.widthAnchor.constraint(equalToConstant: HeroPillButton.iconSize),
            icon.heightAnchor.constraint(equalToConstant: HeroPillButton.iconSize),
            content.centerXAnchor.constraint(equalTo: pill.centerXAnchor),
            content.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            content.leadingAnchor.constraint(greaterThanOrEqualTo: pill.leadingAnchor, constant: HeroPillButton.sidePadding),
            content.trailingAnchor.constraint(lessThanOrEqualTo: pill.trailingAnchor, constant: -HeroPillButton.sidePadding),
        ])
        pill.invertOnFocus = [icon, label]
        pill.isProminent = true
        return (pill, label, icon, content)
    }

    /// The other actions: an icon, and its word underneath.
    static func action(_ word: String, systemImage: String) -> FocusableActionButton {
        let button = FocusableActionButton()
        button.translatesAutoresizingMaskIntoConstraints = false
        button.layer.cornerRadius = HeroPillButton.cornerRadius
        let icon = UIImageView(image: UIImage(systemName: systemImage))
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.contentMode = .scaleAspectFit
        button.addSubview(icon)
        button.caption.translatesAutoresizingMaskIntoConstraints = false
        button.caption.font = .systemFont(ofSize: 22, weight: .semibold)
        button.caption.textAlignment = .center
        button.caption.adjustsFontSizeToFitWidth = true
        button.caption.minimumScaleFactor = 0.8
        button.addSubview(button.caption)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: captionWidth),
            button.heightAnchor.constraint(equalToConstant: HeroPillButton.buttonHeight),
            icon.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 30),
            icon.heightAnchor.constraint(equalToConstant: 30),
            button.caption.topAnchor.constraint(equalTo: button.bottomAnchor, constant: 9),
            button.caption.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            button.caption.widthAnchor.constraint(equalTo: button.widthAnchor, constant: 8),
        ])
        button.invertOnFocus = [icon]
        button.setAction(word)
        return button
    }

    /// Renames an `action`, and swaps its icon when given one.
    func setAction(_ word: String, systemImage: String? = nil) {
        caption.text = word
        accessibilityLabel = word
        if let systemImage { (invertOnFocus.first as? UIImageView)?.image = UIImage(systemName: systemImage) }
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        let focused = context.nextFocusedView === self
        let next = context.nextFocusedView
        let row = superview?.subviews.compactMap { $0 as? FocusableActionButton } ?? []
        coordinator.addCoordinatedAnimations { [weak self] in
            self?.applyLook(focused: focused)
            for main in row where main.isProminent && main !== next && main !== self {
                main.applyLook(focused: false, yields: row.contains { $0 === next })
            }
            if let self, self.isProminent, !focused { self.applyLook(focused: false, yields: row.contains { $0 === next }) }
        }
    }

    private func applyLook(focused: Bool, yields: Bool = false) {
        let scale = focusStyle == .panel ? 1.055 : HeroPillButton.focusScale
        transform = focused && !UIAccessibility.isReduceMotionEnabled ? CGAffineTransform(scaleX: scale, y: scale) : .identity
        layer.shadowOpacity = focused ? 0.35 : 0
        caption.textColor = focused ? AppColors.text : AppColors.secondaryText
        if focusStyle == .panel {
            backgroundColor = focused ? AppColors.raisedSurface : AppColors.surface
            return
        }
        let isWhite = focused || (isProminent && !yields)
        backgroundColor = isWhite ? AppColors.prominent : AppColors.surface
        let content = isWhite ? AppColors.onProminent : AppColors.text
        for view in invertOnFocus {
            (view as? UIImageView)?.tintColor = content
            (view as? UILabel)?.textColor = content
        }
    }
}
