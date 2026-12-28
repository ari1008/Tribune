// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A ceremony whose winning films and shows make a collection. No server lists awards.
nonisolated enum FilmAward: String, CaseIterable, Sendable {
    case oscar, cesar, cannes, emmy, globes

    /// The same in every language.
    var name: String {
        switch self {
        case .oscar: "Oscars"
        case .cesar: "César"
        case .cannes: "Cannes"
        case .emmy: "Emmy Awards"
        case .globes: "Golden Globes"
        }
    }
}

/// The films and shows that won, by external id. `FilmAwards.json` holds them, written from Wikidata by
/// `Scripts/film-awards.py`: a ceremony shows up once the script has run after it.
nonisolated struct FilmAwards: Sendable {
    struct Winners: Decodable, Sendable {
        let imdb: Set<String>
        let tmdb: Set<String>
        var tvdb: Set<String>?
    }

    /// The file's shape, by `FilmAward`'s raw values. Films and shows apart: one of each can share a TMDB number.
    private struct File: Decodable {
        var films: [String: Winners]?
        var shows: [String: Winners]?
    }

    private var films: [String: Winners] = [:]
    private var shows: [String: Winners] = [:]

    init() {}

    init(json: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: json)
        films = file.films ?? [:]
        shows = file.shows ?? [:]
    }

    static let bundled: FilmAwards = Bundle.main.url(forResource: "FilmAwards", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }
        .flatMap { try? FilmAwards(json: $0) } ?? FilmAwards()

    func won(_ award: FilmAward, _ item: MediaItem) -> Bool {
        let winners: Winners? = switch item.kind {
        case .movie: films[award.rawValue]
        case .show: shows[award.rawValue]
        default: nil
        }
        guard let winners, let ids = item.externalIDs else { return false }
        return ids["imdb"].map(winners.imdb.contains) ?? false || ids["tmdb"].map(winners.tmdb.contains) ?? false
            || ids["tvdb"].flatMap { winners.tvdb?.contains($0) } ?? false
    }
}
