// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The collections by streaming service, on the Collections page and on Home, where `opensAll` makes
/// the title lead to that page.
struct IOSStreamingShelf: View {
    let platforms: [SmartCollection]
    var scope = CollectionScope.all
    var opensAll = false
    @EnvironmentObject private var browse: BrowseStore

    var body: some View {
        if !platforms.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                IOSShelfRow(kind: .square, items: platforms) {
                    IOSPlexShelfHeader(title: String(localized: "Streaming Services"), route: opensAll ? IOSCollectionRoute.all : nil)
                } tile: { collection, width in
                    NavigationLink(value: IOSCollectionRoute.smart(collection.kind, scope)) { IOSStreamingTile(collection: collection, width: width) }
                        .buttonStyle(.plain)
                }
                // TMDB asks for JustWatch to be named wherever its data shows.
                if browse.catalog.guide?.isAvailable == true {
                    Text("Availability by JustWatch").font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, IOSShelfGeometry.leading)
                }
            }
            .task { await StreamingLogos.shared.load() }
        }
    }
}

/// A service's square logo over its name, which stands in for a logo that is missing.
struct IOSStreamingTile: View {
    let collection: SmartCollection
    let width: CGFloat
    @ObservedObject private var logos = StreamingLogos.shared

    private var logo: URL? {
        guard case .platform(let platform) = collection.kind else { return nil }
        return logos.urls[platform]
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                AppTheme.surface
                Text(verbatim: collection.title)
                    .font(.headline)
                    .foregroundStyle(AppTheme.text)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
                    .padding(8)
                if let logo { IOSPlexImage(url: logo) }
            }
            .frame(width: width, height: width)
            .clipShape(.rect(cornerRadius: width * 0.17, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: width * 0.17, style: .continuous).strokeBorder(.white.opacity(0.12)) }
            .tileHover(cornerRadius: width * 0.17)
            Text(verbatim: collection.title).font(.caption).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
        }
        .frame(width: width)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: collection.title))
        .accessibilityValue("\(collection.count) items")
    }
}

struct IOSCollectionShelf: View {
    let title: String
    let collections: [SmartCollection]
    var scope = CollectionScope.all
    var opensAll = false

    var body: some View {
        if !collections.isEmpty {
            IOSShelfRow(kind: .landscape, items: collections) {
                IOSPlexShelfHeader(title: title, route: opensAll ? IOSCollectionRoute.all : nil)
            } tile: { collection, width in
                NavigationLink(value: IOSCollectionRoute.smart(collection.kind, scope)) { IOSCollectionCard(collection: collection, width: width) }
                    .buttonStyle(.plain)
            }
        }
    }
}

/// A collection's name over its cover.
struct IOSCollectionCard: View {
    let collection: SmartCollection
    let width: CGFloat
    @EnvironmentObject private var browse: BrowseStore
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let height = width * 9 / 16
        IOSPlexImage(url: artwork(width: Int(width * displayScale), height: Int(height * displayScale)))
            .frame(width: width, height: height)
            .overlay(Color.black.opacity(0.45))
            .overlay {
                Text(verbatim: collection.title)
                    .font(.title3.bold())
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(8)
            }
            .overlay(alignment: .bottomTrailing) {
                Text(collection.count, format: .number)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(8)
            }
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .tileHover(cornerRadius: 10)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: collection.title))
            .accessibilityValue("\(collection.count) items")
    }

    private func artwork(width: Int, height: Int) -> URL? {
        guard let cover = collection.cover else { return nil }
        // A poster is asked at its own shape, which the card crops: fitted to the card's it would come back tiny.
        return cover.artwork.backdrop == nil
            ? browse.artworkURL(for: cover, kind: .poster, width: width, height: width * 3 / 2)
            : browse.artworkURL(for: cover, kind: .backdrop, width: width, height: height)
    }
}

/// How far the first reading of the libraries is, or that a server stopped answering before the end.
struct IOSCatalogProgress: View {
    @EnvironmentObject private var browse: BrowseStore
    @State private var progress: LibraryCatalog.Progress?
    @State private var isUnfinished = false

    var body: some View {
        Group {
            if let progress, progress.total > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(progress.library): \(progress.read) of \(progress.total) titles read")
                    ProgressView(value: Double(min(progress.read, progress.total)), total: Double(progress.total))
                    Text("Collections fill up as your libraries are read.")
                }
            } else if isUnfinished {
                Text("Some titles could not be read yet. Pull down to try again.")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .frame(maxWidth: 420, alignment: .leading)
        .padding(.horizontal, IOSShelfGeometry.leading)
        .onReceive(browse.catalog.$progress) { progress = $0 }
        .onReceive(browse.catalog.$unfinished) { isUnfinished = !$0.isEmpty }
    }
}

extension View {
    /// Keeps `collections` at what the shown libraries' titles make, and looks up where they stream.
    func loadsSmartCollections(_ scope: CollectionScope = .all, into collections: Binding<SmartCollections?>, when enabled: Bool = true) -> some View {
        modifier(SmartCollectionsLoader(scope: scope, collections: collections, enabled: enabled))
    }
}

private struct SmartCollectionsLoader: ViewModifier {
    let scope: CollectionScope
    @Binding var collections: SmartCollections?
    let enabled: Bool
    @EnvironmentObject private var browse: BrowseStore
    @State private var revision = 0

    private struct Inputs: Equatable {
        let scope: CollectionScope
        let enabled: Bool
        let revision: Int
        let hidden: Set<String>
    }

    func body(content: Content) -> some View {
        content
            .onReceive(browse.catalog.$revision) { revision = $0 }
            .task(id: Inputs(scope: scope, enabled: enabled, revision: revision, hidden: browse.hiddenSidebarLibraries)) {
                guard enabled else { return }
                let found = await browse.smartCollections(scope)
                guard !Task.isCancelled else { return }
                collections = found
                browse.catalog.updateStreaming()
            }
    }
}
