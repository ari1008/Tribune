// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// The people at home. Each has their own teams, favorite channels, lists, hidden scores, languages and tracking
/// accounts. What was watched belongs to the media servers' own users: a person can have theirs (`Viewer.serverUsers`),
/// which `enter` switches to.
@MainActor
final class ViewerStore: ObservableObject {
    static let shared = ViewerStore()
    nonisolated static let storageKey = "viewers"

    nonisolated struct Saved: SyncMergeable {
        var viewers: [Viewer] = []

        func joined(with other: Self) -> Self {
            let known = Set(viewers.map(\.id))
            return Saved(viewers: viewers + other.viewers.filter { !known.contains($0.id) })
        }
    }

    /// Empty until a second person is added; then the first person leads.
    @Published private(set) var viewers: [Viewer]
    @Published private(set) var activeID: String

    private let defaults: UserDefaults
    /// Makes every store read the new person's settings. Tests pass their own.
    private let switched: @MainActor (_ suffix: String?) -> Void
    private let forget: @MainActor (_ suffix: String) -> Void
    private let servers: ViewerServers
    private let hasPlex: @MainActor () -> Bool
    private let people: PlexPeople
    /// Wrong codes, by person.
    private var tries: [String: CodeTries] = [:]

    init(defaults: UserDefaults = .standard, switched: @escaping @MainActor (String?) -> Void = ViewerStore.reloadStores,
         forget: @escaping @MainActor (String) -> Void = ViewerStore.forgetStores, servers: ViewerServers = .signedIn,
         hasPlex: @escaping @MainActor () -> Bool = { PlexAuthManager.shared.hasCredentials }, people: PlexPeople = .shared) {
        self.defaults = defaults
        self.switched = switched
        self.forget = forget
        self.servers = servers
        self.hasPlex = hasPlex
        self.people = people
        viewers = Self.load(defaults)
        activeID = defaults.string(forKey: ViewerKeys.activeKey) ?? Viewer.firstID
    }

    var active: Viewer? { viewers.first { $0.id == activeID } }
    var isShared: Bool { viewers.count > 1 }
    var first: Viewer? { viewers.first(where: \.isFirst) }
    /// Whether the person here sets up the servers, the sources and the other people.
    var isManager: Bool { activeID == Viewer.firstID }
    /// The age of the child here, nil when it is an adult.
    var childAge: Int? { active.flatMap { $0.isChild ? $0.childAge : nil } }
    var hasChildren: Bool { viewers.contains(where: \.isChild) }
    /// Whether the person here watches the home's Live TV and IPTV.
    var seesLiveTV: Bool { active?.seesLiveTV ?? true }

    private static func load(_ defaults: UserDefaults) -> [Viewer] {
        SyncMerge.decode(Saved.self, defaults.data(forKey: storageKey))?.viewers ?? []
    }

    private func save(_ viewers: [Viewer]) {
        self.viewers = viewers
        defaults.set(SyncMerge.encode(Saved(viewers: viewers)), forKey: Self.storageKey)
    }

    // MARK: People

    /// Nil when the name is blank. The person already here becomes the first one, with all they had.
    @discardableResult
    func add(_ name: String) -> Viewer? {
        guard let name = Self.cleaned(name) else { return nil }
        // Live TV is given person by person: an IPTV subscription often plays on one screen at a time.
        let viewer = Viewer(id: String(UUID().uuidString.prefix(8)), name: name, watchesLiveTV: false)
        let before = viewers.isEmpty ? [Viewer(id: Viewer.firstID, name: String(localized: "Me"))] : viewers
        save(before + [viewer])
        return viewer
    }

    func rename(_ id: String, to name: String) {
        guard let name = Self.cleaned(name) else { return }
        change(id) { $0.name = name }
    }

    func setPhoto(_ photo: Data?, of id: String) { change(id) { $0.photo = photo } }

    /// Whether a child's profile would open on everyone else's without this code.
    func isNeeded(codeOf viewer: Viewer) -> Bool { viewer.isFirst && hasChildren }

    /// Nil takes the code away, unless a child's profile relies on it.
    func setCode(_ digits: String?, of id: String) {
        guard let digits else {
            guard let viewer = viewers.first(where: { $0.id == id }), !isNeeded(codeOf: viewer) else { return }
            return change(id) { $0.code = nil }
        }
        guard let code = ViewerCode(digits) else { return }
        change(id) { $0.code = code }
    }

