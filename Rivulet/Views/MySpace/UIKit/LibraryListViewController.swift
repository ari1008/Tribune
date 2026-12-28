// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// The libraries as each server lists them, with its playlists: the pages My Space has no part for.
final class LibraryListViewController: UIViewController {
    private enum Metrics {
        static let columns = 4
        static let height: CGFloat = 132
        static let top = ShellPillMetrics.contentClearance + 24
    }

    var onOpen: ((SidebarTab) -> Void)?

    private let grid: UICollectionView
    private var items: [ShellSidebarItem] = []

    init() {
        let layout = UICollectionViewFlowLayout()
        layout.itemSize = CGSize(width: MediaRowMetrics.gridWidth(columns: Metrics.columns), height: Metrics.height)
        layout.minimumInteritemSpacing = MediaRowMetrics.tileGap
        layout.minimumLineSpacing = MediaRowMetrics.tileGap
        layout.sectionInset = UIEdgeInsets(top: 0, left: MediaRowMetrics.rowLeading, bottom: 80, right: MediaRowMetrics.rowTrailing)
        grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The rows of `sections` that no other place of the bar, or part of My Space, leads to.
    static func items(from sections: [ShellSidebarSection]) -> [ShellSidebarItem] {
        var leadsToLiveTV = false
        return sections.flatMap { section in
            section.items.compactMap { item in
                var item = item
                item.badge = item.badge ?? section.title
                switch item.tab {
                case .library, .providerLibrary, .playlists: return item
                case .liveTV:
                    // The bar leads to the first source only.
                    defer { leadsToLiveTV = true }
                    return leadsToLiveTV ? item : nil
                default: return nil
                }
            }
        }
    }

    func show(_ sections: [ShellSidebarSection]) {
        let items = Self.items(from: sections)
        guard items != self.items else { return }
        self.items = items
        if isViewLoaded { grid.reloadData() }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppColors.background
        grid.backgroundColor = .clear
        grid.delegate = self
        grid.contentInsetAdjustmentBehavior = .never
        grid.contentInset.top = Metrics.top
        grid.remembersLastFocusedIndexPath = true
        grid.register(LibraryCell.self, forCellWithReuseIdentifier: LibraryCell.reuseID)
        grid.dataSource = self
        grid.frame = view.bounds
        grid.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(grid)
    }
}

extension LibraryListViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { items.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: LibraryCell.reuseID, for: indexPath) as! LibraryCell
        cell.configure(items[indexPath.item])
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        onOpen?(items[indexPath.item].tab)
    }
}

private final class LibraryCell: UICollectionViewCell {
    static let reuseID = "LibraryCell"

    private let icon = UIImageView()
    private let titleLabel = UILabel()
    private let serverLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 20
        contentView.layer.cornerCurve = .continuous
        icon.contentMode = .scaleAspectFit
        icon.preferredSymbolConfiguration = .init(pointSize: 34, weight: .semibold)
        titleLabel.font = .systemFont(ofSize: 29, weight: .semibold)
        serverLabel.font = .systemFont(ofSize: 23, weight: .medium)
        let texts = UIStackView(arrangedSubviews: [titleLabel, serverLabel])
        texts.axis = .vertical
        texts.spacing = 4
        let row = UIStackView(arrangedSubviews: [icon, texts])
        row.alignment = .center
        row.spacing = 24
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 52),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 28),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            row.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        applyColors(isFocused: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ item: ShellSidebarItem) {
        icon.image = UIImage(systemName: item.icon)
        titleLabel.text = item.title
        serverLabel.text = item.badge
        serverLabel.isHidden = item.badge == nil
        accessibilityLabel = [item.title, item.badge].compactMap(\.self).joined(separator: ", ")
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = context.nextFocusedView === self
        coordinator.addCoordinatedAnimations { self.applyColors(isFocused: focused) }
    }

    private func applyColors(isFocused: Bool) {
        contentView.backgroundColor = isFocused ? AppColors.prominent : AppColors.surface
        titleLabel.textColor = isFocused ? AppColors.onProminent : AppColors.text
        icon.tintColor = titleLabel.textColor
        serverLabel.textColor = isFocused ? AppColors.onProminent.withAlphaComponent(0.65) : AppColors.secondaryText
        transform = isFocused && !UIAccessibility.isReduceMotionEnabled ? CGAffineTransform(scaleX: 1.06, y: 1.06) : .identity
    }
}
