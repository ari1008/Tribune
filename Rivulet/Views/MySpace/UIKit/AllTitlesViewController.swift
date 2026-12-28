// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import UIKit

/// Every film or every series the viewer has, whichever server it is on, as one grid.
final class AllTitlesViewController: UIViewController {
    private enum Metrics {
        static let columns = 6
        static let sortHeight = MenuCapsuleButton.height
        static let sortTop = ShellPillMetrics.contentClearance + 4
        /// Room for a focused poster to grow.
        static let growth: CGFloat = 28
        static let gridTop = sortTop + sortHeight + growth
        static let rowGap: CGFloat = 28
        static var width: CGFloat { MediaRowMetrics.gridWidth(columns: columns) }
        static var height: CGFloat { (width * 1.5).rounded() + PosterGridCell.captionHeight }
    }

    private static let sortKey = "allTitlesSort"

    private let kind: MediaLibrary.LibraryKind
    private let model: MergedTitlesModel
    private let grid: UICollectionView
    private let sortButton = MenuCapsuleButton(symbol: "line.3.horizontal.decrease")
    private let retryButton = ChoiceCapsule(title: String(localized: "Try Again"), fontSize: 29, height: 66)
    private let messageLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let sortGuide = UIFocusGuide()
    private var cells: UICollectionViewDiffableDataSource<Int, MediaItemRef>!
    private var titles: [MediaItemRef: MediaItem] = [:]
    private var labels = ServerLabels([])
    private var observers = Set<AnyCancellable>()
    private var lastFocus: IndexPath?
    private var isBelowTop = false

    private var sort: LibrarySortOption {
        UserDefaults.standard.string(forKey: Self.sortKey).flatMap(LibrarySortOption.init)
            .flatMap { MergedTitles.sorts.contains($0) ? $0 : nil } ?? .addedAtDesc
    }

