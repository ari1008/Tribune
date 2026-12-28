// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// What a list of several libraries is narrowed to. A genre goes by its name: each server has its own id for it.
nonisolated struct MergedFilter: Equatable, Sendable {
    var genre: String?
    /// First year of the decade.
    var decade: Int?
    var unwatchedOnly = false

    static let none = MergedFilter()
    var isActive: Bool { self != .none }

    /// The same filter for one library, or nil when it has nothing of that genre.
    func on(_ options: LibraryFilterOptions) -> LibraryFilter? {
        var filter = LibraryFilter(decade: decade, unwatchedOnly: unwatchedOnly)
        guard let genre else { return filter }
        filter.genre = options.genres.first { Self.fold($0.name) == Self.fold(genre) } ?? options.genres.first { Self.isSame($0.name, genre) }
        return filter.genre == nil ? nil : filter
    }

    /// The genres and decades of the libraries together. A genre two servers name in two languages is there once.
    static func options(_ libraries: [LibraryFilterOptions]) -> (genres: [String], decades: [Int]) {
        var genres: [String] = []
        for library in libraries {
            let names = Set(library.genres.map { fold($0.name) })
            for genre in library.genres.map(\.name) {
                let isListed = genres.contains { fold($0) == fold(genre) || (isSame($0, genre) && !names.contains(fold($0))) }
                if !isListed { genres.append(genre) }
            }
        }
        return (genres.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, Array(Set(libraries.flatMap(\.decades))).sorted(by: >))
    }

    private static func isSame(_ a: String, _ b: String) -> Bool {
        let (a, b) = (Mood.Genre.named([a]), Mood.Genre.named([b]))
        return !a.isEmpty && a == b
    }

    private static func fold(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    }
}
