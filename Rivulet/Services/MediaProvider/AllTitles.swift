// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// Every film and every series of the libraries shown, whichever server they are on, and the libraries shown as one:
/// what `BrowseStore` gives iOS and Mac. The one place of the tvOS app that asks for these lists.
@MainActor
final class AllTitles {
    static let shared = AllTitles()

    /// Kept while the app is open: all come back as they were left.
    private let films: MergedTitlesModel
    private let series: MergedTitlesModel
    private var groups: [String: MergedTitlesModel] = [:]
    private let files: SealedFiles
    /// Something was marked since: the lists ask their servers again.
    private var revision = 0
    private var observer: AnyCancellable?

    private init() {
        files = SealedFiles(directory: .cachesDirectory.appending(path: "TitleLists", directoryHint: .isDirectory),
                            key: { SealedFiles.keychainKey("homeSnapshotKey") })
        films = MergedTitlesModel(files: files)
        series = MergedTitlesModel(files: files)
        observer = NotificationCenter.default.publisher(for: .plexDataNeedsRefresh).sink { [weak self] _ in self?.revision += 1 }
    }

    func model(for kind: MediaLibrary.LibraryKind) -> MergedTitlesModel { kind == .movies ? films : series }

    func model(forGroup id: LibraryGroup.ID) -> MergedTitlesModel {
        if let known = groups[id] { return known }
        let model = MergedTitlesModel(files: files)
        groups[id] = model
        return model
    }

    /// Reads the list of `libraries` in `model` again if what it is made of changed.
    func show(_ libraries: [MediaLibrary], in model: MergedTitlesModel, sort: LibrarySortOption, filter: MergedFilter = .none) {
        let registry = MediaProviderRegistry.shared
        let accounts = Set(libraries.map(\.providerID)).sorted().map { id in registry.provider(for: id).map(LibraryCatalog.accountKey) ?? id }
        let owner = ["\(PlexAuthManager.shared.contentOwnerID)", "\(ViewerStore.shared.activeID)"] + accounts
        let request = MergedTitlesModel.Request(libraries: libraries, sort: sort, owner: owner.joined(separator: "|"),
                                                shield: AdultLock.shared.shield.hashValue, revision: revision, filter: filter)
        model.show(request, catalog: DeviceCatalog.shared.catalog) { registry.provider(for: $0) }
    }
}
