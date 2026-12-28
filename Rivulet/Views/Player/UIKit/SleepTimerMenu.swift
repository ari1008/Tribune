// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// The moon's menu, the same over a title and over a channel.
@MainActor
enum SleepTimerMenu {
    static func make(for timer: SleepTimer, playing: SleepTimer.Playing, onChosen: @escaping () -> Void) -> CardTrackListView {
        let choices = playing.choices
        let rows = choices.enumerated().map { index, choice in
            CardTrackListView.Row(title: SleepTimer.title(of: choice, playing: playing),
                                  subtitle: timer.detail(of: choice, playing: playing),
                                  trackId: index, isSelected: timer.choice == choice)
        }
        return CardTrackListView(header: String(localized: "Sleep Timer"), rows: rows, onSelect: { index in
            if let index, choices.indices.contains(index) { timer.choose(choices[index], playing: playing) }
            onChosen()
        })
    }
}
