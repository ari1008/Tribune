// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// What the live player offers besides its few buttons. Equatable, because the player redraws with every
/// clock tick: a menu drawn again closes as soon as it opens.
struct IOSLivePlayerMenu<Label: View>: View, Equatable {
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
    @ViewBuilder let label: () -> Label
    @ObservedObject private var store = LiveTVDataStore.shared

    nonisolated static func == (one: Self, other: Self) -> Bool {
        let samePictureInPicture = (one.pictureInPicture == nil) == (other.pictureInPicture == nil)
        return samePictureInPicture && one.channel == other.channel && one.isMuted == other.isMuted
            && one.quality == other.quality && one.programmeID == other.programmeID
    }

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
                Button("Why Is It Stuttering?", systemImage: "stethoscope", action: testStutter)
            }
        } label: {
            label()
        }
        .accessibilityLabel("More")
    }

    private var favorite: some View {
        let isFavorite = store.isFavorite(channel)
        return Button(isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: isFavorite ? "star.fill" : "star") {
            store.toggleFavorite(channel)
        }
    }
}
