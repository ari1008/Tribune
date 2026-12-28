// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A server that takes requests for movies and shows: what the Requests page asks of it. A Seerr (`SeerrClient`) or a
/// Silo (`SiloRequests`). Both speak in the app's `Seerr…` models, whose ids are TMDB's, and fail with `SeerrError`.
nonisolated protocol RequestServer: Sendable {
    /// The curated lists it has, in page order.
    var shelves: [SeerrClient.Shelf] { get }
    func shelf(_ shelf: SeerrClient.Shelf) async throws -> [SeerrTitle]
    func search(_ text: String) async throws -> [SeerrTitle]
    /// The title page: a show's seasons are only known here.
    func title(_ id: SeerrTitle.ID) async throws -> SeerrTitle
    /// The person's own requests, newest first, without their titles: enough to see what has arrived.
    func requests(by user: Int) async throws -> [SeerrRequest]
    /// The person's own requests with their titles, newest first.
    func requested(by user: Int) async throws -> [RequestedTitle]
    /// Asks for a movie, or for the given seasons of a show.
    func request(_ id: SeerrTitle.ID, seasons: [Int]) async throws
    func cancel(requestID: Int) async throws
    /// Ends the sign-in on the server.
    func signOut() async
}

nonisolated struct RequestedTitle: Identifiable, Hashable, Sendable {
    let request: SeerrRequest
    let title: SeerrTitle
    var id: Int { request.id }
}
