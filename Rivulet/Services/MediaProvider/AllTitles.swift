// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// Every film and every series of the libraries shown, whichever server they are on: what `BrowseStore` gives iOS and Mac.
/// The one place of the tvOS app that asks for these lists.
@MainActor
final class AllTitles {
    static let shared = AllTitles()

    /// Kept while the app is open: both come back as they were left.
    let films: MergedTitlesModel
    let series: MergedTitlesModel
    /// Something was marked since: the lists ask their servers again.
    private var revision = 0
    private var observer: AnyCancellable?

    private init() {
        let files = SealedFiles(directory: .cachesDirectory.appending(path: "TitleLists", directoryHint: .isDirectory),
                                key: { SealedFiles.keychainKey("homeSnapshotKey") })
        films = MergedTitlesModel(files: files)
        series = MergedTitlesModel(files: files)
        observer = NotificationCenter.default.publisher(for: .plexDataNeedsRefresh).sink { [weak self] _ in self?.revision += 1 }
    }

    func model(for kind: MediaLibrary.LibraryKind) -> MergedTitlesModel { kind == .movies ? films : series }

    /// Reads the list of `kind` again if what it is made of changed.
    func show(_ kind: MediaLibrary.LibraryKind, sort: LibrarySortOption) {
        let libraries = DeviceCatalog.shared.collectionLibraries.filter { $0.kind == kind }
        let registry = MediaProviderRegistry.shared
        let accounts = Set(libraries.map(\.providerID)).sorted().map { id in registry.provider(for: id).map(LibraryCatalog.accountKey) ?? id }
        let owner = ["\(PlexAuthManager.shared.contentOwnerID)", "\(ViewerStore.shared.activeID)"] + accounts
        let request = MergedTitlesModel.Request(libraries: libraries, sort: sort, owner: owner.joined(separator: "|"),
                                                shield: AdultLock.shared.shield.hashValue, revision: revision)
        model(for: kind).show(request, catalog: DeviceCatalog.shared.catalog) { registry.provider(for: $0) }
    }
}
