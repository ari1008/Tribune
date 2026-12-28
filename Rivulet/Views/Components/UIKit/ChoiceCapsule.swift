// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// One choice of a bar where a single one is open: white when it is, or when focus is on it.
/// Focus enters the bar on the open choice, as in the system's tab bar.
final class ChoiceCapsule: UIControl {
    var onPress: (() -> Void)?
    private(set) var isChosen = false

    private let label = UILabel()
    private let icon = UIImageView()
    private let restingColor: UIColor
    private let restsProminent: Bool
    private var takesFocus = false
    private var isLeaving = false

    /// With a `symbol`, the title is only spoken. Not `restsProminent`: grey while open and focus is elsewhere, for a bar
    /// above another one.
    init(title: String, symbol: String? = nil, fontSize: CGFloat, height: CGFloat, restingColor: UIColor = .clear,
         restsProminent: Bool = true) {
        self.restingColor = restingColor
        self.restsProminent = restsProminent
        super.init(frame: .zero)
        layer.cornerRadius = height / 2
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOffset = CGSize(width: 0, height: 10)
        layer.shadowRadius = 14
        isAccessibilityElement = true
        accessibilityLabel = title

        label.text = title
        label.font = .systemFont(ofSize: fontSize, weight: .semibold)
        icon.image = symbol.flatMap { UIImage(systemName: $0) }
        icon.preferredSymbolConfiguration = .init(pointSize: fontSize, weight: .semibold)
        let content: UIView = symbol == nil ? label : icon
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        let margin = height * (symbol == nil ? 0.46 : 0.34)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: margin),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -margin),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var canBecomeFocused: Bool { takesFocus && !isLeaving }

    /// Called before it is taken out of its bar, so that focus never goes to it then.
    func leave() { isLeaving = true }

    func update(isSelected: Bool, barHoldsFocus: Bool) {
        isChosen = isSelected
        takesFocus = isSelected || barHoldsFocus
        accessibilityTraits = isSelected ? [.button, .selected] : .button
        let isWhite = isFocused || (isSelected && !barHoldsFocus && restsProminent)
        backgroundColor = isWhite ? AppColors.prominent : isSelected ? AppColors.raisedSurface : restingColor
        label.textColor = isWhite ? AppColors.onProminent : AppColors.text
        icon.tintColor = label.textColor
        transform = isFocused && !UIAccessibility.isReduceMotionEnabled ? CGAffineTransform(scaleX: 1.06, y: 1.06) : .identity
        layer.shadowOpacity = isFocused ? 0.4 : 0
    }

    // Select does not fire .primaryActionTriggered on a plain UIControl on tvOS.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.type == .select }) { onPress?() } else { super.pressesBegan(presses, with: event) }
    }

    override func accessibilityActivate() -> Bool {
        onPress?()
        return true
    }
}
