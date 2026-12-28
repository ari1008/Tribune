// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//
//  RootShellViewController.swift
//  Rivulet
//
//  The navigation shell: one content child per tab, the bar on top of the main
//  pages and the Menu policy. The sidebar and its left-edge focus catcher stand in
//  where there is no bar. SwiftUI owns the selection: the shell reports intent
//  through onTabChange and gets the result via applySelection.
//

import UIKit

/// Invisible focus target at the left edge; focus landing here means the
/// user pushed left out of content, which opens the sidebar.
private final class EdgeCatcherView: UIView {
    override var canBecomeFocused: Bool { true }
}

final class RootShellViewController: UIViewController {

    /// Builds a content controller for a tab. Set before the view loads.
    var makeContent: ((SidebarTab) -> UIViewController)?
    /// Reports tab intent upward to the SwiftUI selection binding.
    var onTabChange: ((SidebarTab) -> Void)?

    /// Nested detail / Settings sub-page: sidebar cannot open, pill hides,
    /// and Menu is left alone for the surface's own back handling.
    var interactionBlocked = false {
        didSet { updateChromeVisibility() }
    }
    /// The page has something of its own where the pill and the top bar go.
    var pillSuppressed = false {
        didSet { updateChromeVisibility() }
    }

    /// A counter: each bump closes the sidebar (a profile switch lands on Home
    /// with the sidebar closed, as the TV app's relaunch does).
    var collapseRequest = 0 {
        didSet {
            guard collapseRequest != oldValue, isViewLoaded else { return }
            evictCachedContent()
            // The switch emptied the mounted page: once it reloads, focus has to
            // be driven into it again, as on a fresh mount.
            contentHasHadFocus = false
            collapseSidebar()
            updateChromeVisibility()
        }
    }

    /// Drops every cached page but Home: they hold the previous profile's items.
    private func evictCachedContent() {
        for (tab, vc) in contentVCs where tab != .home {
            vc.willMove(toParent: nil)
            vc.view.removeFromSuperview()
            vc.removeFromParent()
            contentVCs[tab] = nil
        }
    }

    /// The profile panel is up: the sidebar folds to its pill, which reads "Switch Profile".
    var profilePanelOpen = false {
        didSet {
            guard profilePanelOpen != oldValue, isViewLoaded else { return }
            sidebar.setPillShowsProfile(profilePanelOpen)
            if profilePanelOpen { collapseSidebar() }
            updateChromeVisibility()
        }
    }
    /// A counter: each bump goes back to the account (the panel closed with no
    /// switch, back to where Select was pressed).
    var profileRowRequest = 0 {
        didSet {
            guard profileRowRequest != oldValue, isViewLoaded else { return }
            if hasBar { focusTopBar(onAccount: true) } else { expandSidebar(aimAt: .account) }
        }
    }

    private(set) var currentTab: SidebarTab = .home
    private var contentVCs: [SidebarTab: UIViewController] = [:]
    private let sidebar = ShellSidebarViewController()
    private let edgeCatcher = EdgeCatcherView()
    private let topBar = ShellTopBarView()
    private var topBarItems: [ShellTopBarItem] = []
    private var sections: [ShellSidebarSection] = []
    /// The bar leads everywhere, so the sidebar and its pill stay out.
    private var hasBar: Bool { !topBarItems.isEmpty }
    /// The last page with the bar: what Back opens from one without it.
    private var lastMainTab: SidebarTab = .home
    /// Read once by `preferredFocusEnvironments`.
    private var aimsAtTopBar = false
    /// Back on the bar opened Home: focus stays on the bar, so one more leaves the app.
    private var staysInTopBar = false
    private let topEdgeGuide = UIFocusGuide()
    private var belowTop = false
    /// The edge catcher stays out of the focus system until the mounted content
    /// has held focus, or a focus search on not-yet-focusable content parks on
    /// it for good. Reset on every mount, not once per launch (#280).
    private var contentHasHadFocus = false
    private var pendingSections: [ShellSidebarSection]?
    /// Bounded retry that pushes focus into freshly mounted content — see
    /// `driveFocusIntoContent()`.
    private var contentFocusRetries = 0
    /// The retry budget ran out with nothing focusable on the page. The catcher
    /// is re-armed as an escape hatch so Left and Menu still have a target.
    private var contentFocusGaveUp = false
    /// Remote gesture that closed the sidebar, so its tail cannot move focus sideways.
    private var sidebarExitGesture: Int?
    /// Remote gesture that last moved focus within content, so an Up run stops short of the sidebar.
    private var contentMoveGesture: Int?

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        mountContent(for: currentTab)

