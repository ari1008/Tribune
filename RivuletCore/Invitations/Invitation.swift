// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation

/// What an invitation's QR code says: the home's servers and how to sign in to each. Never a password, a token, a
/// client secret or an IPTV subscription: anyone who sees the code can read it. The format is in
/// Docs/INVITATION_FORMAT.md, for Rivulet on Android too.
nonisolated struct Invitation: Equatable, Sendable {
    struct Server: Equatable, Sendable, Identifiable {
        static let kinds: [MediaProviderKind] = [.plex, .emby, .jellyfin, .silo]

        var kind: MediaProviderKind
        var id: String
        var name: String
        /// Where to sign in, with a name and a password. Nil for Plex: the person signs in to plex.tv with their own
        /// account, which knows the server's addresses once it was shared with them.
        var url: URL?
        var user: String?
        /// The machine's name in the home's Tailscale network, where the server is only reached that way.
        var tailscale: String?

        var providerID: String { "\(kind.rawValue):\(id)" }
    }

    enum Problem: Error {
        case notAnInvitation
        /// Written by a version of the app that says things this one doesn't know.
        case needsNewerApp
    }

    /// Who it is for, as the home calls them.
    var name: String?
    var servers: [Server]
    /// The home's app registrations at Trakt and Simkl (`TrackingApps`): client IDs only, which open nothing.
    var clients: [TrackingService: String] = [:]

    static let host = "invite"
    private static let version = 1
    /// Far more than a home has, far less than a code made to harm could hold.
    private static let mostServers = 10

    private struct Body: Codable {
        struct Server: Codable {
            var kind: String?
            var id: String?
            var name: String?
            var url: String?
            var user: String?
            var tailscale: String?
        }
        var v: Int
        var name: String?
        var servers: [Server]?
        var clients: [String: String]?
    }

    // MARK: The link in the code

    var link: String {
        let body = Body(v: Self.version, name: name, servers: servers.map {
            Body.Server(kind: $0.kind.rawValue, id: $0.id, name: $0.name, url: $0.url?.absoluteString, user: $0.user, tailscale: $0.tailscale)
        }, clients: clients.isEmpty ? nil : Dictionary(uniqueKeysWithValues: clients.map { ($0.rawValue, $1) }))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(body)) ?? Data()
        let text = data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: "="))
        return "\(RivuletLink.scheme)://\(Self.host)?d=\(text)"
    }

    init(name: String? = nil, servers: [Server], clients: [TrackingService: String] = [:]) {
        self.name = name
        self.servers = servers
        self.clients = clients
    }

    /// Whether the link means to be an invitation, readable or not.
    static func isInvitation(_ url: URL) -> Bool {
        url.scheme?.lowercased() == RivuletLink.scheme && url.host()?.lowercased() == host
    }

    init(link: String) throws(Problem) {
        guard link.count < 8000, let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)), Self.isInvitation(url),
              var text = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "d" })?.value
        else { throw .notAnInvitation }
        text = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        guard let data = Data(base64Encoded: text) else { throw .notAnInvitation }
        struct Version: Decodable { let v: Int }
        guard let version = try? JSONDecoder().decode(Version.self, from: data).v, version > 0 else { throw .notAnInvitation }
        guard version <= Self.version else { throw .needsNewerApp }
        guard let body = try? JSONDecoder().decode(Body.self, from: data) else { throw .notAnInvitation }

        name = body.name.flatMap(Self.shown)
        servers = []
        for server in (body.servers ?? []).prefix(Self.mostServers) {
            // A kind this version doesn't know leaves the others usable.
            guard let kind = server.kind.flatMap(MediaProviderKind.init(rawValue:)), Server.kinds.contains(kind),
                  let id = server.id.flatMap(Self.shown), !servers.contains(where: { $0.kind == kind && $0.id == id }) else { continue }
            var read = Server(kind: kind, id: id, name: server.name.flatMap(Self.shown) ?? kind.displayName,
                              tailscale: server.tailscale.flatMap(Self.shown))
            if kind != .plex {
                // Not repaired like a typed one: whoever made the code had it checked.
                guard let text = server.url, text.lowercased().hasPrefix("http://") || text.lowercased().hasPrefix("https://"),
                      let url = Self.address(text), let user = server.user.flatMap(Self.shown) else { continue }
                (read.url, read.user) = (url, user)
            }
            servers.append(read)
        }
        for (service, clientID) in body.clients ?? [:] {
            guard let service = TrackingService(rawValue: service), (8...200).contains(clientID.count),
                  clientID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { continue }
            clients[service] = clientID
        }
        guard !servers.isEmpty else { throw .notAnInvitation }
    }

    // MARK: Checks

    /// A server's address fit for an invitation, typed or scanned; nil when it is none, or means the device itself.
    /// A name or password written in it goes: it would be in the code, and can disguise where it leads.
    static func address(_ text: String) -> URL? {
        guard text.count < 500, let typed = URL(string: sanitizeURL(text)),
              var parts = URLComponents(url: EmbySession.normalizedServerURL(typed), resolvingAgainstBaseURL: false),
              ["http", "https"].contains(parts.scheme?.lowercased()), let host = parts.host?.lowercased(), !host.isEmpty,
              host != "localhost", !host.hasPrefix("127."), !["::1", "[::1]", "0.0.0.0"].contains(host) else { return nil }
        parts.user = nil
        parts.password = nil
        return parts.url
    }

    /// A name on one line, without the characters that hide or turn round what follows them; nil when nothing is left.
    private static func shown(_ text: String) -> String? {
        let kept = String(String.UnicodeScalarView(text.unicodeScalars.filter {
            ![.control, .format, .lineSeparator, .paragraphSeparator, .privateUse].contains($0.properties.generalCategory)
        }))
        let trimmed = kept.trimmingCharacters(in: .whitespaces).prefix(200)
        return trimmed.isEmpty ? nil : String(trimmed)
    }
}
