// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//
//  ContentProvider.swift
//  TopShelfExtension
//
//  TV Services extension: what the Home Screen shows above the apps, full screen slides or a poster row.
//

import TVServices
import os.log

private let logger = Logger(subsystem: "com.gstudios.rivulet.TopShelfExtension", category: "ContentProvider")

class ContentProvider: TVTopShelfContentProvider {

    override func loadTopShelfContent() async -> TVTopShelfContent? {
        let cache = TopShelfCache.shared
        let items = cache.readItems()
        // Until the app has prepared slides, the poster row stands in.
        let slides = cache.fullScreen ? cache.readSlides().compactMap(slide) : []
        let sections = slides.isEmpty ? posterSections(items) : []
        let returned = slides.count + sections.reduce(0) { $0 + $1.items.count }
        cache.noteRead(cached: items.count, returned: returned)
        logger.info("TopShelf: \(items.count) items cached, \(slides.count) slides and \(sections.count) sections shown")
        if !slides.isEmpty { return TVTopShelfCarouselContent(style: .details, items: slides) }
        return sections.isEmpty ? nil : TVTopShelfSectionedContent(sections: sections)
    }

    // MARK: - Full screen

    private func slide(_ item: TopShelfItem) -> TVTopShelfCarouselItem? {
        guard let playURL = RivuletLink(.play, ratingKey: item.ratingKey, server: item.serverIdentifier).url,
              let detailURL = RivuletLink(.detail, ratingKey: item.ratingKey, server: item.serverIdentifier).url,
              let picture = picture(of: item)
        else { return nil }
        let slide = TVTopShelfCarouselItem(identifier: "\(item.serverIdentifier)|\(item.ratingKey)")
        slide.setImageURL(picture, for: .screenScale1x)
        slide.setImageURL(picture, for: .screenScale2x)
        slide.playAction = TVTopShelfAction(url: playURL)
        slide.displayAction = TVTopShelfAction(url: detailURL)
        // Read aloud, but not drawn (tvOS 27): the picture carries the title, and the summary opens with the reason.
        slide.title = item.subtitle ?? item.title
        slide.contextTitle = item.reason.map(reasonTitle)
        let facts = item.facts
        slide.summary = [[slide.contextTitle, episodeLine(item)].compactMap { $0 }.joined(separator: " · "), facts?.summary ?? ""]
            .filter { !$0.isEmpty }.joined(separator: "\n")
        if let genres = facts?.genres, !genres.isEmpty { slide.genre = genres.joined(separator: ", ") }
        if let duration = facts?.duration, duration > 0 { slide.duration = duration }
        slide.creationDate = facts?.released
        slide.mediaOptions = mediaOptions(facts?.badges ?? [])
        slide.namedAttributes = attributes(facts)
        return slide
    }

    /// The backdrop with the logo or title the app drew on it, else the plain backdrop, else the poster.
    private func picture(of item: TopShelfItem) -> URL? {
        if let name = item.compositeFileName, let file = TopShelfCache.shared.compositeFileURL(fileName: name),
           FileManager.default.fileExists(atPath: file.path) { return file }
        return URL(string: item.wideImageURL.isEmpty ? item.imageURL : item.wideImageURL)
    }

    private func reasonTitle(_ reason: TopShelfItem.Reason) -> String {
        switch reason {
        case .continuing: String(localized: "Continue Watching")
        case .new: String(localized: "Recently Added")
        case .suggested: String(localized: "Suggested for You")
        }
    }

    private func episodeLine(_ item: TopShelfItem) -> String? {
        guard item.subtitle != nil else { return nil }
        guard let season = item.seasonNumber, let episode = item.episodeNumber else { return item.title }
        return String(localized: "S\(season), E\(episode) · \(item.title)")
    }

    private func attributes(_ facts: TopShelfItem.Facts?) -> [TVTopShelfNamedAttribute] {
        let rating = [facts?.score, facts?.ageRating].compactMap { $0 }.filter { !$0.isEmpty }
        return [(String(localized: "Rating"), rating), (String(localized: "Cast"), facts?.cast ?? [])]
            .filter { !$0.1.isEmpty }
            .map { TVTopShelfNamedAttribute(name: $0.0, values: $0.1) }
    }

    private func mediaOptions(_ badges: [String]) -> TVTopShelfCarouselItem.MediaOptions {
        var options: TVTopShelfCarouselItem.MediaOptions = []
        if badges.contains("4K") { options.insert(.videoResolution4K) } else if badges.contains("HD") { options.insert(.videoResolutionHD) }
        if badges.contains("DV") {
            options.insert(.videoColorSpaceDolbyVision)
        } else if badges.contains(where: { $0.hasPrefix("HDR") }) {
            options.insert(.videoColorSpaceHDR)
        }
        if badges.contains("Atmos") { options.insert(.audioDolbyAtmos) }
        if badges.contains("CC") { options.insert(.audioTranscriptionClosedCaptioning) }
        if badges.contains("SDH") { options.insert(.audioTranscriptionSDH) }
        if badges.contains("AD") { options.insert(.audioDescription) }
        return options
    }

    // MARK: - Poster row

    private func posterSections(_ items: [TopShelfItem]) -> [TVTopShelfItemCollection<TVTopShelfSectionedItem>] {
        // Progress bars only on Continue Watching; a Recently Added tile's bar is noise.
        // The app writes the English title as an id; the shelf shows it translated.
        let leadIsRecent = TopShelfCache.shared.sectionTitle == "Recently Added"
        let lead = TVTopShelfItemCollection(items: items.compactMap { posterItem($0, showsProgress: !leadIsRecent) })
        lead.title = leadIsRecent ? String(localized: "Recently Added") : String(localized: "Continue Watching")
        let recent = TVTopShelfItemCollection(items: TopShelfCache.shared.readRecentItems().compactMap { posterItem($0, showsProgress: false) })
        recent.title = String(localized: "Recently Added")
        return [lead, recent].filter { !$0.items.isEmpty }
    }

    /// A poster tile for the sectioned row, the way Plex's Top Shelf looks.
    private func posterItem(_ item: TopShelfItem, showsProgress: Bool) -> TVTopShelfSectionedItem? {
        guard let playURL = RivuletLink(.play, ratingKey: item.ratingKey, server: item.serverIdentifier).url,
              let detailURL = RivuletLink(.detail, ratingKey: item.ratingKey, server: item.serverIdentifier).url
        else { return nil }
        let tile = TVTopShelfSectionedItem(identifier: item.ratingKey)
        tile.imageShape = .poster
        // One line under the poster, which already shows the show: the episode, or the show and season.
        if let s = item.seasonNumber, let e = item.episodeNumber {
            tile.title = String(localized: "S\(s), E\(e) · \(item.title)")
        } else if let show = item.subtitle {
            tile.title = "\(show) · \(item.title)"
        } else {
            tile.title = item.title
        }
        if showsProgress, item.progress > 0 { tile.playbackProgress = item.progress }
        if let url = URL(string: item.imageURL.isEmpty ? item.wideImageURL : item.imageURL) {
            tile.setImageURL(url, for: .screenScale1x)
            tile.setImageURL(url, for: .screenScale2x)
        }
        tile.playAction = TVTopShelfAction(url: playURL)
        tile.displayAction = TVTopShelfAction(url: detailURL)
        return tile
    }
}
