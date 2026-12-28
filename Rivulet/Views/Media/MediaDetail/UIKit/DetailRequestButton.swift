// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// Asking for a title from its own page: reads where it stands, and gives the action row the one button that fits. A catalog
/// title gets a pill (Request, where the request stands, or the server that has it), a show that lacks seasons an icon over its word.
@MainActor
final class DetailRequestButton {
    private let request = TitleRequest()
    private let item: MediaItem
    private let externalIDs: [String: String]
    private let host: () -> UIViewController?
    /// Told the button to show, nil for none. Called again after each request.
    private let show: (FocusableActionButton?) -> Void
    private var work: Task<Void, Never>?
    private var button: (view: FocusableActionButton, label: UILabel?, icon: UIImageView?)?

    init(_ detail: MediaItemDetail, host: @escaping () -> UIViewController?, show: @escaping (FocusableActionButton?) -> Void) {
        item = detail.item
        externalIDs = detail.externalIDs
        self.host = host
        self.show = show
        load()
    }

    deinit { work?.cancel() }

    private func load() {
        guard request.isOffered, item.isMetadataOnly || item.kind == .show else { return }
        work = Task { [weak self, item, externalIDs, request] in
            var seasons: [MediaItem] = []
            if !item.isMetadataOnly {
                let provider = MediaProviderRegistry.shared.provider(for: item.ref.providerID)
                seasons = ((try? await provider?.children(of: item.ref)) ?? []).filter { $0.kind == .season }
            }
            await request.load(.init(item, externalIDs: externalIDs, seasons: seasons), on: SignedInServers.providers)
            if !Task.isCancelled { self?.render() }
        }
    }

    // MARK: Button

    private func render() {
        guard let face else {
            button = nil
            return show(nil)
        }
        // The button on screen may hold focus: it changes its words, never its place.
        if let button {
            if let label = button.label {
                label.text = face.title
                button.icon?.image = UIImage(systemName: face.symbol)
            } else {
                button.view.setAction(face.word, systemImage: face.symbol)
            }
            button.view.accessibilityLabel = face.title
            return
        }
        let view: FocusableActionButton
        if item.isMetadataOnly {
            let pill = FocusableActionButton.pill(title: face.title, systemImage: face.symbol)
            view = pill.button
            // The row has one white button, My List.
            view.isProminent = false
            button = (view, pill.title, pill.icon)
        } else {
            view = FocusableActionButton.action(face.word, systemImage: face.symbol)
            button = (view, nil, nil)
        }
        view.accessibilityLabel = face.title
        view.onPrimaryAction = { [weak self] in self?.press() }
        show(view)
    }

    /// What the button says, nil when there is nothing to ask for. `word` is short enough to go under a show's button.
    private var face: (title: String, word: String, symbol: String)? {
        if let copy = request.copies.first {
            let server = MediaProviderRegistry.shared.provider(for: copy.ref.providerID)?.displayName ?? ""
            return (String(localized: "Watch on \(server)"), String(localized: "Play"), "play.fill")
        }
        // A show that is here says it with its symbol, and its menu with words.
        if let label = request.status.label, let symbol = request.status.symbol {
            return (label, String(localized: "Requests"), item.isMetadataOnly ? symbol : "clock")
        }
        if let unanswered = request.unanswered { return (unanswered, String(localized: "Try Again"), "exclamationmark.triangle") }
        if request.canRequest || !request.places.isEmpty {
            return item.isMetadataOnly ? (String(localized: "Request"), String(localized: "Request"), "tray.and.arrow.down")
                : (String(localized: "Request More Seasons"), String(localized: "Request"), "rectangle.stack.badge.plus")
        }
        return nil
    }

    // MARK: Press

    private func press() {
        guard let host = host(), let title = request.title, let look = request.look, !request.isRequesting, !request.isLooking else { return }
        if let copy = request.copies.first {
            return host.present(PreviewCarouselViewController(items: [copy], selectedIndex: 0, sourceFrame: .zero, sourceTarget: nil,
                                                              standaloneDetail: true, onDismiss: { _ in }), animated: true)
        }
        if request.status == .notRequested, let unanswered = request.unanswered {
            return host.present(ConfirmationPopupViewController(
                title: unanswered, message: String(localized: "It may have what's missing here. You can make a request once it answers."),
                confirmTitle: String(localized: "Try Again"), cancelTitle: String(localized: "Cancel"),
                onConfirm: { [weak self] in self?.lookAgain() }), animated: true)
        }
        let places = RequestTitleMenu.rows(for: request.places, title: title) { [weak host] in host?.present($0, animated: true) }
        host.present(RequestTitleMenu.make(for: title, status: request.status, look: look, places: places,
                                           sourceFrame: button.map { $0.view.convert($0.view.bounds, to: nil) },
                                           watch: nil,
                                           request: { [weak self] in self?.send(seasons: $0) }, cancel: nil), animated: false)
    }

    private func lookAgain() {
        work = Task { [weak self, request] in
            await request.lookAgain()
            if !Task.isCancelled { self?.render() }
        }
    }

    private func send(seasons: [Int]) {
        Task {
            do {
                try await request.request(seasons: seasons)
                render()
            } catch {
                host()?.present(ConfirmationPopupViewController(
                    title: String(localized: "Couldn't Request"), message: error.localizedDescription,
                    confirmTitle: String(localized: "OK"), cancelTitle: nil, onConfirm: {}), animated: true)
            }
        }
    }
}
