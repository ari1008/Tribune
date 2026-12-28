// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// The titles of one collection the libraries make, every server's in one grid.
final class SmartCollectionViewController: UIViewController {
    private enum Metrics {
        static let columns = MediaRowMetrics.posterFullCount
        static let titleTop: CGFloat = 60
        static let gridTop: CGFloat = 206
        static let rowGap: CGFloat = 28
        static var width: CGFloat { MediaRowMetrics.gridWidth(columns: columns) }
        static var height: CGFloat { (width * 1.5).rounded() + PosterGridCell.captionHeight }
    }

    private let collection: SmartCollection
    private let items: [MediaItem]
    private let header = UIView()
    private let grid: UICollectionView

    init(collection: SmartCollection) {
        self.collection = collection
        items = collection.items
        let layout = UICollectionViewFlowLayout()
        layout.itemSize = CGSize(width: Metrics.width, height: Metrics.height)
        layout.minimumInteritemSpacing = MediaRowMetrics.tileGap
        layout.minimumLineSpacing = Metrics.rowGap
        layout.sectionInset = UIEdgeInsets(top: Metrics.gridTop, left: MediaRowMetrics.rowLeading, bottom: 80, right: MediaRowMetrics.rowTrailing)
        grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppColors.background
        grid.backgroundColor = .clear
        grid.dataSource = self
        grid.delegate = self
        grid.remembersLastFocusedIndexPath = true
        grid.contentInsetAdjustmentBehavior = .never
        grid.register(PosterGridCell.self, forCellWithReuseIdentifier: PosterGridCell.reuseID)
        grid.addGestureRecognizer(TileLongPress.makeRecognizer(target: self, action: #selector(gridHeld)))
        let play = UITapGestureRecognizer(target: self, action: #selector(playPausePressed))
        play.allowedPressTypes = [NSNumber(value: UIPress.PressType.playPause.rawValue)]
        grid.addGestureRecognizer(play)
        grid.frame = view.bounds
        grid.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(grid)

        let title = UILabel()
        title.text = collection.title
        title.font = .systemFont(ofSize: 57, weight: .bold)
        title.textColor = AppColors.text
        let count = UILabel()
        count.text = String(localized: "\(collection.count) items")
        count.font = .systemFont(ofSize: 27)
        count.textColor = AppColors.secondaryText
        let text = UIStackView(arrangedSubviews: [title, count])
        text.axis = .vertical
        text.spacing = 4
        text.translatesAutoresizingMaskIntoConstraints = false
        // Scrolls away with the posters.
        header.frame = CGRect(x: 0, y: 0, width: 1920, height: Metrics.gridTop)
        header.isUserInteractionEnabled = false
        header.addSubview(text)
        grid.addSubview(header)
        NSLayoutConstraint.activate([
            text.topAnchor.constraint(equalTo: header.topAnchor, constant: Metrics.titleTop),
            text.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: MediaRowMetrics.rowLeading),
        ])
    }

    // MARK: Actions

    private func showDetail(_ item: MediaItem) {
        present(PreviewCarouselViewController(items: [item], selectedIndex: 0, sourceFrame: .zero, sourceTarget: nil,
                                              standaloneDetail: true, onDismiss: { _ in }), animated: true)
    }

    private func play(_ item: MediaItem, fromBeginning: Bool = false) {
        Task {
            var target: MediaItem?
            if item.kind == .show, let provider = MediaProviderRegistry.shared.provider(for: item.ref.providerID) {
                target = await EpisodePicker.resolvePlayTarget(for: item, provider: provider)
            }
            guard presentedViewController == nil, view.window != nil else { return }
            ProviderPlayer.play(target ?? item, fromBeginning: fromBeginning, from: self, onDismiss: nil)
        }
    }

    @objc private func playPausePressed() {
        if let index = TileLongPress.focusedCell(in: grid)?.item { play(items[index]) }
    }

    @objc private func gridHeld(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let indexPath = TileLongPress.focusedCell(in: grid) else { return }
        let item = items[indexPath.item]
        guard let provider = MediaProviderRegistry.shared.provider(for: item.ref.providerID) else { return }
        let sections = PlexHomeViewController.providerTileMenuSections(
            for: item, provider: provider, isContinueWatching: false,
            onWatchFromBeginning: { [weak self] in self?.play(item, fromBeginning: true) },
            onMoreInfo: { [weak self] in self?.showDetail(item) })
        let frame = grid.cellForItem(at: indexPath).map { $0.convert($0.bounds, to: nil) }
        present(TileMenuPopupViewController(sections: sections, sourceFrame: frame), animated: false)
    }
}

extension SmartCollectionViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { items.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: PosterGridCell.reuseID, for: indexPath) as! PosterGridCell
        let item = items[indexPath.item]
        cell.configure(.init(title: item.title, caption: item.year.map(String.init), poster: item.artwork.poster))
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        showDetail(items[indexPath.item])
    }

    /// Rests the focused line at the same height, whichever way focus came.
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard let indexPath = TileLongPress.focusedCell(in: grid) else { return }
        let line = CGFloat(indexPath.item / Metrics.columns)
        let y = line == 0 ? 0 : Metrics.gridTop + line * (Metrics.height + Metrics.rowGap) - 120
        targetContentOffset.pointee.y = min(y, max(0, grid.contentSize.height - grid.bounds.height))
    }
}
