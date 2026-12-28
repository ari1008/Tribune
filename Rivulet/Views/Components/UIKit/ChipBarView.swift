// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// The chips above a page's content.
final class ChipBarView<Chip: Hashable>: UIView {
    static var height: CGFloat { 60 }

    private struct Entry: Hashable {
        let chip: Chip
        let title: String
    }

    var onSelect: ((Chip) -> Void)?

    private let scroller = UIScrollView()
    private let row = UIStackView()
    private var buttons: [ChoiceCapsule] = []
    private var chips: [Chip] = []
    private var titles: [String] = []
    private var selected: Chip?
    private var holdsFocus = false
    /// The chosen chip alone takes focus from outside, so this leads to it from anywhere above or below the bar.
    private let entrance = UIFocusGuide()

    override init(frame: CGRect) {
        super.init(frame: frame)
        // Focused chips grow past the bar.
        scroller.clipsToBounds = false
        scroller.contentInsetAdjustmentBehavior = .never
        scroller.showsHorizontalScrollIndicator = false
        row.spacing = 16
        [scroller, row].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(scroller)
        scroller.addSubview(row)
        addLayoutGuide(entrance)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            scroller.topAnchor.constraint(equalTo: topAnchor),
            scroller.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroller.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroller.trailingAnchor.constraint(equalTo: trailingAnchor),
            entrance.topAnchor.constraint(equalTo: topAnchor),
            entrance.bottomAnchor.constraint(equalTo: bottomAnchor),
            entrance.leadingAnchor.constraint(equalTo: leadingAnchor),
            entrance.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: scroller.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scroller.contentLayoutGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: scroller.contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: scroller.contentLayoutGuide.trailingAnchor),
        ])
        entrance.preferredFocusEnvironments = [self]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// `titles` go with `chips`: a list may have been renamed.
    func show(_ chips: [Chip], titles: [String], selected: Chip) {
        self.selected = selected
        if chips != self.chips || titles != self.titles {
            // As in the bar on top: what stays keeps its button, and the new ones go in before the old ones leave.
            let new = Set(zip(chips, titles).map(Entry.init))
            let old = zip(zip(self.chips, self.titles).map(Entry.init), buttons)
            let kept = Dictionary(old.map { ($0, $1) }, uniquingKeysWith: { first, _ in first })
            let leaving = old.filter { !new.contains($0.0) }.map(\.1)
            self.chips = chips
            self.titles = titles
            buttons = zip(chips, titles).map { chip, title in
                if let button = kept[Entry(chip: chip, title: title)] { return button }
                let button = ChoiceCapsule(title: title, fontSize: 26, height: Self.height, restingColor: AppColors.surface)
                button.onPress = { [weak self] in self?.onSelect?(chip) }
                return button
            }
            leaving.forEach { $0.leave() }
            for (index, button) in buttons.enumerated() where row.arrangedSubviews.firstIndex(of: button) != index {
                row.insertArrangedSubview(button, at: index)
            }
            leaving.forEach { $0.removeFromSuperview() }
        }
        updateButtons()
    }

    private func updateButtons() {
        for (button, chip) in zip(buttons, chips) { button.update(isSelected: chip == selected, barHoldsFocus: holdsFocus) }
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        [buttons.first(where: \.isChosen) ?? buttons.first].compactMap(\.self)
    }

    /// Left on the first chip and Right on the last stay there: what is under the bar can begin a little further out.
    override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        let isSideways = context.focusHeading.contains(.left) || context.focusHeading.contains(.right)
        if isSideways, context.previouslyFocusedView?.isDescendant(of: self) == true,
           context.nextFocusedView?.isDescendant(of: self) != true { return false }
        return super.shouldUpdateFocus(in: context)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        holdsFocus = context.nextFocusedView?.isDescendant(of: self) == true
        entrance.isEnabled = !holdsFocus
        coordinator.addCoordinatedAnimations { self.updateButtons() }
    }
}
