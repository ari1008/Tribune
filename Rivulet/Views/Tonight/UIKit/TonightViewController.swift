// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import UIKit

/// The evening on one page, as on iPhone and iPad: the viewer's matches, the next episode of their shows, and one movie.
final class TonightViewController: UIViewController {
    private enum Metrics {
        static let top = ShellPillMetrics.contentClearance + 16
        static let headerHeight: CGFloat = 60
        static let growth: CGFloat = 20
        static let rowGap: CGFloat = 36
        static let noteHeight: CGFloat = 66
        static let matchWidth = MediaRowMetrics.gridWidth(columns: 3)
    }

    private nonisolated enum Section: Hashable, Sendable { case matches, shows, movie }

    private nonisolated enum Entry: Hashable, Sendable {
        case match(String)
        /// What stands for the matches while there are none.
        case note, follow
        case episode(MediaItemRef)
        case movie(MediaItemRef)
        case another
    }

    private let matches = TonightMatches()
    private let follows = SportFollowStore.shared
    private let scores = ScoreGuard.shared
    private let heroSources = HomeHeroSources()
    private var grid: UICollectionView!
    private var cells: UICollectionViewDiffableDataSource<Section, Entry>!
    private var episodes: [MediaItem] = []
    private var movies: [MediaItem] = []
    private var movieIndex = 0
    private var moviesTask: Task<Void, Never>?
    private var refresh: Task<Void, Never>?
    private var observers = Set<AnyCancellable>()
    private var lastFocus: IndexPath?

