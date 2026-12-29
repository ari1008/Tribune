// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// What a Silo sign-in keeps: the token that opens a new session (30 days, renewed at each use) and the profile that
/// asks. The password is never kept.
nonisolated struct SiloSignIn: Codable, Equatable, Sendable {
    let refreshToken: String
    let profileID: String
}

/// Hands out the short-lived access token of one Silo sign-in, opening a new one when the last was refused. Calls made
/// together share one renewal.
actor SiloAccess {
    typealias Renew = @Sendable (SiloSignIn) async throws -> (access: String, signIn: SiloSignIn)

    private var signIn: SiloSignIn
    private var access: String?
    private var renewal: Task<String, any Error>?
    /// Told the sign-in that was replaced, then its successor.
    private let renewed: @Sendable (SiloSignIn, SiloSignIn) async -> Void

    init(_ signIn: SiloSignIn, access: String? = nil, renewed: @escaping @Sendable (SiloSignIn, SiloSignIn) async -> Void = { _, _ in }) {
        self.signIn = signIn
        self.access = access
        self.renewed = renewed
    }

    /// `refused` is a token the server no longer takes.
    func token(insteadOf refused: String? = nil, renew: @escaping Renew) async throws -> String {
        if let access, access != refused { return access }
        if let renewal { return try await renewal.value }
        let task = Task { try await open(renew) }
        renewal = task
        defer { renewal = nil }
        return try await task.value
    }

    private func open(_ renew: Renew) async throws -> String {
        let old = signIn
        let new = try await renew(old)
        (access, signIn) = (new.access, new.signIn)
        if new.signIn != old { await renewed(old, new.signIn) }
        return new.access
    }
}

