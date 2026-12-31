// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// Asking for a title from its own page: reads where it stands, and gives the action row the one button that fits. A catalog
/// title and an IPTV one get a pill (Request, where the request stands, or the server that has it), a show that lacks seasons an
/// icon over its word.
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

    /// On no server as far as its page knows: asked for as a whole, with a pill beside the page's main button.
    static func asksForWhole(_ item: MediaItem) -> Bool {
        item.isMetadataOnly || MediaProviderKind(providerID: item.ref.providerID) == .iptv
    }

    private var isWhole: Bool { Self.asksForWhole(item) }

    init(_ detail: MediaItemDetail, host: @escaping () -> UIViewController?, show: @escaping (FocusableActionButton?) -> Void) {
        item = detail.item
        externalIDs = detail.externalIDs
        self.host = host
        self.show = show
        load()
    }

    deinit { work?.cancel() }

    private func load() {
        guard request.isOffered, isWhole || item.kind == .show || RequestTarget.isElsewhere(than: item.ref) else { return }
        work = Task { [weak self, item, externalIDs, isWhole, request] in
            var seasons: [MediaItem] = []
            // A server chosen for requests is asked itself.
            if !isWhole, RequestTarget.id == nil {
                let provider = MediaProviderRegistry.shared.provider(for: item.ref.providerID)
                seasons = ((try? await provider?.children(of: item.ref)) ?? []).filter { $0.kind == .season }
            }
            await request.follow(.init(item, externalIDs: externalIDs, seasons: seasons), on: SignedInServers.providers) {
                if !Task.isCancelled { self?.render() }
            }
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
            button.label?.text = face.title
            if let icon = button.icon { icon.image = UIImage(systemName: face.symbol) } else { button.view.setAction(word, systemImage: face.symbol) }
            button.view.accessibilityLabel = face.title
            return
        }
        let view: FocusableActionButton
        if isWhole {
            let pill = FocusableActionButton.pill(title: face.title, systemImage: face.symbol)
            view = pill.button
            // My List, or Play, is the page's white button already.
            view.isProminent = false
            button = (view, pill.title, pill.icon)
        } else {
            view = FocusableActionButton.action(word, systemImage: face.symbol)
            button = (view, nil, nil)
        }
        view.accessibilityLabel = face.title
        view.onPrimaryAction = { [weak self] in self?.press() }
        show(view)
    }

    /// The one word a show's button has room for; its full name is read aloud, and its menu says the rest.
    private var word: String {
        guard request.status.label == nil else { return String(localized: "Requested") }
        return request.isMore ? String(localized: "Seasons") : String(localized: "Request")
    }

    /// What the button says, nil when there is nothing to ask for.
    private var face: (title: String, symbol: String)? {
        if request.isOnlyWatched, let copy = request.copies.first {
            let server = MediaProviderRegistry.shared.provider(for: copy.ref.providerID)?.displayName ?? ""
            return (String(localized: "Watch on \(server)"), "play.fill")
        }
        // A show that is here says it with its symbol, and its menu with words.
        if let label = request.status.label, let symbol = request.status.symbol {
            return (label, isWhole ? symbol : "clock")
        }
        if let unanswered = request.unanswered { return (unanswered, "exclamationmark.triangle") }
        if request.isRequestShown || !request.places.isEmpty {
            return !request.isMore ? (String(localized: "Request"), "tray.and.arrow.down")
                : (String(localized: "Request More Seasons"), "rectangle.stack.badge.plus")
        }
        return nil
    }

    // MARK: Press

    private func press() {
        guard request.choices.isEmpty else { return askWhich() }
        guard let host = host(), let title = request.title, let look = request.look, !request.isRequesting, !request.isLooking else { return }
        let copy = request.copies.first
        if request.isOnlyWatched, let copy { return watch(copy) }
        if request.status == .notRequested, let unanswered = request.unanswered {
            return host.present(ConfirmationPopupViewController(
                title: unanswered, message: String(localized: "It may have what's missing here. You can make a request once it answers."),
                confirmTitle: String(localized: "Try Again"), cancelTitle: String(localized: "Cancel"),
                onConfirm: { [weak self] in self?.lookAgain() }), animated: true)
        }
        let places = RequestTitleMenu.rows(for: request.places, title: title) { [weak host] in host?.present($0, animated: true) }
        host.present(RequestTitleMenu.make(for: title, status: request.status, look: look, places: places,
                                           sourceFrame: button.map { $0.view.convert($0.view.bounds, to: nil) },
                                           watch: copy.map { copy in { [weak self] in self?.watch(copy) } },
                                           request: { [weak self] in self?.send(seasons: $0) }, cancel: nil), animated: false)
    }

    private func watch(_ copy: MediaItem) {
        host()?.present(PreviewCarouselViewController(items: [copy], selectedIndex: 0, sourceFrame: .zero, sourceTarget: nil,
                                                      standaloneDetail: true, onDismiss: { _ in }), animated: true)
    }

    /// The name could stand for several titles. The picked one opens the usual menu, or the button says where it stands.
    private func askWhich() {
        guard let host = host(), !request.isLooking else { return }
        let rows = request.choices.map { title in
            TileMenuAction(verbatim: title.nameAndYear, systemImage: title.id.type == .movie ? "film" : "tv") { [weak self] in
                self?.choose(title)
            }
        }
        host.present(TileMenuPopupViewController(sections: [rows], sourceFrame: button.map { $0.view.convert($0.view.bounds, to: nil) },
                                                 header: TileMenuHeader(title: String(localized: "Which One?"))), animated: false)
    }

    private func choose(_ title: SeerrTitle) {
        work = Task { [weak self, request] in
            await request.choose(title)
            guard !Task.isCancelled, let self else { return }
            render()
            if request.canRequest, host()?.presentedViewController == nil { press() }
            follow()
        }
    }

    /// Keeps the button up to date until the title arrives.
    private func follow() {
        work = Task { [weak self, request] in
            await request.follow { if !Task.isCancelled { self?.render() } }
        }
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
                follow()
            } catch {
                host()?.present(ConfirmationPopupViewController(
                    title: String(localized: "Couldn't Request"), message: error.localizedDescription,
                    confirmTitle: String(localized: "OK"), cancelTitle: nil, onConfirm: {}), animated: true)
            }
        }
    }
}
