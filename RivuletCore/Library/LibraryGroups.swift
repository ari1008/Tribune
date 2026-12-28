// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// One library as the app lists it: a server's own, or several of different servers shown as one. On the device only,
/// nothing on a server knows of it.
nonisolated struct LibraryGroup: Identifiable, Hashable, Sendable {
    /// The same at every launch, and on every device for the same servers.
    let id: String
    let title: String
    let kind: MediaLibrary.LibraryKind
    /// The preferred server's first: the order `MergedTitlesModel` takes a shared title in.
    let libraries: [MediaLibrary]
    /// Made or changed by hand, so never touched by the names of the libraries.
    let isChosen: Bool
    /// The name was typed.
    var isNamed = false
    /// Servers that do not answer and hold a library of this group not listed now, by lasting id (`MediaProviderRegistry.lastingID`).
    var absentServers: [String] = []

    /// Shown in the place of its libraries.
    var isJoined: Bool { libraries.count > 1 || !absentServers.isEmpty }
    /// Could stand with others.
    var canBeJoined: Bool { libraries.allSatisfy(LibraryGroups.canJoin) }
}

/// Which libraries stand together, as chosen by hand. A library not named here follows `LibraryNaming`. Each choice has its
/// time, so two devices that both changed something keep the later choice for each library.
nonisolated struct LibraryGroupChoices: SyncMergeable, Equatable, Sendable {
    struct Choice: Codable, Hashable, Sendable {
        /// Nil once given back to the automatic choice.
        var value: String?
        /// Milliseconds since 1970.
        var at: Int
    }

    /// The group of each library, by `<server's lasting id>/<library id>`.
    private(set) var places: [String: Choice] = [:]
    /// The names typed, by group.
    private(set) var names: [String: Choice] = [:]

    /// The place of a library that stays by itself.
    static let alone = "alone"

    func joined(with other: Self) -> Self {
        // The same answer on both devices, whichever asks.
        func later(_ a: Choice, _ b: Choice) -> Choice { (a.at, a.value ?? "") >= (b.at, b.value ?? "") ? a : b }
        return Self(places: places.merging(other.places, uniquingKeysWith: later), names: names.merging(other.names, uniquingKeysWith: later))
    }

    var isEmpty: Bool { places.values.allSatisfy { $0.value == nil } && names.values.allSatisfy { $0.value == nil } }

    mutating func place(_ libraries: [String], in group: String?, now: Date = .now) {
        for key in libraries { places[key] = Choice(value: group, at: Self.time(now, after: places[key])) }
    }

    mutating func name(_ group: String, _ name: String?, now: Date = .now) {
        names[group] = Choice(value: name, at: Self.time(now, after: names[group]))
    }

    /// The libraries of a group made by hand, listed now or not.
    func members(of group: String) -> [String] { places.filter { $0.value.value == group }.keys.sorted() }

    /// Later than the choice it replaces, even with a clock set back.
    private static func time(_ now: Date, after old: Choice?) -> Int { max(Int(now.timeIntervalSince1970 * 1000), (old?.at ?? 0) + 1) }
}

