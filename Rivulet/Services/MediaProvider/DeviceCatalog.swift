// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// The libraries' titles kept on the Apple TV, for Search and the Collections page: every signed-in
/// server's, brought up to date whenever its list of libraries changes.
@MainActor
final class DeviceCatalog {
    static let shared = DeviceCatalog()

    let catalog = LibraryCatalog(guide: .local())
    private var observer: AnyCancellable?

    private init() {}

    /// The selected Plex server, then the others, in the order Home shows them.
    private var providers: [any MediaProvider] { PersonalHomeRows.providers }

    func start() {
        guard observer == nil else { return }
        // Both lists publish several times while the app opens.
        observer = PlexDataStore.shared.$libraries.map { _ in }
            .merge(with: ServerDataStore.shared.$libraries.map { _ in })
            .debounce(for: .seconds(2), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.sync() }
    }

    private func sync() {
        catalog.sync(providers: providers, libraries: libraries(visibleOnly: false))
    }

    private func libraries(visibleOnly: Bool) -> [MediaLibrary] {
        let (plex, others) = (PlexDataStore.shared, ServerDataStore.shared)
        let sections = visibleOnly ? plex.visibleLibraries : plex.libraries
        let fromPlex = MediaProviderRegistry.shared.plexProvider.map { provider in
            sections.map { PlexMediaMapper.library($0, providerID: provider.id) }
        }
        return (fromPlex ?? []) + (visibleOnly ? others.visibleLibraries : others.libraries)
    }

    /// The movie and TV libraries the sidebar shows, whose titles make the collections.
    var collectionLibraries: [MediaLibrary] {
        libraries(visibleOnly: true).filter { [.movies, .shows, .mixed].contains($0.kind) }
    }

    /// The movie and TV libraries as they are listed: several shown as one (`isJoined`) first, then each server's own.
    var libraryGroups: [LibraryGroup] { LibraryGroupStore.shared.arranged(collectionLibraries, silent: silentServers) }

    /// The servers shown as one library that gave no library of their own, once they had time to.
    private var silentServers: Set<String> {
        guard !ServerDataStore.shared.isLoading, !PlexDataStore.shared.isLoadingLibraries else { return [] }
        return Set(MediaProviderRegistry.shared.joinedServers).subtracting(libraries(visibleOnly: false).map(\.providerID))
    }

    /// The servers of `group` that do not answer, by name. `missing` is its list's (`MergedTitlesModel.missing`).
    func silentServers(of group: LibraryGroup, missing: [MediaLibrary]) -> [String] {
        let registry = MediaProviderRegistry.shared
        let silent = Set(missing.map(\.providerID)).union(silentServers.filter { group.absentServers.contains(registry.lastingID(of: $0)) })
        return registry.joinedServers.filter(silent.contains).compactMap { registry.provider(for: $0)?.displayName }
    }

    /// Libraries hidden from the sidebar, as `SidebarLibraryVisibility` keys.
    private var hiddenLibraries: Set<String> {
        Set(libraries(visibleOnly: false).map(SidebarLibraryVisibility.key))
            .subtracting(libraries(visibleOnly: true).map(SidebarLibraryVisibility.key))
    }

    // MARK: Search

    /// What the device knows for `query` on these servers, with no request. Hidden libraries stay out.
    func search(_ query: String, providerIDs: [String]) async -> SearchHits {
        var hits = await catalog.search(query, providerOrder: providerIDs)
        let hidden = hiddenLibraries
        guard !hidden.isEmpty else { return hits }
        func isShown(_ item: MediaItem) -> Bool {
            guard let library = item.libraryID else { return true }
            return !hidden.contains(SidebarLibraryVisibility.key(providerID: item.ref.providerID, libraryID: library))
        }
        hits.titles.removeAll { !isShown($0) }
        for index in hits.shelves.indices { hits.shelves[index].items.removeAll { !isShown($0) } }
        hits.shelves.removeAll { $0.items.isEmpty }
        return hits
    }

    // MARK: Collections

    /// The collections the shown libraries' titles make by themselves.
    func smartCollections(_ scope: CollectionScope = .all) async -> SmartCollections {
        await catalog.smartCollections(providerOrder: providers.map(\.id), hiddenLibraries: hiddenLibraries, scope: scope)
    }

    /// The collections the servers keep for the shown libraries, the sagas. A server that fails is left out.
    func serverCollections(_ scope: CollectionScope = .all) async -> [MediaItem] {
        var found: [MediaItem] = []
        var seen = Set<MediaItemRef>()
        for library in collectionLibraries where scope.includes(library.kind) {
            guard let provider = MediaProviderRegistry.shared.provider(for: library.providerID) else { continue }
            let collections = (try? await provider.collections(in: library)) ?? []
            // A box set with members in two libraries is listed by both.
            found += collections.filter { seen.insert($0.ref).inserted }
        }
        return found
    }
}
