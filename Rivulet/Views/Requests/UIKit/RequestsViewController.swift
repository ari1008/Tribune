// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// The Requests page: search Seerr, your requests and how far each has come, then Seerr's own lists.
/// Select on a title opens its menu, where it is requested or taken back.
final class RequestsViewController: SideListPageViewController {

    /// What a row of the list holds.
    private enum Page: Hashable {
        case search, requested, account
        case shelf(SeerrClient.Shelf)
        case place(RequestLinks.Place)

        var id: String {
            switch self {
            case .search: "search"
            case .requested: "requested"
            case .account: "account"
            case .shelf(let shelf): shelf.rawValue
            case .place(let place): "place|\(place.id)"
            }
        }
    }

    private struct Tile {
        let title: SeerrTitle
        var request: SeerrRequest?
        /// By the servers' word too, for what the person asked for.
        let status: SeerrAvailability
        /// A title asked for twice, one season at a time, shows once for each.
        var id: String { request.map { "request|\($0.id)" } ?? "\(title.id.type.rawValue)|\(title.id.tmdbID)" }

        var content: PosterGridCell.Content {
            let mark = status.symbol.map { PosterGridCell.Content.Mark(symbol: $0, color: status.tint) }
            return .init(title: title.title, caption: status.label ?? title.year, poster: title.posterURL, mark: mark)
        }
    }

    private let session = SeerrSession.shared
    private var feed = SeerrFeed()
    private var account: SeerrSession.Account?
    private var pages: [String: Page] = [:]
    private var tiles: [String: Tile] = [:]
    /// Titles read again since their list came, with where they stand now.
    private var updated: [SeerrTitle.ID: SeerrTitle] = [:]
    private var cells: UICollectionViewDiffableDataSource<Int, String>!
    private var query = ""
    private var results: [SeerrTitle] = []
    private var isSearching = false
    private var searchFailure: String?
    private var work: Task<Void, Never>?
    /// Keeps the requests up to date while the page shows.
    private var following: Task<Void, Never>?

