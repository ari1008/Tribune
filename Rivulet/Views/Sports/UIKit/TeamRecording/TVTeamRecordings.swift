// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import UIKit

/// Keeps the recorded teams' matches set on the Apple TV, where a server does the recording: at launch, on coming back
/// to the app, and when the guide changes. tvOS gives a closed app no moment for it.
@MainActor
enum TVTeamRecordings {
    private static var subscription: AnyCancellable?
    private static var watch: MatchStartWatch?

    /// Call at launch.
    static func start() {
        subscription = Publishers.Merge(
            NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification).map { _ in () },
            LiveTVDataStore.shared.$isLoadingEPG.removeDuplicates().filter { !$0 }.map { _ in () })
            .debounce(for: .seconds(3), scheduler: DispatchQueue.main)
            // Without the guide no match has a channel.
            .sink { if !LiveTVDataStore.shared.epg.isEmpty { Task { await TeamRecordings.shared.refresh() } } }
        watch = MatchStartWatch(environment: .app(
            ask: { question in await LiveProgramMenu.topViewController()?.answer(to: question) ?? true },
            stopPlaying: {
                var top = LiveProgramMenu.topViewController()
                while let shown = top, !(shown is LiveTVAetherPlayerViewController || shown is LiveMultiviewViewController
                                         || shown is ReplayPlayerViewController) { top = shown.presentingViewController }
                top?.presentingViewController?.dismiss(animated: true)
            }))
        watch?.start()
    }

    /// The rows of a match's menu: its teams' switches, and what to change about this match.
    static func actions(for event: SportEvent) -> [TileMenuAction] {
        let recordings = TeamRecordings.shared, follows = SportFollowStore.shared
        guard !event.isRace, event.competition?.sport != .tennis else { return [] }
        let match = (recordings.states[event.id]?.actions ?? []).map { action in
            TileMenuAction(verbatim: action.title, systemImage: action.systemImage) { Task { await recordings.perform(action, on: event) } }
        }
        let teams = event.sides.map(\.team).filter { follows.follows($0) || recordings.records($0) }.map { team in
            let isRecorded = recordings.records(team)
            return TileMenuAction(title: isRecorded ? "Stop Recording \(team.shortName) Matches" : "Record All \(team.shortName) Matches",
                                  systemImage: isRecorded ? "record.circle.fill" : "record.circle") { toggle(team, isRecorded: !isRecorded) }
        }
        // Last, and the switches first: a row that appears must not slide another under the focus.
        return teams + match
    }

    private static func toggle(_ team: SportTeam, isRecorded: Bool) {
        let canRecord = LiveTVDataStore.shared.hasRecordingSources
        if isRecorded { explain(team, canRecord: canRecord) }
        guard canRecord || !isRecorded else { return }
        Task { await TeamRecordings.shared.set(team, isRecorded: isRecorded) }
    }

    private static func explain(_ team: SportTeam, canRecord: Bool) {
        let alert = UIAlertController(
            title: canRecord ? String(localized: "\(team.shortName) Matches Will Be Recorded") : String(localized: "Nothing Can Record Yet"),
            message: canRecord
                ? String(localized: "Your server records them, even when Rivulet is closed. New matches are looked for only while Rivulet is open: tvOS doesn’t let a closed app do it. When a subscription gives one stream at a time, nothing else of it can play while a match records.")
                : String(localized: "An Apple TV can’t record by itself. Add Dispatcharr in Settings, or switch this on from your iPhone or iPad."),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        LiveProgramMenu.topViewController()?.present(alert, animated: true)
    }
}

extension UIViewController {
    /// Shows `question` as an alert. Menu answers no.
    func answer(to question: LiveStartQuestion) async -> Bool {
        let alert = UIAlertController(title: question.title, message: question.message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: question.yes, style: .default) { _ in question.answer(true) })
        alert.addAction(UIAlertAction(title: question.no, style: .cancel) { _ in question.answer(false) })
        let answer = await question.ask { present(alert, animated: true) }
        // Answered another way (Back, the background, the time that ran out): the alert is still up.
        if alert.presentingViewController != nil, !alert.isBeingDismissed { alert.dismiss(animated: false) }
        return answer
    }
}
