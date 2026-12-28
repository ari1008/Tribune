// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// "Problem?" in a title page's action row, once Seerr is known to have the title: what is wrong, which season of a show,
/// then a last question before anything is sent.
@MainActor
final class DetailProblemButton {
    private let report = ProblemReport()
    private let host: () -> UIViewController?
    private var work: Task<Void, Never>?
    private weak var button: FocusableActionButton?

    /// `show` is given the button to add, once, when there is something to report.
    init(_ detail: MediaItemDetail, host: @escaping () -> UIViewController?, show: @escaping (FocusableActionButton) -> Void) {
        self.host = host
        work = Task { [weak self, report] in
            await report.load(detail, on: SignedInServers.providers)
            guard !Task.isCancelled, report.target != nil, let self else { return }
            let button = FocusableActionButton.action(String(localized: "Problem?"), systemImage: "exclamationmark.bubble")
            button.accessibilityLabel = String(localized: "Report a Problem")
            button.onPrimaryAction = { [weak self] in self?.chooseProblem() }
            self.button = button
            show(button)
        }
    }

    deinit { work?.cancel() }

    // MARK: Steps

    private func chooseProblem() {
        guard let target = report.target, !report.isSending else { return }
        menu(TitleProblem.allCases.map { problem in
            TileMenuAction(verbatim: problem.title, systemImage: problem.symbol) { [weak self] in self?.chooseSeason(problem) }
        }, detail: target.episode.map { String(localized: "S\($0.season), E\($0.number)") })
    }

    private func chooseSeason(_ problem: TitleProblem) {
        guard let target = report.target else { return }
        guard target.episode == nil, target.seasons.count > 1 else { return write(problem, season: target.episode == nil ? target.seasons.first : nil) }
        let all = TileMenuAction(title: "All Seasons", systemImage: "square.stack") { [weak self] in self?.write(problem, season: nil) }
        menu([all] + target.seasons.map { season in
            TileMenuAction(title: "Season \(season)", systemImage: "rectangle.stack") { [weak self] in self?.write(problem, season: season) }
        }, detail: problem.title)
    }

    /// "Something Else" has to say what; the others go with their name alone, since typing with a remote is slow.
    private func write(_ problem: TitleProblem, season: Int?) {
        guard problem.needsNote else { return confirm(problem, note: "", season: season) }
        host()?.present(TextEntryViewController(
            title: String(localized: "What's Wrong?"), fieldName: String(localized: "What's Wrong?"), initialText: "", allowsEmpty: false,
            onCommit: { [weak self] in self?.confirm(problem, note: $0, season: season) }), animated: true)
    }

    private func confirm(_ problem: TitleProblem, note: String, season: Int?) {
        guard let target = report.target, ProblemReport.canSend(problem, note: note) else { return }
        let place = target.episode.map { String(localized: "S\($0.season), E\($0.number)") } ?? season.map { String(localized: "Season \($0)") }
        let what = [target.title, place, note.isEmpty ? problem.title : note].compactMap(\.self).joined(separator: " · ")
        let again = target.reported.contains(problem) ? "\n" + String(localized: "Already reported, and not fixed yet.") : ""
        whenClear { [weak self] host in
            host.present(ConfirmationPopupViewController(
                title: String(localized: "Report a Problem"),
                message: what + "\n" + String(localized: "Sent to \(target.seerrName) under your name. It is about the copy on \(target.serverName).") + again,
                confirmTitle: String(localized: "Send"), onConfirm: { self?.send(problem, note: note, season: season) }), animated: true)
        }
    }

    private func send(_ problem: TitleProblem, note: String, season: Int?) {
        Task {
            let title: String, message: String
            do {
                try await report.send(problem, note: note, season: season)
                (title, message) = (String(localized: "Report Sent"), String(localized: "Whoever runs \(report.target?.seerrName ?? "Seerr") can see it now."))
            } catch {
                (title, message) = (String(localized: "Couldn't Send"), error.localizedDescription)
            }
            whenClear { host in
                host.present(ConfirmationPopupViewController(title: title, message: message, confirmTitle: String(localized: "OK"),
                                                             cancelTitle: nil, onConfirm: {}), animated: true)
            }
        }
    }

    // MARK: Presenting

    private func menu(_ actions: [TileMenuAction], detail: String?) {
        let frame = button.map { $0.convert($0.bounds, to: nil) }
        whenClear { [report] host in
            host.present(TileMenuPopupViewController(sections: [actions], sourceFrame: frame,
                                                     header: TileMenuHeader(title: report.target?.title ?? "", detail: detail)), animated: false)
        }
    }

    /// The step before may still be closing: a popup presented over it would leave with it.
    private func whenClear(_ present: @escaping (UIViewController) -> Void) {
        Task { [host] in
            for _ in 0..<40 {
                guard let host = host() else { return }
                if host.presentedViewController == nil { return present(host) }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}