    private var followsNothing: Bool { follows.teams.isEmpty && follows.competitions.isEmpty }
    private var movie: MediaItem? { movies.isEmpty ? nil : movies[movieIndex % movies.count] }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppColors.background
        setUpGrid()
        matches.objectWillChange.merge(with: follows.objectWillChange, scores.objectWillChange)
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.show() }.store(in: &observers)
        LiveTVDataStore.shared.$isLoadingEPG.removeDuplicates().filter { !$0 }
            .sink { [matches] _ in Task { await matches.findChannels() } }.store(in: &observers)
        PlexDataStore.shared.$homeItems.map { _ in }
            .merge(with: ServerDataStore.shared.$homeRows.map { _ in }, ContinueWatchingRow.shared.$version.map { _ in },
                   LibrarySettingsManager.shared.objectWillChange.map { _ in })
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.findTitles() }.store(in: &observers)
        show()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        findTitles()
        refresh?.cancel()
        refresh = Task { [weak self, matches, follows] in
            while !Task.isCancelled {
                await matches.load(follows)
                self?.showMovieTimes()
                // Scores move only while something is on.
                let isLive = matches.events?.contains { $0.state == .live } ?? false
                try? await Task.sleep(for: .seconds(isLive ? 30 : 300))
            }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        refresh?.cancel()
    }

    // MARK: Titles

    /// Home's own rows, as the viewer arranged them, and the Watchlist.
    private func findTitles() {
        let rail = PlexHomeViewController.homeRail(
            plex: PlexDataStore.shared.homeItems, otherServers: ServerDataStore.shared.visibleHomeRows,
            libraryOrder: PlexHomeViewController.sidebarLibraryOrder(), kindOf: { MediaProviderRegistry.shared.kind(of: $0) }).map(\.row)
        let continueWatching = ContinueWatchingRow.shared.cards(
            rail.filter(\.isContinueWatching).map(\.items), identity: { $0.identity ?? [] }, showKey: \.showKey,
            watched: \.userState.lastViewedAt).map(\.item)
        episodes = TonightPlan.episodes(continueWatching)
        show()

        let others = continueWatching + rail.filter { !$0.isContinueWatching }.flatMap(\.items)
        moviesTask?.cancel()
        moviesTask = Task { [weak self, heroSources] in
            let entries = Array(PlexWatchlistService.shared.watchlistItems.prefix(10))
            let watchlist = await heroSources.watchlist(titles: entries.map(TitleMatch.init), key: entries.map(\.id),
                                                        providers: PersonalHomeRows.providers)
            guard let self, !Task.isCancelled else { return }
            let found = TonightPlan.movies(watchlist: watchlist, others: others, evening: TonightPlan.evening(of: Date()))
            guard found != movies else { return }
            // The one on screen stays while it can.
            movieIndex = movie.flatMap { shown in found.firstIndex { $0.ref == shown.ref } } ?? 0
            movies = found
            show()
        }
    }

    // MARK: Grid

    private func setUpGrid() {
        let layout = UICollectionViewCompositionalLayout { [weak self] index, _ in
            self?.cells.sectionIdentifier(for: index).map { self!.layout(of: $0) }
        }
        grid = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        grid.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        grid.backgroundColor = .clear
        grid.delegate = self
        grid.contentInsetAdjustmentBehavior = .never
        grid.contentInset = UIEdgeInsets(top: Metrics.top, left: 0, bottom: 80, right: 0)
        grid.register(SportEventCell.self, forCellWithReuseIdentifier: SportEventCell.reuseID)
        grid.register(ContinueWatchingCell.self, forCellWithReuseIdentifier: ContinueWatchingCell.reuseID)
        grid.register(TonightMovieCell.self, forCellWithReuseIdentifier: TonightMovieCell.reuseID)
        grid.register(TonightButtonCell.self, forCellWithReuseIdentifier: TonightButtonCell.reuseID)
        grid.register(HubHeaderView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                      withReuseIdentifier: HubHeaderView.reuseID)
        grid.addGestureRecognizer(TileLongPress.makeRecognizer(target: self, action: #selector(gridHeld)))
        let play = UITapGestureRecognizer(target: self, action: #selector(playPausePressed))
        play.allowedPressTypes = [NSNumber(value: UIPress.PressType.playPause.rawValue)]
        grid.addGestureRecognizer(play)
        view.addSubview(grid)

        cells = UICollectionViewDiffableDataSource(collectionView: grid) { [weak self] grid, indexPath, entry in
            self?.cell(for: entry, in: grid, at: indexPath)
        }
        cells.supplementaryViewProvider = { [weak self] grid, kind, indexPath in
            let header = grid.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: HubHeaderView.reuseID,
                                                               for: indexPath) as! HubHeaderView
            let title = switch self?.cells.sectionIdentifier(for: indexPath.section) {
            case .matches: String(localized: "Your Matches")
            case .shows: String(localized: "Your Shows")
            case .movie: String(localized: "A Movie")
            case nil: ""
            }
            header.configure(title: title, style: .swiftUIInfiniteRow)
            return header
        }
    }

    private func layout(of section: Section) -> NSCollectionLayoutSection {
        let size: CGSize
        var gap = MediaRowMetrics.tileGap, leading = MediaRowMetrics.rowLeading, growth = Metrics.growth
        switch section {
        case .matches:
            let hasMatches = matches.events?.isEmpty == false && !followsNothing
            size = CGSize(width: hasMatches ? Metrics.matchWidth : MediaRowMetrics.gridWidth(columns: 1),
                          height: hasMatches ? SportEventCell.height : Metrics.noteHeight)
        case .shows:
            let tile = MediaRowMetrics.continueWatching
            (size, gap, leading, growth) = (tile.frame, tile.gap, tile.leading, 0)
        case .movie:
            size = CGSize(width: TonightMovieCell.width, height: TonightMovieCell.height)
        }
        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(size.width), heightDimension: .absolute(size.height)))
        // The movie and its button stand side by side and never scroll: choosing another one keeps the movie in view.
        let button = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(Metrics.matchWidth), heightDimension: .absolute(size.height)))
        let group = section == .movie
            ? NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(size.height)),
                                                 subitems: [item, button])
            : NSCollectionLayoutGroup.horizontal(layoutSize: item.layoutSize, subitems: [item])
        if section == .movie { group.interItemSpacing = .fixed(gap) }
        let layout = NSCollectionLayoutSection(group: group)
        layout.contentInsetsReference = .none
        layout.interGroupSpacing = gap
        layout.contentInsets = .init(top: growth, leading: leading, bottom: Metrics.rowGap, trailing: leading)
        if section != .movie { layout.orthogonalScrollingBehavior = .continuous }
        let header = NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(Metrics.headerHeight)),
            elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)
        header.contentInsets.leading = MediaRowMetrics.rowLeading - leading
        layout.boundarySupplementaryItems = [header]
        return layout
    }

    private func cell(for entry: Entry, in grid: UICollectionView, at indexPath: IndexPath) -> UICollectionViewCell? {
        func dequeue<Cell: UICollectionViewCell>(_ id: String) -> Cell {
            grid.dequeueReusableCell(withReuseIdentifier: id, for: indexPath) as! Cell
        }
        switch entry {
        case .match(let id):
            let cell: SportEventCell = dequeue(SportEventCell.reuseID)
            if let event = matches.events?.first(where: { $0.id == id }) {
                cell.configure(.init(event: event, broadcasts: matches.broadcasts[id] ?? [], scores: scores))
            }
            return cell
        case .note:
            let cell: TonightButtonCell = dequeue(TonightButtonCell.reuseID)
            let isKnown = matches.events != nil
            cell.configure(title: isKnown ? String(localized: "None of your teams plays tonight.") : String(localized: "Loading…"),
                           symbol: nil, isButton: false)
            return cell
        case .follow:
            let cell: TonightButtonCell = dequeue(TonightButtonCell.reuseID)
            cell.configure(title: String(localized: "Follow a team or a competition to see its matches here."), symbol: "star", isButton: true)
            return cell
        case .episode(let ref):
            let cell: ContinueWatchingCell = dequeue(ContinueWatchingCell.reuseID)
            if let item = episodes.first(where: { $0.ref == ref }) { cell.configure(item: item) }
            return cell
        case .movie:
            let cell: TonightMovieCell = dequeue(TonightMovieCell.reuseID)
            if let movie { cell.configure(movie, ending: ending(of: movie)) }
            return cell
        case .another:
            let cell: TonightButtonCell = dequeue(TonightButtonCell.reuseID)
            cell.configure(title: String(localized: "Another One"), symbol: "shuffle", isButton: true)
            return cell
        }
    }

    private func show() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Entry>()
        snapshot.appendSections([.matches])
        let events = matches.events ?? []
        snapshot.appendItems(followsNothing ? [.follow] : events.isEmpty ? [.note] : events.map { .match($0.id) })
        if !episodes.isEmpty {
            snapshot.appendSections([.shows])
            snapshot.appendItems(episodes.map { .episode($0.ref) })
        }
        if let movie {
            snapshot.appendSections([.movie])
            snapshot.appendItems([.movie(movie.ref)] + (movies.count > 1 ? [.another] : []))
        }
        let known = Set(cells.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter(known.contains))
        cells.apply(snapshot, animatingDifferences: false)
        // The first row is a line of text or cards.
        grid.collectionViewLayout.invalidateLayout()
        if known.allSatisfy({ $0 == .note }), snapshot.itemIdentifiers.contains(where: { $0 != .note }) {
            NotificationCenter.default.post(name: .contentBecameFocusable, object: nil)
        }
    }

    // MARK: Movie

    /// When it would be over, and whether that leaves time for the next match.
    private func ending(of movie: MediaItem) -> String? {
        let now = Date()
        guard let end = TonightPlan.end(of: movie, from: now) else { return nil }
        let time = end.formatted(date: .omitted, time: .shortened)
        if let match = TonightPlan.matchAfter(end, now: now, matches: matches.events ?? []) {
            return String(localized: "Started now, it ends at \(time), before \(match.name)")
        }
        return String(localized: "Started now, it ends at \(time)")
    }

    private func showMovieTimes() {
        guard let movie, let indexPath = cells.indexPath(for: .movie(movie.ref)) else { return }
        (grid.cellForItem(at: indexPath) as? TonightMovieCell)?.configure(movie, ending: ending(of: movie))
    }

    /// The button keeps focus: the one beside it changes.
    private func showAnotherMovie() {
        movieIndex += 1
        show()
    }

    // MARK: Actions

    private func item(for entry: Entry) -> MediaItem? {
        switch entry {
        case .episode(let ref): episodes.first { $0.ref == ref }
        case .movie: movie
        default: nil
        }
    }

    private func open(_ entry: Entry) {
        switch entry {
        case .match(let id):
            guard let event = matches.events?.first(where: { $0.id == id }) else { return }
            if let channel = event.liveChannel(among: matches.broadcasts[id] ?? [], at: Date()) {
                LivePlayerPresenter.play(channel, from: self)
            } else {
                present(SportEventViewController(event: event), animated: true)
            }
        case .follow:
            // A match's menu there follows its teams and its competition.
            let sport = SportViewController()
            sport.modalPresentationStyle = .fullScreen
            present(sport, animated: true)
        case .another: showAnotherMovie()
        case .note: break
        case .episode:
            guard let episode = item(for: entry) else { return }
            // As Home's Continue Watching does.
            if SettingsStore.bool("continueWatchingInstantResume", default: true) { play(episode) } else { showDetail(episode) }
        case .movie: item(for: entry).map(showDetail)
        }
    }

    private func showDetail(_ item: MediaItem) {
        guard item.kind == .episode else {
            return present(PreviewCarouselViewController(items: [item], selectedIndex: 0, sourceFrame: .zero, sourceTarget: nil,
                                                         standaloneDetail: true, onDismiss: { _ in }), animated: true)
        }
        present(MediaItemDetailPageViewController(item: item, seriesTitle: nil, onPlay: { [weak self] episode, sourceID in
            self?.presentedViewController.map { ProviderPlayer.play(episode, fromBeginning: false, sourceID: sourceID, from: $0, onDismiss: nil) }
        }), animated: true)
    }

    private func play(_ item: MediaItem, fromBeginning: Bool = false, sourceID: String? = nil) {
        guard presentedViewController == nil, view.window != nil else { return }
        ProviderPlayer.play(item, fromBeginning: fromBeginning, sourceID: sourceID, from: self, onDismiss: nil)
    }

    private var focusedEntry: (entry: Entry, frame: CGRect)? {
        guard let indexPath = TileLongPress.focusedCell(in: grid), let entry = cells.itemIdentifier(for: indexPath),
              let cell = grid.cellForItem(at: indexPath) else { return nil }
        return (entry, cell.convert(cell.bounds, to: nil))
    }

    @objc private func playPausePressed() {
        guard let entry = focusedEntry?.entry else { return }
        if let item = item(for: entry) { play(item) } else { open(entry) }
    }

    @objc private func gridHeld(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let (entry, frame) = focusedEntry else { return }
        if let item = item(for: entry) {
            TitleMenu.present(for: item, from: self, sourceFrame: frame, offersDelete: false,
                              play: { [weak self] in self?.play(item, fromBeginning: $1, sourceID: $0) },
                              moreInfo: { [weak self] in self?.showDetail(item) })
        } else if case .match(let id) = entry, let event = matches.events?.first(where: { $0.id == id }) {
            let broadcasts = matches.broadcasts[id] ?? []
            Task { [weak self] in
                let replays = await EventReplays.find(for: event, broadcasts: broadcasts)
                guard let self, presentedViewController == nil else { return }
                present(SportEventMenu.make(for: event, broadcasts: broadcasts, replays: replays, sourceFrame: frame,
                                            handlers: .init(playing: event, from: self),
                                            openPage: { [weak self] in self?.present(SportEventViewController(event: event), animated: true) }),
                        animated: false)
            }
        }
    }

    // MARK: Focus

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [grid] }

    /// Back leads from any row to the bar, which needs its place on top of the page.
    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        guard presentedViewController == nil, let next = context.nextFocusedView, !next.isDescendant(of: grid),
              context.previouslyFocusedView?.isDescendant(of: grid) == true else { return }
        lastFocus = nil
        grid.setContentOffset(CGPoint(x: 0, y: -Metrics.top), animated: true)
        NotificationCenter.default.post(name: .contentFocusBelowTopChanged, object: false)
    }

    /// The first row focus can land on: the one of matches is only a line of text while there are none.
    private var topSection: Int { cells.itemIdentifier(for: IndexPath(item: 0, section: 0)) == .note ? 1 : 0 }
}

