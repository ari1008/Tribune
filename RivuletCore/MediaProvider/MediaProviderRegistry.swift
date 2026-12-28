// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

// The active MediaProvider instances (the Plex servers and the other kinds' servers), keyed by id.

import Foundation
import Synchronization

@Observable @MainActor
final class MediaProviderRegistry {
    static let shared = MediaProviderRegistry()

    private(set) var providers: [String: any MediaProvider] = [:]

    /// Whether the Plex providers list a library's collections beside its titles. The iOS app
    /// turns it off at launch, before the first `populate`.
    static var plexIncludesCollections = true

    /// Told the other servers after each populate. tvOS loads their library settings here.
    @ObservationIgnored var onSecondaryProvidersChanged: (([any MediaProvider]) -> Void)?

    func provider(for id: String) -> (any MediaProvider)? {
        providers[id].flatMap(seen).map(joined)
    }

    func enabledProviders() -> [any MediaProvider] {
        providers.values.compactMap(seen).map(joined)
    }

    /// The media servers shown as one library, Plex, Jellyfin, Emby and Silo alike, in the preferred order; empty with one.
    /// A restricted Plex Home profile sees Plex alone, as everywhere else.
    var joinedServers: [String] {
        let servers = isRestrictedProfile() ? serversInOrder.filter { MediaProviderKind(providerID: $0) == .plex } : serversInOrder
        return servers.count > 1 ? servers : []
    }

    private var serversInOrder: [String] = []
    /// Replaced in tests.
    @ObservationIgnored var isRestrictedProfile: () -> Bool = { PlexUserProfileManager.shared.isRestrictedProfile }
    @ObservationIgnored private var joinedProviders: [String: JoinedProvider] = [:]
    @ObservationIgnored private let reach = ServerReach()

    /// `provider` with the other servers beside it, once there are several (`JoinedProvider`).
    private func joined(_ provider: any MediaProvider) -> any MediaProvider {
        guard joinedServers.contains(provider.id) else { return provider }
        if let known = joinedProviders[provider.id], known.base as AnyObject === provider as AnyObject { return known }
        let joined = JoinedProvider(provider, others: { [weak self] in
            guard let self else { return [] }
            return joinedServers.filter { $0 != provider.id }.compactMap { self.providers[$0].flatMap(self.seen) }
        }, reach: reach)
        joinedProviders[provider.id] = joined
        return joined
    }

    private func joinServers() {
        let servers = serversToPrefer.compactMap(seen).map(\.id)
        joinedProviders = [:]
        if serversInOrder != servers { serversInOrder = servers }
    }

    /// Every media server signed in, whoever is here: the selected Plex server, the other kinds, then the account's other
    /// Plex servers, which are often someone else's.
    var mediaServers: [any MediaProvider] {
        let others = signedInSecondaryProviders
        return [currentPlexID.flatMap { providers[$0] }].compactMap(\.self)
            + others.filter { $0.kind != .plex } + others.filter { $0.kind == .plex }
    }

    /// The same, the one chosen in the settings first.
    private var serversToPrefer: [any MediaProvider] {
        let servers = mediaServers, preferred = PreferredServer.id
        return servers.filter { lastingID(of: $0) == preferred } + servers.filter { lastingID(of: $0) != preferred }
    }

    /// A server's id as a setting may keep it: the selected Plex server's own changes from one launch to the next.
    func lastingID(of server: any MediaProvider) -> String {
        guard server.id == currentPlexID, let machine = selectedPlexMachineID() else { return server.id }
        return "plex:\(machine)"
    }

    func lastingID(of providerID: String) -> String { providers[providerID].map { lastingID(of: $0) } ?? providerID }

    /// Replaced in tests.
    @ObservationIgnored var selectedPlexMachineID: () -> String? = { PlexAuthManager.shared.selectedServerMachineID }

    /// The age of the child using the app. Replaced in tests.
    @ObservationIgnored var childAge: () -> Int? = { ViewerStore.shared.childAge }
    @ObservationIgnored private var childSafe: [String: ChildSafeProvider] = [:]
    /// The servers nobody gave the child here (`ViewerStore.withheldServers`), read again at each populate.
    @ObservationIgnored var childWithheldServers: () -> Set<String> = { ViewerStore.shared.withheldServers }
    @ObservationIgnored private var withheldFromChild: Set<String> = []

