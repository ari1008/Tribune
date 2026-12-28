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
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var options: (genres: [String], decades: [Int]) = ([], [])
    /// One server's own library, opened from the name's menu.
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
            header
            let silent = browse.silentServers(of: group, missing: model.missing)
            if !silent.isEmpty, !model.titles.isEmpty { notice(silent) }
            if model.titles.isEmpty {
                placeholder.frame(maxWidth: .infinity, minHeight: 320)
            } else {
                IOSPlexPosterGrid(items: model.titles, labels: browse.labels, loadMore: model.loadMore).padding(.bottom, 24)
            }
        }
        .refreshable {
            // A server that was off when the app opened has no library here yet.
            if !group.absentServers.isEmpty { await browse.refresh() }
            await model.refresh()
        }
        // Before the first frame, so that a list kept on the device is on it.
        .onAppear(perform: show)
        .onChange(of: request, show)
        .task(id: group.libraries.filter { !model.missing.contains($0) }) { await readOptions() }
        .background(AppTheme.background)
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .navigationDestination(item: $opened) { IOSLibraryPage(library: $0).iosPlexActionHost() }
        .toolbar { if showsAccount { IOSAccountToolbarItem() } }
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

    /// On the page and not in its bar: beside iPad's tabs the bar has room for neither the name nor the menus.
    private var header: some View {
        HStack(spacing: 16) {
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
                HStack(spacing: 6) {
                    Text(verbatim: group.title).font(.title2.bold()).lineLimit(1)
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(group.title), all servers"))
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            sortMenu
            filterMenu
        }
        .foregroundStyle(AppTheme.text)
        .padding(.horizontal, IOSShelfGeometry.leading)
        .padding(.vertical, 4)
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort By", selection: $sort) {
                ForEach(MergedTitles.sorts, id: \.self) { Text($0.displayName).tag($0) }
            }
        } label: {
            Label(sort.displayName, systemImage: "arrow.up.arrow.down").labelStyle(IOSQuietLabelStyle(isNamed: sizeClass != .compact))
        }
        .accessibilityLabel("Sort By")
        .accessibilityValue(sort.displayName)
    }

    private var filterMenu: some View {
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
            Label("Filter", systemImage: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                .labelStyle(IOSQuietLabelStyle(isNamed: sizeClass != .compact))
        }
        .accessibilityLabel("Filter")
        .accessibilityValue(filterValue)
    }

    private var filterValue: String {
        [filter.unwatchedOnly ? String(localized: "Unwatched") : nil, filter.genre, filter.decade.map(LibraryFilter.decadeTitle)]
            .compactMap(\.self).joined(separator: ", ")
    }
}