    /// Nil makes them an adult again. The first person needs a code first: it is what keeps a child in their profile.
    func setChildAge(_ age: Int?, of id: String) {
        guard isManager, id != Viewer.firstID, age == nil || first?.code != nil else { return }
        change(id) { $0.childAge = age }
        // With several servers a child sees those they were given: at first, the one that was here first.
        guard let child = viewers.first(where: { $0.id == id }), child.isChild else { return }
        for kind in Set(servers.servers.map(\.kind)) {
            let ofKind = servers.servers.filter { $0.kind == kind }
            if ofKind.count > 1, let server = ofKind.first, ofKind.allSatisfy({ servers.user(of: child, on: $0) == nil }) { share(server, with: child) }
        }
    }

    func setSeesLiveTV(_ sees: Bool, of id: String) {
        guard isManager, id != Viewer.firstID else { return }
        change(id) { $0.watchesLiveTV = sees }
    }

    /// Gives a person their own user on a server; nil shares the first person's, or keeps the server from a child
    /// when its kind has several. `serverID` names one of these.
    func setServerUser(_ userID: String?, on kind: MediaProviderKind, server serverID: String? = nil, of id: String) {
        guard let server = servers.server(kind, id: serverID) else { return }
        // From now on the user in place says who is here, so the first person keeps the one they have.
        if isManager, let current = servers.activeUser(on: server) {
            change(Viewer.firstID) { $0.serverUsers = servers.serverUsers(of: $0, with: current, on: server) }
        }
        change(id) { $0.serverUsers = servers.serverUsers(of: $0, with: userID, on: server) }
    }

    /// The user `viewer` has on a server; nil when they share the first person's, or when the server is kept from them.
    func serverUser(of viewer: Viewer, on kind: MediaProviderKind, server serverID: String? = nil) -> String? {
        servers.server(kind, id: serverID).flatMap { servers.user(of: viewer, on: $0) }
    }

    /// The person here picked another user in a server's own page: that user is theirs from now on.
    func serverUserChosen(_ userID: String, on kind: MediaProviderKind, server serverID: String? = nil) {
        guard let server = servers.server(kind, id: serverID), let active, servers.user(of: active, on: server) != nil else { return }
        change(activeID) { $0.serverUsers = servers.serverUsers(of: $0, with: userID, on: server) }
    }

    // MARK: Plex accounts

    /// The id of the Plex account `viewer` has of their own, signed in on this device or not.
    func plexAccountID(of viewer: Viewer) -> String? { viewer.isFirst ? nil : viewer.serverUsers?[MediaProviderKind.plex.rawValue] }

    /// Gives a person a Plex account of their own; nil has them share the app's again.
    func setPlexAccount(_ account: PlexPeople.Account?, of id: String) {
        setServerUser(account.map { String($0.id) }, on: .plex, of: id)
        forgetUnusedPlexAccounts()
    }

    /// Whether Plex goes by who is watching. Without this, a Plex Home keeps its own profiles and its own picker.
    var hasPlexAccounts: Bool { hasPlex() && viewers.contains { plexAccountID(of: $0) != nil } }

    private func forgetUnusedPlexAccounts() { people.forget(allBut: Set(viewers.compactMap(plexAccountID))) }

    // MARK: Several servers of a kind

    /// The servers the child here was not given.
    var withheldServers: Set<String> { active.map(servers.withheld) ?? [] }

    /// A server was signed in beside the `known` ones. The children had these without being asked: now that each server
    /// is given by name, they keep them, and not the new one.
    func serverAdded(_ id: String, beside known: [String]) {
        for child in viewers where child.isChild {
            for server in servers.servers where server.id.map(known.contains) ?? false && servers.user(of: child, on: server) == nil {
                share(server, with: child)
            }
        }
    }

    /// Gives `viewer` the first person's user on `server`, by name.
    private func share(_ server: ViewerServers.Server, with viewer: Viewer) {
        guard server.id != nil, let user = first.flatMap({ servers.user(of: $0, on: server) }) ?? servers.activeUser(on: server) else { return }
        change(viewer.id) { $0.serverUsers = servers.serverUsers(of: $0, with: user, on: server) }
    }

    private func change(_ id: String, _ edit: (inout Viewer) -> Void) {
        guard let index = viewers.firstIndex(where: { $0.id == id }) else { return }
        var changed = viewers
        edit(&changed[index])
        if changed != viewers { save(changed) }
    }

    /// Removes a person and all they had. The first person stays.
    func delete(_ viewer: Viewer) {
        guard let suffix = viewer.suffix else { return }
        if activeID == viewer.id { use(Viewer.firstID) }
        save(viewers.filter { $0.id != viewer.id })
        forgetUnusedPlexAccounts()
        for base in ViewerKeys.personal { defaults.removeObject(forKey: ViewerKeys.key(base, viewer: suffix)) }
        forget(suffix)
    }