        sidebar.embedded = true
        addChild(sidebar)
        sidebar.view.frame = view.bounds
        sidebar.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(sidebar.view)
        sidebar.didMove(toParent: self)
        sidebar.setExpanded(false, animated: false)
        sidebar.view.isUserInteractionEnabled = false
        setUpTopBar()
        if let pendingSections { updateSections(pendingSections) }

        // Above the content and the sidebar; a presented player covers it.
        let loadingPill = LoadingPillView()
        loadingPill.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loadingPill)
        NSLayoutConstraint.activate([
            loadingPill.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 12),
            loadingPill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        ])

        let readyNotice = ReadyNoticeView()
        readyNotice.isInView = { [weak self] in
            guard let self else { return false }
            return view.window != nil && presentedViewController == nil && !profilePanelOpen
        }
        readyNotice.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(readyNotice)
        NSLayoutConstraint.activate([
            readyNotice.topAnchor.constraint(equalTo: loadingPill.topAnchor),
            readyNotice.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        ])

        sidebar.onTabSelected = { [weak self] tab in self?.open(tab) }
        sidebar.onCollapseRequested = { [weak self] in
            guard let self else { return }
            self.sidebarExitGesture = MenuPressInterceptor.remoteGestures.count
            self.collapseSidebar()
        }

        // Full-height strip at the leading edge: a Left press from any content
        // (hero Play, a shelf's first tile) lands here and opens the sidebar.
        edgeCatcher.frame = CGRect(x: 0, y: 0, width: 2, height: view.bounds.height)
        edgeCatcher.autoresizingMask = [.flexibleHeight]
        edgeCatcher.isHidden = true
        view.addSubview(edgeCatcher)

        // Up from the top of a page lands on the bar, or on the edge catcher where there is none.
        view.addLayoutGuide(topEdgeGuide)
        NSLayoutConstraint.activate([
            topEdgeGuide.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topEdgeGuide.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topEdgeGuide.topAnchor.constraint(equalTo: view.topAnchor),
            topEdgeGuide.heightAnchor.constraint(equalToConstant: 2)
        ])
        updateChromeVisibility()

        MenuPressInterceptor.register(self)
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleBelowTopChanged(_:)),
            name: .contentFocusBelowTopChanged, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleContentBecameFocusable),
            name: .contentBecameFocusable, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleTabContentReplaced(_:)),
            name: .tabContentReplaced, object: nil)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let window = view.window { MenuPressInterceptor.install(in: window) }
    }

    private func setUpTopBar() {
        topBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topBar)
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: view.topAnchor, constant: ShellTopBarView.Metrics.top),
            topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: MediaRowMetrics.rowLeading),
            topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -MediaRowMetrics.rowTrailing),
        ])
        topBar.onSelect = { [weak self] item in
            guard let self else { return }
            // Of several Live TV sources, the one on screen stays.
            let isHere = ShellTopBarItem.Kind(self.currentTab) == .liveTV && item.kind == .liveTV
            self.open(isHere && self.currentTab != .page(.channels) ? self.currentTab : item.tab)
        }
        topBar.onAccount = { [weak self] in self?.showAccountMenu() }
    }

    /// What is about the viewer rather than what they watch.
    private func showAccountMenu() {
        let rows = sections.flatMap(\.items)
        let actions = rows.compactMap { row -> TileMenuAction? in
            let open = { [weak self] in self?.open(row.tab) ?? () }
            return switch row.tab {
            case .account: row.canSwitchProfile ? TileMenuAction(title: "Switch Profile", systemImage: "person.2", handler: open) : nil
            case .nowPlaying: TileMenuAction(verbatim: row.title, systemImage: "music.note", handler: open)
            case .watchTogether: TileMenuAction(title: "Watch Together", systemImage: "shareplay", handler: open)
            case .settings: TileMenuAction(title: "Settings", systemImage: "gearshape", handler: open)
            default: nil
            }
        }
        let name = rows.first { $0.tab == .account }?.title
        present(TileMenuPopupViewController(sections: [actions], sourceFrame: topBar.account.convert(topBar.account.bounds, to: nil),
                                            header: name.map { TileMenuHeader(title: $0) }), animated: false)
    }

    // MARK: Selection (SwiftUI is the authority)

    /// The viewer picked `tab` in the sidebar or in the top bar.
    private func open(_ tab: SidebarTab) {
        // The profile row opens the switcher; it has no content to mount.
        if tab == .account || tab == .watchTogether { onTabChange?(tab); return }
        // Now Playing presents over everything; the tab stays where it is.
        if tab == .nowPlaying {
            collapseSidebar()
            MusicQueue.shared.showNowPlaying = true
            return
        }
        let reselectedPage = tab == currentTab
            ? contentVCs[tab].flatMap { SidebarReselection.target(in: $0.view) } : nil
        if reselectedPage != nil {
            belowTop = false
            updateChromeVisibility()
        }
        // Mount before collapsing: `collapseSidebar` resolves focus at once
        // and the SwiftUI round trip is async, so focus would land in the
        // outgoing tab first. The round trip's `applySelection` then no-ops.
        applySelection(tab)
        onTabChange?(tab)
        if sidebar.isExpanded {
            collapseSidebar()
        } else if staysInTopBar {
            focusTopBar()
        } else {
            // From the top bar: a page can only aim focus once it holds it.
            setNeedsFocusUpdate()
            updateFocusIfNeeded()
        }
        reselectedPage?.reselectSidebarTab()
    }

    /// Called from the representable whenever the binding changes (or any
    /// SwiftUI update runs); idempotent.
    func applySelection(_ tab: SidebarTab) {
        guard isViewLoaded else { currentTab = tab; return }
        sidebar.setSelectedTabExternal(tab)
        guard tab != currentTab else { return }
        if ShellTopBarModel.shows(on: currentTab, items: topBarItems) { lastMainTab = currentTab }
        currentTab = tab
        // `mountContent` owns the focus hand-off into the new tab (it is the
        // only place that knows the content is fresh and not yet focusable).
        mountContent(for: tab)
    }

    /// Live sidebar content, pushed from SwiftUI on every relevant change.
    func updateSections(_ sections: [ShellSidebarSection]) {
        guard isViewLoaded else { pendingSections = sections; return }
        guard sections != self.sections else { return }
        self.sections = sections
        sidebar.setSections(sections)
        if let account = sections.lazy.flatMap(\.items).first(where: { $0.tab == .account }) {
            topBar.account.show(name: account.title, picture: account.avatarURL)
        }
        (contentVCs[.mySpace] as? MySpaceViewController)?.show(sections)
        let items = ShellTopBarModel.items(from: sections)
        guard items != topBarItems else { return }
        topBarItems = items
        updateChromeVisibility()
    }

    /// Gives every cached hosting controller a fresh root so content tracks TVSidebarView's
    /// state. Never builds a throwaway controller: this runs on every SwiftUI update (RIVULET-3L).
    func refreshContentRoots(_ refresh: (SidebarTab, RootShellHostingController) -> Void) {
        for (tab, vc) in contentVCs {
            guard let host = vc as? RootShellHostingController else { continue }
            refresh(tab, host)
        }
    }

    private func mountContent(for tab: SidebarTab) {
        guard let makeContent else { return }
        for (_, vc) in contentVCs where vc.view.superview != nil {
            vc.beginAppearanceTransition(false, animated: false)
            vc.view.removeFromSuperview()
            vc.endAppearanceTransition()
        }
        let next: UIViewController
        if let cached = contentVCs[tab] {
            next = cached
        } else {
            next = makeContent(tab)
            contentVCs[tab] = next
            if let mySpace = next as? MySpaceViewController {
                mySpace.onOpen = { [weak self] in self?.open($0) }
                mySpace.show(sections)
            }
            addChild(next)
            next.didMove(toParent: self)
        }
        next.beginAppearanceTransition(true, animated: false)
        next.view.frame = view.bounds
        next.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(next.view, at: 0)
        next.endAppearanceTransition()

        contentHasHadFocus = false
        contentFocusGaveUp = false
        // `belowTop` belongs to the page that posted it; pages that care re-post
        // on their first focus change, others would inherit a hidden pill.
        belowTop = false
        updateChromeVisibility()
        driveFocusIntoContent()
    }

    /// Resolves focus into the mounted content, retrying on the runloop because
    /// hosted SwiftUI is not focusable in the turn it mounts. Stops when content
    /// takes focus or the budget runs out.
    private func driveFocusIntoContent() {
        contentFocusRetries = 20        // ~1s at 50ms
        retryFocusIntoContent()
    }

    private func retryFocusIntoContent() {
        guard !contentHasHadFocus, !sidebar.isExpanded, !staysInTopBar else { return }
        guard contentFocusRetries > 0 else {
            contentFocusGaveUp = true
            updateChromeVisibility()
            setNeedsFocusUpdate()
            updateFocusIfNeeded()
            return
        }
        contentFocusRetries -= 1
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        guard !contentHasHadFocus else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.retryFocusIntoContent()
        }
    }

    // MARK: Top bar and sidebar

    private func focusTopBar(onAccount: Bool = false) {
        aimsAtTopBar = true
        if onAccount { topBar.aimAtAccount(true) }
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        aimsAtTopBar = false
        if onAccount { topBar.aimAtAccount(false) }
    }

    private func expandSidebar(aimAt tab: SidebarTab? = nil) {
        guard !hasBar, !sidebar.isExpanded, !interactionBlocked else { return }
        sidebarExitGesture = nil
        // A tab change may follow: have Home's Continue Watching current before it shows.
        Task { await PlexDataStore.shared.refreshContinueWatchingIfStale() }
        sidebar.setExpanded(true, animated: true, aimAt: tab)
        updateChromeVisibility()
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }

    private func collapseSidebar() {
        guard sidebar.isExpanded else { return }
        sidebar.setExpanded(false, animated: true)
        updateChromeVisibility()
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        // The mount's retry bailed while the sidebar was open; run it now so a
        // still-loading page arms the edge catcher.
        if !contentHasHadFocus { driveFocusIntoContent() }
    }

    private func updateChromeVisibility() {
        guard isViewLoaded else { return }
        if interactionBlocked, sidebar.isExpanded { collapseSidebar() }
        if hasBar, sidebar.isExpanded { sidebar.setExpanded(false, animated: false) }
        let showsBar = ShellTopBarModel.shows(on: currentTab, items: topBarItems)
        let hidesChrome = belowTop || pillSuppressed || interactionBlocked
        // The profile panel hangs under the pill, so the pill shows on every page.
        sidebar.setPillHidden(hasBar || (!profilePanelOpen && hidesChrome))
        topBar.show(topBarItems, selected: ShellTopBarItem.Kind(currentTab))
        setTopBarHidden(!showsBar || hidesChrome)
        // The collapsed sidebar is a full-screen overlay above all content, and
        // `UIFocusDebugger` names it as the occluder of every item beneath it.
        sidebar.view.isUserInteractionEnabled = sidebar.isExpanded
        let isArmed = !interactionBlocked && (contentHasHadFocus || contentFocusGaveUp)
        edgeCatcher.isHidden = hasBar || !isArmed
        topEdgeGuide.isEnabled = isArmed && !sidebar.isExpanded && !hidesChrome && !profilePanelOpen && (showsBar || !hasBar)
        topEdgeGuide.preferredFocusEnvironments = [showsBar ? topBar : edgeCatcher]
    }

    private func setTopBarHidden(_ hidden: Bool) {
        // Out of the focus system at once, while it fades.
        topBar.isUserInteractionEnabled = !hidden
        let alpha: CGFloat = hidden ? 0 : 1
        guard topBar.alpha != alpha else { return }
        UIView.animate(withDuration: 0.25) { self.topBar.alpha = alpha }
    }

    @objc private func handleBelowTopChanged(_ note: Notification) {
        belowTop = note.object as? Bool ?? false
        updateChromeVisibility()
    }

    /// The mounted page finished loading and now has something focusable.
    /// Re-arms the focus drive, whose ~1s budget does not cover a network load.
    @objc private func handleContentBecameFocusable() {
        guard !contentHasHadFocus, !staysInTopBar else { return }
        contentFocusGaveUp = false
        updateChromeVisibility()
        driveFocusIntoContent()
    }

    /// The mounted tab swapped its page: hand focus in as `mountContent` does.
    @objc private func handleTabContentReplaced(_ note: Notification) {
        guard let content = contentVCs[currentTab], note.object as AnyObject? === content else { return }
        contentHasHadFocus = false
        contentFocusGaveUp = false
        belowTop = false
        updateChromeVisibility()
        driveFocusIntoContent()
    }

    // MARK: Focus

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        if sidebar.isExpanded { return [sidebar.focusTarget] }
        if aimsAtTopBar { return [topBar] }
        if let content = contentVCs[currentTab] {
            // A page with nothing to focus yet, or at all: the bar still leads away.
            return contentFocusGaveUp && topBar.isUserInteractionEnabled ? [content, topBar] : [content]
        }
        return super.preferredFocusEnvironments
    }

    /// The nearest backing `UIView` at or above `item` in the focus chain.
    /// SwiftUI focus items are not UIViews, so a bare `as? UIView` is nil on a
    /// hosted tab and every containment test would fail there.
    private func backingView(of item: UIFocusEnvironment?) -> UIView? {
        var env = item
        while let current = env {
            if let view = current as? UIView { return view }
            if let controller = current as? UIViewController { return controller.viewIfLoaded }
            env = current.parentFocusEnvironment
        }
        return nil
    }

    /// Is the focused item anywhere inside this shell, sidebar included?
    private func isInsideShell(_ item: UIFocusEnvironment?) -> Bool {
        backingView(of: item)?.isDescendant(of: view) == true
    }

    /// Is the focused item inside the mounted content, i.e. inside the shell
    /// but outside the sidebar and the top bar?
    private func isInsideContent(_ item: UIFocusEnvironment?) -> Bool {
        guard let backing = backingView(of: item) else { return false }
        return backing.isDescendant(of: view) && !backing.isDescendant(of: sidebar.view) && !isInTopBar(backing)
    }

    private func isInTopBar(_ item: UIFocusEnvironment?) -> Bool {
        backingView(of: item)?.isDescendant(of: topBar) == true
    }

    /// A surface that handles Up itself at its top (the guide's grid) keeps the top-edge guide off.
    private func ownsUp(_ item: UIFocusEnvironment?) -> Bool {
        var current = backingView(of: item)
        while let view = current {
            if view is KeepsUpAtTop { return true }
            current = view.superview
        }
        return false
    }

    override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        let gesture = MenuPressInterceptor.remoteGestures.count
        // The closing swipe can keep moving focus after touch-up. Let it land in
        // content, but require a fresh gesture before moving horizontally again.
        if !sidebar.isExpanded, sidebarExitGesture == gesture,
           context.focusHeading.contains(.left) || context.focusHeading.contains(.right),
           isInsideContent(context.previouslyFocusedItem), isInsideContent(context.nextFocusedItem) {
            return false
        }
        // Nothing sits above the bar: without this, the top-edge guide hands Up back to the page.
        // Nor beside it: only Down leaves the bar for the page.
        if isInTopBar(context.previouslyFocusedItem) {
            let isSideways = context.focusHeading.contains(.left) || context.focusHeading.contains(.right)
            if context.focusHeading.contains(.up) || (isSideways && !isInTopBar(context.nextFocusedItem)) { return false }
        }
        // Leaving a page upward takes a fresh press or swipe, so a held Up or a long
        // swipe up a page (or the fast-scroll hand-off) never overshoots out of it.
        let leavesUpward = (context.nextFocusedItem as? UIView) === edgeCatcher
            || (isInTopBar(context.nextFocusedItem) && isInsideContent(context.previouslyFocusedItem))
        if leavesUpward, context.focusHeading.contains(.up),
           contentMoveGesture == gesture || ownsUp(context.previouslyFocusedItem) {
            return false
        }
        return super.shouldUpdateFocus(in: context)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext,
                                 with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        guard let next = context.nextFocusedItem else { return }
        if !isInTopBar(next) { staysInTopBar = false }
        if let nextView = next as? UIView, nextView === edgeCatcher {
            if isInsideContent(context.previouslyFocusedItem) || isInTopBar(context.previouslyFocusedItem) {
                expandSidebar()
            } else {
                // Spurious landing (launch search); bounce back to content.
                setNeedsFocusUpdate()
                updateFocusIfNeeded()
            }
            return
        }
        // The profile panel hands focus back to the content it left it in, after
        // the sidebar has reopened: pull it into the sidebar.
        if sidebar.isExpanded, isInsideContent(next) {
            setNeedsFocusUpdate()
            updateFocusIfNeeded()
            return
        }
        if isInsideContent(context.previouslyFocusedItem), isInsideContent(next) {
            contentMoveGesture = MenuPressInterceptor.remoteGestures.count
        }
        if !contentHasHadFocus, isInsideContent(next) {
            contentHasHadFocus = true
            updateChromeVisibility()
        }
    }
}

