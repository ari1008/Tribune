// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The playing title's subtitles found online: the files kept for it, and the search for more.
/// The app draws them itself, so they show on every route, a server's conversion included.
/// `UniversalPlayerViewModel` decides which one is on.
@MainActor
final class FoundSubtitles {
    /// Turns itself on by default: a title without subtitles in the saved language gets them online.
    static let findsMissingKey = "findsMissingSubtitles"
    static var findsMissing: Bool { SettingsStore.bool(findsMissingKey, default: true) }

    /// Track ids from here down are found files, in the order they were found.
    nonisolated private static let firstTrackID = -100
    nonisolated static func isFound(_ trackID: Int?) -> Bool { trackID.map { $0 <= firstTrackID } ?? false }

    private let store: AddedSubtitleStore
    private var key: String?
    private var finder: OnlineSubtitleFinder?

    init(store: AddedSubtitleStore = .shared) { self.store = store }

    /// Opens a title's files. The search is kept while the title stays the same, so "next" goes on from there.
    func open(_ key: String?) {
        guard key != self.key else { return }
        self.key = key
        finder = nil
    }

    // MARK: - Files

    private var files: [AddedSubtitle] { key.map { store.title($0).files } ?? [] }

    var tracks: [MediaTrack] {
        files.enumerated().map { index, file in
            MediaTrack(id: Self.firstTrackID - index, name: file.name,
                       language: file.language.map(SubtitleLanguageName.display), languageCode: file.language,
                       codec: file.format.rawValue, isForced: file.isForced, isHearingImpaired: file.isHearingImpaired,
                       title: file.name, isExternal: true)
        }
    }

    func file(_ trackID: Int?) -> AddedSubtitle? {
        guard let trackID, Self.isFound(trackID), files.indices.contains(Self.firstTrackID - trackID) else { return nil }
        return files[Self.firstTrackID - trackID]
    }

    /// The one that was on when the title last played.
    var selectedTrackID: Int? {
        guard let key, let selected = store.title(key).selected else { return nil }
        return files.firstIndex { $0.id == selected }.map { Self.firstTrackID - $0 }
    }

    /// Remembers which one is on; nil when it is one of the server's, or none.
    func select(_ trackID: Int?) {
        if let key { store.select(file(trackID)?.id, in: key) }
    }

    func cues(_ trackID: Int) async -> [AetherSubtitleCue] {
        guard let key, let file = file(trackID) else { return [] }
        return await Self.cues(at: store.url(of: file, in: key), file.format)
    }

    @concurrent
    private nonisolated static func cues(at url: URL, _ format: SubtitleFile.Format) async -> [AetherSubtitleCue] {
        (try? Data(contentsOf: url)).map { cues($0, format) } ?? []
    }

    /// Text subtitles only, which is what the online sources have.
    nonisolated static func cues(_ data: Data, _ format: SubtitleFile.Format) -> [AetherSubtitleCue] {
        let parser: any SubtitleParser
        switch format {
        case .srt: parser = SRTParser()
        case .ass: parser = ASSParser()
        case .vtt: parser = VTTParser()
        case .sup, .idx: return []
        }
        guard let text = String(data: data, encoding: .utf8), let track = try? parser.parse(text) else { return [] }
        return track.cues.filter { !$0.text.isEmpty && $0.endTime > $0.startTime }
            .sorted { $0.startTime < $1.startTime }
            .enumerated().map { AetherSubtitleCue(id: $0, startTime: $1.startTime, endTime: $1.endTime, body: .text($1.text)) }
    }

    // MARK: - Finding

    /// Whether a source can know this title. A movie needs at least one account.
    static func canFind(_ item: PlexMetadata) -> Bool {
        guard let title = TrackedTitle(item) else { return false }
        return !OnlineSubtitleFinder.usable(SubtitleAccounts.shared.sources, isEpisode: title.episode != nil).isEmpty
    }

    /// The title's search. `install` gets the track id of each file kept, and says whether it was turned on.
    func finder(for context: SubtitleContext, install: @escaping (Int) -> Bool) -> OnlineSubtitleFinder {
        if let finder { return finder }
        let title = context.key
        let made = OnlineSubtitleFinder(for: context, store: store) { [weak self] file, online, name in
            // A file with nothing to draw is passed over, and so is one for a title that is no longer playing.
            guard await Self.isReadable(file), let self, let key = self.key, key == title, !Task.isCancelled,
                  let added = try? self.store.add(file, name: name, language: online.language, from: online, to: key),
                  let index = self.files.firstIndex(where: { $0.id == added.id }) else { return false }
            return install(Self.firstTrackID - index)
        }
        finder = made
        return made
    }

    @concurrent
    private nonisolated static func isReadable(_ file: SubtitleFile) async -> Bool { !cues(file.data, file.format).isEmpty }
}
