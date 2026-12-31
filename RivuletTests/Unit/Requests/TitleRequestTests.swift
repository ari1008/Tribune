// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

/// Asking for a title from its own page.
@MainActor
final class TitleRequestTests: XCTestCase {
    private let server = FakeSeerr()
    private let media = StubMediaProvider(id: "emby:big", kind: .emby)
    private var defaults: UserDefaults!
    private let suite = "TitleRequestTests"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        server.respond("GET /settings/public", #"{"initialized":true,"applicationTitle":"Home"}"#)
        server.respond("GET /auth/me", #"{"id":4,"displayName":"Ana"}"#)
        server.respond("POST /request", status: 201)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        KeychainHelper.delete(SeerrSession.credentialKey)
    }

    private func request(signedIn: Bool = true) async throws -> TitleRequest {
        let session = SeerrSession(defaults: defaults, transport: server.transport)
        if signedIn { try await session.signIn(address: "seerr.local:5055", method: .apiKey, user: "", secret: "key") }
        return TitleRequest(session: session)
    }

    private func catalog(_ tmdb: Int, _ kind: MediaKind = .movie) -> MediaItem {
        MediaFixtures.item(TMDBMediaMapper.encodeItemID(tmdbId: tmdb, type: kind == .movie ? .movie : .tv),
                           on: TMDBMediaMapper.providerID, kind, title: "Heat")
    }

    private func subject(_ item: MediaItem, seasons: [Int] = []) -> TitleRequest.Subject? {
        .init(item, externalIDs: item.externalIDs, seasons: seasons.map { MediaFixtures.item("s\($0)", on: "emby:big", .season, season: $0) })
    }

    private let show = MediaFixtures.item("9", on: "emby:big", .show, tmdb: "7", title: "Lost")

    /// Seasons 1 to 4; the last is announced, with no episode yet.
    private func respondShow(mediaInfo: String = "null") {
        let seasons = (0...4).map { #"{"seasonNumber":\#($0),"episodeCount":\#($0 == 4 ? 0 : 8)}"# }.joined(separator: ",")
        server.respond("GET /tv/7", #"{"id":7,"name":"Lost","seasons":[\#(seasons)],"mediaInfo":\#(mediaInfo)}"#)
    }

    // MARK: What can be asked for

    func test_onlyWhatCanBeMissingIsLookedUp() {
        XCTAssertEqual(subject(catalog(5))?.title?.id, .init(type: .movie, tmdbID: 5))
        XCTAssertNil(subject(catalog(5))?.seasonsHere)
        XCTAssertEqual(subject(show, seasons: [1, 2])?.seasonsHere, [1, 2])
        XCTAssertNil(subject(show), "its seasons are not known: all of them would look missing")
        XCTAssertNil(subject(MediaFixtures.item("1", on: "emby:big", .movie, tmdb: "5")), "a film the server has")
        XCTAssertNil(subject(MediaFixtures.item("9", on: "emby:big", .show), seasons: [1]), "no TMDB id")
        XCTAssertNil(subject(MediaFixtures.item("e", on: "emby:big", .episode, tmdb: "5")))
    }

    // MARK: A catalog title

    func test_aFilmNoServerHas_isAskedForOnce() async throws {
        server.respond("GET /movie/5", #"{"id":5,"title":"Heat"}"#)
        let request = try await request()
        await request.load(subject(catalog(5)), on: [media])
        XCTAssertTrue(request.canRequest)
        XCTAssertEqual(request.status, .notRequested)
        XCTAssertEqual(media.ownedRequests.first?.first?.externalIDs, ["tmdb": "5"])

        server.respond("GET /movie/5", #"{"id":5,"title":"Heat","mediaInfo":{"status":2}}"#)
        try await request.request()
        XCTAssertFalse(request.canRequest, "the button would ask twice")
        XCTAssertEqual(request.status, .waitingForApproval)
        let sent = try XCTUnwrap(server.requests.last { $0.httpMethod == "POST" }?.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: sent) as? [String: Any])
        XCTAssertEqual(body["mediaId"] as? Int, 5)
        XCTAssertEqual(body["mediaType"] as? String, "movie")
    }

    func test_aCopyOnAnyServer_isWatchedAndNotAskedFor() async throws {
        server.respond("GET /movie/5", #"{"id":5,"title":"Heat"}"#)
        let small = StubMediaProvider(id: "emby:small", kind: .emby)
        small.ownedItemsResult = [MediaFixtures.item("1", on: "emby:small", tmdb: "5")]
        let request = try await request()
        await request.load(subject(catalog(5)), on: [media, small])
        XCTAssertEqual(request.copies.map(\.ref.providerID), ["emby:small"])
        XCTAssertFalse(request.canRequest)
        XCTAssertTrue(request.places.isEmpty)
    }

    func test_nothingIsAskedOfAnyServer_withNowhereToSendARequest() async throws {
        let request = try await request(signedIn: false)
        try XCTSkipIf(request.isOffered, "a request link exists on this simulator")
        await request.load(subject(catalog(5)), on: [media])
        XCTAssertTrue(media.ownedRequests.isEmpty)
        XCTAssertTrue(server.requests.isEmpty)
        XCTAssertFalse(request.canRequest)
    }

    func test_aSilentRequestServer_offersNothing_andKeepsWhatItSaid() async throws {
        let request = try await request()
        await request.load(subject(catalog(5)), on: [media])
        XCTAssertFalse(request.canRequest)

        server.respond("GET /movie/6", #"{"id":6,"title":"Ran"}"#)
        await request.load(subject(catalog(6)), on: [media])
        XCTAssertTrue(request.canRequest)
        server.respond("GET /movie/6", status: 500)
        await request.load(subject(catalog(6)), on: [media])
        XCTAssertTrue(request.canRequest)
        await request.load(subject(catalog(5)), on: [media])
        XCTAssertFalse(request.canRequest, "another title's answer is not this one's")
    }

    // MARK: A server that is off

    func test_aServerThatIsOff_isNamed_andNothingIsAskedForUntilItAnswers() async throws {
        server.respond("GET /movie/5", #"{"id":5,"title":"Heat"}"#)
        let nas = StubMediaProvider(id: "emby:small", kind: .emby, displayName: "NAS")
        nas.ownedItemsError = URLError(.cannotConnectToHost)
        let request = try await request()
        await request.load(subject(catalog(5)), on: [media, nas])
        XCTAssertFalse(request.canRequest)
        XCTAssertTrue(request.places.isEmpty)
        XCTAssertTrue(try XCTUnwrap(request.unanswered).contains("NAS"))

        nas.ownedItemsError = nil
        await request.lookAgain()
        XCTAssertNil(request.unanswered)
        XCTAssertTrue(request.canRequest)
        XCTAssertFalse(request.isLooking)
    }

    func test_aCopyElsewhere_orARequestAlreadyMade_needsNoAnswerFromIt() async throws {
        let nas = StubMediaProvider(id: "emby:small", kind: .emby, displayName: "NAS")
        nas.ownedItemsError = MediaProviderError.unreachable
        server.respond("GET /movie/5", #"{"id":5,"title":"Heat"}"#)
        media.ownedItemsResult = [MediaFixtures.item("1", on: "emby:big", tmdb: "5")]
        let request = try await request()
        await request.load(subject(catalog(5)), on: [media, nas])
        XCTAssertEqual(request.copies.count, 1)
        XCTAssertNil(request.unanswered)

        try XCTSkipIf(!RequestLinks.shared.places.isEmpty, "a request link exists on this simulator")
        media.ownedItemsResult = []
        server.respond("GET /movie/6", #"{"id":6,"title":"Ran","mediaInfo":{"status":2}}"#)
        await request.load(subject(catalog(6)), on: [media, nas])
        XCTAssertNil(request.unanswered)
        XCTAssertEqual(request.status, .waitingForApproval)
    }

    func test_aRefusal_isAnAnswer() async throws {
        server.respond("GET /movie/5", #"{"id":5,"title":"Heat"}"#)
        media.ownedItemsError = MediaProviderError.unauthorized
        let request = try await request()
        await request.load(subject(catalog(5)), on: [media])
        XCTAssertNil(request.unanswered)
        XCTAssertTrue(request.canRequest)
    }

    func test_aServerThatNeverAnswers_isSilentToo() async {
        let slow = StubMediaProvider(id: "emby:slow", kind: .emby)
        let answers = await [media, slow].answers(within: .milliseconds(200)) { provider in
            if await provider.id == "emby:slow" { try await Task.sleep(for: .seconds(30)) }
            return []
        }
        XCTAssertEqual(answers.map { $0 == nil }, [false, true])
    }

    // MARK: The same answer on every page

    /// What the Requests pages go by.
    func test_aFilmOnOneServer_isNotAskedForAnywhere() async throws {
        let title = try XCTUnwrap(subject(catalog(5))?.title)
        let nas = StubMediaProvider(id: "emby:small", kind: .emby, displayName: "NAS")
        nas.ownedItemsResult = [MediaFixtures.item("1", on: "emby:small", tmdb: "5")]
        let look = await title.look(on: [media, nas])
        XCTAssertEqual(look.owners, ["NAS"])
        XCTAssertFalse(look.canRequest(title))
        XCTAssertTrue(look.places.isEmpty)
        let nowhere = await title.look(on: [media])
        XCTAssertTrue(nowhere.canRequest(title))
    }

    func test_whatAServerHas_saysWhereATitleStands() async throws {
        let film = try JSONDecoder.seerr(.movie, #"{"id":5,"title":"Heat","mediaInfo":{"status":3}}"#)
        XCTAssertEqual(SeerrTitle.Look().status(of: film), .approved)
        media.ownedItemsResult = [MediaFixtures.item("1", on: "emby:big", tmdb: "5")]
        let here = await film.look(on: [media])
        XCTAssertEqual(here.status(of: film), .available)

        // Sixteen episodes announced, eight of them out.
        let show = try JSONDecoder.seerr(.tv, #"{"id":7,"name":"Ted","seasons":[{"seasonNumber":1,"episodeCount":16},{"seasonNumber":2,"episodeCount":0}],"mediaInfo":{"status":3}}"#)
        XCTAssertEqual(SeerrTitle.Look(seasons: [1], episodes: [1: 8]).status(of: show), .partiallyAvailable)
        XCTAssertEqual(SeerrTitle.Look(seasons: [1], episodes: [1: 16]).status(of: show), .available)
        XCTAssertEqual(SeerrTitle.Look(seasons: [1]).status(of: show), .available, "a server that gives no count")
        XCTAssertEqual(SeerrTitle.Look(seasons: [3]).status(of: show), .approved, "none of what was asked for")
    }

    func test_aPageLeftOpen_goesFromTheRequestToTheCopy() async throws {
        server.respond("GET /movie/5", #"{"id":5,"title":"Heat","mediaInfo":{"status":3}}"#)
        let session = SeerrSession(defaults: defaults, transport: server.transport)
        try await session.signIn(address: "seerr.local:5055", method: .apiKey, user: "", secret: "key")
        let request = TitleRequest(session: session, pause: .milliseconds(5))
        var seen: [SeerrAvailability] = []
        await request.follow(subject(catalog(5)), on: [media]) {
            seen.append(request.status)
            if seen.count == 2 { media.ownedItemsResult = [MediaFixtures.item("1", on: "emby:big", tmdb: "5")] }
        }
        XCTAssertEqual(seen, [.approved, .approved, .notRequested])
        XCTAssertEqual(request.copies.map(\.ref.itemID), ["1"])
    }

    func test_aPlexCopyItsIdsDoNotFind_isFoundByItsName() async throws {
        let title = try XCTUnwrap(subject(catalog(5))?.title)
        let plex = StubMediaProvider(id: "plex:a", kind: .plex)
        plex.searchItems = [MediaFixtures.item("2", on: "plex:a", tmdb: "6", title: "Heat"),
                            MediaFixtures.item("1", on: "plex:a", tmdb: "5", title: "Heat")]
        let look = await title.look(on: [plex])
        XCTAssertEqual(look.copies.map(\.ref.itemID), ["1"], "the name alone is not enough")
    }

    /// plex.tv does not know every new title, and a Plex search can leave the ids out.
    func test_aPlexCopyThatComesWithoutIds_isFoundOnItsPage() async throws {
        let title = try XCTUnwrap(subject(catalog(5))?.title)
        let plex = StubMediaProvider(id: "plex:a", kind: .plex)
        plex.searchItems = [MediaFixtures.item("2", on: "plex:a", title: "Heat"), MediaFixtures.item("1", on: "plex:a", title: "Heat")]
        plex.detailResultFor = { ref in
            MediaFixtures.detail(MediaFixtures.item(ref.itemID, on: "plex:a", tmdb: ref.itemID == "1" ? "5" : "6", title: "Heat"))
        }
        let look = await title.look(on: [plex])
        XCTAssertEqual(look.copies.map(\.ref.itemID), ["1"])
    }

    func test_requestsAreNotForAManagedPlexProfile() async throws {
        let request = try await request()
        let manager = PlexUserProfileManager.shared, saved = manager.selectedUser
        defer {
            manager.selectedUser = saved
            for key in ["selectedPlexUserRestricted", "selectedPlexUserContentLimited"] where saved == nil {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        XCTAssertTrue(request.isOffered)
        manager.selectedUser = PlexHomeUser(id: 2, uuid: "u", title: "Kid", restricted: true)
        XCTAssertFalse(request.isOffered)
        XCTAssertTrue(RequestLinks.shared.places.isEmpty)
    }

    // MARK: A server chosen for requests

    private let nas = StubMediaProvider(id: "emby:small", kind: .emby, displayName: "NAS")

    private func choose(_ id: String) {
        let before = UserDefaults.standard.object(forKey: RequestTarget.key)
        addTeardownBlock { UserDefaults.standard.set(before, forKey: RequestTarget.key) }
        RequestTarget.choose(id)
    }

    func test_whatTheChosenServerLacks_isAskedFor_andWatchedElsewhere() async throws {
        choose("emby:small")
        server.respond("GET /movie/5", #"{"id":5,"title":"Heat"}"#)
        media.ownedItemsResult = [MediaFixtures.item("1", on: "emby:big", tmdb: "5")]
        let request = try await request()
        await request.load(subject(catalog(5)), on: [media, nas])
        XCTAssertTrue(request.canRequest)
        XCTAssertEqual(request.copies.map(\.ref.providerID), ["emby:big"])
        XCTAssertFalse(request.isOnlyWatched)

        nas.ownedItemsResult = [MediaFixtures.item("2", on: "emby:small", tmdb: "5")]
        await request.lookAgain()
        XCTAssertFalse(request.canRequest)
        XCTAssertTrue(request.isOnlyWatched)
    }

    func test_theFilmPageOfAnotherServer_asksForTheChosenOne() async throws {
        let film = MediaFixtures.item("1", on: "emby:big", .movie, tmdb: "5")
        XCTAssertNil(subject(film), "no server chosen")
        choose("emby:small")
        XCTAssertNil(subject(MediaFixtures.item("2", on: "emby:small", .movie, tmdb: "5")), "it has the film")
        media.ownedItemsResult = [film]
        server.respond("GET /movie/5", #"{"id":5,"title":"Heat"}"#)
        let request = try await request()
        await request.load(subject(film), on: [media, nas])
        XCTAssertTrue(request.canRequest)
        XCTAssertFalse(request.isMore)
        XCTAssertTrue(request.copies.isEmpty, "the page is that copy")

        server.respond("GET /movie/5", #"{"id":5,"title":"Heat","mediaInfo":{"status":3}}"#)
        try await request.request()
        XCTAssertFalse(request.canRequest)
        XCTAssertEqual(request.status, .approved)

        nas.ownedItemsResult = [MediaFixtures.item("2", on: "emby:small", tmdb: "5")]
        await request.lookAgain()
        XCTAssertEqual(request.status, .notRequested, "it has arrived")
        XCTAssertFalse(request.canRequest)
    }

    func test_onlyTheChosenServersSeasonsCount() async throws {
        choose("emby:small")
        respondShow()
        media.ownedItemsResult = [show]
        media.childrenByParent = ["9": (1...3).map { MediaFixtures.item("s\($0)", on: "emby:big", .season, season: $0) }]
        let request = try await request()
        await request.load(subject(show, seasons: [1, 2, 3]), on: [media, nas])
        XCTAssertEqual(request.seasons.map(\.seasonNumber), [1, 2, 3, 4], "it has nothing of the show")
        XCTAssertFalse(request.isMore)

        nas.ownedItemsResult = [MediaFixtures.item("4", on: "emby:small", .show, tmdb: "7", title: "Lost")]
        nas.childrenByParent = ["4": [MediaFixtures.item("s1", on: "emby:small", .season, season: 1)]]
        await request.lookAgain()
        XCTAssertEqual(request.seasons.map(\.seasonNumber), [2, 3])
        XCTAssertTrue(request.isMore)
    }

    func test_onlyTheChosenServerHoldsUpARequest() async throws {
        choose("emby:small")
        server.respond("GET /movie/5", #"{"id":5,"title":"Heat"}"#)
        media.ownedItemsError = MediaProviderError.unreachable
        let request = try await request()
        await request.load(subject(catalog(5)), on: [media, nas])
        XCTAssertTrue(request.canRequest)
        XCTAssertNil(request.unanswered)

        media.ownedItemsError = nil
        nas.ownedItemsError = MediaProviderError.unreachable
        await request.lookAgain()
        XCTAssertFalse(request.canRequest)
        XCTAssertTrue(try XCTUnwrap(request.unanswered).contains("NAS"))
    }

    func test_aChosenServerThatIsSignedOut_countsForNothing() async throws {
        choose("emby:gone")
        server.respond("GET /movie/5", #"{"id":5,"title":"Heat"}"#)
        let film = MediaFixtures.item("1", on: "emby:big", .movie, tmdb: "5")
        media.ownedItemsResult = [film]
        let request = try await request()
        await request.load(subject(catalog(5)), on: [media, nas])
        XCTAssertFalse(request.canRequest)
        await request.load(subject(film), on: [media, nas])
        XCTAssertFalse(request.canRequest)
    }

    // MARK: An IPTV title

    private func streamed(_ title: String, _ kind: MediaKind = .movie, tmdb: String? = nil, year: Int? = nil) -> MediaItem {
        let map = XtreamMapper(providerID: "iptv:home")
        return map.item(XtreamTitle(id: "1", name: title, sortName: XtreamService.withoutTag(title), year: year, poster: nil, backdrop: nil,
                                    rating: nil, added: 0, categories: [], container: "mkv", tmdb: tmdb, isAdult: false),
                        kind == .movie ? .films : .series)
    }

    private func respondColonies() {
        server.respond("GET /search", #"""
        {"page":1,"totalPages":1,"results":[
            {"id":62858,"mediaType":"tv","name":"Colony","firstAirDate":"2016-01-14"},
            {"id":146198,"mediaType":"movie","title":"The Colony","releaseDate":"2013-04-26"},
            {"id":1,"mediaType":"movie","title":"Colony","releaseDate":"2015-09-01"},
            {"id":2,"mediaType":"movie","title":"Colony","releaseDate":"2026-05-01"}]}
        """#)
        server.respond("GET /movie/2", #"{"id":2,"title":"Colony","releaseDate":"2026-05-01"}"#)
    }

    func test_aFilmOnlyASubscriptionHas_isAskedFor() async throws {
        server.respond("GET /movie/5", #"{"id":5,"title":"Heat"}"#)
        let request = try await request()
        await request.load(subject(streamed("FR - Heat", tmdb: "5")), on: [media])
        XCTAssertTrue(request.canRequest)
        XCTAssertTrue(request.copies.isEmpty)
        XCTAssertFalse(server.requests.contains { $0.url?.path().hasSuffix("/search") == true })
    }

    func test_aSubscriptionsFilmThatAServerHas_orThatWasAskedFor_isNot() async throws {
        server.respond("GET /movie/5", #"{"id":5,"title":"Heat"}"#)
        let request = try await request()
        // Found by the title's real name, which the panel's is not.
        let plex = StubMediaProvider(id: "plex:a", kind: .plex)
        plex.searchItems = [MediaFixtures.item("1", on: "plex:a", tmdb: "5", title: "Heat")]
        await request.load(subject(streamed("FR - Heat 4K", tmdb: "5")), on: [plex])
        XCTAssertEqual(request.copies.map(\.ref.itemID), ["1"])
        XCTAssertFalse(request.isRequestShown)

        server.respond("GET /movie/6", #"{"id":6,"title":"Ran","mediaInfo":{"status":2}}"#)
        await request.load(subject(streamed("Ran", tmdb: "6")), on: [media])
        XCTAssertFalse(request.isRequestShown)
        XCTAssertEqual(request.status, .waitingForApproval)
    }

    func test_aSubscriptionsSeasonsAreNotHere() async throws {
        respondShow()
        let request = try await request()
        await request.load(subject(streamed("Lost", .show, tmdb: "7"), seasons: [1, 2, 3]), on: [media])
        XCTAssertTrue(request.canRequest)
        XCTAssertEqual(request.seasons.map(\.seasonNumber), [1, 2, 3, 4])
    }

    func test_withNoTMDBID_theOneTitleOfThatNameAndYearIsMeant() async throws {
        respondColonies()
        let request = try await request()
        await request.load(subject(streamed("FR - Colony", year: 2026)), on: [media])
        XCTAssertEqual(request.title?.id, .init(type: .movie, tmdbID: 2))
        XCTAssertTrue(request.canRequest)
        XCTAssertTrue(request.choices.isEmpty)
    }

    func test_whenSeveralTitlesShareTheName_thePersonPicks() async throws {
        respondColonies()
        let request = try await request()
        await request.load(subject(streamed("FR - Colony")), on: [media])
        XCTAssertEqual(request.choices.map(\.nameAndYear), ["Colony (2015)", "Colony (2026)", "The Colony (2013)"])
        XCTAssertTrue(request.isRequestShown)
        XCTAssertFalse(request.canRequest, "nothing is asked for before the pick")
        XCTAssertTrue(media.ownedRequests.isEmpty)

        await request.choose(request.choices[1])
        XCTAssertTrue(request.choices.isEmpty)
        XCTAssertTrue(request.canRequest)
        try await request.request()
        let sent = try XCTUnwrap(server.requests.last { $0.httpMethod == "POST" }?.httpBody)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: sent) as? [String: Any])?["mediaId"] as? Int, 2)
    }

    func test_whatAPanelSaysOfTheFile_isNotPartOfTheName() {
        XCTAssertEqual(TitleFinder.withoutQuality("Colony [MULTI] 4K"), "Colony")
        XCTAssertEqual(TitleFinder.withoutQuality("Colony - VOSTFR"), "Colony")
        XCTAssertEqual(TitleFinder.withoutQuality("Mission: Impossible"), "Mission: Impossible")
        XCTAssertEqual(TitleFinder.withoutQuality("4K"), "4K")
    }

    // MARK: A show that is here

    func test_aShowIsAskedOnlyForTheSeasonsNoServerHas() async throws {
        respondShow()
        let request = try await request()
        await request.load(subject(show, seasons: [1]), on: [media])
        XCTAssertEqual(request.seasons.map(\.seasonNumber), [2, 3])
        XCTAssertTrue(request.canRequest)
        XCTAssertEqual(media.ownedRequests.count, 1, "a server may have been too slow for the page")

        await request.load(subject(show, seasons: [1, 2, 3]), on: [media])
        XCTAssertFalse(request.canRequest)
        XCTAssertEqual(request.status, .notRequested)
        XCTAssertEqual(media.ownedRequests.count, 1, "nothing is missing: no server is asked")
    }

    func test_aSeasonThePageDidNotList_isNotAskedFor() async throws {
        respondShow()
        let small = StubMediaProvider(id: "emby:small", kind: .emby)
        small.ownedItemsResult = [MediaFixtures.item("4", on: "emby:small", .show, tmdb: "7", title: "Lost")]
        small.childrenByParent = ["4": [MediaFixtures.item("s2", on: "emby:small", .season, season: 2)]]
        let request = try await request()
        await request.load(subject(show, seasons: [1]), on: [media, small])
        XCTAssertEqual(request.seasons.map(\.seasonNumber), [3])
    }

    func test_aShowsMissingSeasonsWaitForAServerThatIsOff() async throws {
        respondShow()
        let nas = StubMediaProvider(id: "emby:small", kind: .emby, displayName: "NAS")
        nas.ownedItemsError = MediaProviderError.unreachable
        let request = try await request()
        await request.load(subject(show, seasons: [1]), on: [media, nas])
        XCTAssertFalse(request.canRequest)
        XCTAssertTrue(try XCTUnwrap(request.unanswered).contains("NAS"))

        await request.load(subject(show, seasons: [1, 2, 3]), on: [media, nas])
        XCTAssertNil(request.unanswered, "nothing is missing, whatever it has")
    }

    func test_aShowSaysOnlyWhereItsMissingSeasonsStand() async throws {
        let request = try await request()
        // Season 1 is here. The request server's own state of the show says nothing of season 3.
        respondShow(mediaInfo: #"{"status":4,"seasons":[{"seasonNumber":1,"status":3}],"requests":[{"status":2,"seasons":[{"seasonNumber":3}]}]}"#)
        await request.load(subject(show, seasons: [1]), on: [media])
        XCTAssertEqual(request.seasons.map(\.seasonNumber), [2])
        XCTAssertEqual(request.status, .approved)

        respondShow(mediaInfo: #"{"status":4,"requests":[{"status":2,"seasons":[{"seasonNumber":3}]},{"status":1,"seasons":[{"seasonNumber":2}]}]}"#)
        await request.load(subject(show, seasons: [1]), on: [media])
        XCTAssertFalse(request.canRequest)
        XCTAssertEqual(request.status, .waitingForApproval)

        respondShow(mediaInfo: #"{"status":3,"seasons":[{"seasonNumber":1,"status":3}]}"#)
        await request.load(subject(show, seasons: [1]), on: [media])
        XCTAssertEqual(request.status, .notRequested, "a season that is here is not waited for")
    }
}

private extension JSONDecoder {
    static func seerr(_ type: SeerrMediaType, _ json: String) throws -> SeerrTitle {
        let decoder = JSONDecoder()
        decoder.userInfo[.seerrMediaType] = type
        return try decoder.decode(SeerrTitle.self, from: Data(json.utf8))
    }
}
