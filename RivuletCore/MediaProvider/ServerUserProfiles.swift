// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation

/// How a switch to a saved Jellyfin, Silo or Emby user ended. The user's token is tried before anything changes.
enum ServerUserSwitchResult: Equatable {
    case switched
    /// Already the active user: nothing to do.
    case unchanged
    /// The server no longer accepts this user's token.
    case signInAgain
    /// The Plex account of this person has no working sign-in on this device.
    case linkPlex
    case unreachable
    /// The account is good, and the server is no longer shared with it.
    case noAccess
    case failed

    var didSwitch: Bool { self == .switched }

    static var failureTitle: String { String(localized: "Couldn't Switch User") }

    /// What the picker tells the user; nil when the switch went through or had nothing to do.
    func message(userName: String) -> String? {
        switch self {
        case .switched, .unchanged: nil
        case .signInAgain: String(localized: "\(userName)'s sign-in has expired. Remove this user and add them again.")
        case .linkPlex: String(localized: "\(userName)'s Plex account isn't linked on this device. The first person links it in Settings, on their page.")
        case .unreachable: String(localized: "Couldn't reach the server. Check the connection and try again.")
        case .noAccess: String(localized: "\(userName) no longer has access to this server.")
        case .failed: String(localized: "Couldn't switch to \(userName).")
        }
    }
}

/// The Jellyfin, Silo and Emby users the profile pickers offer, the way Plex Home users are offered.
/// A server with one signed-in user offers none: there is nothing to switch to.
@MainActor
enum ServerUserProfiles {
    struct Profile: Identifiable, Equatable, Sendable {
        let kind: MediaProviderKind
        let userID: String
        let name: String
        let serverName: String
        let isActive: Bool
        /// The server's provider id, where the kind can have several.
        var serverID: String?
        /// The server's picture of the user; a 404 when the user has none.
        let imageURL: URL?

        var id: String { "\(serverID ?? kind.rawValue):\(userID)" }
    }

    private static let jellyfinSessions = [JellyfinSession.jellyfin, JellyfinSession.silo]

    /// Users of every server with more than one, active users first, then by name.
    static var profiles: [Profile] {
        let jellyfin = jellyfinSessions.filter { $0.users.count > 1 }.flatMap { session in
            session.users.map { user in
                Profile(kind: session.kind, userID: user.userID, name: user.userName, serverName: user.serverName,
                        isActive: user.userID == session.account?.userID,
                        imageURL: imageURL(user.serverURL, path: "UserImage", query: [URLQueryItem(name: "userId", value: user.userID)]))
            }
        }
        let emby = embyServersWithUsers.flatMap { server in
            EmbySession.users(on: server.providerID).map { user in
                Profile(kind: .emby, userID: user.userID, name: user.userName, serverName: user.serverName,
                        isActive: user.userID == server.userID, serverID: server.providerID,
                        imageURL: imageURL(user.serverURL, path: "Users/\(user.userID)/Images/Primary", query: []))
            }
        }
        return (jellyfin + emby).sorted {
            if $0.isActive != $1.isActive { return $0.isActive }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// The Emby servers with more than one signed-in user.
    private static var embyServersWithUsers: [EmbySession.Account] {
        EmbySession.accounts.filter { !EmbySession.savedUsers(on: $0.providerID).isEmpty }
    }

    static var canSwitch: Bool { jellyfinSessions.contains { $0.users.count > 1 } || !embyServersWithUsers.isEmpty }

    /// Makes `profile` its server's active user.
    @discardableResult
    static func switchTo(_ profile: Profile) async -> ServerUserSwitchResult {
        guard !profile.isActive else { return .unchanged }
        switch profile.kind {
        case .jellyfin: return await JellyfinSession.jellyfin.switchUser(to: profile.userID)
        case .silo: return await JellyfinSession.silo.switchUser(to: profile.userID)
        case .emby: return await EmbySession.switchUser(to: profile.userID, on: profile.serverID)
        default: return .failed
        }
    }

    /// The picture a person's own server user has; a 404 when there is none.
    static func pictureURL(of viewer: Viewer) -> URL? {
        if let plex = PlexPeople.shared.account(ViewerStore.shared.plexAccountID(of: viewer))?.thumb.flatMap(URL.init(string:)) { return plex }
        for server in EmbySession.accounts.map(\.providerID) {
            if let id = ViewerStore.shared.serverUser(of: viewer, on: .emby, server: server),
               let user = EmbySession.users(on: server).first(where: { $0.userID == id }) {
                return imageURL(user.serverURL, path: "Users/\(id)/Images/Primary", query: [])
            }
        }
        for session in jellyfinSessions {
            if let id = viewer.serverUsers?[session.kind.rawValue], let user = session.users.first(where: { $0.userID == id }) {
                return imageURL(user.serverURL, path: "UserImage", query: [URLQueryItem(name: "userId", value: id)])
            }
        }
        return nil
    }

    /// Images need no token on either server (a bad one turns Emby's 200 into a 401).
    private static func imageURL(_ base: URL, path: String, query: [URLQueryItem]) -> URL? {
        guard var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        else { return nil }
        components.queryItems = query + [URLQueryItem(name: "maxHeight", value: "320")]
        return components.url
    }
}