extension TonightViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        cells.itemIdentifier(for: indexPath).map(open)
    }

    func collectionView(_ collectionView: UICollectionView, canFocusItemAt indexPath: IndexPath) -> Bool {
        cells.itemIdentifier(for: indexPath) != .note
    }

    func collectionView(_ collectionView: UICollectionView, didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
                        with coordinator: UIFocusAnimationCoordinator) {
        // A menu over the page takes focus without the page having moved.
        guard let next = context.nextFocusedIndexPath else { return }
        lastFocus = next
        NotificationCenter.default.post(name: .contentFocusBelowTopChanged, object: next.section > topSection)
    }

    func indexPathForPreferredFocusedView(in collectionView: UICollectionView) -> IndexPath? {
        lastFocus.flatMap { collectionView.cellForItem(at: $0) == nil ? nil : $0 }
    }

    /// A row rests with its title in view.
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard scrollView === grid, let section = lastFocus?.section,
              let header = grid.layoutAttributesForSupplementaryElement(ofKind: UICollectionView.elementKindSectionHeader,
                                                                        at: IndexPath(item: 0, section: section)) else { return }
        let bottom = max(-Metrics.top, grid.contentSize.height + grid.contentInset.bottom - grid.bounds.height)
        targetContentOffset.pointee.y = section <= topSection ? -Metrics.top : min(bottom, header.frame.minY - Metrics.top)
    }
}

