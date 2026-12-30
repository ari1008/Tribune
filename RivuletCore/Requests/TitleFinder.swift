// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Which title a name stands for on the request server. Many panels give a film or a series no TMDB id, and several titles
/// can share a name: only one of the same name and year is taken for the right one, else the person picks.
nonisolated struct TitleFinder: Equatable, Sendable {
    let type: SeerrMediaType
    let name: String
    let year: Int?

    enum Answer: Equatable, Sendable {
        case found(SeerrTitle)
        /// The titles it could be, the ones of that name first; empty when there are none.
        case unsure([SeerrTitle])
    }

    private static let mostChoices = 6

    init(type: SeerrMediaType, name: String, year: Int?) {
        self.type = type
        self.name = Self.withoutQuality(name)
        self.year = year
    }

    func search(_ server: any RequestServer) async throws -> Answer { answer(among: try await server.search(name)) }

    func answer(among results: [SeerrTitle]) -> Answer {
        let titles = results.filter { $0.id.type == type }
        let named = titles.filter { TitleCopies.foldedTitle($0.title) == TitleCopies.foldedTitle(name) }
        if let year {
            let dated = named.filter { $0.year == String(year) }
            if dated.count == 1 { return .found(dated[0]) }
        }
        let others = titles.filter { !named.contains($0) }
        return .unsure(Array((named + others).prefix(Self.mostChoices)))
    }

    /// "Dune [MULTI] 4K" is "Dune": what a panel says of the file after the name finds nothing in a search.
    static func withoutQuality(_ name: String) -> String {
        let marks: Set<String> = ["4K", "UHD", "FHD", "HD", "SD", "HDR", "HEVC", "MULTI", "VF", "VFF", "VFQ", "VO", "VOST", "VOSTFR",
                                  "TRUEFRENCH", "2160P", "1080P", "720P"]
        var words = name.replacing(/\[[^\]]*\]/, with: " ").split(separator: " ")
        while words.count > 1, let last = words.last,
              marks.contains(last.trimmingCharacters(in: .punctuationCharacters).uppercased()) || !last.contains(where: { $0.isLetter || $0.isNumber }) {
            words.removeLast()
        }
        return words.isEmpty ? name : words.joined(separator: " ")
    }
}
