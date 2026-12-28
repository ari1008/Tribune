// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Libraries of several servers shown as one: each title once, whichever server it is on.
struct IOSJoinedLibraryView: View {
    let id: LibraryGroup.ID
    var showsAccount = false
    @EnvironmentObject private var browse: BrowseStore

    var body: some View {
        if let group = browse.joinedLibraries.first(where: { $0.id == id }) {
            IOSJoinedLibraryList(group: group, showsAccount: showsAccount, model: browse.titles(of: group)).id(id)
        } else {
            IOSLibrariesStatus().toolbar { if showsAccount { IOSAccountToolbarItem() } }
        }
    }
}

private struct IOSJoinedLibraryList: View {
    let group: LibraryGroup
    let showsAccount: Bool
    @ObservedObject var model: MergedTitlesModel
    @EnvironmentObject private var browse: BrowseStore
    @ObservedObject private var adults = AdultLock.shared
    @AppStorage private var sort: LibrarySortOption
    @State private var filter = MergedFilter.none
    @State private var options: (genres: [String], decades: [Int]) = ([], [])
    /// One server's own library, opened from the title's menu.
    @State private var opened: MediaLibrary?

    init(group: LibraryGroup, showsAccount: Bool, model: MergedTitlesModel) {
        self.group = group
        self.showsAccount = showsAccount
        self.model = model
        _sort = AppStorage(wrappedValue: .addedAtDesc, LibrarySortOption.iosKey(group.id))
    }

    private var request: MergedTitlesModel.Request { browse.titleList(group.libraries, sort: sort, filter: filter, shield: adults.shield) }

    var body: some View {
        ScrollView {
            let silent = browse.silentServers(of: group, missing: model.missing)
            if !silent.isEmpty, !model.titles.isEmpty { notice(silent) }
            if model.titles.isEmpty {
                placeholder.containerRelativeFrame([.horizontal, .vertical])
            } else {
                IOSPlexPosterGrid(items: model.titles, labels: browse.labels, loadMore: model.loadMore).padding(.bottom, 24)
            }
        }
        .refreshable { await model.refresh() }
        // Before the first frame, so that a list kept on the device is on it.
        .onAppear(perform: show)
        .onChange(of: request, show)
        .task(id: group.libraries) { await readOptions() }
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $opened) { IOSLibraryPage(library: $0).iosPlexActionHost() }
        .toolbar { toolbar }
    }

    private func show() { model.show(request, catalog: browse.catalog, provider: browse.provider(for:)) }

    /// A server that does not answer leaves its genres out, and holds nothing up.
    private func readOptions() async {
        var found: [LibraryFilterOptions] = []
        await withTaskGroup(of: LibraryFilterOptions?.self) { tasks in
            for library in group.libraries {
                guard let provider = browse.provider(for: library.providerID) else { continue }
                tasks.addTask { try? await provider.filterOptions(in: library) }
            }
            for await answer in tasks {
                guard let answer else { continue }
                found.append(answer)
                options = MergedFilter.options(found)
            }
        }
    }

    private func notice(_ servers: [String]) -> some View {
        Label("\(servers.formatted(.list(type: .and))) isn't answering. Some titles may be missing.", systemImage: "exclamationmark.triangle")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, IOSShelfGeometry.leading)
            .padding(.vertical, 8)
    }

    @ViewBuilder
    private var placeholder: some View {
        switch model.state {
        case .loading, .titles: ProgressView()
        case .failed(let reason): IOSPlexErrorView(title: "Couldn't Load Library", message: reason, offersDownloads: true) { await model.refresh() }
        case .empty: ContentUnavailableView(filter.unwatchedOnly ? "Nothing Unwatched" : "No Items", systemImage: "film.stack")
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Section("Open One Server's Library") {
                    ForEach(group.libraries, id: \.self) { library in
                        Button { opened = library } label: {
                            Text(verbatim: library.title)
                            Text(verbatim: browse.labels.badge(providerID: library.providerID) ?? "")
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("All Servers")
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
                .fontWeight(.semibold)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("Sort By", selection: $sort) {
                    ForEach(MergedTitles.sorts, id: \.self) { Text($0.displayName).tag($0) }
                }
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("Show", selection: $filter.unwatchedOnly) {
                    Text("All").tag(false)
                    Text("Unwatched").tag(true)
                }
                if !options.genres.isEmpty {
                    Picker("Genre", selection: $filter.genre) {
                        Text("All").tag(String?.none)
                        ForEach(options.genres, id: \.self) { Text(verbatim: $0).tag(String?.some($0)) }
                    }
                }
                if !options.decades.isEmpty {
                    Picker("Decade", selection: $filter.decade) {
                        Text("All").tag(Int?.none)
                        ForEach(options.decades, id: \.self) { Text(verbatim: LibraryFilter.decadeTitle($0)).tag(Int?.some($0)) }
                    }
                }
            } label: {
                Label("Filter", systemImage: "line.3.horizontal.decrease")
            }
            .tint(filter.isActive ? .accentColor : nil)
        }
        if showsAccount { IOSAccountToolbarItem() }
    }
}