    init() { super.init(gridLayout: Self.gridLayout(columns: 5, height: PosterGridCell.height)) }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        grid.register(PosterGridCell.self, forCellWithReuseIdentifier: PosterGridCell.reuseID)
        cells = UICollectionViewDiffableDataSource(collectionView: grid) { [weak self] grid, indexPath, id in
            let cell = grid.dequeueReusableCell(withReuseIdentifier: PosterGridCell.reuseID, for: indexPath) as! PosterGridCell
            if let tile = self?.tiles[id] { cell.configure(tile.content) }
            return cell
        }
        setPages()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refresh()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        following?.cancel()
    }

    private func refresh() {
        if account != session.account {
            // Another server or user: nothing on screen is theirs.
            account = session.account
            (feed, updated, results, query) = (SeerrFeed(), [:], [], "")
            setPages()
            showTiles()
        }
        following?.cancel()
        guard session.isSignedIn else { return }
        following = Task { [weak self, feed, session] in
            await feed.follow(session, on: { SignedInServers.providers }, updated: {
                guard let self, feed === self.feed, !Task.isCancelled else { return }
                self.setPages()
                self.showTiles()
            })
        }
    }

    // MARK: List

    override var initialItemId: String? { session.isSignedIn ? Page.shelf(.trending).id : Page.account.id }

    private func setPages() {
        pages = [:]
        guard session.isSignedIn else {
            return setSections(placesSection + [
                SideListSection(id: "account", items: [item(.account, String(localized: "Sign In"), "person.crop.circle")]),
            ])
        }
        let count = feed.requested.isEmpty ? nil : feed.requested.count.formatted()
        setSections([
            SideListSection(id: "mine", items: [
                item(.search, String(localized: "Search"), "magnifyingglass", detail: query.isEmpty ? nil : query),
                item(.requested, String(localized: "Your Requests"), "tray.full", detail: count),
            ]),
            SideListSection(id: "shelves", title: String(localized: "Discover"),
                            items: (session.client?.shelves ?? []).map { item(.shelf($0), $0.title, $0.icon) }),
        ] + placesSection + (ViewerStore.shared.isManager ? [] : [
            // The others have no Servers page to find their account in.
            SideListSection(id: "account", items: [item(.account, session.account?.userName ?? "", "person.crop.circle")]),
        ]))
    }

    /// The servers whose owners take requests elsewhere.
    private var placesSection: [SideListSection] {
        let places = RequestLinks.shared.places
        return places.isEmpty ? [] : [SideListSection(id: "places", title: String(localized: "Ask Elsewhere"), items: places.map {
            item(.place($0), $0.serverName, $0.isDiscord ? "bubble.left.and.text.bubble.right" : "qrcode")
        })]
    }

    private func item(_ page: Page, _ title: String, _ symbol: String, detail: String? = nil) -> SideListItem {
        pages[page.id] = page
        return SideListItem(id: page.id, title: title, mark: .symbol(symbol), detail: detail)
    }

    override func showItem(_ id: String) { showTiles() }

    override func rowSelected(_ id: String) -> Bool {
        if id == Page.account.id {
            showAccount()
            return true
        }
        if case .place(let place)? = pages[id] {
            present(RequestPlaceViewController(place: place, request: nil), animated: true)
            return true
        }
        guard id == Page.search.id else { return false }
        present(TextEntryViewController(title: String(localized: "Search"), fieldName: String(localized: "Movies and TV Shows to Request"),
                                        initialText: query, allowsEmpty: false,
                                        onCommit: { [weak self] in self?.search($0) }), animated: true)
        return true
    }

    /// The Seerr page of Settings, over this one.
    private func showAccount() {
        SettingsContent.prepareSeerr()
        let flow = SettingsContainerViewController(rootPage: .seerr)
        flow.onExit = { [weak self, weak flow] in flow?.dismiss(animated: true) { self?.refresh() } }
        flow.modalPresentationStyle = .overFullScreen
        present(flow, animated: true)
    }

    // MARK: Grid

    private func showTiles() {
        let shown: [Tile] = switch selectedId.flatMap({ pages[$0] }) {
        case .search: results.map(tile)
        case .requested: feed.requested.map { Tile(title: updated[$0.title.id] ?? $0.title, request: $0.request, status: feed.status(of: $0)) }
        case .shelf(let shelf): (feed.rows.first { $0.shelf == shelf }?.titles ?? []).map(tile)
        case .account, .place, nil: []
        }
        tiles = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(shown.map(\.id).filter { seen.insert($0).inserted })
        let known = Set(cells.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter(known.contains))
        cells.apply(snapshot, animatingDifferences: false)
        showState()
    }

    private func tile(_ title: SeerrTitle) -> Tile {
        let title = updated[title.id] ?? title
        return Tile(title: title, status: feed.status(of: title))
    }

    private func showState() {
        guard tiles.isEmpty, let page = selectedId.flatMap({ pages[$0] }) else { return setMessage(nil) }
        if case .account = page {
            return setMessage(session.isSignedIn ? String(localized: "Your account for requests.")
                : String(localized: "Sign in with your own account, so your requests are in your name."))
        }
        if case .place(let place) = page { return setMessage(place.title) }
        if case .search = page {
            if isSearching { return setMessage(nil, isLoading: true) }
            return setMessage(searchFailure ?? (query.isEmpty
                ? String(localized: "Select Search to find a movie or TV show to request.")
                : String(localized: "No results for “\(query)”.")))
        }
        if !feed.hasLoaded { return setMessage(nil, isLoading: true) }
        setMessage(feed.failure?.localizedDescription ?? (page == .requested
            ? String(localized: "You haven't requested anything yet.")
            : String(localized: "There is nothing in this list right now.")))
    }

    // MARK: Search

    private func search(_ text: String) {
        query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        results = []
        searchFailure = nil
        isSearching = !query.isEmpty
        setPages()
        showTiles()
        work?.cancel()
        guard isSearching, let client = session.client else { return }
        work = Task { [weak self, query] in
            do {
                let found = try await client.search(query)
                guard !Task.isCancelled else { return }
                self?.results = found
            } catch {
                if Task.isCancelled { return }
                self?.searchFailure = error.localizedDescription
            }
            self?.isSearching = false
            self?.showTiles()
            if self?.results.isEmpty == false, self?.selectedId == Page.search.id { self?.focusGrid() }
        }
    }

    // MARK: Actions

    override func gridItemSelected(at indexPath: IndexPath) {
        guard let tile = cells.itemIdentifier(for: indexPath).flatMap({ tiles[$0] }), let client = session.client else { return }
        let frame = frameInWindow(of: indexPath)
        work?.cancel()
        work = Task { [weak self] in
            do {
                async let owned = tile.title.look(on: SignedInServers.providers, within: .seconds(5))
                let title = try await client.title(tile.title.id)
                let look = await owned
                guard !Task.isCancelled, let self, presentedViewController == nil, view.window != nil else { return }
                updated[title.id] = title
                let status = look.status(of: title, for: tile.request)
                let taken = tile.request.flatMap { $0.canCancel ? $0 : nil }
                present(RequestTitleMenu.make(for: title, status: status, look: look, places: places(for: title, look),
                                              sourceFrame: frame,
                                              watch: { [weak self] in self?.watch(look.copies.first) },
                                              request: { [weak self] in self?.request(title.id, seasons: $0) },
                                              cancel: taken.map { request in { [weak self] in self?.cancel(request) } },
                                              lookAgain: { [weak self] in self?.gridItemSelected(at: indexPath) }), animated: false)
            } catch {
                if !Task.isCancelled { self?.showFailure(String(localized: "Couldn't Load This Title"), error) }
            }
        }
    }

    /// Where to ask for the title beside the request server.
    private func places(for title: SeerrTitle, _ look: SeerrTitle.Look) -> [TileMenuAction] {
        RequestTitleMenu.rows(for: look.places, title: title) { [weak self] in self?.present($0, animated: true) }
    }

    /// Opens your server's copy. The request server can have it on one that isn't signed in here.
    private func watch(_ copy: MediaItem?) {
        guard presentedViewController == nil, view.window != nil else { return }
        if let copy { return showDetail(copy) }
        showMessage(String(localized: "Not on Your Servers Yet"),
                    String(localized: "This title has arrived, but none of the servers you're signed in to has it yet. Try again in a few minutes."))
    }

    private func request(_ id: SeerrTitle.ID, seasons: [Int]) {
        change(id, failure: String(localized: "Couldn't Request")) { [session] in try await session.request(id, seasons: seasons) }
    }

    private func cancel(_ request: SeerrRequest) {
        change(request.titleID, failure: String(localized: "Couldn't Cancel Request")) { [session] in try await session.cancel(request) }
    }

    /// Makes the change, then reads again what it moved: the title and your requests.
    private func change(_ id: SeerrTitle.ID, failure: String, _ action: @escaping () async throws -> Void) {
        Task {
            do { try await action() } catch { return showFailure(failure, error) }
            async let title = try? session.client?.title(id)
            await feed.reloadRequests(session)
            if let title = await title { updated[id] = title }
            setPages()
            showTiles()
        }
    }

    private func showFailure(_ title: String, _ error: Error) { showMessage(title, error.localizedDescription) }

    private func showMessage(_ title: String, _ message: String) {
        guard view.window != nil, presentedViewController == nil else { return }
        present(ConfirmationPopupViewController(title: title, message: message, confirmTitle: String(localized: "OK"),
                                                cancelTitle: nil, onConfirm: {}), animated: true)
    }
}

private extension SeerrClient.Shelf {
    var icon: String {
        switch self {
        case .trending: "flame"
        case .popularMovies, .upcomingMovies: "film"
        case .popularShows, .upcomingShows: "tv"
        }
    }
}

private extension SeerrAvailability {
    var tint: UIColor {
        switch self {
        case .notRequested, .approved, .downloading: .systemIndigo
        case .waitingForApproval: .systemOrange
        case .partiallyAvailable, .available: .systemGreen
        case .declined, .failed, .blocked: .systemRed
        }
    }
}
