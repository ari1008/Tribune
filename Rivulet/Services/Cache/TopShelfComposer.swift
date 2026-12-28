// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//
//  TopShelfComposer.swift
//  Rivulet
//
//  Builds the full screen slides' images in-app: downloads backdrop and logo,
//  composites them, and writes the result to the App Group container. The
//  extension only reads the files.
//  Never throws; any per-item failure falls back to the plain backdrop.
//

import UIKit

enum TopShelfComposer {

    /// `items` with `compositeFileName` set where a composite was produced. Prunes composite files to the current set.
    @MainActor
    static func composite(items: [TopShelfItem]) async -> [TopShelfItem] {
        // One run at a time, in call order: a prune never sees another run's files.
        let previous = inFlight
        let task = Task { @MainActor in
            _ = await previous?.value
            return await run(items: items)
        }
        inFlight = task
        return await task.value
    }

    @MainActor private static var inFlight: Task<[TopShelfItem], Never>?

    @MainActor
    private static func run(items: [TopShelfItem]) async -> [TopShelfItem] {
        var result = items
        for index in items.indices { result[index].compositeFileName = await compositeFile(for: items[index]) }
        let kept = Set(result.compactMap(\.compositeFileName))
        await ContinueWatchingCardCompositor.offPool { TopShelfCache.shared.pruneComposites(keeping: kept) }
        return result
    }

    /// The image's file name, once it is there: the backdrop with the logo, or with the title when there is none. Drawn once.
    @MainActor
    private static func compositeFile(for item: TopShelfItem) async -> String? {
        let backdropURL = item.wideImageURL.isEmpty ? item.imageURL : item.wideImageURL
        if let logoURL = URL(string: item.logoImageURL) {
            let name = fileName(for: item, backdropURL: backdropURL, mark: item.logoImageURL)
            if await exists(name) { return name }
            if let logo = await ImageCacheManager.shared.image(for: logoURL, quality: .full) {
                return await write(name, backdropURL: backdropURL) { logo }
            }
        }
        let title = item.subtitle ?? item.title
        let name = fileName(for: item, backdropURL: backdropURL, mark: "title:\(title)")
        if await exists(name) { return name }
        return await write(name, backdropURL: backdropURL) { TopShelfImageCompositor.titleImage(title) }
    }

    private static func fileName(for item: TopShelfItem, backdropURL: String, mark: String) -> String {
        TopShelfImageCompositor.fileName(ratingKey: item.ratingKey, backdropURL: backdropURL, logoURL: mark)
    }

    /// The App Group container lookup and the file write block, so they stay off the main actor.
    private static func exists(_ fileName: String) async -> Bool {
        await ContinueWatchingCardCompositor.offPool {
            TopShelfCache.shared.compositeFileURL(fileName: fileName).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        }
    }

    /// On the artwork queue, never the cooperative pool: the compositor analyses the backdrop.
    @MainActor
    private static func write(_ fileName: String, backdropURL: String, mark: @escaping @Sendable () -> UIImage) async -> String? {
        guard let url = URL(string: backdropURL),
              let backdrop = await ImageCacheManager.shared.image(for: url, quality: .full) else { return nil }
        let isWritten = await ContinueWatchingCardCompositor.offPool {
            guard let data = TopShelfImageCompositor.compose(backdrop: backdrop, logo: mark())
                .jpegData(compressionQuality: 0.9) else { return false }
            return TopShelfCache.shared.writeComposite(data, fileName: fileName)
        }
        return isWritten ? fileName : nil
    }
}
