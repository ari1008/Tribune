// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

/// Who gets the Discover page, on every app. Its rows come from TMDB's whole catalog and no server's ratings sort them, so
/// it is for nobody whose content is limited.
@MainActor
enum DiscoverOffer {
    static func isOffered(plexSignedIn: Bool) -> Bool {
        isOffered(plexSignedIn: plexSignedIn, childAge: ViewerStore.shared.childAge,
                  isContentLimited: PlexUserProfileManager.shared.isContentLimitedProfile)
    }

    /// `childAge` is that of a child among the people at home, `isContentLimited` Plex's own limits on a Home profile.
    static func isOffered(plexSignedIn: Bool, childAge: Int?, isContentLimited: Bool) -> Bool {
        plexSignedIn && childAge == nil && !isContentLimited
    }
}
