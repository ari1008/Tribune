// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import UIKit

/// Everything the viewer has, one chip for each part, as on iPhone and iPad. Each part is a page of its own under the chips.
final class MySpaceViewController: UIViewController {
    private enum Metrics {
        static let chipsTop = ShellPillMetrics.contentClearance + 4
        /// How much lower than on its own a part lies: pages leave `contentClearance` free on top.
        static var shift: CGFloat { ChipBarView<MySpaceSection>.height + 20 }
    }

    private static let sectionKey = "mySpaceSection"

    /// Opens a page that is not a part of this one.
    var onOpen: ((SidebarTab) -> Void)?

    private let chips = ChipBarView<MySpaceSection>()
    private var rows: [ShellSidebarSection] = []
    private var sections: [MySpaceSection] = []
    private var shown: MySpaceSection?
    private var pages: [MySpaceSection: UIViewController] = [:]
    /// Read once by `preferredFocusEnvironments`.
    private var aimsAtChips = true
    private var observers = Set<AnyCancellable>()

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppColors.background
        chips.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(chips)
        NSLayoutConstraint.activate([
            chips.topAnchor.constraint(equalTo: view.topAnchor, constant: Metrics.chipsTop),
            chips.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: MediaRowMetrics.rowLeading),
            chips.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -MediaRowMetrics.rowTrailing),
        ])
        chips.onSelect = { [weak self] section in
            UserDefaults.standard.set(section.rawValue, forKey: Self.sectionKey)
            self?.update()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(contentMovedBelowTop(_:)),
                                               name: .contentFocusBelowTopChanged, object: nil)
        // Which libraries are shown as one: chosen by hand, or a server that stopped or came back.
        LibraryGroupStore.shared.$choices.map { _ in }.merge(with: ServerDataStore.shared.$isLoading.map { _ in },
                                                                     IPTVLibraries.shared.$libraries.map { _ in })
            .dropFirst().debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.update() }.store(in: &observers)
        update()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Before the page shown, which registers once it has appeared: handlers are asked newest first.
        MenuPressInterceptor.register(self)
        setChipsHidden(false)
        update()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        MenuPressInterceptor.resign(self)
    }

    // MARK: Parts

    /// The sidebar's rows: what the viewer's servers, sources and settings offer.
    func show(_ rows: [ShellSidebarSection]) {
        self.rows = rows
        if isViewLoaded { update() }
    }

    private func update() {
        let tabs = Set(rows.flatMap(\.items).map(\.tab))
        sections = MySpaceSection.sections(MySpaceSection.Offer(
            kinds: Set((DeviceCatalog.shared.collectionLibraries + IPTVLibraries.shared.libraries).map(\.kind)), hasWatchlist: tabs.contains(.watchlist),
            hasFavorites: tabs.contains(.favorites), hasLiveTV: !LiveTVDataStore.shared.sources.isEmpty,
            hasCollections: tabs.contains(.page(.collections)), hasRequests: tabs.contains(.page(.requests)))
        ).filter { $0 != .downloads }
        // A part gone (signed out, still loading) leaves the first in its place, and comes back with it.
        let picked = UserDefaults.standard.string(forKey: Self.sectionKey).flatMap(MySpaceSection.init)
        let section = picked.flatMap { sections.contains($0) ? $0 : nil } ?? sections.first ?? .libraries
        chips.show(sections, titles: sections.map(\.title), selected: section)
        open(section)
        (pages[.libraries] as? LibraryListViewController)?.show(rows)
    }

    private func open(_ section: MySpaceSection) {
        guard section != shown else { return }
        if let old = shown.flatMap({ pages[$0] }) {
            old.willMove(toParent: nil)
            old.view.removeFromSuperview()
            old.removeFromParent()
        }
        shown = section
        let page = pages[section] ?? makePage(section)
        pages[section] = page
        addChild(page)
        page.view.frame = CGRect(x: 0, y: Metrics.shift, width: view.bounds.width, height: view.bounds.height - Metrics.shift)
        page.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(page.view, belowSubview: chips)
        page.didMove(toParent: self)
    }

    private func makePage(_ section: MySpaceSection) -> UIViewController {
        switch section {
        case .films, .series:
            let page = AllTitlesViewController(.all(section == .films ? .movies : .shows))
            page.onOpen = { [weak self] in self?.onOpen?($0) }
            return page
        case .myList: return PlexHomeViewController(mode: .watchlist)
        case .favorites: return PlexHomeViewController(mode: .favorites)
        case .recordings: return LiveRecordingsViewController(isPagePart: true)
        case .collections: return CollectionsViewController()
        case .requests: return RequestsViewController()
        case .libraries, .downloads:
            let list = LibraryListViewController()
            list.onOpen = { [weak self] in self?.onOpen?($0) }
            list.show(rows)
            return list
        }
    }

    // MARK: Focus

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        guard let page = shown.flatMap({ pages[$0] }) else { return [chips] }
        return aimsAtChips ? [chips, page] : [page, chips]
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        // Coming back from a title or a menu lands where focus was.
        guard let next = context.nextFocusedView, next.isDescendant(of: view) else { return }
        aimsAtChips = next.isDescendant(of: chips)
    }

    /// The part shown scrolled: its titles pass where the chips are.
    @objc private func contentMovedBelowTop(_ note: Notification) {
        guard view.window != nil else { return }
        setChipsHidden(note.object as? Bool ?? false)
    }

    private func setChipsHidden(_ hidden: Bool) {
        chips.isUserInteractionEnabled = !hidden
        UIView.animate(withDuration: 0.25) { self.chips.alpha = hidden ? 0 : 1 }
    }
}

extension MySpaceViewController: MenuBackHandling, SidebarTabReselecting {
    /// From the part to the chips; from the chips it declines, and the shell goes to the bar.
    func handleMenuBack() -> Bool {
        guard isViewLoaded, let page = shown.flatMap({ pages[$0] })?.viewIfLoaded,
              (UIFocusSystem.focusSystem(for: view)?.focusedItem as? UIView)?.isDescendant(of: page) == true else { return false }
        focusChips()
        return true
    }

    func reselectSidebarTab() { focusChips() }

    private func focusChips() {
        NotificationCenter.default.post(name: .contentFocusBelowTopChanged, object: false)
        aimsAtChips = true
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }
}
