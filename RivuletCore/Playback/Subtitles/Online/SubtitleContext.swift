// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// What the subtitle search needs to know about the playing title, whichever player plays it.
nonisolated struct SubtitleContext: Sendable {
    let item: PlexMetadata
    /// Set when a provider (Jellyfin, Emby, Silo, IPTV) plays; `item` is then its display shim.
    var playback: ProviderPlayback?
    var serverURL = ""
    var token = ""
    var headers: [String: String] = [:]
    /// The original file, on this device or on the server. Nil when only a conversion can be reached.
    var fileURL: URL?
    /// The server a downloaded file came from, which may not be the current one.
    var downloadProviderID: String?
    /// A title in several files would need one subtitle for each, so none can be added.
    var isStacked = false

    /// Names the title for its added subtitles, the same streamed or downloaded. Nil when added files can't fit it.
    @MainActor var key: String? {
        guard !isStacked else { return nil }
        if let ref = playback?.item.ref { return "\(ref.providerID)|\(ref.itemID)" }
        guard let id = item.ratingKey else { return nil }
        return "\(downloadProviderID ?? DownloadIdentity.plexProviderID(machineID: item.serverID ?? ClientHost.offline.currentServerID))|\(id)"
    }

    var fileName: String? { item.Media?.first?.Part?.first?.file.map { ($0 as NSString).lastPathComponent } }
}

extension PlexPlaybackRequest {
    var addedSubtitlesKey: String? { subtitleContext.key }

    var subtitleContext: SubtitleContext {
        SubtitleContext(item: item, playback: providerPlayback, serverURL: serverURL, token: token, headers: headers,
                        fileURL: originalFile, downloadProviderID: isLocal ? downloadProviderID : nil, isStacked: isStacked)
    }

    private var originalFile: URL? {
        if isLocal { return url }
        if let providerPlayback { return plan == .original ? url : providerPlayback.quality.probeURL }
        return item.Media?.first?.Part?.first?.key.flatMap {
            PlexSession.directPlayURL(serverURL: serverURL, token: token, partKey: $0)
        }
    }
}

extension OnlineSubtitleFinder {
    /// Searches in the saved subtitle language, then English, with the person's own accounts.
    convenience init(for context: SubtitleContext, store: AddedSubtitleStore = .shared, install: @escaping Install) {
        let intent = TrackIntentStore.effectiveSubtitleIntent
        let preferred = SubtitleSearchLanguage.alpha2(preferred: intent.language, device: TrackLanguage.device)
        let hearingImpaired = switch intent {
        case .off: false
        case .track(_, _, let hearingImpaired, _), .foreignAudio(_, let hearingImpaired, _): hearingImpaired
        }
        self.init(languages: preferred == "en" ? ["en"] : [preferred, "en"],
                  given: Set(context.key.map { store.title($0).files.compactMap(\.onlineID) } ?? []),
                  sources: { SubtitleAccounts.shared.sources },
                  query: { await SubtitleQuery.make(for: context, languages: $0, prefersHearingImpaired: hearingImpaired) },
                  install: install)
    }
}

extension RankedSubtitle {
    /// "French · SubDL · Same release", for a note or a row.
    var summary: String {
        [SubtitleLanguageName.display(subtitle.language), sources.map(\.name).joined(separator: ", "), match.label]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// "Same release · SubDL · SDH", for a list where the language is known.
    var detail: String {
        [match.label, sources.map(\.name).joined(separator: ", "),
         subtitle.isHearingImpaired ? "SDH" : nil,
         subtitle.isForced ? String(localized: "Forced") : nil,
         subtitle.isMachineMade ? String(localized: "Machine translation") : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

extension RankedSubtitle.Match {
    var label: String? {
        switch self {
        case .exact: String(localized: "Exact match")
        case .sameRelease: String(localized: "Same release")
        case .sameOrigin: String(localized: "Similar release")
        case .unknown: nil
        case .differentRelease: String(localized: "Other release")
        }
    }
}