/// Requests on a Silo server, through its own API (`/api/v2`, on its main address, not the one for Jellyfin apps).
/// Its answers become the app's `Seerr…` models. Measured on the server built from its main branch on 2026-12-27.
nonisolated struct SiloRequests: RequestServer {
    let baseURL: URL
    /// Nil until signed in.
    var profileID: String?
    var access: SiloAccess?
    var transport: SeerrClient.Transport = { try await SeerrClient.session.data(for: $0) }

    // MARK: - Sign in

    /// The Silo at the address typed: there, at the root of its host, or on Silo's own port when the address was the one
    /// for Jellyfin apps.
    static func find(_ typed: URL, transport: @escaping SeerrClient.Transport) async throws -> SiloRequests {
        nonisolated struct Identity: Decodable { let serverId: String }
        let address = JellyfinSession.normalizedServerURL(typed)
        var addresses = [address]
        if !address.path().isEmpty, let root = URL(string: "/", relativeTo: address)?.absoluteURL { addresses.append(root) }
        if let own = SiloPorts.own(for: address) { addresses.append(own) }
        var failure = SeerrError.notSilo
        for (index, address) in addresses.enumerated() {
            let silo = SiloRequests(baseURL: address, transport: { request in
                var request = request
                // Only the address typed gets the time a slow server needs.
                if index > 0 { request.timeoutInterval = 8 }
                return try await transport(request)
            })
            do {
                let path = "system/identity"
                let (data, response) = try await silo.raw("GET", path)
                guard response.statusCode == 200, (try? decode(Identity.self, data)) != nil else { continue }
                // A redirect to HTTPS would turn a later POST into a GET.
                let base = SeerrClient.base(of: response.url, removing: "/" + api + path) ?? address
                return SiloRequests(baseURL: base, transport: transport)
            } catch let error as SeerrError {
                if index == 0 { failure = error }
            }
        }
        throw failure
    }

    struct SignedIn: Sendable {
        let userID: Int
        let userName: String
        let signIn: SiloSignIn
        let accessToken: String
    }

    /// `user` may name a profile, as in Silo's Jellyfin sign-in: "account#Profile".
    func signIn(user: String, password: String) async throws -> SignedIn {
        nonisolated struct Session: Decodable {
            struct User: Decodable { let id: String; let username: String }
            let accessToken: String
            let refreshToken: String
            let user: User
        }
        nonisolated struct Profiles: Decodable { let items: [Profile] }

        func open(_ name: String) async throws -> Session {
            let (data, response) = try await raw("POST", "auth/login", body: ["username": name, "password": password])
            switch response.statusCode {
            case 200: return try Self.decode(Session.self, data)
            case 401: throw SeerrError.wrongCredentials
            case 403: throw SeerrError.signInDisabled
            default: throw SeerrError.server(nil)
            }
        }

        let split = user.lastIndex(of: "#")
        var profileName = split.map { String(user[user.index(after: $0)...]) }
        let session: Session
        do {
            session = try await open(split.map { String(user[..<$0]) } ?? user)
        } catch SeerrError.wrongCredentials where split != nil {
            // An account whose own name has a "#".
            session = try await open(user)
            profileName = nil
        }
        let (data, response) = try await raw("GET", "profiles", token: session.accessToken)
        guard response.statusCode == 200 else { throw Self.failure(data, response) }
        let profiles = try Self.decode(Profiles.self, data).items
        let profile = try Self.profile(named: profileName, of: profiles)
        return SignedIn(userID: Int(session.user.id) ?? 0, userName: profiles.count > 1 ? profile.name : session.user.username,
                        signIn: SiloSignIn(refreshToken: session.refreshToken, profileID: profile.id),
                        accessToken: session.accessToken)
    }

    struct Profile: Decodable, Sendable {
        let id: String
        let name: String
        let hasPin: Bool?
        let isPrimary: Bool?
    }

    /// The profile named; without a name the account's main one, or the first that asks for no PIN.
    static func profile(named name: String?, of profiles: [Profile]) throws -> Profile {
        if let name {
            guard let named = profiles.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
                throw SeerrError.wrongCredentials
            }
            guard named.hasPin != true else { throw SeerrError.profileLocked }
            return named
        }
        let open = profiles.filter { $0.hasPin != true }
        guard let profile = open.first(where: { $0.isPrimary == true }) ?? open.first else { throw SeerrError.profileLocked }
        return profile
    }

    /// Whether this person can request here; throws the reason when not.
    func checkTakesRequests() async throws {
        nonisolated struct Status: Decodable { let allowed: Bool; let requestsEnabled: Bool }
        let status: Status = try await get("requests/status")
        guard status.requestsEnabled else { throw SeerrError.requestsOff }
        guard status.allowed else { throw SeerrError.notAllowed }
    }

    func signOut() async { _ = try? await send("POST", "auth/logout") }

    // MARK: - Titles

    /// Silo has no list of upcoming shows.
    var shelves: [SeerrClient.Shelf] { [.trending, .popularMovies, .popularShows, .upcomingMovies] }

    func shelf(_ shelf: SeerrClient.Shelf) async throws -> [SeerrTitle] {
        switch shelf {
        case .trending:
            // Two lists in Silo: one of each in turn.
            async let movies = section("trending_movies"), shows = section("trending_series")
            let (first, second) = try await (movies, shows)
            return (0..<max(first.count, second.count)).flatMap { index in
                [first, second].compactMap { $0.indices.contains(index) ? $0[index] : nil }
            }
        case .popularMovies: return try await section("popular_movies")
        case .popularShows: return try await section("popular_series")
        case .upcomingMovies: return try await section("upcoming_movies")
        case .upcomingShows: return []
        }
    }

    private func section(_ key: String) async throws -> [SeerrTitle] {
        let page: SiloTitlePage = try await get("requests/discover/\(key)")
        return page.titles
    }

    func search(_ text: String) async throws -> [SeerrTitle] {
        let page: SiloTitlePage = try await get("requests/search", ["q": text])
        return page.titles
    }

    func title(_ id: SeerrTitle.ID) async throws -> SeerrTitle {
        let title: SiloTitle = try await get("requests/detail/\(id.type.siloName)/\(id.tmdbID)")
        guard let title = title.asSeerr else { throw SeerrError.server(nil) }
        return title
    }

    // MARK: - Requests

    func requests(by user: Int) async throws -> [SeerrRequest] { try await requested(by: user).map(\.request) }

    /// Silo answers with the account's own, whoever `user` is.
    func requested(by user: Int) async throws -> [RequestedTitle] {
        nonisolated struct Mine: Decodable { let items: [SiloRequest] }
        let mine: Mine = try await get("requests/mine", ["limit": "50"])
        return mine.items.compactMap(\.requested)
    }

    func request(_ id: SeerrTitle.ID, seasons: [Int]) async throws {
        nonisolated struct Body: Encodable {
            let media_type: String
            let tmdb_id: Int
            let title: String
            let year: Int?
            let seasons: [Int]?
        }
        // Silo wants the title's name along with its id.
        let title = try await title(id)
        let (data, response) = try await send("POST", "requests", body: Body(
            media_type: id.type.siloName, tmdb_id: id.tmdbID, title: title.title, year: title.year.flatMap(Int.init),
            seasons: id.type == .tv ? seasons : nil))
        switch response.statusCode {
        case 201: return
        case 429: throw SeerrError.quotaReached
        default: throw Self.failure(data, response)
        }
    }

    func cancel(requestID: Int) async throws {
        let (data, response) = try await send("POST", "requests/\(requestID)/cancel", body: [String: String]())
        guard response.statusCode == 200 else { throw Self.failure(data, response) }
    }

    // MARK: - Transport

    private static let api = "api/v2/"

    private func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        let (data, response) = try await send("GET", path, query: query)
        guard response.statusCode == 200 else { throw Self.failure(data, response) }
        return try Self.decode(T.self, data)
    }

    /// Signed in; a refused access token is replaced once.
    private func send(_ method: String, _ path: String, query: [String: String] = [:],
                      body: (any Encodable & Sendable)? = nil) async throws -> (Data, HTTPURLResponse) {
        guard let access else { throw SeerrError.signedOut }
        let token = try await access.token(renew: renew)
        let answer = try await raw(method, path, query: query, body: body, token: token)
        guard answer.1.statusCode == 401 else { return answer }
        let next = try await access.token(insteadOf: token, renew: renew)
        return try await raw(method, path, query: query, body: body, token: next)
    }

    @Sendable private func renew(_ signIn: SiloSignIn) async throws -> (access: String, signIn: SiloSignIn) {
        nonisolated struct Tokens: Decodable { let accessToken: String; let refreshToken: String? }
        let (data, response) = try await raw("POST", "auth/refresh", body: ["refresh_token": signIn.refreshToken])
        guard response.statusCode == 200 else {
            throw [401, 403].contains(response.statusCode) ? SeerrError.signedOut : SeerrError.server(nil)
        }
        let tokens = try Self.decode(Tokens.self, data)
        return (tokens.accessToken, SiloSignIn(refreshToken: tokens.refreshToken ?? signIn.refreshToken, profileID: signIn.profileID))
    }

    private func raw(_ method: String, _ path: String, query: [String: String] = [:],
                     body: (any Encodable & Sendable)? = nil, token: String? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: SeerrClient.url(TailnetRoutes.shared.route(baseURL), path, query, api: Self.api))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let profileID { request.setValue(profileID, forHTTPHeaderField: "X-Profile-Id") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        do {
            let (data, response) = try await transport(request)
            guard let response = response as? HTTPURLResponse else { throw SeerrError.unreachable }
            return (data, response)
        } catch let error as URLError {
            throw SeerrError.transport(error)
        }
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do { return try decoder.decode(type, from: data) } catch { throw SeerrError.server(nil) }
    }

    /// Silo names each failure by a `type` address whose last part says what it is.
    private static func failure(_ data: Data, _ response: HTTPURLResponse) -> SeerrError {
        nonisolated struct Problem: Decodable { let type: String?; let detail: String? }
        let problem = try? JSONDecoder().decode(Problem.self, from: data)
        switch response.statusCode {
        case 401: return .signedOut
        case 403: return .notAllowed
        case 409 where problem?.type?.hasSuffix("/capability_disabled") == true: return .requestsOff
        case 409: return .alreadyRequested
        default: return .server(problem?.detail)
        }
    }
}

