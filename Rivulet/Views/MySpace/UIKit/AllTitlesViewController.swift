// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import UIKit

/// The titles of several libraries as one grid, whichever server each is on: every film, every series, or the libraries
/// shown as one (`LibraryGroup`), which open as a page of their own.
final class AllTitlesViewController: UIViewController {
    private enum Metrics {
        static let columns = 6
        static let sortHeight = MenuCapsuleButton.height
        /// Room for a focused poster to grow.
        static let growth: CGFloat = 28
        static let noticeHeight: CGFloat = 44
        static let rowGap: CGFloat = 28
        static var width: CGFloat { MediaRowMetrics.gridWidth(columns: columns) }
        static var height: CGFloat { (width * 1.5).rounded() + PosterGridCell.captionHeight }
    }

    enum Content: Equatable {
        case all(MediaLibrary.LibraryKind)
        case joined(LibraryGroup.ID)
    }

    /// Opens one server's own library, from the page of a joined one, or a subscription's.
    var onOpen: ((SidebarTab) -> Void)?

    private let shown: Content
    private let model: MergedTitlesModel
    private let grid: UICollectionView
    private let sortButton = MenuCapsuleButton(symbol: "arrow.up.arrow.down")
    private let filterButton = MenuCapsuleButton(symbol: "line.3.horizontal.decrease")
    private let serversButton = MenuCapsuleButton(symbol: "server.rack")
    private let originButton = MenuCapsuleButton(symbol: "square.stack")
    private let categoriesButton = MenuCapsuleButton(symbol: "folder")
    private lazy var buttons = UIStackView(
        arrangedSubviews: isJoined ? [serversButton, sortButton, filterButton] : [originButton, categoriesButton, sortButton])
    private let titleLabel = UILabel()
    private let noticeLabel: UILabel = {
        let label = UILabel()
        // Hidden from the start: `gridTop` reads it.
        label.isHidden = true
        return label
    }()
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
    private var filter = MergedFilter.none
    private var filterOptions: (genres: [String], decades: [Int]) = ([], [])
    private var optionsTask: Task<Void, Never>?
    /// The libraries `filterOptions` was read from.
    private var optionsLibraries: [MediaLibrary]?
    private var hasShownTitles = false

    private var isJoined: Bool { if case .joined = shown { true } else { false } }
    /// On its own the page has no bar and no chips above it.
    private var controlsTop: CGFloat { isJoined ? 64 : ShellPillMetrics.contentClearance + 4 }
    private var gridTop: CGFloat {
        controlsTop + Metrics.sortHeight + Metrics.growth + (isJoined ? 16 : 0) + (noticeLabel.isHidden ? 0 : Metrics.noticeHeight)
    }

    /// The group as it is now: its libraries can change while the page is open.
    private var group: LibraryGroup? {
        guard case .joined(let id) = shown else { return nil }
        return DeviceCatalog.shared.libraryGroups.first { $0.id == id }
    }

    private static let originKey = "allTitlesOrigin"

    private func libraries(_ kind: MediaLibrary.LibraryKind, _ origin: TitleOrigin) -> [MediaLibrary] {
        (origin == .iptv ? IPTVLibraries.shared.libraries : DeviceCatalog.shared.collectionLibraries).filter { $0.kind == kind }
    }

    private func origins(_ kind: MediaLibrary.LibraryKind) -> [TitleOrigin] {
        TitleOrigin.allCases.filter { !libraries(kind, $0).isEmpty }
    }

    /// The side shown: the one picked, for films and series alike, while it has some.
    private func origin(_ kind: MediaLibrary.LibraryKind) -> TitleOrigin {
        let origins = origins(kind)
        let picked = UserDefaults.standard.string(forKey: Self.originKey).flatMap(TitleOrigin.init) ?? .servers
        return origins.contains(picked) ? picked : origins.first ?? .servers
    }

    private var sortKey: String {
        switch shown {
        case .all: "allTitlesSort"
        case .joined(let id): "allTitlesSort|\(id)"
        }
    }

    private var sort: LibrarySortOption {
        UserDefaults.standard.string(forKey: sortKey).flatMap(LibrarySortOption.init)
            .flatMap { MergedTitles.sorts.contains($0) ? $0 : nil } ?? .addedAtDesc
    }

