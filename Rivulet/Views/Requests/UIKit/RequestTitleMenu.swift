// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// What a title of Seerr offers: what it is, where it stands, Watch once it has arrived, and Request. A show can be asked for season by season.
@MainActor
enum RequestTitleMenu {
    /// `title` comes from its own page: a list's entry does not know the seasons. `look` says what is missing, and `lookAgain`
    /// asks a server that was off once more.
    static func make(for title: SeerrTitle, status: SeerrAvailability, look: SeerrTitle.Look, places: [TileMenuAction], sourceFrame: CGRect?,
                     watch: (() -> Void)?, request: @escaping ([Int]) -> Void, cancel: (() -> Void)?,
                     lookAgain: (() -> Void)? = nil) -> UIViewController {
        let unanswered = look.unanswered(for: title)
        var actions: [TileMenuAction] = []
        if let watch, look.isHere || !look.copies.isEmpty || [.available, .partiallyAvailable].contains(title.availability) {
            actions.append(TileMenuAction(title: "Watch", systemImage: "play.fill", handler: watch))
        }
        if look.canRequest(title) { actions += requests(for: title, seasons: look.missingSeasons(of: title), request) }
        actions += places
        if unanswered != nil, let lookAgain {
            actions.append(TileMenuAction(title: "Try Again", systemImage: "arrow.clockwise", handler: lookAgain))
        }
        if let cancel {
            actions.append(TileMenuAction(title: "Cancel Request", systemImage: "xmark.circle", destructive: true, handler: cancel))
        }
        let owners = look.owners.isEmpty ? "" : String(localized: "On \(look.owners.formatted(.list(type: .and)))")
        // A menu needs a row to focus, even with nothing left to ask for.
        if actions.isEmpty { actions = [TileMenuAction(title: "Close", systemImage: "xmark", handler: {})] }
        return TileMenuPopupViewController(
            sections: [actions], sourceFrame: sourceFrame,
            header: TileMenuHeader(title: title.title,
                                   detail: [title.facts, status.label ?? "", owners, unanswered ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
                                   summary: title.overview))
    }

    /// A row for each server's own link, which opens as a QR code to scan.
    static func rows(for places: [RequestLinks.Place], title: SeerrTitle, present: @escaping (UIViewController) -> Void) -> [TileMenuAction] {
        places.map { place in
            TileMenuAction(verbatim: place.title, systemImage: "qrcode") {
                let request = [title.title, title.year.map { "(\($0))" }].compactMap(\.self).joined(separator: " ")
                present(RequestPlaceViewController(place: place, request: request))
            }
        }
    }

    private static func requests(for title: SeerrTitle, seasons: [SeerrTitle.Season], _ request: @escaping ([Int]) -> Void) -> [TileMenuAction] {
        guard title.id.type == .tv else {
            return [TileMenuAction(title: "Request", systemImage: "plus") { request([]) }]
        }
        let seasons = seasons.map(\.seasonNumber).sorted()
        let each = seasons.map { number in
            TileMenuAction(title: "Request Season \(number)", systemImage: "plus") { request([number]) }
        }
        guard seasons.count > 1 else { return each }
        return [TileMenuAction(title: "Request All Seasons", systemImage: "plus.square.on.square") { request(seasons) }] + each
    }
}