// MARK: - What Silo answers

private nonisolated extension SeerrMediaType {
    var siloName: String { self == .movie ? "movie" : "series" }

    init?(silo: String) {
        switch silo {
        case "movie": self = .movie
        case "series": self = .tv
        default: return nil
        }
    }
}

/// Where a request stands in Silo. A value this app doesn't know is on its way.
private nonisolated enum SiloState: String {
    case pending, approved, processing, partiallyAvailable = "partially_available", available, declined, failed, cancelled

    /// The title's, while this request is its last word; nil once the request is over.
    var mediaStatus: SeerrMediaStatus? {
        switch self {
        case .pending: .pending
        case .approved, .processing: .processing
        case .partiallyAvailable: .partiallyAvailable
        case .available: .available
        case .declined, .failed, .cancelled: nil
        }
    }

    var requestStatus: SeerrRequestStatus {
        switch self {
        case .pending: .pending
        case .approved, .processing, .partiallyAvailable, .cancelled: .approved
        case .available: .completed
        case .declined: .declined
        case .failed: .failed
        }
    }
}

/// A title in Silo's lists, its search and its detail page.
nonisolated struct SiloTitle: Decodable, Sendable {
    struct Request: Decodable, Sendable {
        let state: String?
        let requestable: Bool
        let reason: String?
    }

    struct Season: Decodable, Sendable {
        let seasonNumber: Int
        let name: String?
        let episodeCount: Int?
        let availability: String?
        let requested: Bool?
    }

    let mediaType: String
    let tmdbId: Int
    let title: String?
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: String?
    let year: Int?
    let voteAverage: Double?
    let runtime: Int?
    let genres: [String]?
    let availability: String?
    let request: Request?
    let seasons: [Season]?

    /// Nil for a kind of title this app doesn't request.
    var asSeerr: SeerrTitle? {
        guard let type = SeerrMediaType(silo: mediaType) else { return nil }
        let status: SeerrMediaStatus? = switch availability {
        case "available": .available
        case "partial": .partiallyAvailable
        default: (request?.state).flatMap { (SiloState(rawValue: $0) ?? .processing).mediaStatus }
        }
        // An announced season has no episode yet: nothing to ask for.
        let known = (seasons ?? []).filter { $0.episodeCount != 0 }
        return SeerrTitle(
            id: .init(type: type, tmdbID: tmdbId), title: title ?? "", overview: overview, posterPath: posterPath,
            backdropPath: backdropPath, releaseDate: releaseDate ?? year.map(String.init), voteAverage: voteAverage, runtime: runtime,
            genres: genres ?? [],
            seasons: known.map { .init(seasonNumber: $0.seasonNumber, name: $0.name, episodeCount: $0.episodeCount) },
            mediaInfo: SeerrMediaInfo(tmdbId: tmdbId, status: status?.rawValue, seasons: known.compactMap(Self.covered), requests: nil),
            // Over the limit, the button stays and the server's refusal says why.
            takesRequests: request.map { $0.requestable || $0.reason == "quota_exceeded" } ?? true)
    }

    /// A season in the library whole, or asked for. Silo takes a request for one that lacks episodes.
    private static func covered(_ season: Season) -> SeerrMediaInfo.Season? {
        if season.availability == "available" {
            return .init(seasonNumber: season.seasonNumber, status: SeerrMediaStatus.available.rawValue)
        }
        guard season.requested == true else { return nil }
        return .init(seasonNumber: season.seasonNumber, status: SeerrMediaStatus.processing.rawValue)
    }
}

