// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// Asks, over whatever is on screen, when a match is about to record on a stream in use.
@MainActor
enum IOSMatchStartPrompt {
    private static var watch: MatchStartWatch?

    /// Call at launch.
    static func start() {
        TeamRecordings.Environment.recordsHere = true
        watch = MatchStartWatch(environment: .app(ask: ask, stopPlaying: { IOSPlaybackController.shared.close() }))
        watch?.start()
    }

    private static func ask(_ question: LiveStartQuestion) async -> Bool {
        guard let host = topmost else { return true }
        let alert = UIAlertController(title: question.title, message: question.message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: question.yes, style: .default) { _ in question.answer(true) })
        alert.addAction(UIAlertAction(title: question.no, style: .cancel) { _ in question.answer(false) })
        let answer = await question.ask { host.present(alert, animated: true) }
        // Answered by the time that ran out: the alert is still up.
        if alert.presentingViewController != nil, !alert.isBeingDismissed { alert.dismiss(animated: true) }
        return answer
    }

    private static var topmost: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var top = scenes.first { $0.activationState == .foregroundActive }?.keyWindow?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}
