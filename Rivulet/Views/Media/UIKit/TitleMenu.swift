// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// The long-press menu of a title outside Home: Home's tile menu, less the Go to entries, which lead back to the
/// page it opens on. `offersDelete` is for the pages that take a deleted title out of their list.
@MainActor
enum TitleMenu {
    static func present(for item: MediaItem, from host: UIViewController, sourceFrame: CGRect, offersDelete: Bool = true,
                        play: @escaping (_ sourceID: String?, _ fromBeginning: Bool) -> Void,
                        moreInfo: @escaping () -> Void) {
        guard host.presentedViewController == nil,
              let provider = MediaProviderRegistry.shared.provider(for: item.ref.providerID) else { return }
        Task { @MainActor [weak host] in
            let refresh = await provider.canRefreshMetadata()
            guard let host, host.presentedViewController == nil else { return }
            var sections = PlexHomeViewController.providerTileMenuSections(
                for: item, provider: provider, isContinueWatching: false, canRefreshMetadata: refresh,
                onWatchFromBeginning: { play(nil, true) },
                onMoreInfo: moreInfo,
                onPlayVersion: { [weak host] in
                    Task { @MainActor in
                        guard let host, let detail = try? await provider.fullDetail(for: item.ref) else { return }
                        VersionPicker.present(VersionPicker.versions(in: detail), from: host, sourceFrame: sourceFrame) {
                            play($0, false)
                        }
                    }
                },
                onAddToPlaylist: { [weak host] in
                    guard let host else { return }
                    PlaylistMenus.presentAddToPlaylist(for: item, from: host, sourceFrame: sourceFrame)
                })
            sections = await PlexHomeViewController.addingServerEntries(to: sections, for: item,
                                                                        provider: provider, from: host, offersDelete: offersDelete)
            guard host.presentedViewController == nil else { return }
            // animated: false; the popup runs its own entrance from the thumb.
            host.present(TileMenuPopupViewController(sections: sections, sourceFrame: sourceFrame), animated: false)
        }
    }
}