// MARK: - Menu policy

extension RootShellViewController: MenuBackHandling {
    /// Offered AFTER content handlers (registration order): by the time this
    /// runs, the home page has already consumed below-top Menu presses.
    func handleMenuBack() -> Bool {
        guard view.window?.isKeyWindow == true else { return false }
        // Focus must be inside the shell's own views: `isKeyWindow` stays true
        // under a modal, and claiming Menu there kills it in the modal.
        // See CLAUDE.md, Remote Input. Nothing focused and nothing presented is
        // a page still loading, where Menu goes to the bar instead of quitting.
        let focused = UIFocusSystem.focusSystem(for: view)?.focusedItem
        let loadingPage = focused == nil && view.window?.rootViewController?.presentedViewController == nil
        guard isInsideShell(focused) || loadingPage else { return false }
        if sidebar.cancelRowMove() { return true }
        if sidebar.isExpanded {
            // Menu in the open sidebar returns to Home (issue #192 policy);
            // on Home it falls through so the system can exit the app.
            guard currentTab != .home else {
                collapseSidebar()
                return false
            }
            onTabChange?(.home)
            collapseSidebar()
            return true
        }
        guard !interactionBlocked else { return false }
        guard hasBar else {
            expandSidebar()
            return true
        }
        return goBack(fromTopBar: isInTopBar(focused))
    }

    /// One level up: from a page to the one it was opened from, or to the bar; from the bar to Home; from there out of the app.
    private func goBack(fromTopBar: Bool) -> Bool {
        if fromTopBar {
            guard let home = topBarItems.first, ShellTopBarItem.Kind(currentTab) != home.kind else { return false }
            staysInTopBar = true
            open(home.tab)
        } else if let parent = ShellTopBarModel.parent(of: currentTab, lastMainTab: lastMainTab, items: topBarItems) {
            open(parent)
        } else if pillSuppressed, let home = topBarItems.first {
            // This page has something of its own in the bar's place.
            open(home.tab)
        } else {
            belowTop = false
            updateChromeVisibility()
            focusTopBar()
        }
        return true
    }
}
