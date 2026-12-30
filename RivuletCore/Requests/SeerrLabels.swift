// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

extension SeerrAvailability {
    /// Nil for a title nobody asked for: its tile needs no mark.
    var label: String? {
        switch self {
        case .notRequested: nil
        case .waitingForApproval: String(localized: "Waiting for Approval")
        case .approved: String(localized: "Approved")
        case .downloading(let percent): String(localized: "Downloading \(percent)%")
        case .partiallyAvailable: String(localized: "Partly Available")
        case .available: String(localized: "Available")
        case .declined: String(localized: "Declined")
        case .failed: String(localized: "Failed")
        case .blocked: String(localized: "Blocked")
        }
    }

    /// SF Symbol name.
    var symbol: String? {
        switch self {
        case .notRequested: nil
        case .waitingForApproval: "clock"
        case .approved: "hourglass"
        case .downloading: "arrow.down"
        case .partiallyAvailable: "circle.lefthalf.filled"
        case .available: "checkmark"
        case .declined, .blocked: "xmark"
        case .failed: "exclamationmark"
        }
    }
}

extension SeerrClient.Shelf {
    var title: String {
        switch self {
        case .trending: String(localized: "Trending")
        case .popularMovies: String(localized: "Popular Movies")
        case .popularShows: String(localized: "Popular TV")
        case .upcomingMovies: String(localized: "Upcoming Movies")
        case .upcomingShows: String(localized: "Upcoming TV")
        }
    }
}

extension SeerrTitle {
    /// "Colony (2016)", to tell titles of one name apart.
    var nameAndYear: String { year.map { "\(title) (\($0))" } ?? title }

    /// "2021 · 2h 35m · Drama, Crime".
    var facts: String {
        let length = runtime.flatMap { $0 > 0 ? Duration.seconds($0 * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow)) : nil }
        let genres = genres.isEmpty ? nil : genres.prefix(2).joined(separator: ", ")
        return [year, length, genres].compactMap(\.self).joined(separator: " · ")
    }
}
