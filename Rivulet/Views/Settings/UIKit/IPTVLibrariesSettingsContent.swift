// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// Settings > Live TV: shows or hides the films and series of the IPTV subscriptions, and says what was found.
extension SettingsContent {
    static var iptvLibraryRows: [SettingsRowItem] {
        let iptv = IPTVLibraries.shared
        guard iptv.hasSubscriptions else { return [] }
        var rows = [SettingsRowItem(id: "iptvLibraries", title: "IPTV Movies & Shows",
                                    kind: .toggle(get: { iptv.isShown }, set: { iptv.isShown = $0 }))]
        guard iptv.isShown else { return rows }
        rows += iptv.providers.map { provider in
            SettingsRowItem(id: "iptvLibrary_\(provider.id)", verbatim: provider.displayName, kind: .info(value: {
                switch iptv.statuses[provider.id] ?? .loading {
                case .loading: String(localized: "Loading…")
                case .failed: String(localized: "Couldn't Load")
                case .ready(0, 0): String(localized: "None")
                case .ready(let films, let series): String(localized: "\(films) movies, \(series) shows")
                }
            }))
        }
        rows.append(SettingsRowItem(id: "refreshIPTVLibraries", title: "Refresh Movies & Shows", kind: .action(destructive: false, handler: { _ in
            if !iptv.isReading { Task { await iptv.refresh() } }
        })))
        return rows
    }
}
