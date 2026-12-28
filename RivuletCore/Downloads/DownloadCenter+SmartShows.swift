// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Smart Downloads, one show at a time and off until asked for: once an episode is watched, its copy leaves this device and
/// the next one is fetched over Wi-Fi. Nothing changes on a server.
extension DownloadCenter {
    static let smartShowsURL = directory.appending(path: "smart-shows.json")
    /// How long before a server that failed, or that has no next episode yet, is asked again.
    private static let retryDelay: TimeInterval = 60
    private static let nextEpisodeDelay: TimeInterval = 6 * 3600

    // MARK: - The setting

    /// The current profile's, by title.
    var visibleSmartShows: [SmartShow] {
        let shield = AdultLock.shared.shield
        return smartShows.filter { $0.profileID == currentProfileID && !$0.isHidden(by: shield) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// `show` as its downloads name it; nil for one that can't be downloaded.
    func smartCopy(of show: MediaItem) -> SmartShow.Copy? {
        guard show.kind == .show,
              let key = DownloadIdentity.providerID(for: show.ref, selectedPlexMachineID: currentServerID) else { return nil }
        return smartCopy(key: key, itemID: show.ref.itemID)
    }

    private func smartCopy(key: String, itemID: String) -> SmartShow.Copy {
        .init(providerID: key, accountID: key.hasPrefix("plex:") ? nil : registry.provider(for: key)?.serverUserID, itemID: itemID)
    }

    func isSmart(_ copy: SmartShow.Copy) -> Bool { smartIndex(of: copy) != nil }

    private func smartIndex(of copy: SmartShow.Copy) -> Int? {
        smartShows.firstIndex { $0.holds(copy, profileID: currentProfileID) }
    }

    func setSmart(_ on: Bool, _ copy: SmartShow.Copy, title: String) {
        guard on != isSmart(copy) else { return }
        guard on else {
            smartShows.removeAll { $0.holds(copy, profileID: currentProfileID) }
            return saveSmartShows()
        }
        let show = SmartShow(title: title, profileID: currentProfileID, copies: [copy])
        smartShows.append(show)
        saveSmartShows()
        Task { await completeSmartShow(show.id) }
    }

    func removeSmartShow(_ id: SmartShow.ID) {
        smartShows.removeAll { $0.id == id }
        saveSmartShows()
    }

    /// Learns the show's name on the other servers of a joined library, and an IPTV show's folder.
    private func completeSmartShow(_ id: SmartShow.ID) async {
        guard let copy = smartShows.first(where: { $0.id == id })?.copies.first, let provider = smartProvider(for: copy) else { return }
        let ref = MediaItemRef(providerID: provider.id, itemID: copy.itemID)
        if let mark = await (provider as? any AdultMarking)?.adultMark(of: ref) { updateSmartShow(id) { $0.adultMark = mark } }
        guard let episodes = try? await provider.allEpisodes(of: ref) else { return }
        learnCopies(of: id, from: episodes)
    }

    private func learnCopies(of id: SmartShow.ID, from episodes: [MediaItem]) {
        let copies = Set(episodes.compactMap(\.grandparentRef)).compactMap { ref in
            DownloadIdentity.providerID(for: ref, selectedPlexMachineID: currentServerID).map { smartCopy(key: $0, itemID: ref.itemID) }
        }
        updateSmartShow(id) { show in copies.forEach { show.add($0) } }
    }

    // MARK: - What was watched

    /// An episode was watched to its end from its server while its download was there, or on its way.
    func noteStreamed(providerID: String, itemID: String) {
        guard let record = ownRecords.first(where: { $0.itemID == itemID && DownloadIdentity.matches($0.providerID, providerID) })
        else { return }
        replaceWatched(record)
    }

    /// Deletes a watched episode of a smart show, and looks for the next. False for any other download.
    @discardableResult
    func replaceWatched(_ record: DownloadRecord) -> Bool {
        guard let copy = record.showCopy, let index = smartIndex(of: copy) else { return false }
        smartShows[index].watched(record.item.smartPosition, on: copy)
        saveSmartShows()
        nextEpisodeAsks[smartShows[index].id] = nil
        delete(recordID: record.id)
        ensureTicking()
        return true
    }

    // MARK: - The next episode

    /// Starts looking for each next episode that is due. False when none is worth waiting for now.
    func lookForNextEpisodes() -> Bool {
        let path = NetworkPathMonitor.shared
        guard !path.isAwayPath, !path.isOffline else { return false }
        let now = Date()
        let owed = smartShows.filter { !$0.watched.isEmpty && $0.profileID == currentProfileID && firstProvider(of: $0) != nil }
        for show in owed where nextEpisodeAsks[show.id].map({ $0 <= now }) ?? true {
            // Moved on by the answer; until then no second question.
            nextEpisodeAsks[show.id] = now.addingTimeInterval(Self.retryDelay)
            Task { await downloadNextEpisodes(of: show.id) }
        }
        return owed.contains { (nextEpisodeAsks[$0.id] ?? now) <= now.addingTimeInterval(Self.retryDelay) }
    }

    private func downloadNextEpisodes(of id: SmartShow.ID) async {
        guard let asked = smartShows.first(where: { $0.id == id }), let (copy, provider) = firstProvider(of: asked),
              let episodes = try? await provider.allEpisodes(of: MediaItemRef(providerID: provider.id, itemID: copy.itemID)) else { return }
        learnCopies(of: id, from: episodes)
        // Turned off, or another profile came in, while the server answered.
        guard let show = smartShows.first(where: { $0.id == id }), show.profileID == currentProfileID else { return }
        let onDevice = ownRecords.filter { $0.showCopy.map { show.holds($0, profileID: show.profileID) } ?? false }
        let next = show.next(in: episodes, onDevice: Set(onDevice.compactMap(\.item.smartPosition)))
        for episode in next { download(episode, wifiOnly: true) }
        updateSmartShow(id) { $0.replaced(next.count) }
        nextEpisodeAsks[id] = Date().addingTimeInterval(Self.nextEpisodeDelay)
    }

    private func firstProvider(of show: SmartShow) -> (SmartShow.Copy, any MediaProvider)? {
        for copy in show.copies { if let provider = smartProvider(for: copy) { return (copy, provider) } }
        return nil
    }

    /// The server of a download key, signed in with the account that made the choice.
    private func smartProvider(for copy: SmartShow.Copy) -> (any MediaProvider)? {
        // The selected Plex server may be registered under another id than its machine's.
        let provider = registry.provider(for: copy.providerID)
            ?? registry.plexProvider.flatMap { registry.lastingID(of: $0) == copy.providerID ? $0 : nil }
        guard let provider, copy.accountID == nil || copy.accountID == provider.serverUserID else { return nil }
        return provider
    }

    // MARK: - Storage

    /// Delete All also forgets the episodes still to come, or downloads would appear right after it.
    func forgetNextEpisodes() {
        for index in smartShows.indices where deleteAllRemovesEverything || smartShows[index].profileID == currentProfileID {
            smartShows[index].watched = []
        }
        saveSmartShows()
    }

    private func updateSmartShow(_ id: SmartShow.ID, _ change: (inout SmartShow) -> Void) {
        guard let index = smartShows.firstIndex(where: { $0.id == id }) else { return }
        var show = smartShows[index]
        change(&show)
        guard show != smartShows[index] else { return }
        smartShows[index] = show
        saveSmartShows()
    }

    private func saveSmartShows() {
        guard manifestReadable else { return }
        try? DownloadsJSONFile.save(smartShows, to: Self.smartShowsURL)
    }
}