    /// `provider` as the person here sees it: a child gets their films and shows, and none of an IPTV subscription's.
    private func seen(_ provider: any MediaProvider) -> (any MediaProvider)? {
        guard let age = childAge() else { return provider }
        // Plex has its own profiles for children, and nobody can give one of ours a Plex server (`ViewerStore.enter`).
        guard provider.kind != .iptv, provider.kind != .plex, !withheldFromChild.contains(provider.id) else { return nil }
        if let known = childSafe[provider.id], known.age == age, known.base as AnyObject === provider as AnyObject { return known }
        let safe = ChildSafeProvider(provider, age: age, others: { [weak self] in
            guard let self else { return [] }
            return providers.values.filter { $0.kind != .iptv && $0.id != provider.id }
        })
        childSafe[provider.id] = safe
        return safe
    }

    /// Each season swapped for its show, read in parallel: a tile opens the show, never the season.
    /// A show that can't be read leaves its season in place.
    func showsForSeasons(_ items: [MediaItem]) async -> [MediaItem] {
        await withTaskGroup(of: (Int, MediaItem?).self) { group in
            for (index, item) in items.enumerated() where item.kind == .season {
                guard let showRef = item.parentRef, let provider = provider(for: showRef.providerID) else { continue }
                group.addTask { (index, try? await provider.fullDetail(for: showRef).item) }
            }
            var shows = items
            for await (index, show) in group { if let show { shows[index] = show } }
            return shows
        }
    }

    /// The kind of the server a provider id names: the registered provider's,
    /// else what the id says (a server signed out under tiles still on screen).
    func kind(of providerID: String) -> MediaProviderKind? {
        providers[providerID]?.kind ?? MediaProviderKind(providerID: providerID)
    }

    /// The Plex provider registered last. Earlier ones stay registered: a
    /// restored session ids its server by a hash of the URL, so a mid-session
    /// URL change (connection upgrade, failover) mints a new id while tiles
    /// on screen still carry the old one.
    private var currentPlexID: String?

    /// The signed-in Plex server. Code that maps Plex hubs or metadata into
    /// `MediaItem`s mints its refs from this. Never "first provider": with a
    /// second backend registered that could be the Jellyfin one.
    var plexProvider: (any MediaProvider)? {
        currentPlexID.flatMap(provider(for:))
    }

    /// The account's other Plex servers, by name (`PlexExtraServers`).
    private var extraPlexIDs: [String] = [] {
        didSet {
            guard self === Self.shared else { return }
            MediaItemRef.extraPlexIDs.withLock { [extraPlexIDs] in $0 = Set(extraPlexIDs) }
        }
    }

    /// Every server Home and the sidebar show beside the selected Plex server:
    /// the extra Plex servers in their given order (by name), then each other
    /// kind in `MediaProviderKind` order, the preferred Emby server first, then in the order they were added.
    var secondaryProviders: [any MediaProvider] { signedInSecondaryProviders.compactMap(seen).map(joined) }

    /// The same servers whoever is here, for what reads the server itself (its Live TV).
    var signedInSecondaryProviders: [any MediaProvider] {
        let order = EmbySession.accountsInPreferredOrder.map(\.providerID)
        func rank(_ provider: any MediaProvider) -> Int { order.firstIndex(of: provider.id) ?? order.count }
        return extraPlexIDs.compactMap { providers[$0] }
            + MediaProviderKind.otherServerKinds.flatMap { kind in
                providers.values.filter { $0.kind == kind }.sorted { (rank($0), $0.id) < (rank($1), $1.id) }
            }
    }

    /// The films and series of the IPTV subscriptions: found by id for their pages and the player, and never among
    /// `secondaryProviders`, which Home and the libraries show.
    func setIPTVProviders(_ iptv: [any MediaProvider]) {
        providers = providers.filter { $0.value.kind != .iptv }
        for provider in iptv { providers[provider.id] = provider }
    }

    /// Everyone who keeps a resume point beside Plex: the other servers and the IPTV subscriptions.
    var progressProviders: [any MediaProvider] { secondaryProviders + providers.values.filter { $0.kind == .iptv }.compactMap(seen) }