// MARK: - Cells

/// The one movie: its poster, what it is, and when it would be over.
private final class TonightMovieCell: UICollectionViewCell {
    static let reuseID = "TonightMovieCell"
    static let height: CGFloat = 390
    static let width = MediaRowMetrics.gridWidth(columns: 3, span: 2)

    private let card = UIView()
    private let poster = UIImageView()
    private let titleLabel = UILabel()
    private let factsLabel = UILabel()
    private let endingLabel = UILabel()
    private let overviewLabel = UILabel()
    private var posterTask: Task<Void, Never>?
    private var shown: MediaItemRef?

    override init(frame: CGRect) {
        super.init(frame: frame)
        card.layer.cornerRadius = 20
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        poster.contentMode = .scaleAspectFill
        poster.clipsToBounds = true
        poster.backgroundColor = AppColors.surface
        titleLabel.font = .systemFont(ofSize: 38, weight: .bold)
        titleLabel.numberOfLines = 2
        factsLabel.font = .systemFont(ofSize: 25, weight: .medium)
        endingLabel.font = .systemFont(ofSize: 25, weight: .semibold)
        endingLabel.numberOfLines = 2
        overviewLabel.font = .systemFont(ofSize: 25)
        overviewLabel.numberOfLines = 5
        let texts = UIStackView(arrangedSubviews: [titleLabel, factsLabel, endingLabel, overviewLabel])
        texts.axis = .vertical
        texts.spacing = 10
        texts.setCustomSpacing(18, after: endingLabel)
        contentView.addSubview(card)
        [poster, texts].forEach(card.addSubview)
        [card, poster, texts].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            poster.topAnchor.constraint(equalTo: card.topAnchor),
            poster.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            poster.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            poster.widthAnchor.constraint(equalTo: poster.heightAnchor, multiplier: 2 / 3),
            texts.leadingAnchor.constraint(equalTo: poster.trailingAnchor, constant: 36),
            texts.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -36),
            texts.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            texts.topAnchor.constraint(greaterThanOrEqualTo: card.topAnchor, constant: 20),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        applyColors(isFocused: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ movie: MediaItem, ending: String?) {
        let facts = [movie.year.map(String.init), movie.runtimeText, movie.genres?.prefix(2).joined(separator: ", ")]
            .compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
        titleLabel.text = movie.displayTitle
        factsLabel.text = facts
        factsLabel.isHidden = facts.isEmpty
        endingLabel.text = ending
        endingLabel.isHidden = ending == nil
        overviewLabel.text = movie.overview
        overviewLabel.isHidden = movie.overview?.isEmpty != false
        accessibilityLabel = [movie.displayTitle, facts, ending ?? "", movie.overview ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        guard shown != movie.ref else { return }
        shown = movie.ref
        posterTask?.cancel()
        poster.image = nil
        guard let url = movie.artwork.poster else { return }
        posterTask = Task { [weak self] in
            guard let image = await ImageCacheManager.shared.image(for: url, quality: .thumb), !Task.isCancelled else { return }
            self?.poster.image = image
        }
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = context.nextFocusedView === self
        coordinator.addCoordinatedAnimations { self.applyColors(isFocused: focused) }
    }

    private func applyColors(isFocused: Bool) {
        card.backgroundColor = isFocused ? AppColors.prominent : AppColors.surface
        titleLabel.textColor = isFocused ? AppColors.onProminent : AppColors.text
        endingLabel.textColor = titleLabel.textColor
        factsLabel.textColor = isFocused ? AppColors.onProminent.withAlphaComponent(0.65) : AppColors.secondaryText
        overviewLabel.textColor = factsLabel.textColor
        transform = isFocused && !UIAccessibility.isReduceMotionEnabled ? CGAffineTransform(scaleX: 1.03, y: 1.03) : .identity
    }
}

/// A button as high as its text, at the top of its place; or a line of text.
private final class TonightButtonCell: UICollectionViewCell {
    static let reuseID = "TonightButtonCell"

