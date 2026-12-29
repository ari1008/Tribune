// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import XCTest
@testable import Rivulet

@MainActor
final class FoundSubtitlesTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "found-\(UUID().uuidString)")
    private lazy var store = AddedSubtitleStore(directory: directory)

    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    private func add(_ line: String, _ language: String, to key: String = "k") throws {
        try store.add(SubtitleFile(name: "a.srt", format: .srt, data: srt(line)), name: line, language: language, to: key)
    }

    func test_tracksReopenWithTheOneLastUsed() async throws {
        try add("Bonjour", "fr")
        try add("Hello", "en")
        let found = FoundSubtitles(store: store)
        found.open("k")
        XCTAssertEqual(found.tracks.map(\.languageCode), ["fr", "en"])
        XCTAssertTrue(found.tracks.allSatisfy { FoundSubtitles.isFound($0.id) && UniversalPlayerViewModel.isDrawnByApp($0.id) })
        XCTAssertEqual(found.selectedTrackID, found.tracks[1].id)
        let cues = await found.cues(found.tracks[0].id)
        XCTAssertEqual(cues.map(\.startTime), [1])
        guard case .text("Bonjour")? = cues.first?.body else { return XCTFail("wrong text") }
    }

    func test_anotherTrackOrAnotherTitleLeavesNoneOn() throws {
        try add("Bonjour", "fr")
        let found = FoundSubtitles(store: store)
        found.open("k")
        found.select(3)
        XCTAssertNil(found.selectedTrackID)
        found.open("other")
        XCTAssertTrue(found.tracks.isEmpty)
    }

    func test_onlyTheAppsOwnIdsAreDrawnByIt() {
        XCTAssertFalse(UniversalPlayerViewModel.isDrawnByApp(nil))
        XCTAssertFalse(UniversalPlayerViewModel.isDrawnByApp(12))
        XCTAssertTrue(UniversalPlayerViewModel.isDrawnByApp(UniversalPlayerViewModel.generatedSubtitleId))
        XCTAssertFalse(FoundSubtitles.isFound(UniversalPlayerViewModel.generatedSubtitleId))
    }

    func test_picturesAndBrokenFilesGiveNothing() {
        XCTAssertTrue(FoundSubtitles.cues(Data([1, 2]), .sup).isEmpty)
        XCTAssertTrue(FoundSubtitles.cues(Data("<html>".utf8), .srt).isEmpty)
    }

    func test_aContextNamesTheTitle() {
        let item = PlexMetadata(ratingKey: "7", type: "movie", title: "Dune")
        XCTAssertNotNil(SubtitleContext(item: item).key)
        XCTAssertNil(SubtitleContext(item: item, isStacked: true).key)
    }
}
