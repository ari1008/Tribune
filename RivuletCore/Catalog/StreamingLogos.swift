// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// The services' square logos, from TMDB's list of providers: one request, kept a month. With no key
/// nothing is asked and a tile shows the service's name.
@MainActor
final class StreamingLogos: ObservableObject {
    static let shared = StreamingLogos()

    typealias Fetch = @Sendable () async throws -> Data

    private nonisolated struct Saved: Codable, Sendable {
        let paths: [StreamingPlatform: String]
        let fetchedAt: Date
    }

    private static let maxAge: TimeInterval = 30 * 24 * 3600

    /// By service; empty until read.
    @Published private(set) var urls: [StreamingPlatform: URL] = [:]
    private let file: URL
    private let available: () -> Bool
    private let fetch: Fetch
    private var loading: Task<Void, Never>?
    private var isFresh = false

    init(file: URL = .cachesDirectory.appending(path: "StreamingLogos.json"),
         available: @escaping () -> Bool = { TMDBCredential.current != nil },
         fetch: @escaping Fetch = {
             try await TMDBTransport.data("tmdb/watch_provider_list/movie", query: [], session: TMDBTransport.makeSession())
         }) {
        self.file = file
        self.available = available
        self.fetch = fetch
    }

    /// Asks again on the next call after a failure.
    func load() async {
        guard available(), !isFresh else { return }
        if let loading { return await loading.value }
        let task = Task { await read() }
        loading = task
        await task.value
        loading = nil
    }

    private func read() async {
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        if let saved {
            show(saved.paths)
            isFresh = Date.now.timeIntervalSince(saved.fetchedAt) < Self.maxAge
        }
        guard !isFresh, let data = try? await fetch(), let paths = try? Self.paths(in: data), !paths.isEmpty else { return }
        isFresh = true
        show(paths)
        try? JSONEncoder().encode(Saved(paths: paths, fetchedAt: .now)).write(to: file, options: .atomic)
    }

    private func show(_ paths: [StreamingPlatform: String]) {
        let found = paths.compactMapValues { URL(string: "https://image.tmdb.org/t/p/w500\($0)") }
        if found != urls { urls = found }
    }

    /// Each service's logo path. Plans and resellers have logos of their own, so the shortest name wins:
    /// "Netflix" before "Netflix Standard with Ads".
    nonisolated static func paths(in data: Data) throws -> [StreamingPlatform: String] {
        struct Reply: Decodable {
            struct Provider: Decodable {
                let name: String
                let logo: String?
                enum CodingKeys: String, CodingKey { case name = "provider_name", logo = "logo_path" }
            }
            let results: [Provider]
        }
        let providers = try JSONDecoder().decode(Reply.self, from: data).results
            .filter { $0.logo?.hasPrefix("/") == true }
            .sorted { $0.name.count < $1.name.count }
        return StreamingPlatform.allCases.reduce(into: [:]) { paths, platform in
            paths[platform] = providers.first { platform.isProvider($0.name) }?.logo
        }
    }
}