    // MARK: Entering

    enum Entry: Equatable {
        case entered
        /// The code did not do it.
        case refused(LockCode.Attempt)
        /// Their server user could not be reached; nothing changed.
        case failed(String)
    }

    /// Whose code has to be typed to enter `viewer`'s profile. With a child at home, one that has no code of its own
    /// takes the first person's, unless it is a child's no older than the one here.
    func codeHolder(for viewer: Viewer) -> Viewer? {
        if viewer.code != nil { return viewer }
        guard hasChildren, let first, first.code != nil else { return nil }
        if viewer.isChild, let age = viewer.childAge, age <= childAge ?? .max { return nil }
        return first
    }

    /// The server account that can replace the first person's forgotten code. Nobody else could give them a new one.
    var recoveryAccount: (kind: MediaProviderKind, userName: String)? {
        guard let first, first.code != nil, let account = servers.account(of: first) else { return nil }
        return (account.server.kind, account.name)
    }

    /// Takes the first person's code away once their server accepts the password. Throws what the server says.
    func forgetFirstCode(password: String) async throws {
        guard let first, let account = servers.account(of: first), !password.isEmpty else { throw MediaProviderError.unauthorized }
        try await account.server.checkPassword(account.name, password)
        change(first.id) { $0.code = nil }
        tries[first.id] = nil
    }

    /// Checks the code, switches each server to the person's user, then the app to the person.
    func enter(_ viewer: Viewer, code typed: String? = nil, now: Date = Date()) async -> Entry {
        if let holder = codeHolder(for: viewer), let code = holder.code {
            let attempt = tries[holder.id, default: CodeTries()].attempt(now: now) { typed.map(code.matches) ?? false }
            guard attempt == .opened else { return .refused(attempt) }
        }
        // Plex pages read the account itself, and Plex has its own profiles for children.
        if viewer.isChild, hasPlex() { return .failed(String(localized: "Plex is signed in on this device. For a child, use a Plex Home profile, or sign out of Plex.")) }
        if let problem = await servers.follow(viewer, first: first) { return .failed(problem) }
        use(viewer.id)
        return .entered
    }

    func use(_ id: String) {
        guard id != activeID, id == Viewer.firstID || viewers.contains(where: { $0.id == id }) else { return }
        let suffix = id == Viewer.firstID ? nil : id
        if let suffix { defaults.set(suffix, forKey: ViewerKeys.activeKey) } else { defaults.removeObject(forKey: ViewerKeys.activeKey) }
        activeID = id
        switched(suffix)
    }

    /// iCloud changed the people under us. Someone deleted elsewhere is no longer using this device.
    func reload() {
        let before = active, known = viewers
        viewers = Self.load(defaults)
        // Deleted on another device: their Plex account leaves this one too.
        let gone = known.filter { old in !viewers.contains { $0.id == old.id } }.compactMap(plexAccountID)
        if !gone.isEmpty { people.forget(allBut: Set(viewers.compactMap(plexAccountID) + people.accounts.map { String($0.id) }.filter { !gone.contains($0) })) }
        if active == nil, activeID != Viewer.firstID {
            use(Viewer.firstID)
            // Their servers go back to the first person's users too.
            if let first { Task { if await servers.follow(first, first: first) == nil { people.showContentOfWhoIsHere() } } }
        } else if active?.childAge != before?.childAge || active?.watchesLiveTV != before?.watchesLiveTV
                    || childAge != nil && active?.serverUsers != before?.serverUsers {
            switched(active?.suffix)
        }
    }

    private static func cleaned(_ name: String) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : String(name.prefix(30))
    }

    static func reloadStores(_ suffix: String?) {
        SportFollowStore.shared.reload()
        ChannelListStore.shared.reload()
        ScoreGuard.shared.reload()
        AdultLock.shared.lockAgain()
        // What each person may see: the servers through a child's eyes, and Live TV for who has it.
        MediaProviderRegistry.shared.populateFromCurrentAuth()
        PlexPeople.shared.showContentOfWhoIsHere()
        LiveTVDataStore.shared.personChanged()
        TrackingHub.use(viewer: suffix)
        SeerrSession.shared.use(viewer: suffix)
        NotificationCenter.default.post(name: .plexDataNeedsRefresh, object: nil)
    }

    static func forgetStores(_ suffix: String) {
        TrackingHub.forget(viewer: suffix)
        SeerrSession.forget(viewer: suffix)
        LiveTVDataStore.shared.removeSources(of: suffix)
    }
}
