// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Testing
import UIKit
@testable import Rivulet

/// The bar's places change while focus is on one of them: a server signs in, a library is hidden.
@MainActor
@Suite(.serialized)
struct ShellTopBarFocusTests {
    private final class Host: UIViewController {
        let bar = ShellTopBarView()
        override func loadView() {
            view = UIView(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
            bar.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(bar)
            NSLayoutConstraint.activate([
                bar.topAnchor.constraint(equalTo: view.topAnchor, constant: 48),
                bar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 80),
                bar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -80),
            ])
        }
        override var preferredFocusEnvironments: [UIFocusEnvironment] { [bar] }
    }

    private let home = ShellTopBarItem(kind: .home, tab: .home)
    private let live = ShellTopBarItem(kind: .liveTV, tab: .liveTV(sourceId: nil))
    private let sport = ShellTopBarItem(kind: .sport, tab: .page(.sport))
    private let discover = ShellTopBarItem(kind: .discover, tab: .discover)
    private let mine = ShellTopBarItem(kind: .mySpace, tab: .mySpace)
    private let search = ShellTopBarItem(kind: .search, tab: .search)

    /// Shows a bar with focus on `focused`, changes its places to `items`, and gives the name of what has focus before and after.
    private func change(from old: [ShellTopBarItem], focused: ShellTopBarItem.Kind, to items: [ShellTopBarItem],
                        selected: ShellTopBarItem.Kind) async throws -> (before: UIView, after: UIView?) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert
        let host = Host()
        host.loadViewIfNeeded()
        host.bar.show(old, selected: focused)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKey() }
        window.layoutIfNeeded()
        let focus = try #require(UIFocusSystem.focusSystem(for: window))
        for _ in 0..<100 where (focus.focusedItem as? ChoiceCapsule)?.isDescendant(of: host.bar) != true {
            host.setNeedsFocusUpdate()
            host.updateFocusIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        let before = try #require(focus.focusedItem as? ChoiceCapsule)
        host.bar.show(items, selected: selected)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        return (before, focus.focusedItem as? UIView)
    }

    @Test func aPlaceThatStays_keepsFocus() async throws {
        let (before, after) = try await change(from: [home, live, search], focused: .liveTV,
                                               to: [home, live, sport, discover, mine, search], selected: .liveTV)
        #expect(before.accessibilityLabel == live.title)
        #expect(after === before)
    }

    @Test func aPlaceThatStays_keepsFocus_whenItsNeighboursLeave() async throws {
        let (before, after) = try await change(from: [home, live, sport, discover, mine, search], focused: .discover,
                                               to: [home, discover, search], selected: .discover)
        #expect(after === before)
    }

    /// Focus goes to a place still in the bar.
    @Test func aPlaceThatLeaves_handsFocusOn() async throws {
        let (before, after) = try await change(from: [home, live, sport, discover, mine, search], focused: .sport,
                                               to: [home, mine, search], selected: .home)
        #expect(after !== before)
        #expect([home, mine, search].map(\.title).contains(after?.accessibilityLabel ?? ""))
    }
}