    /// The Plex server an item lives on: an extra server's own address and
    /// token, else the selected server's (live, so a connection upgrade counts).
    func plexServer(for providerID: String?) -> PlexServerAddress? {
        if let providerID, extraPlexIDs.contains(providerID), let plex = providers[providerID] as? PlexProvider {
            return PlexServerAddress(address: plex.serverURL, token: plex.authToken)
        }
        let auth = PlexAuthManager.shared
        guard let url = auth.selectedServerURL, let token = auth.selectedServerToken else { return nil }
        return PlexServerAddress(address: url, token: token)
    }

    func register(_ provider: any MediaProvider) {
        providers[provider.id] = provider
        if provider.kind == .plex {
            currentPlexID = provider.id
            if self === Self.shared { MediaItemRef.selectedPlexIDs.withLock { _ = $0.insert(provider.id) } }
        }
    }

    func unregister(providerID: String) {
        providers.removeValue(forKey: providerID)
        if providerID == currentPlexID { currentPlexID = nil }
        if self === Self.shared { MediaItemRef.selectedPlexIDs.withLock { _ = $0.remove(providerID) } }
    }

    /// Brings the registry in line with what is signed in: the Plex server from
    /// `PlexAuthManager`, each other kind's server from its stored account
    /// (`OtherServerKind`). Called at launch, after any Plex auth change
    /// (ContentView), and after another server's sign-in or sign-out. Those
    /// are rebuilt from their stored accounts each time; Plex entries go only
    /// when Plex is signed out.
    func populateFromCurrentAuth() {
        let auth = PlexAuthManager.shared
        let extras = PlexExtraServers.shared
        populate(
            plexServerURL: auth.selectedServerURL,
            plexToken: auth.selectedServerToken,
            plexMachineID: auth.selectedServer?.machineIdentifier,
            plexName: auth.selectedServer?.name
                ?? UserDefaults.standard.string(forKey: "selectedServerName")
                ?? "Plex",
            extraPlex: extras.current.compactMap { server in
                extras.token(for: server).map { (server, $0) }
            },
            plexOwnerID: String(auth.contentOwnerID)
        )
    }

    /// `populateFromCurrentAuth` with the Plex sign-in passed in, so the
    /// registry's rules are testable without a real Plex account.
    func populate(plexServerURL: String?, plexToken: String?, plexMachineID: String?, plexName: String,
                  extraPlex: [(server: PlexExtraServers.Server, token: String)] = [], plexOwnerID: String? = nil) {
        // Other servers' library settings belong to their own users (an extra
        // Plex server's to the profile), so they load with the sign-in.
        defer {
            joinServers()
            onSecondaryProvidersChanged?(secondaryProviders)
        }
        withheldFromChild = childAge() == nil ? [] : childWithheldServers()
        providers = providers.filter { [.plex, .iptv].contains($0.value.kind) && !extraPlexIDs.contains($0.key) }
        extraPlexIDs = []
        for other in OtherServerKind.all {
            if let stored = other.storedProvider() { register(stored) }
        }
        guard let serverURL = plexServerURL, let token = plexToken else {
            providers = providers.filter { $0.value.kind != .plex }
            currentPlexID = nil
            if self === Self.shared { MediaItemRef.selectedPlexIDs.withLock { $0 = [] } }
            return
        }
        // Prefer Plex's real machineIdentifier when the user has selected a
        // server in this session. Fall back to a deterministic hash of the
        // server URL when only a restored URL/token is available — this keeps
        // providerID stable across launches (Swift's String.hashValue is
        // randomized per process and would orphan FocusMemory / nav state).
        let machineID = plexMachineID ?? Self.stableHash(of: serverURL)
        register(PlexProvider(
            machineIdentifier: machineID,
            displayName: plexName,
            serverURL: serverURL,
            authToken: token,
            includesCollections: Self.plexIncludesCollections
        ))
        for (server, token) in extraPlex where server.machineID != machineID {
            providers[server.providerID] = PlexProvider(machineIdentifier: server.machineID, displayName: server.name,
                                                        serverURL: server.url, authToken: token, accountID: plexOwnerID,
                                                        includesCollections: Self.plexIncludesCollections)
            extraPlexIDs.append(server.providerID)
        }
    }

    /// Process-stable hash. Avoid `String.hashValue` (per-process randomized).
    private static func stableHash(of input: String) -> String {
        // FNV-1a 64-bit — small, deterministic, no Crypto dependency.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in input.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return String(hash, radix: 16)
    }
}
