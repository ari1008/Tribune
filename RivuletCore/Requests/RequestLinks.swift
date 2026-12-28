// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation
import Observation

/// Where a server's owner takes requests when no request app may be used for it: a Discord channel, or any web page.
/// One link per Emby server, set by the first person. An invitation can open a private place, so the links travel in
/// iCloud's encrypted vault with the sign-ins, never in the key-value store.
@Observable @MainActor
final class RequestLinks {
    static let shared = RequestLinks()
    /// "url" and "server" keep it out of a diagnostics report.
    nonisolated static let storageKey = "serverRequestURLs"
    static let syncKind = "requestlink"

    /// A server that takes its requests at a link.
    struct Place: Identifiable, Hashable {
        /// The server's provider id.
        let id: String
        let serverName: String
        let url: URL

        var isDiscord: Bool { RequestLinks.isDiscord(url) }
        var title: String {
            isDiscord ? String(localized: "Ask on Discord for \(serverName)") : String(localized: "Ask for It on \(serverName)")
        }
    }

    private var links: [String: String]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        links = defaults.dictionary(forKey: Self.storageKey) as? [String: String] ?? [:]
    }

    func link(for server: String) -> URL? { links[server].flatMap(URL.init) }

    /// The signed-in servers with a link, for whoever may ask for films.
    var places: [Place] {
        // Read first, so a view asking follows the links.
        let links = links
        guard Self.isForWhoIsHere else { return [] }
        return EmbySession.accounts.compactMap { server in
            links[server.providerID].flatMap(URL.init).map { Place(id: server.providerID, serverName: server.serverName, url: $0) }
        }
    }

    /// Requests are neither for a child nor for a managed Plex profile: it sees Plex alone, so what another server has would
    /// look missing.
    static var isForWhoIsHere: Bool { ViewerStore.shared.childAge == nil && !PlexUserProfileManager.shared.isRestrictedProfile }

    /// Whether there is somewhere to ask for a title: a request server, or a server's own link.
    static var isRequestingOffered: Bool {
        // Both read, so a view asking follows either.
        let hasPlaces = !shared.places.isEmpty
        return SeerrSession.shared.isOffered || hasPlaces
    }

    /// False when the text is no link. An empty one takes the link away, on the other devices too.
    @discardableResult
    func set(_ text: String, for server: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = Self.url(from: text)
        guard text.isEmpty || url != nil else { return false }
        guard links[server] != url?.absoluteString else { return true }
        save(url, for: server)
        if url == nil {
            CloudSync.shared.signedOut(accountID: Self.syncID(server), identity: nil, scope: .everywhere)
        } else {
            CloudSync.shared.accountsChanged()
        }
        return true
    }

    private func save(_ url: URL?, for server: String) {
        links[server] = url?.absoluteString
        if links.isEmpty { defaults.removeObject(forKey: Self.storageKey) } else { defaults.set(links, forKey: Self.storageKey) }
    }

    /// A web page, or Discord's own scheme. "discord.gg/abc" is taken as typed.
    nonisolated static func url(from text: String) -> URL? {
        guard !text.contains(where: \.isWhitespace),
              let url = URL(string: text.contains("://") ? text : "https://\(text)"),
              let scheme = url.scheme?.lowercased(), ["https", "http", "discord"].contains(scheme),
              let host = url.host(), scheme == "discord" || host.contains(".") else { return nil }
        return url
    }

    nonisolated static func isDiscord(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() != "discord" else { return true }
        let host = url.host()?.lowercased() ?? ""
        return ["discord.gg", "discord.com", "discordapp.com"].contains { host == $0 || host.hasSuffix(".\($0)") }
    }

    /// What to paste in the channel: the title, its year and its TMDB page.
    nonisolated static func message(title: String, year: String?, tmdbID: Int, isMovie: Bool) -> String {
        [title, year.map { "(\($0))" }].compactMap(\.self).joined(separator: " ")
            + "\nhttps://www.themoviedb.org/\(isMovie ? "movie" : "tv")/\(tmdbID)"
    }

    // MARK: iCloud

    static func syncID(_ server: String) -> String { "\(syncKind):\(server)" }

    var syncKind: SyncedAccountKind {
        SyncedAccountKind(
            kind: Self.syncKind, updatesInPlace: true,
            export: { [self] in
                links.sorted { $0.key < $1.key }.map { server, link in
                    AccountExport(id: Self.syncID(server), kind: Self.syncKind, identity: nil, body: SyncBodies.encode(["url": link]))
                }
            },
            adopt: { [self] entry in
                guard let server = Self.server(of: entry), let url = SyncBodies.decode([String: String].self, entry.body)?["url"].flatMap(Self.url)
                else { return .refused }
                save(url, for: server)
                return .adopted
            },
            remove: { [self] entry in Self.server(of: entry).map { save(nil, for: $0) } })
    }

    private static func server(of entry: SyncedAccounts.Entry) -> String? {
        entry.id.hasPrefix("\(syncKind):") ? String(entry.id.dropFirst(syncKind.count + 1)) : nil
    }
}
