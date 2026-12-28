// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// The bar on top of the main pages: their names in the middle, as `ShellTopBarModel` orders them, and the account on the right.
/// Focus always enters it on the open page's place, as in the system's tab bar.
final class ShellTopBarView: UIView {

    enum Metrics {
        static let top: CGFloat = 48
        static let height: CGFloat = 76
        static let inset: CGFloat = 4
        static let gap: CGFloat = 4
        static let accountSize: CGFloat = 64
    }

    var onSelect: ((ShellTopBarItem) -> Void)?
    var onAccount: (() -> Void)?

    let account = ShellAccountButton()
    /// Read once by `preferredFocusEnvironments`.
    var aimsAtAccount = false

    private let pill = UIView()
    private let row = UIStackView()
    private var items: [ShellTopBarItem] = []
    private var selected: ShellTopBarItem.Kind?
    private var holdsFocus = false
    private var buttons: [ChoiceCapsule] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        pill.backgroundColor = AppColors.surface
        pill.layer.cornerRadius = Metrics.height / 2
        row.spacing = Metrics.gap
        account.onPress = { [weak self] in self?.onAccount?() }
        [pill, row, account].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(pill)
        addSubview(account)
        pill.addSubview(row)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Metrics.height),
            pill.topAnchor.constraint(equalTo: topAnchor),
            pill.bottomAnchor.constraint(equalTo: bottomAnchor),
            pill.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.topAnchor.constraint(equalTo: pill.topAnchor, constant: Metrics.inset),
            row.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -Metrics.inset),
            row.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: Metrics.inset),
            row.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -Metrics.inset),
            account.trailingAnchor.constraint(equalTo: trailingAnchor),
            account.centerYAnchor.constraint(equalTo: centerYAnchor),
            account.widthAnchor.constraint(equalToConstant: Metrics.accountSize),
            account.heightAnchor.constraint(equalToConstant: Metrics.accountSize),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// A place that stays keeps its button, and the focus on it. The new ones go in before the old ones leave: removing the
    /// focused one hands focus to its neighbour at once, and the app stops if that one is on its way out too.
    func show(_ items: [ShellTopBarItem], selected: ShellTopBarItem.Kind?) {
        if items != self.items {
            let kept = Dictionary(uniqueKeysWithValues: zip(self.items.map(\.kind), buttons))
            let leaving = zip(self.items, buttons).filter { old, _ in !items.contains { $0.kind == old.kind } }.map(\.1)
            self.items = items
            buttons = items.map { item in
                // Search is its symbol alone.
                let button = kept[item.kind] ?? ChoiceCapsule(
                    title: item.title, symbol: item.kind == .search ? "magnifyingglass" : nil, fontSize: 29,
                    height: Metrics.height - 2 * Metrics.inset, restsProminent: false)
                button.onPress = { [weak self] in self?.onSelect?(item) }
                return button
            }
            leaving.forEach { $0.leave() }
            for (index, button) in buttons.enumerated() where row.arrangedSubviews.firstIndex(of: button) != index {
                row.insertArrangedSubview(button, at: index)
            }
            leaving.forEach { $0.removeFromSuperview() }
        }
        self.selected = selected
        updateButtons()
    }

    private func updateButtons() {
        for (button, item) in zip(buttons, items) { button.update(isSelected: item.kind == selected, barHoldsFocus: holdsFocus) }
        account.update(barHoldsFocus: holdsFocus || aimsAtAccount)
    }

    // MARK: Focus

    /// Makes the account the place focus goes to next.
    func aimAtAccount(_ aims: Bool) {
        aimsAtAccount = aims
        updateButtons()
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        [aimsAtAccount ? account : nil, buttons.first(where: \.isChosen) ?? buttons.first].compactMap(\.self)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        holdsFocus = context.nextFocusedView?.isDescendant(of: self) == true
        coordinator.addCoordinatedAnimations { self.updateButtons() }
    }
}

/// Who is watching, as a round picture: it opens the account's menu.
final class ShellAccountButton: UIControl {
    var onPress: (() -> Void)?

    private let picture = UIImageView()
    private var pictureURL: URL?
    private var loading: Task<Void, Never>?
    private var takesFocus = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        let radius = ShellTopBarView.Metrics.accountSize / 2
        layer.cornerRadius = radius
        layer.borderColor = AppColors.prominent.cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOffset = CGSize(width: 0, height: 10)
        layer.shadowRadius = 14
        picture.frame = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        picture.contentMode = .scaleAspectFill
        picture.layer.cornerRadius = radius
        picture.clipsToBounds = true
        picture.backgroundColor = AppColors.surface
        picture.tintColor = AppColors.text
        addSubview(picture)
        isAccessibilityElement = true
        accessibilityTraits = .button
        showSymbol()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(name: String, picture url: URL?) {
        accessibilityLabel = name
        guard url != pictureURL else { return }
        pictureURL = url
        loading?.cancel()
        showSymbol()
        guard let url else { return }
        loading = Task { [weak self] in
            guard let image = await ImageCacheManager.shared.image(for: url, quality: .thumb), !Task.isCancelled else { return }
            self?.picture.contentMode = .scaleAspectFill
            self?.picture.image = image
        }
    }

    private func showSymbol() {
        picture.contentMode = .center
        picture.image = UIImage(systemName: "person.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 28, weight: .semibold))
    }

    override var canBecomeFocused: Bool { takesFocus }

    func update(barHoldsFocus: Bool) {
        takesFocus = barHoldsFocus
        layer.borderWidth = isFocused ? 4 : 0
        transform = isFocused && !UIAccessibility.isReduceMotionEnabled ? CGAffineTransform(scaleX: 1.15, y: 1.15) : .identity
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
