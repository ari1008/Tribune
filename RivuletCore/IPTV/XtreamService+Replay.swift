// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// An address of an XC panel, taken apart: `<server>/live/<user>/<pass>/<id>.<ext>`, or "movie" or "series" for "live".
/// Playlists often leave "live" out.
nonisolated struct XtreamStream: Equatable, Sendable {
    let account: XtreamAccount
    let id: String

    init?(live: URL) {
        guard var components = URLComponents(url: live, resolvingAgainstBaseURL: false) else { return nil }
        var path = components.percentEncodedPath.split(separator: "/").map(String.init)
        guard path.count >= 3, let file = path.popLast(), let password = path.popLast()?.removingPercentEncoding,
              let user = path.popLast()?.removingPercentEncoding, let id = file.split(separator: ".").first else { return nil }
        if let kind = path.last, ["live", "movie", "series"].contains(kind) { path.removeLast() }
        components.percentEncodedPath = path.map { "/" + $0 }.joined()
        components.query = nil
        guard let server = components.url else { return nil }
        account = XtreamAccount(server: server, username: user, password: password)
        self.id = String(id)
    }
}

extension XtreamService {
    /// The channel's own listings, which go as far back as its archive. The panel's guide file rarely does.
    func fetchListings(streamId: String, channelId: String) async throws -> [UnifiedProgram] {
        let reply = try await json(endpoint("player_api.php", query: [
            URLQueryItem(name: "action", value: "get_simple_data_table"), URLQueryItem(name: "stream_id", value: streamId),
        ]))
        return Self.listings(from: reply, channelId: channelId)
    }

    /// Oldest first. Where the panel marks what it still has, only that is kept, with what is not over.
    nonisolated static func listings(from json: Any, channelId: String, now: Date = Date()) -> [UnifiedProgram] {
        let entries = (json as? [String: Any])?["epg_listings"] as? [[String: Any]] ?? []
        let marksArchive = entries.contains { int($0["has_archive"]) == 1 }
        var starts = Set<Date>()
        return entries.compactMap { entry -> UnifiedProgram? in
            guard let start = date(entry["start_timestamp"]), let end = date(entry["stop_timestamp"]), end > start,
                  let title = text(entry["title"]), !marksArchive || end > now || int(entry["has_archive"]) == 1,
                  starts.insert(start).inserted else { return nil }
            return UnifiedProgram(id: "\(channelId):\(Int(start.timeIntervalSince1970))", channelId: channelId, title: title,
                                  description: text(entry["description"]), startTime: start, endTime: end)
        }
        .sorted { $0.startTime < $1.startTime }
    }

    private nonisolated static func date(_ value: Any?) -> Date? {
        int(value).flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
    }

    /// Panels send these in base64; a few send them as they are.
    private nonisolated static func text(_ value: Any?) -> String? {
        guard let raw = string(value) else { return nil }
        guard let data = Data(base64Encoded: raw), let decoded = String(data: data, encoding: .utf8) else { return raw }
        return string(decoded)
    }
}