    init(_ shown: Content) {
        self.shown = shown
        model = switch shown {
        case .all(let kind): AllTitles.shared.model(for: kind)
        case .joined(let id): AllTitles.shared.model(forGroup: id)
        }
        grid = UICollectionView(frame: .zero, collectionViewLayout: Self.layout)
        super.init(nibName: nil, bundle: nil)
        if isJoined {
            modalPresentationStyle = .fullScreen
            modalTransitionStyle = .crossDissolve
        }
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
        model.$missing.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.updateNotice() }.store(in: &observers)
        // The libraries come after the page at launch, and the viewer hides some in Settings.
        PlexDataStore.shared.$libraries.map { _ in }
            .merge(with: ServerDataStore.shared.$libraries.map { _ in }, LibrarySettingsManager.shared.objectWillChange.map { _ in },
                   NotificationCenter.default.publisher(for: .plexDataNeedsRefresh).map { _ in },
                   LibraryGroupStore.shared.$choices.map { _ in })
            .merge(with: IPTVLibraries.shared.$libraries.map { _ in }, AdultLock.shared.$shield.map { _ in })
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
        switch shown {
        case .all(let kind):
            let origin = origin(kind)
            updateOrigin(kind, origin)
            AllTitles.shared.show(libraries(kind, origin), in: model, sort: sort)
        case .joined:
            guard let group else { return }
            titleLabel.text = group.title
            AllTitles.shared.show(group.libraries, in: model, sort: sort, filter: filter)
            updateServers(group)
            updateNotice()
            readFilterOptions(group.libraries)
        }
    }

    private func setUpGrid() {
        grid.backgroundColor = .clear
        grid.delegate = self
        grid.contentInsetAdjustmentBehavior = .never
        grid.contentInset.top = gridTop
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
        buttons.spacing = 20
        buttons.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(buttons)
        if isJoined { setUpHeader() }
        // Up from any poster of the first line; on the way down from the chips it stays out.
        sortGuide.preferredFocusEnvironments = [sortButton]
        sortGuide.isEnabled = false
        view.addLayoutGuide(sortGuide)
        NSLayoutConstraint.activate([
            buttons.topAnchor.constraint(equalTo: view.topAnchor, constant: controlsTop),
            buttons.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -MediaRowMetrics.rowTrailing),
            sortGuide.topAnchor.constraint(equalTo: sortButton.topAnchor),
            sortGuide.bottomAnchor.constraint(equalTo: sortButton.bottomAnchor),
            sortGuide.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sortGuide.trailingAnchor.constraint(equalTo: buttons.leadingAnchor),
        ])
        updateSort()
        updateFilter()
    }

    private func setUpHeader() {
        titleLabel.font = .systemFont(ofSize: 57, weight: .bold)
        titleLabel.textColor = AppColors.text
        noticeLabel.font = .systemFont(ofSize: 25, weight: .medium)
        noticeLabel.textColor = AppColors.secondaryText
        [titleLabel, noticeLabel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: MediaRowMetrics.rowLeading),
            titleLabel.centerYAnchor.constraint(equalTo: buttons.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: buttons.leadingAnchor, constant: -40),
            noticeLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            noticeLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -MediaRowMetrics.rowTrailing),
            noticeLabel.topAnchor.constraint(equalTo: buttons.bottomAnchor, constant: 14),
        ])
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    /// Subscriptions stay on a side of their own, with their folders.
    private func updateOrigin(_ kind: MediaLibrary.LibraryKind, _ origin: TitleOrigin) {
        let origins = origins(kind)
        originButton.isHidden = origins.count < 2
        let servers = PersonalHomeRows.providers.filter { provider in
            libraries(kind, .servers).contains { $0.providerID == provider.id }
        }.map(\.kind)
        originButton.show(name: String(localized: "Source"), options: origins.map { $0.title(servers: servers) },
                          selected: origins.firstIndex(of: origin) ?? 0) { [weak self] index in
            UserDefaults.standard.set(origins[index].rawValue, forKey: Self.originKey)
            guard let self else { return }
            lastFocus = nil
            ask()
        }
        let subscriptions = origin == .iptv ? libraries(kind, .iptv) : []
        categoriesButton.isHidden = subscriptions.isEmpty
        let name = String(localized: "Categories")
        if subscriptions.count == 1 {
            categoriesButton.show(title: name) { [weak self] in self?.openCategories(subscriptions[0]) }
        } else {
            categoriesButton.show(title: name, menu: UIMenu(title: name, children: subscriptions.map { library in
                UIAction(title: IPTVLibraries.shared.title(of: library)) { [weak self] _ in self?.openCategories(library) }
            }))
        }
    }

    private func openCategories(_ library: MediaLibrary) {
        onOpen?(.providerLibrary(providerID: library.providerID, libraryID: library.id))
    }

    /// The way to one server's own library, which the list of libraries no longer names.
    private func updateServers(_ group: LibraryGroup) {
        let actions = group.libraries.map { library in
            UIAction(title: library.title, subtitle: labels.badge(providerID: library.providerID)) { [weak self] _ in
                guard let self else { return }
                let isPlex = library.providerID == MediaProviderRegistry.shared.plexProvider?.id
                let tab: SidebarTab = isPlex ? .library(key: library.id) : .providerLibrary(providerID: library.providerID, libraryID: library.id)
                dismiss(animated: true) { [onOpen] in onOpen?(tab) }
            }
        }
        serversButton.show(title: String(localized: "All Servers"),
                           menu: UIMenu(title: String(localized: "Open One Server's Library"), children: actions))
    }

    private func updateNotice() {
        guard let group else { return }
        let silent = DeviceCatalog.shared.silentServers(of: group, missing: model.missing)
        let isHidden = silent.isEmpty || model.titles.isEmpty
        noticeLabel.text = String(localized: "\(silent.formatted(.list(type: .and))) isn't answering. Some titles may be missing.")
        guard isHidden != noticeLabel.isHidden else { return }
        let wasAtTop = grid.contentOffset.y <= -grid.contentInset.top
        noticeLabel.isHidden = isHidden
        noticeLabel.alpha = buttons.alpha
        grid.contentInset.top = gridTop
        if wasAtTop { grid.contentOffset.y = -gridTop }
    }

    // MARK: Filter

    private func updateFilter() {
        func choice(_ title: String, _ isOn: Bool, _ change: @escaping (inout MergedFilter) -> Void) -> UIAction {
            UIAction(title: title, state: isOn ? .on : .off) { [weak self] _ in
                guard let self else { return }
                change(&filter)
                lastFocus = nil
                updateFilter()
                ask()
            }
        }
        let all = String(localized: "All")
        var parts: [UIMenuElement] = [
            choice(String(localized: "Unwatched"), filter.unwatchedOnly) { $0.unwatchedOnly.toggle() },
        ]
        if !filterOptions.genres.isEmpty {
            parts.append(UIMenu(title: String(localized: "Genre"), children:
                [choice(all, filter.genre == nil) { $0.genre = nil }]
                    + filterOptions.genres.map { genre in choice(genre, filter.genre == genre) { $0.genre = genre } }))
        }
        if !filterOptions.decades.isEmpty {
            parts.append(UIMenu(title: String(localized: "Decade"), children:
                [choice(all, filter.decade == nil) { $0.decade = nil }]
                    + filterOptions.decades.map { decade in
                        choice(LibraryFilter.decadeTitle(decade), filter.decade == decade) { $0.decade = decade }
                    }))
        }
        let name = String(localized: "Filter")
        let value = [filter.unwatchedOnly ? String(localized: "Unwatched") : nil, filter.genre, filter.decade.map(LibraryFilter.decadeTitle)]
            .compactMap(\.self).joined(separator: ", ")
        filterButton.show(title: value.isEmpty ? name : value, menu: UIMenu(title: name, children: parts))
    }

    /// A server that does not answer leaves its genres out, and holds nothing up.
    private func readFilterOptions(_ libraries: [MediaLibrary]) {
        guard optionsLibraries != libraries else { return }
        optionsLibraries = libraries
        optionsTask?.cancel()
        optionsTask = Task { [weak self] in
            var found: [LibraryFilterOptions] = []
            await withTaskGroup(of: LibraryFilterOptions?.self) { tasks in
                for library in libraries {
                    guard let provider = MediaProviderRegistry.shared.provider(for: library.providerID) else { continue }
                    tasks.addTask { try? await provider.filterOptions(in: library) }
                }
                for await answer in tasks {
                    guard let answer, let self, !Task.isCancelled else { continue }
                    found.append(answer)
                    self.filterOptions = MergedFilter.options(found)
                    self.updateFilter()
                }
            }
        }
    }

    // MARK: Sort

    private func updateSort() {
        let options = MergedTitles.sorts
        sortButton.show(name: String(localized: "Sort By"), options: options.map(\.displayName),
                        selected: options.firstIndex(of: sort) ?? 0) { [weak self] index in
            UserDefaults.standard.set(options[index].rawValue, forKey: self?.sortKey ?? "")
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
        if wasEmpty, !list.isEmpty {
            NotificationCenter.default.post(name: .contentBecameFocusable, object: nil)
            // Focus waited on the buttons of a page of its own.
            if isJoined, !hasShownTitles {
                hasShownTitles = true
                grid.layoutIfNeeded()
                setNeedsFocusUpdate()
            }
        }

        // The way back to the other side stays while one is empty.
        buttons.isHidden = list.isEmpty && !isJoined && originButton.isHidden
        sortButton.isHidden = list.isEmpty && !isJoined
        updateNotice()
        if list.isEmpty, state == .loading { spinner.startAnimating() } else { spinner.stopAnimating() }
        retryButton.isHidden = true
        messageLabel.isHidden = !list.isEmpty
        switch state {
        case .failed(let reason) where list.isEmpty:
            messageLabel.text = "\(String(localized: "Couldn't Load Library"))\n\(reason)"
            retryButton.isHidden = false
        case .empty: messageLabel.text = filter.unwatchedOnly ? String(localized: "Nothing Unwatched") : String(localized: "No Items")
        default: messageLabel.text = nil
        }
    }

    private func content(of item: MediaItem) -> PosterGridCell.Content {
        .init(title: item.title, caption: item.year.map(String.init), poster: item.artwork.poster,
              mark: item.isWatched ? .init(symbol: "checkmark", color: UIColor.black.withAlphaComponent(0.55)) : nil,
              // One subscription's side needs no name on each of its titles.
              server: MediaProviderKind(providerID: item.ref.providerID) == .iptv ? nil : labels.badge(providerID: item.ref.providerID),
              progress: item.watchProgress)
    }

    // MARK: Actions

    private func title(at indexPath: IndexPath) -> MediaItem? { cells.itemIdentifier(for: indexPath).flatMap { titles[$0] } }

    private func showDetail(_ item: MediaItem) {
        present(PreviewCarouselViewController(items: [item], selectedIndex: 0, sourceFrame: .zero, sourceTarget: nil,
                                              standaloneDetail: true, onDismiss: { _ in }), animated: true)
    }

    private func play(_ item: MediaItem, fromBeginning: Bool = false, sourceID: String? = nil) {
        Task {
            var target: MediaItem?
            if item.kind == .show, let provider = MediaProviderRegistry.shared.provider(for: item.ref.providerID) {
                target = await EpisodePicker.resolvePlayTarget(for: item, provider: provider)
            }
            guard presentedViewController == nil, view.window != nil else { return }
            ProviderPlayer.play(target ?? item, fromBeginning: fromBeginning, sourceID: sourceID, from: self, onDismiss: nil)
        }
    }

    @objc private func playPausePressed() {
        if let item = TileLongPress.focusedCell(in: grid).flatMap(title) { play(item) }
    }

    @objc private func gridHeld(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let indexPath = TileLongPress.focusedCell(in: grid), let item = title(at: indexPath) else { return }
        guard let frame = grid.cellForItem(at: indexPath).map({ $0.convert($0.bounds, to: nil) }) else { return }
        TitleMenu.present(for: item, from: self, sourceFrame: frame, offersDelete: false,
                          play: { [weak self] in self?.play(item, fromBeginning: $1, sourceID: $0) },
                          moreInfo: { [weak self] in self?.showDetail(item) })
    }

    // MARK: Focus

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        titles.isEmpty ? [retryButton, buttons] : [grid]
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        // A menu or a page over the posters: they stay as they were.
        guard let next = context.nextFocusedView, presentedViewController == nil else { return }
        sortGuide.isEnabled = next.isDescendant(of: grid)
        if let indexPath = TileLongPress.focusedCell(in: grid), next.isDescendant(of: grid) {
            lastFocus = indexPath
            setBelowTop(indexPath.item >= Metrics.columns)
        } else {
            setBelowTop(false)
            if context.previouslyFocusedView?.isDescendant(of: grid) == true, next.isDescendant(of: view.window ?? view) {
                grid.setContentOffset(CGPoint(x: 0, y: -gridTop), animated: true)
            }
        }
    }

    /// The chips, the bar and the sort leave the screen to the posters.
    private func setBelowTop(_ below: Bool) {
        guard below != isBelowTop else { return }
        isBelowTop = below
        buttons.isUserInteractionEnabled = !below
        UIView.animate(withDuration: 0.25) {
            [self.buttons, self.titleLabel, self.noticeLabel].forEach { $0.alpha = below ? 0 : 1 }
        }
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
        let y = line == 0 ? -gridTop : line * (Metrics.height + Metrics.rowGap) - 120
        targetContentOffset.pointee.y = min(y, max(-gridTop, grid.contentSize.height - grid.bounds.height))
    }
}
