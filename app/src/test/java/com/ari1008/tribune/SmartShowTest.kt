// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.downloads.Download
import com.ari1008.tribune.downloads.DownloadsFile
import com.ari1008.tribune.downloads.EpisodePlace
import com.ari1008.tribune.downloads.ShowCopy
import com.ari1008.tribune.downloads.SmartShow
import com.ari1008.tribune.downloads.show
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SmartShowTest {
    private val here = ShowCopy("nas", "s")
    private val show = SmartShow("Lost", listOf(here))
    private fun episode(season: Int, number: Int?, played: Boolean = false, id: String = "$season-$number") = Title(id, Kind.EPISODE, "", seriesId = "s", seasonNumber = season, number = number, played = played)
    private fun at(season: Int, number: Int) = EpisodePlace(season, number)
    private fun SmartShow.ids(episodes: List<Title>, onDevice: Set<EpisodePlace> = emptySet()) = next(episodes, onDevice).map { it.id }

    @Test fun theNextOneTakesThePlaceOfTheWatchedOne() {
        val all = listOf(episode(0, 1), episode(2, 1), episode(1, 3), episode(1, 1), episode(1, 2))
        assertEquals(listOf("1-2"), show.watched(at(1, 1), here).ids(all))
        assertEquals("into the next season", listOf("2-1"), show.watched(at(1, 3), here).ids(all))
        assertEquals(emptyList<String>(), show.ids(all))
    }

    @Test fun whatIsHereOrSeenIsPassedOver() {
        val all = listOf(episode(1, 2), episode(1, 3, played = true), episode(1, 4), episode(1, 5))
        assertEquals(listOf("1-4"), show.watched(at(1, 1), here).ids(all, setOf(at(1, 2))))
    }

    @Test fun severalWatchedOfflineAreMadeUpFor() {
        // The server has not been told of them yet.
        val all = (1..6).map { episode(1, it) }
        val two = show.watched(at(1, 1), here).watched(at(1, 2), here)
        assertEquals(listOf("1-3", "1-4"), two.ids(all))
        assertEquals(1, two.replaced(1).watched.size)
        assertEquals("watched twice, replaced once", 2, two.watched(at(1, 1), here).watched.size)
    }

    @Test fun anEpisodeNotOutYetIsStillOwed() {
        val waiting = show.watched(at(1, 2), here)
        assertEquals(emptyList<String>(), waiting.ids(listOf(episode(1, 1), episode(1, 2))))
        assertEquals(listOf(at(1, 2)), waiting.replaced(0).watched)
    }

    @Test fun nothingFollowsASpecialOrAnEpisodeWithNoNumber() {
        assertTrue(show.watched(at(0, 3), here).watched.isEmpty())
        assertTrue(show.watched(null, here).watched.isEmpty())
        assertEquals(listOf("1-3"), show.watched(at(1, 1), here).ids(listOf(episode(1, null), episode(1, 3))))
    }

    @Test fun theServerItWasWatchedOnIsAskedFirst() {
        val big = ShowCopy("big", "t:s")
        val both = show.learned(listOf(here, big))
        assertEquals(listOf(here, big), both.copies)
        assertEquals(listOf(big, here), both.watched(at(1, 1), big).copies)
        assertEquals("one episode on two servers", 1, both.watched(at(1, 1), here).ids(listOf(episode(1, 2), episode(1, 2, id = "copy"))).size)
        assertFalse(both.holds(ShowCopy("other", "s")))
    }

    @Test fun onlyAnEpisodeHasASeries() {
        assertEquals(here, Download("d", "nas", episode(1, 1)).show)
        assertNull(Download("d", "nas", Title("m", Kind.MOVIE, "")).show)
    }

    @Test fun whatAnOlderVersionKeptIsStillRead() {
        assertTrue(Json.decodeFromString<DownloadsFile>("""{"downloads":[],"seen":[]}""").shows.isEmpty())
    }
}
