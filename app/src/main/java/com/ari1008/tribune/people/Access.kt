// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.people

import com.ari1008.tribune.ui.AccountPart
import com.ari1008.tribune.films.PanelId
import com.ari1008.tribune.live.ReplayId
import com.ari1008.tribune.player.RecordedId
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.Tab

/**
 * What the person here may open. A page they may not is never offered; this is for what leads to one all the same, such as
 * a notification or what was open before.
 */
data class Access(
    val people: People,
    /** Whether there is live TV for them: the home's, or their own. */ val hasLive: Boolean,
    /** Whether that subscription is one they set up. */ val ownsLive: Boolean,
    /** Whether there is a subscription at all: whoever runs the app may open Live TV without one, to add it. */ val hasSource: Boolean = hasLive,
) {
    val isManager get() = people.isManager
    val isChild get() = people.childAge != null
    /** The films of a subscription say nothing of the age they are for. */
    val hasPanelFilms get() = hasLive && !isChild

    /** Live TV has its tab once there is something to watch in it. */
    fun shows(tab: Tab): Boolean = allows(tab.page) && (tab != Tab.LIVE || hasSource)

    fun allows(page: Page): Boolean = when (page) {
        Page.Live, is Page.Watch, is Page.Multiview, is Page.CatchUp, Page.Replay, Page.Recordings -> hasLive
        is Page.Play -> allows(page.id)
        is Page.Detail -> allows(page.id)
        Page.Adults, is Page.FolderCode -> hasLive && !isChild
        Page.LiveSettings, Page.LiveFolders -> ownsLive
        Page.Recorder, Page.SendSettings, Page.ReceiveSettings, Page.AddServer, Page.Invite, Page.People, is Page.OwnUser, Page.Manage, is Page.ManageUser, is Page.NewUser -> isManager
        Page.Services, Page.Tailscale -> isManager
        is Page.Settings -> when (page.part) { AccountPart.SERVERS, AccountPart.TRANSFER -> isManager; AccountPart.LIVE, AccountPart.MUSIC -> !isChild; else -> true }
        is Page.PersonSettings -> isManager || !isChild && page.id == people.activeId
        Page.OwnLive -> !isManager && !isChild && (!hasLive || ownsLive)
        Page.Alerts, is Page.Requests, is Page.Wanted, Page.Discover, is Page.Year, is Page.Known, is Page.Filmography, Page.SeerrAccount, Page.Tracking,
        is Page.Album, is Page.Artist, is Page.MusicList, is Page.MusicGenre, Page.MusicSearch, Page.Playing,
        is Page.Photos, is Page.PhotoMap, is Page.PhotoView -> !isChild
        else -> true
    }

    private fun allows(title: String) = when {
        title.startsWith(PanelId.SOURCE) -> hasPanelFilms
        ReplayId.isOne(title) || RecordedId.isOne(title) -> hasLive
        else -> true
    }
}
