// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// A capsule that names the choice made and opens the menu of the others: a grid's sort, a show's season.
final class MenuCapsuleButton: UIButton {
    static let height: CGFloat = 60

    var onFocused: (() -> Void)?
    /// What it does where there is nothing to choose between.
    private var onPress: (() -> Void)?

    /// Leading with `symbol`, or ending with a chevron without one.
    init(symbol: String? = nil) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        showsMenuAsPrimaryAction = true
        addAction(UIAction { [weak self] _ in self?.onPress?() }, for: .primaryActionTriggered)
        configuration = .filled()
        configurationUpdateHandler = { button in
            var look = UIButton.Configuration.filled()
            look.title = button.configuration?.title
            look.image = UIImage(systemName: symbol ?? "chevron.down")
            look.imagePlacement = symbol == nil ? .trailing : .leading
            look.imagePadding = 14
            look.cornerStyle = .capsule
            look.contentInsets = .init(top: 0, leading: 28, bottom: 0, trailing: 28)
            look.preferredSymbolConfigurationForImage = .init(pointSize: symbol == nil ? 20 : 24, weight: .semibold)
            look.baseBackgroundColor = button.isFocused ? AppColors.prominent : AppColors.surface
            look.baseForegroundColor = button.isFocused ? AppColors.onProminent : AppColors.text
            look.titleTextAttributesTransformer = .init { text in
                var text = text
                text.font = .systemFont(ofSize: 26, weight: .semibold)
                return text
            }
            button.configuration = look
        }
        heightAnchor.constraint(equalToConstant: Self.height).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Shows `options` in the menu titled `name`, the one at `selected` ticked and on the button. `more` stands below them.
    func show(name: String, options: [String], selected: Int, more: [UIAction] = [], onPick: @escaping (Int) -> Void) {
        configuration?.title = options.indices.contains(selected) ? options[selected] : name
        accessibilityLabel = name
        accessibilityValue = configuration?.title
        let choices = options.enumerated().map { index, title in
            UIAction(title: title, state: index == selected ? .on : .off) { _ in onPick(index) }
        }
        menu = UIMenu(title: name, children: choices + (more.isEmpty ? [] : [UIMenu(options: .displayInline, children: more)]))
    }

    /// Shows `menu`, with `title` on the button.
    func show(title: String, menu: UIMenu) {
        configuration?.title = title
        accessibilityLabel = menu.title
        accessibilityValue = title
        self.menu = menu
        showsMenuAsPrimaryAction = true
        onPress = nil
    }

    /// No menu: `title` does `action`.
    func show(title: String, action: @escaping () -> Void) {
        configuration?.title = title
        accessibilityLabel = title
        accessibilityValue = nil
        menu = nil
        showsMenuAsPrimaryAction = false
        onPress = action
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        if context.nextFocusedView === self { onFocused?() }
    }
}