    init(kind: MediaLibrary.LibraryKind) {
        self.kind = kind
        model = AllTitles.shared.model(for: kind)
        grid = UICollectionView(frame: .zero, collectionViewLayout: Self.layout)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static var layout: UICollectionViewLayout {
        let layout = UICollectionViewFlowLayout()
        layout.itemSize = CGSize(width: Metrics.width, height: Metrics.height)
        layout.minimumInteritemSpacing = MediaRowMetrics.tileGap
        layout.minimumLineSpacing = Metrics.rowGap
        layout.sectionInset = UIEdgeInsets(top: 0, left: MediaRowMetrics.rowLeading, bottom: 80, right: MediaRowMetrics.rowTrailing)
        return layout
    }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppColors.background
        setUpGrid()
        setUpSort()
        messageLabel.font = .systemFont(ofSize: 30, weight: .medium)
        messageLabel.textColor = AppColors.secondaryText
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 0
        spinner.color = AppColors.text
        spinner.hidesWhenStopped = true
        retryButton.onPress = { [weak self] in Task { await self?.model.refresh() } }
        retryButton.update(isSelected: true, barHoldsFocus: false)

        [messageLabel, spinner, retryButton].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }
        NSLayoutConstraint.activate([
            messageLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            messageLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            messageLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 1000),
            retryButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            retryButton.topAnchor.constraint(equalTo: messageLabel.bottomAnchor, constant: 36),
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        model.$titles.combineLatest(model.$state).receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.show($0, state: $1) }.store(in: &observers)
        // The libraries come after the page at launch, and the viewer hides some in Settings.
        PlexDataStore.shared.$libraries.map { _ in }
            .merge(with: ServerDataStore.shared.$libraries.map { _ in }, LibrarySettingsManager.shared.objectWillChange.map { _ in },
                   NotificationCenter.default.publisher(for: .plexDataNeedsRefresh).map { _ in })
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] in if self?.view.window != nil { self?.ask() } }.store(in: &observers)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        ask()
        // Before the first frame, so that a list kept on the device is on it.
        show(model.titles, state: model.state)
    }

    private func ask() {
        labels = ServerLabels(providers: PersonalHomeRows.providers)
        AllTitles.shared.show(kind, sort: sort)
    }

    private func setUpGrid() {
        grid.backgroundColor = .clear
        grid.delegate = self
        grid.contentInsetAdjustmentBehavior = .never
        grid.contentInset.top = Metrics.gridTop
        grid.register(PosterGridCell.self, forCellWithReuseIdentifier: PosterGridCell.reuseID)
        grid.addGestureRecognizer(TileLongPress.makeRecognizer(target: self, action: #selector(gridHeld)))
        let play = UITapGestureRecognizer(target: self, action: #selector(playPausePressed))
        play.allowedPressTypes = [NSNumber(value: UIPress.PressType.playPause.rawValue)]
        grid.addGestureRecognizer(play)
        cells = UICollectionViewDiffableDataSource(collectionView: grid) { [weak self] grid, indexPath, ref in
            let cell = grid.dequeueReusableCell(withReuseIdentifier: PosterGridCell.reuseID, for: indexPath) as! PosterGridCell
            if let self, let item = titles[ref] { cell.configure(content(of: item)) }
            return cell
        }
        grid.frame = view.bounds
        grid.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(grid)
    }

    // MARK: Sort

    private func setUpSort() {
        view.addSubview(sortButton)
        // Up from any poster of the first line; on the way down from the chips it stays out.
        sortGuide.preferredFocusEnvironments = [sortButton]
        sortGuide.isEnabled = false
        view.addLayoutGuide(sortGuide)
        NSLayoutConstraint.activate([
            sortButton.topAnchor.constraint(equalTo: view.topAnchor, constant: Metrics.sortTop),
            sortButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -MediaRowMetrics.rowTrailing),
            sortGuide.topAnchor.constraint(equalTo: sortButton.topAnchor),
            sortGuide.bottomAnchor.constraint(equalTo: sortButton.bottomAnchor),
            sortGuide.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sortGuide.trailingAnchor.constraint(equalTo: sortButton.leadingAnchor),
        ])
        updateSort()
    }

    private func updateSort() {
        let options = MergedTitles.sorts
        sortButton.show(name: String(localized: "Sort By"), options: options.map(\.displayName),
                        selected: options.firstIndex(of: sort) ?? 0) { [weak self] index in
            UserDefaults.standard.set(options[index].rawValue, forKey: Self.sortKey)
            self?.lastFocus = nil
            self?.updateSort()
            self?.ask()
        }
    }

    // MARK: Titles

    private func show(_ list: [MediaItem], state: MergedTitlesModel.State) {
        let old = titles
        titles = Dictionary(list.map { ($0.ref, $0) }, uniquingKeysWith: { first, _ in first })
        var snapshot = NSDiffableDataSourceSnapshot<Int, MediaItemRef>()
        snapshot.appendSections([0])
        var seen = Set<MediaItemRef>()
        snapshot.appendItems(list.map(\.ref).filter { seen.insert($0).inserted })
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { ref in old[ref].map { $0 != titles[ref] } ?? false })
        let wasEmpty = cells.snapshot().itemIdentifiers.isEmpty
        cells.apply(snapshot, animatingDifferences: false)
        if wasEmpty, !list.isEmpty { NotificationCenter.default.post(name: .contentBecameFocusable, object: nil) }

        sortButton.isHidden = list.isEmpty
        if list.isEmpty, state == .loading { spinner.startAnimating() } else { spinner.stopAnimating() }
        retryButton.isHidden = true
        messageLabel.isHidden = !list.isEmpty
        switch state {
        case .failed(let reason) where list.isEmpty:
            messageLabel.text = "\(String(localized: "Couldn't Load Library"))\n\(reason)"
            retryButton.isHidden = false
        case .empty: messageLabel.text = String(localized: "No Items")
        default: messageLabel.text = nil
        }
    }

    private func content(of item: MediaItem) -> PosterGridCell.Content {
        .init(title: item.title, caption: item.year.map(String.init), poster: item.artwork.poster,
              mark: item.isWatched ? .init(symbol: "checkmark", color: UIColor.black.withAlphaComponent(0.55)) : nil,
              server: labels.badge(providerID: item.ref.providerID), progress: item.watchProgress)
    }

    // MARK: Actions

    private func title(at indexPath: IndexPath) -> MediaItem? { cells.itemIdentifier(for: indexPath).flatMap { titles[$0] } }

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
        if let item = TileLongPress.focusedCell(in: grid).flatMap(title) { play(item) }
    }

    @objc private func gridHeld(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let indexPath = TileLongPress.focusedCell(in: grid), let item = title(at: indexPath),
              let provider = MediaProviderRegistry.shared.provider(for: item.ref.providerID) else { return }
        let sections = PlexHomeViewController.providerTileMenuSections(
            for: item, provider: provider, isContinueWatching: false,
            onWatchFromBeginning: { [weak self] in self?.play(item, fromBeginning: true) },
            onMoreInfo: { [weak self] in self?.showDetail(item) })
        let frame = grid.cellForItem(at: indexPath).map { $0.convert($0.bounds, to: nil) }
        present(TileMenuPopupViewController(sections: sections, sourceFrame: frame), animated: false)
    }

    // MARK: Focus

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        titles.isEmpty ? [retryButton] : [grid]
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        guard let next = context.nextFocusedView else { return }
        sortGuide.isEnabled = next.isDescendant(of: grid)
        if let indexPath = TileLongPress.focusedCell(in: grid), next.isDescendant(of: grid) {
            lastFocus = indexPath
            setBelowTop(indexPath.item >= Metrics.columns)
        } else {
            setBelowTop(false)
            if context.previouslyFocusedView?.isDescendant(of: grid) == true, next.isDescendant(of: view.window ?? view), presentedViewController == nil {
                grid.setContentOffset(CGPoint(x: 0, y: -Metrics.gridTop), animated: true)
            }
        }
    }

    /// The chips, the bar and the sort leave the screen to the posters.
    private func setBelowTop(_ below: Bool) {
        guard below != isBelowTop else { return }
        isBelowTop = below
        sortButton.isUserInteractionEnabled = !below
        UIView.animate(withDuration: 0.25) { self.sortButton.alpha = below ? 0 : 1 }
        NotificationCenter.default.post(name: .contentFocusBelowTopChanged, object: below)
    }
}

extension AllTitlesViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        if let item = title(at: indexPath) { showDetail(item) }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if indexPath.item >= collectionView.numberOfItems(inSection: 0) - 3 * Metrics.columns {
            // The list grows outside of the pass that draws this cell.
            DispatchQueue.main.async { [weak self] in self?.model.loadMore() }
        }
    }

    func indexPathForPreferredFocusedView(in collectionView: UICollectionView) -> IndexPath? {
        guard let lastFocus, lastFocus.item < collectionView.numberOfItems(inSection: 0),
              collectionView.cellForItem(at: lastFocus) != nil else { return nil }
        return lastFocus
    }

    /// Rests the focused line at the same height, whichever way focus came.
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard let indexPath = TileLongPress.focusedCell(in: grid) else { return }
        let line = CGFloat(indexPath.item / Metrics.columns)
        let y = line == 0 ? -Metrics.gridTop : line * (Metrics.height + Metrics.rowGap) - 120
        targetContentOffset.pointee.y = min(y, max(-Metrics.gridTop, grid.contentSize.height - grid.bounds.height))
    }
}