    private let pill = UIView()
    private let label = UILabel()
    private let icon = UIImageView()
    private var isButton = true
    private var textLeading: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        pill.layer.cornerRadius = 33
        label.font = .systemFont(ofSize: 29, weight: .semibold)
        icon.preferredSymbolConfiguration = .init(pointSize: 26, weight: .semibold)
        let row = UIStackView(arrangedSubviews: [icon, label])
        row.spacing = 14
        row.alignment = .center
        contentView.addSubview(pill)
        pill.addSubview(row)
        [pill, row].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        textLeading = row.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 30)
        NSLayoutConstraint.activate([
            pill.topAnchor.constraint(equalTo: contentView.topAnchor),
            pill.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            pill.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor),
            pill.heightAnchor.constraint(equalToConstant: 66),
            textLeading,
            row.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -30),
            row.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
        ])
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String, symbol: String?, isButton: Bool) {
        self.isButton = isButton
        label.text = title
        icon.image = symbol.flatMap { UIImage(systemName: $0) }
        icon.isHidden = symbol == nil
        textLeading.constant = isButton ? 30 : 0
        accessibilityLabel = title
        accessibilityTraits = isButton ? .button : .staticText
        applyColors(isFocused: isFocused)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = context.nextFocusedView === self
        coordinator.addCoordinatedAnimations { self.applyColors(isFocused: focused) }
    }

    private func applyColors(isFocused: Bool) {
        pill.backgroundColor = !isButton ? .clear : isFocused ? AppColors.prominent : AppColors.surface
        label.textColor = !isButton ? AppColors.secondaryText : isFocused ? AppColors.onProminent : AppColors.text
        icon.tintColor = label.textColor
        pill.transform = isFocused && !UIAccessibility.isReduceMotionEnabled ? CGAffineTransform(scaleX: 1.06, y: 1.06) : .identity
    }
}
