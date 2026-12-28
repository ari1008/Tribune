// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A show whose downloads follow what is watched: a watched episode leaves the device, and the next one takes its place.
/// Kept next to the downloads, never synced: it is about the copies on this device.
nonisolated struct SmartShow: Codable, Sendable, Equatable, Identifiable {
    /// The show on one server, keyed as its downloads are (`DownloadRecord.providerID` and `accountID`).
    nonisolated struct Copy: Codable, Sendable, Hashable {
        var providerID: String
        var accountID: String?
        var itemID: String
    }

    nonisolated struct Position: Codable, Sendable, Hashable, Comparable {
        var season: Int
        var episode: Int

        static func < (lhs: Position, rhs: Position) -> Bool { (lhs.season, lhs.episode) < (rhs.season, rhs.episode) }
    }

    var id = UUID()
    var title: String
    /// The Plex Home profile that asked (nil: no profiles).
    var profileID: String?
    /// The show on each server that has it. The next episode is asked of the first one.
    var copies: [Copy]
    /// The episodes watched whose replacement is still to come, in the order they were watched.
    var watched: [Position] = []
    /// An IPTV show's place in its subscription. Nil until asked.
    var adultMark: AdultMark?

    func holds(_ copy: Copy, profileID: String?) -> Bool {
        self.profileID == profileID && copies.contains { $0.matches(copy) }
    }

    mutating func add(_ copy: Copy) {
        if !copies.contains(where: { $0.matches(copy) }) { copies.append(copy) }
    }

    /// Notes an episode watched on `copy`, whose server is asked first for what follows. A special has nothing after it.
    mutating func watched(_ position: Position?, on copy: Copy) {
        if let index = copies.firstIndex(where: { $0.matches(copy) }) { copies.insert(copies.remove(at: index), at: 0) }
        guard let position, position.season > 0 else { return }
        watched.removeAll { $0 == position }
        watched.append(position)
    }

    /// The episodes that replace the watched ones: those after the last watched, neither seen nor on the device yet.
    func next(in episodes: [MediaItem], onDevice: Set<Position>) -> [MediaItem] {
        guard let last = watched.last else { return [] }
        let following = episodes.compactMap { episode -> (at: Position, item: MediaItem)? in
            guard let at = episode.smartPosition, at > last, !episode.userState.isPlayed,
                  !onDevice.contains(at), !watched.contains(at) else { return nil }
            return (at, episode)
        }
        return following.sorted { $0.at < $1.at }.prefix(watched.count).map(\.item)
    }

    /// `count` replacements have started. What is left waits for episodes that are not out yet.
    mutating func replaced(_ count: Int) { watched.removeFirst(min(count, watched.count)) }

    func isHidden(by shield: AdultShield) -> Bool {
        guard shield.isUp, copies.contains(where: { MediaProviderKind(providerID: $0.providerID) == .iptv }) else { return false }
        return adultMark.map { shield.hides($0.folders, isAdult: $0.isAdult) } ?? true
    }
}

extension SmartShow.Copy {
    nonisolated func matches(_ other: SmartShow.Copy) -> Bool {
        itemID == other.itemID && accountID == other.accountID && DownloadIdentity.matches(providerID, other.providerID)
    }
}

extension MediaItem {
    /// Nil for an episode with no number: it has no place in the order.
    nonisolated var smartPosition: SmartShow.Position? {
        guard kind == .episode, let seasonNumber, let episodeNumber else { return nil }
        return .init(season: seasonNumber, episode: episodeNumber)
    }
}

extension DownloadRecord {
    /// The show an episode's download belongs to.
    nonisolated var showCopy: SmartShow.Copy? {
        guard item.kind == .episode, let show = item.grandparentRef else { return nil }
        return .init(providerID: providerID, accountID: accountID, itemID: show.itemID)
    }

    /// The Download over Cellular setting is for what the user asked for. What the app fetches by itself waits for Wi-Fi.
    nonisolated func mayUseCellular(_ setting: Bool) -> Bool { setting && wifiOnly != true }
}
