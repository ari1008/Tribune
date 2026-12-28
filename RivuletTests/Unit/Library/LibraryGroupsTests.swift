// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class LibraryGroupsTests: XCTestCase {
    private let big = "emby:big", nas = "emby:nas", plex = "plex:x"
    private var servers: [String] { [big, nas, plex] }

    private func library(_ title: String, _ server: String, _ kind: MediaLibrary.LibraryKind = .movies, id: String? = nil) -> MediaLibrary {
        MediaLibrary(id: id ?? title, providerID: server, title: title, kind: kind)
    }

    private func arranged(_ libraries: [MediaLibrary], _ choices: LibraryGroupChoices = .init(), silent: Set<String> = [], isChild: Bool = false) -> [LibraryGroup] {
        LibraryGroups.arranged(libraries, servers: servers, choices: choices, silent: silent, isChild: isChild)
    }

    private func joined(_ libraries: [MediaLibrary], _ choices: LibraryGroupChoices = .init(), isChild: Bool = false) -> [[String]] {
        arranged(libraries, choices, isChild: isChild).filter(\.isJoined).map { $0.libraries.map { "\($0.providerID)/\($0.title)" } }
    }

    private func key(_ library: MediaLibrary) -> String { LibraryGroups.key(library) { $0 } }

    // MARK: By name

    func test_theSameThingInTwoLanguagesJoins() {
        XCTAssertEqual(joined([library("Films", nas), library("Movies", big), library("Films Plex", plex)]),
                       [["emby:big/Movies", "emby:nas/Films", "plex:x/Films Plex"]], "the preferred server first")
        XCTAssertEqual(joined([library("Séries", nas, .shows), library("TV Shows", big, .shows)]).count, 1)
        XCTAssertEqual(joined([library("Animé", nas, .shows), library("Anime Series", big, .shows)]).count, 1)
        XCTAssertEqual(joined([library("Films enfants", nas), library("Kids Movies", big)]).count, 1)
        XCTAssertEqual(joined([library("Films 4K", nas), library("Movies UHD", big)]).count, 1)
        XCTAssertEqual(joined([library("Soirée d'été", nas), library("soiree d'ete", big)]).count, 1, "the very same name")
    }

    func test_inDoubtTheyStayApart() {
        for (a, b) in [("Films", "Anime"), ("Films", "Films 4K"), ("Films", "Films enfants"), ("Anime", "Anime 4K"),
                       ("Films", "Films de Noël"), ("Films", "Dessins animés"), ("Anime", "Dessins animés"), ("Anime", "Films animés"),
                       ("Films de Noël", "Films d'horreur"), ("Films", "Documentaires"), ("Films", "🎬"), ("Films", "Plex")] {
            XCTAssertEqual(joined([library(a, nas), library(b, big)]), [], "\(a) and \(b)")
        }
        XCTAssertEqual(joined([library("Anime", nas), library("Anime", big, .shows)]), [], "two kinds")
        XCTAssertEqual(joined([library("Films", nas, id: "1"), library("Films", nas, id: "2"), library("Movies", big)]), [],
                       "two of the same name on one server were set apart there")
    }

    func test_eachLibraryIsInOneGroup_theJoinedFirst() {
        let all = [library("Photos", nas, .photos), library("Films", nas), library("Movies", big), library("Anime", nas)]
        let groups = arranged(all)
        XCTAssertEqual(groups.map(\.isJoined), [true, false, false])
        XCTAssertEqual(Set(groups.flatMap(\.libraries)), Set(all))
        XCTAssertEqual(groups.flatMap(\.libraries).count, all.count)
        XCTAssertEqual(LibraryGroups.arranged(all, servers: [], choices: .init()).filter(\.isJoined), [], "one server, or a restricted profile")
    }

    func test_theAutomaticIDDoesNotHangOnTheNames() {
        let a = arranged([library("Films", nas, id: "1"), library("Movies", big, id: "1")])[0].id
        let b = arranged([library("Cinéma", nas, id: "1"), library("Films", big, id: "1"), library("Films", plex)])[0].id
        XCTAssertEqual(a, b)
    }

    // MARK: By hand

    func test_aChoiceOutlivesNamesServersAndAbsences() {
        let films = library("Films", nas, id: "1"), anime = library("Anime", big, id: "2"), movies = library("Movies", big, id: "1")
        var choices = LibraryGroupChoices()
        choices.place([key(films), key(anime)], in: "g")
        XCTAssertEqual(joined([films, anime, movies], choices), [["emby:big/Anime", "emby:nas/Films"]], "Movies does not walk in by itself")
        // Renamed on its server, a server added.
        let renamed = library("Tout", nas, id: "1")
        XCTAssertEqual(joined([renamed, anime, movies, library("Films", plex)], choices), [["emby:big/Anime", "emby:nas/Tout"], ["emby:big/Movies", "plex:x/Films"]])
        // Off, then back.
        XCTAssertEqual(joined([films, movies], choices), [])
        let off = arranged([films, movies], choices, silent: [big]).first
        XCTAssertEqual(off?.libraries, [films])
        XCTAssertEqual(off?.absentServers, [big])
        XCTAssertEqual(joined([films, anime], choices).count, 1)
    }

    func test_aHiddenLibraryDoesNotKeepAGroupOfOne() {
        let films = library("Films", nas), anime = library("Anime", big)
        var choices = LibraryGroupChoices()
        choices.place([key(films), key(anime)], in: "g")
        XCTAssertEqual(arranged([films], choices).filter(\.isJoined), [])
    }

    func test_separatedStaysSeparated() {
        let films = library("Films", nas), movies = library("Movies", big)
        var choices = LibraryGroupChoices()
        choices.place([key(films)], in: LibraryGroupChoices.alone)
        XCTAssertEqual(joined([films, movies, library("Films", plex)], choices), [["emby:big/Movies", "plex:x/Films"]])
        choices.place([key(films)], in: nil)
        XCTAssertEqual(joined([films, movies], choices).count, 1)
    }

    func test_twoKindsNeverShareAGroupWhateverWasSaved() {
        let films = library("Films", nas), shows = library("Séries", big, .shows)
        var choices = LibraryGroupChoices()
        choices.place([key(films), key(shows)], in: "g")
        XCTAssertEqual(joined([films, shows], choices), [])
    }

    // MARK: A child

    func test_aChildSeesNoNameAndNoLibraryOfOthers() {
        let films = library("Films", nas), movies = library("Movies", big)
        var choices = LibraryGroupChoices()
        choices.place([key(films), key(movies), "plex:x/secret"], in: "g")
        choices.name("chosen|movies|g", "Interdit aux enfants")
        let groups = arranged([films, movies], choices, silent: [plex], isChild: true)
        XCTAssertEqual(groups.map(\.title), ["Movies"])
        XCTAssertEqual(groups[0].absentServers, [])
        XCTAssertEqual(arranged([films], choices, silent: [big, plex], isChild: true).filter(\.isJoined), [])
        XCTAssertEqual(arranged([films, movies], choices).map(\.title), ["Interdit aux enfants"])
    }

    // MARK: Several devices

    func test_twoDevicesKeepTheLaterChoiceOfEachLibrary_whoeverMerges() {
        let early = Date(timeIntervalSince1970: 10), late = Date(timeIntervalSince1970: 20)
        var ipad = LibraryGroupChoices(), phone = LibraryGroupChoices()
        ipad.place(["a/1", "b/1"], in: "g", now: early)
        ipad.name("g", "Cinéma", now: late)
        phone.place(["a/1"], in: LibraryGroupChoices.alone, now: late)
        phone.place(["c/1"], in: "h", now: early)
        let merged = ipad.joined(with: phone)
        XCTAssertEqual(merged, phone.joined(with: ipad))
        XCTAssertEqual(merged.places["a/1"]?.value, LibraryGroupChoices.alone)
        XCTAssertEqual(merged.members(of: "g"), ["b/1"])
        XCTAssertEqual(merged.members(of: "h"), ["c/1"])
        XCTAssertEqual(merged.names["g"]?.value, "Cinéma")
        XCTAssertEqual(merged.joined(with: merged), merged)
        // Given back to the automatic choice, it does not come back from the other device.
        var reset = merged
        reset.place(["b/1"], in: nil, now: early)
        XCTAssertNil(reset.joined(with: ipad).places["b/1"]?.value)
    }

    func test_itSyncsAndTwoEditsBothStay() throws {
        XCTAssertTrue(SyncCatalog.exactKeys.contains(LibraryGroupStore.storageKey))
        var a = LibraryGroupChoices(), b = LibraryGroupChoices()
        a.place(["a/1"], in: "g")
        b.place(["b/1"], in: "h")
        let merged = try SyncMerge.merged(LibraryGroupStore.storageKey, local: XCTUnwrap(SyncMerge.encode(a)), cloud: XCTUnwrap(SyncMerge.encode(b)))
        let read = SyncMerge.decode(LibraryGroupChoices.self, merged as? Data)
        XCTAssertEqual(read?.places.count, 2)
    }

    // MARK: The store

    private func store() throws -> (LibraryGroupStore, UserDefaults) {
        let name = "LibraryGroupsTests.\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return (LibraryGroupStore(defaults: defaults, registry: MediaProviderRegistry()), defaults)
    }

    private func groups(_ libraries: [MediaLibrary], _ store: LibraryGroupStore) -> [LibraryGroup] { arranged(libraries, store.choices) }

    func test_joinRenameSeparateAndBackToAutomatic() throws {
        let (store, defaults) = try store()
        let films = library("Films", nas), movies = library("Movies", big), anime = library("Anime", big), all = [films, movies, anime]
        store.rename(groups(all, store)[0], to: "  Cinéma ")
        XCTAssertEqual(groups(all, store)[0].title, "Cinéma")
        XCTAssertFalse(groups(all, store)[0].isChosen, "a name alone does not freeze what it holds")
        store.join(anime, to: groups(all, store)[0])
        XCTAssertEqual(groups(all, store).map(\.title), ["Cinéma"], "the name follows")
        XCTAssertEqual(groups(all, store)[0].libraries.count, 3)
        XCTAssertEqual(LibraryGroupStore(defaults: defaults, registry: MediaProviderRegistry()).choices, store.choices, "kept")
        store.join(library("Séries", nas, .shows), to: groups(all, store)[0])
        XCTAssertEqual(groups(all, store)[0].libraries.count, 3)
        store.separate(films)
        XCTAssertEqual(groups(all, store).filter(\.isJoined).map { $0.libraries.map(\.title) }, [["Movies", "Anime"]])
        store.useAutomatic(groups(all, store)[0])
        XCTAssertEqual(groups(all, store).filter(\.isJoined), [], "Films was set apart by hand")
        store.useAutomaticForAll()
        XCTAssertTrue(store.choices.isEmpty)
        XCTAssertEqual(groups(all, store)[0].title, "Movies")
    }

    // MARK: Filters

    func test_aGenreInTwoLanguagesIsOneFilter() {
        func options(_ names: [String], _ decades: [Int]) -> LibraryFilterOptions {
            LibraryFilterOptions(genres: names.map { LibraryGenre(id: "id-\($0)", name: $0) }, decades: decades)
        }
        let french = options(["Comédie", "Western", "Science-Fiction"], [2020, 1990]), english = options(["Comedy", "Science Fiction", "Sci-Fi"], [2010, 2020])
        let all = MergedFilter.options([french, english])
        XCTAssertEqual(all.genres, ["Comédie", "Science-Fiction", "Western"])
        XCTAssertEqual(all.decades, [2020, 2010, 1990])
        let wanted = MergedFilter(genre: "Comédie", decade: 2020, unwatchedOnly: true)
        XCTAssertEqual(wanted.on(english)?.genre?.id, "id-Comedy")
        XCTAssertEqual(wanted.on(english)?.decade, 2020)
        XCTAssertEqual(wanted.on(french)?.genre?.id, "id-Comédie")
        XCTAssertNil(MergedFilter(genre: "Western").on(english))
    }
}
