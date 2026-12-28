// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// What a title of Seerr offers: what it is, where it stands, Watch once it has arrived, and Request. A show can be asked for season by season.
@MainActor
enum RequestTitleMenu {
    /// `title` comes from its own page: a list's entry does not know the seasons. `seasons` are the ones to offer, all those
    /// that can be asked for unless given.
    static func make(for title: SeerrTitle, status: SeerrAvailability, servers: [String], places: [TileMenuAction], sourceFrame: CGRect?,
                     seasons: [SeerrTitle.Season]? = nil, watch: (() -> Void)?, request: @escaping ([Int]) -> Void,
                     cancel: (() -> Void)?) -> UIViewController {
        var actions: [TileMenuAction] = []
        if let watch, [.available, .partiallyAvailable].contains(title.availability) {
            actions.append(TileMenuAction(title: "Watch", systemImage: "play.fill", handler: watch))
        }
        if title.canRequest { actions += requests(for: title, seasons: seasons ?? title.requestableSeasons, request) }
        actions += places
        if let cancel {
            actions.append(TileMenuAction(title: "Cancel Request", systemImage: "xmark.circle", destructive: true, handler: cancel))
        }
        let owners = servers.isEmpty ? "" : String(localized: "On \(servers.formatted(.list(type: .and)))")
        // A menu needs a row to focus, even with nothing left to ask for.
        if actions.isEmpty { actions = [TileMenuAction(title: "Close", systemImage: "xmark", handler: {})] }
        return TileMenuPopupViewController(
            sections: [actions], sourceFrame: sourceFrame,
            header: TileMenuHeader(title: title.title,
                                   detail: [title.facts, status.label ?? "", owners].filter { !$0.isEmpty }.joined(separator: " · "),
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
