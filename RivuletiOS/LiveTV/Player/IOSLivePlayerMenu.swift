// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// What the live player offers besides its few buttons. Used with `.equatable()`: the player redraws several times
/// a second, and an open menu rebuilt that often answers no tap.
struct IOSLivePlayerMenu<Label: View>: View {
    let channel: UnifiedChannel
    let isMuted: Bool
    /// Nil when the station has one copy only.
    let quality: String?
    let showChannels: () -> Void
    let showQuality: () -> Void
    /// The programme `showInfo` opens.
    let programmeID: String?
    /// Nil when the guide says nothing.
    let showInfo: (() -> Void)?
    let openMultiview: () -> Void
    /// Nil when the device cannot.
    let pictureInPicture: (() -> Void)?
    let toggleMute: () -> Void
    let testStutter: () -> Void
    @ObservedObject var sleepTimer: SleepTimer
    let playing: SleepTimer.Playing
    @ViewBuilder let label: () -> Label
    @ObservedObject private var store = LiveTVDataStore.shared

    var body: some View {
        Menu {
            Section {
                Button("Channels", systemImage: "list.bullet", action: showChannels)
                if let quality {
                    Button(action: showQuality) {
                        Text("Quality")
                        Text(verbatim: quality)
                        Image(systemName: "sparkles.tv")
                    }
                }
                if let showInfo { Button("Info", systemImage: "info.circle", action: showInfo) }
                favorite
            }
            Section {
                if store.allowsMultiview { Button("Multiview", systemImage: "rectangle.split.2x2", action: openMultiview) }
                if let pictureInPicture { Button("Picture in Picture", systemImage: "pip.enter", action: pictureInPicture) }
                Button(isMuted ? "Unmute" : "Mute", systemImage: isMuted ? "speaker.wave.2" : "speaker.slash", action: toggleMute)
            }
            Section {
                Menu {
                    IOSSleepTimerChoices(timer: sleepTimer, playing: playing)
                } label: {
                    Text("Sleep Timer")
                    if sleepTimer.choice != .off { Text(sleepTimer.summary(playing: playing)) }
                    Image(systemName: sleepTimer.symbol)
                }
                Button("Why Is It Stuttering?", systemImage: "stethoscope", action: testStutter)
            }
        } label: {
            label()
        }
        .accessibilityLabel("More")
    }

    /// The end moves by fractions of a second behind live, which nobody reads.
    private var endsAt: Date? {
        if case .programme(let end) = playing { end } else { nil }
    }

    private var favorite: some View {
        let isFavorite = store.isFavorite(channel)
        return Button(isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: isFavorite ? "star.fill" : "star") {
            store.toggleFavorite(channel)
        }
    }
}

extension IOSLivePlayerMenu: @MainActor Equatable {
    static func == (old: Self, new: Self) -> Bool {
        let sameEnd = switch (old.endsAt, new.endsAt) {
        case (nil, nil): true
        case let (a?, b?): abs(a.timeIntervalSince(b)) < 5
        default: false
        }
        return sameEnd && old.channel == new.channel && old.programmeID == new.programmeID && old.isMuted == new.isMuted && old.quality == new.quality
            && (old.showInfo == nil) == (new.showInfo == nil) && (old.pictureInPicture == nil) == (new.pictureInPicture == nil)
    }
}
