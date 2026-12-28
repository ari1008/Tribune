// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//
//  TopShelfItem.swift
//  Rivulet
//
//  Lightweight model for Top Shelf extension data sharing.
//  DUPLICATED verbatim in TopShelfExtension/TopShelfItem.swift — keep identical.
//

import Foundation

struct TopShelfItem: Codable, Sendable {
    let ratingKey: String
    let title: String            // movie name, or EPISODE name for episodes
    let subtitle: String?        // nil for movies; SHOW name for episodes
    var seasonNumber: Int? = nil // episodes only
    var episodeNumber: Int? = nil
    let imageURL: String         // tall poster (wide-art fallback)
    let wideImageURL: String     // 16:9 backdrop art
    var logoImageURL: String     // clearLogo URL, "" when none
    var compositeFileName: String?  // "<ratingKey>.jpg" when a composite was written, else nil
    let progress: Double
    let type: String             // "movie" or "episode"
    let lastWatched: Date
    let serverIdentifier: String
    /// Full screen slides only: why the title is there, and what is written about it.
    var reason: Reason? = nil
    var facts: Facts? = nil

    enum Reason: String, Codable, Sendable { case continuing, new, suggested }

    struct Facts: Codable, Equatable, Sendable {
        var summary: String?
        var genres: [String] = []
        var duration: TimeInterval?
        var released: Date?
        var ageRating: String?
        var score: String?          // "7.6/10", "89%"
        var cast: [String] = []
        var badges: [String] = []   // `MediaSource.detailBadges`: "4K", "DV", "Atmos"
        var readAt = Date.distantPast
    }
}