nonisolated enum LibraryGroups {
    /// Films with films, shows with shows. A library without metadata has nothing to tell its titles by.
    static func canJoin(_ library: MediaLibrary) -> Bool {
        [.movies, .shows].contains(library.kind) && !library.browsesByFolder && MediaProviderKind(providerID: library.providerID) != .iptv
    }

    static func key(_ library: MediaLibrary, lastingID: (String) -> String) -> String { "\(lastingID(library.providerID))/\(library.id)" }

    /// `libraries`, each in exactly one group, those shown as one first. `servers` are the ones shown as one library, in the
    /// preferred order. For a child, only what they are given counts: no name typed by someone else, no word of a library
    /// that is not theirs. `silent` are the servers that do not answer, by lasting id: a group is not undone by one being off.
    static func arranged(_ libraries: [MediaLibrary], servers: [String], choices: LibraryGroupChoices, silent: Set<String> = [], isChild: Bool = false,
                         lastingID: (String) -> String = { $0 }) -> [LibraryGroup] {
        func rank(_ library: MediaLibrary) -> Int { servers.firstIndex(of: library.providerID) ?? servers.count }
        let ordered = libraries.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        var ids: [String] = []
        var members: [String: [MediaLibrary]] = [:]
        var chosen = Set<String>()
        func add(_ library: MediaLibrary, to id: String) {
            if members[id] == nil { ids.append(id) }
            members[id, default: []].append(library)
        }

        var undecided: [String: [MediaLibrary]] = [:]
        for library in ordered where canJoin(library) {
            if let place = choices.places[key(library, lastingID: lastingID)]?.value {
                // A group never holds two kinds, whatever was saved.
                guard place != LibraryGroupChoices.alone else { continue }
                let id = groupID(place, library.kind)
                chosen.insert(id)
                add(library, to: id)
            } else if servers.contains(library.providerID), let meaning = LibraryNaming.meaning(of: library.title, kind: library.kind) {
                undecided["auto|\(library.kind)|\(meaning)", default: []].append(library)
            }
        }
        for (id, found) in undecided.sorted(by: { $0.key < $1.key }) {
            // Two of the same name on one server were kept apart there for a reason.
            let counts = Dictionary(grouping: found, by: \.providerID).mapValues(\.count)
            found.filter { counts[$0.providerID] == 1 }.forEach { add($0, to: id) }
        }

        let grouped = ids.compactMap { id -> LibraryGroup? in
            guard let mine = members[id], let first = mine.first else { return nil }
            let present = Set(mine.map { key($0, lastingID: lastingID) })
            let known = chosen.contains(id) && !isChild ? choices.members(of: placeID(id)) : []
            let absent = Set(known.filter { !present.contains($0) }.map { String($0[..<($0.lastIndex(of: "/") ?? $0.endIndex)]) }).intersection(silent)
            let name = isChild ? nil : choices.names[id]?.value
            let group = LibraryGroup(id: id, title: name ?? first.title, kind: first.kind, libraries: mine, isChosen: chosen.contains(id),
                                     isNamed: name != nil, absentServers: absent.sorted())
            return group.isJoined ? group : nil
        }
        .sorted { a, b in
            if a.kind != b.kind { return a.kind == .movies }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
        let taken = Set(grouped.flatMap(\.libraries))
        return grouped + libraries.filter { !taken.contains($0) }.map { library in
            let key = key(library, lastingID: lastingID)
            return LibraryGroup(id: "library|\(key)", title: library.title, kind: library.kind, libraries: [library],
                                isChosen: choices.places[key]?.value != nil)
        }
    }

    private static func groupID(_ place: String, _ kind: MediaLibrary.LibraryKind) -> String { "chosen|\(kind)|\(place)" }
    static func placeID(_ id: String) -> String { id.split(separator: "|", maxSplits: 2).last.map(String.init) ?? id }
}

/// What a library's name says it holds, so "Films" and "Movies" are the same thing and "Anime" is not. A word that is not
/// known makes the whole name count: then only the very same name is the same thing.
nonisolated enum LibraryNaming {
    /// The words for everything of a kind, and those that say nothing.
    private static let general: [MediaLibrary.LibraryKind: Set<String>] = [
        .movies: ["film", "films", "movie", "movies", "cinema"],
        .shows: ["serie", "series", "show", "shows", "tv", "television", "tele"],
    ]
    private static let empty: Set<String> = ["my", "mes", "nos", "our", "all", "the", "les", "la", "le", "tous", "toutes", "de", "des",
                                             "pour", "for", "plex", "emby", "jellyfin", "silo", "nas"]
    private static let special: [String: String] = [
        "anime": "anime", "animes": "anime", "japanimation": "anime",
        "kids": "kids", "kid": "kids", "children": "kids", "enfant": "kids", "enfants": "kids", "jeunesse": "kids",
        "4k": "4k", "uhd": "4k", "2160p": "4k",
        "documentary": "documentary", "documentaries": "documentary", "documentaire": "documentary", "documentaires": "documentary",
        "docs": "documentary",
    ]

    /// Two libraries of one kind hold the same thing when this is equal. Nil when the name says nothing.
    static func meaning(of title: String, kind: MediaLibrary.LibraryKind) -> String? {
        let folded = title.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        let words = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard !words.isEmpty else { return nil }
        let telling = words.filter { !empty.contains($0) && general[kind]?.contains($0) != true }
        if telling.isEmpty { return words.contains { general[kind]?.contains($0) == true } ? "all" : "=" + words.joined(separator: " ") }
        let known = telling.compactMap { special[$0] }
        // "Films animés" can be cartoons as well as anime.
        let isDoubtful = title.lowercased().contains("animé") && words.count > 1
        guard known.count == telling.count, !isDoubtful else { return "=" + words.joined(separator: " ") }
        return Set(known).sorted().joined(separator: "+")
    }
}

/// The groups chosen by the home, kept on the device and in iCloud. Every app reads it; `arranged` gives the list to show.
@MainActor
final class LibraryGroupStore: ObservableObject {
    static let shared = LibraryGroupStore()
    nonisolated static let storageKey = "libraryGroups"

    @Published private(set) var choices: LibraryGroupChoices
    private let defaults: UserDefaults
    private let registry: MediaProviderRegistry

    init(defaults: UserDefaults = .standard, registry: MediaProviderRegistry? = nil) {
        self.defaults = defaults
        self.registry = registry ?? .shared
        choices = Self.load(defaults)
    }

    /// iCloud changed the choices under us.
    func reload() {
        let saved = Self.load(defaults)
        if saved != choices { choices = saved }
    }

    /// The libraries as the app lists them now, for whoever is here.
    func arranged(_ libraries: [MediaLibrary], silent: Set<String> = []) -> [LibraryGroup] {
        LibraryGroups.arranged(libraries, servers: registry.joinedServers, choices: choices, silent: Set(silent.map { registry.lastingID(of: $0) }),
                               isChild: registry.childAge() != nil || registry.isRestrictedProfile(), lastingID: registry.lastingID(of:))
    }

    // MARK: - By hand

    /// Puts `library` with the libraries of `group`. Nothing happens between two kinds.
    /// An automatic group becomes one made by hand.
    func join(_ library: MediaLibrary, to group: LibraryGroup) {
        guard LibraryGroups.canJoin(library), group.libraries.allSatisfy(LibraryGroups.canJoin), library.kind == group.kind else { return }
        let isMade = group.isChosen && group.isJoined
        let place = isMade ? LibraryGroups.placeID(group.id) : UUID().uuidString
        let id = isMade ? group.id : "chosen|\(group.kind)|\(place)"
        change { choices in
            choices.place((group.libraries + [library]).map(key), in: place)
            guard !isMade, group.isNamed else { return }
            choices.name(group.id, nil)
            choices.name(id, group.title)
        }
    }

    /// Leaves `library` by itself, whatever its name.
    func separate(_ library: MediaLibrary) { change { $0.place([key(library)], in: LibraryGroupChoices.alone) } }

    /// A blank name gives the group the name of its first library back.
    func rename(_ group: LibraryGroup, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != group.title else { return }
        change { $0.name(group.id, name.isEmpty ? nil : name) }
    }

    /// Lets the names decide again for this group, the libraries not listed now included.
    func useAutomatic(_ group: LibraryGroup) {
        change { choices in
            let away = group.isChosen && group.isJoined ? choices.members(of: LibraryGroups.placeID(group.id)) : []
            choices.place(Set(group.libraries.map(key) + away).sorted(), in: nil)
            if group.isNamed { choices.name(group.id, nil) }
        }
    }

    func useAutomaticForAll() {
        change { choices in
            choices.place(choices.places.filter { $0.value.value != nil }.keys.sorted(), in: nil)
            for group in choices.names.filter({ $0.value.value != nil }).keys.sorted() { choices.name(group, nil) }
        }
    }

    private func key(_ library: MediaLibrary) -> String { LibraryGroups.key(library, lastingID: registry.lastingID(of:)) }

    private func change(_ body: (inout LibraryGroupChoices) -> Void) {
        var changed = choices
        body(&changed)
        guard changed != choices else { return }
        defaults.set(SyncMerge.encode(changed), forKey: Self.storageKey)
        choices = changed
    }

    private static func load(_ defaults: UserDefaults) -> LibraryGroupChoices {
        SyncMerge.decode(LibraryGroupChoices.self, defaults.data(forKey: storageKey)) ?? LibraryGroupChoices()
    }
}