/// A page of a list. An entry that can't be read is left out.
private nonisolated struct SiloTitlePage: Decodable {
    private struct Entry: Decodable {
        let title: SeerrTitle?
        init(from decoder: Decoder) throws { title = (try? SiloTitle(from: decoder))?.asSeerr }
    }

    let titles: [SeerrTitle]

    private enum Keys: String, CodingKey { case results }

    init(from decoder: Decoder) throws {
        titles = try decoder.container(keyedBy: Keys.self).decode([Entry].self, forKey: .results).compactMap(\.title)
    }
}

/// One request, which names its title itself.
private nonisolated struct SiloRequest: Decodable {
    let id: String
    let mediaType: String
    let tmdbId: Int
    let title: String?
    let year: Int?
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    let state: String
    let seasons: [Int]?
    let createdAt: String?

    /// Nil for one that was taken back.
    var requested: RequestedTitle? {
        let state = SiloState(rawValue: state) ?? .processing
        guard state != .cancelled, let id = Int(id), let type = SeerrMediaType(silo: mediaType) else { return nil }
        let request = SeerrRequest(
            id: id, status: state.requestStatus.rawValue, type: type,
            media: .init(tmdbId: tmdbId, status: state.mediaStatus?.rawValue),
            seasons: seasons?.map { .init(seasonNumber: $0) }, createdAt: createdAt, requestedBy: nil)
        return RequestedTitle(request: request, title: SeerrTitle(
            id: request.titleID, title: title ?? "", overview: overview, posterPath: posterPath, backdropPath: backdropPath,
            releaseDate: year.map(String.init), voteAverage: nil, runtime: nil, genres: [], seasons: [],
            mediaInfo: SeerrMediaInfo(tmdbId: tmdbId, status: state.mediaStatus?.rawValue, seasons: nil, requests: nil),
            takesRequests: true))
    }
}
