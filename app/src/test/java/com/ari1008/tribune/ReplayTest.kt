// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.live.Channel
import com.ari1008.tribune.live.ChannelArchive
import com.ari1008.tribune.live.LiveError
import com.ari1008.tribune.live.LiveSource
import com.ari1008.tribune.live.Programme
import com.ari1008.tribune.live.ReplayDay
import com.ari1008.tribune.live.ReplayLineup
import com.ari1008.tribune.live.ReplaySource
import com.ari1008.tribune.live.XtreamReply
import java.time.LocalDate
import java.time.ZoneOffset
import java.util.Base64
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ReplayTest {
    private val hour = 3_600_000L
    private val day = 24 * hour
    private val now = 1_797_972_300_000L // 2026-12-22 20:45 UTC
    private fun channel(name: String, archive: ChannelArchive? = null, url: String? = null) = Channel(name, name, null, null, null, listOf(name), url, archive = archive)
    private fun programme(title: String, hours: Double) = (now + (hours * hour).toLong()).let { Programme(it, it + hour, title) }

    // The days

    @Test fun `the latest day and programme come first`() {
        val days = ReplayDay.of(listOf(programme("Yesterday", -25.0), programme("Morning", -10.0), programme("On now", -0.5), programme("Later", 1.0)), channel("A", ChannelArchive(3)), now, ZoneOffset.UTC)
        assertEquals(listOf(listOf("On now", "Morning"), listOf("Yesterday")), days.map { d -> d.programmes.map { it.title } })
        assertEquals(listOf(LocalDate.of(2026, 12, 22), LocalDate.of(2026, 12, 21)), days.map { it.date })
    }

    @Test fun `what is lost, said twice or says nothing is left out`() {
        val said = listOf(programme("Old", -73.0), programme("No information", -5.0), programme("Canal Bleu", -4.0), programme("Film", -3.0), programme("Film", -3.0))
        assertEquals(listOf("Film"), ReplayDay.of(said, channel("FR: Canal Bleu HD", ChannelArchive(3)), now, ZoneOffset.UTC).flatMap { it.programmes }.map { it.title })
        assertTrue(ReplayDay.of(said, channel("FR: Canal Bleu HD"), now, ZoneOffset.UTC).isEmpty())
    }

    // The channels

    @Test fun `each station once, the person's own first, and only those that keep their programmes`() {
        val tf1 = channel("FR| TF1 4K"); val kept = channel("FR| TF1 HD", ChannelArchive(7)); val m6 = channel("FR| M6 HD", ChannelArchive(2))
        val bbc = channel("UK| BBC ONE HD", ChannelArchive(1)); val arte = channel("FR| ARTE HD")
        // The favorite copy keeps nothing, and another copy of the station does.
        val sections = ReplayLineup.sections(listOf(tf1, kept, m6, bbc, arte), setOf(tf1.id, arte.id), listOf("fr"))
        assertEquals(listOf(null, "fr", "gb"), sections.map { it.country?.code })
        assertEquals(listOf(listOf("TF1"), listOf("TF1", "M6"), listOf("BBC One")), sections.map { s -> s.stations.map { it.name } })
        assertEquals(listOf(kept), sections[0].stations[0].copies)
        assertEquals(7, sections[0].stations[0].days)
        val short = channel("FR| TF1 FHD", ChannelArchive(2))
        assertEquals(listOf(kept, short), ReplayLineup.sections(listOf(short, kept), emptySet(), listOf("fr"))[0].stations[0].copies)
        assertTrue(ReplayLineup.sections(listOf(tf1, arte), setOf(tf1.id), listOf("fr")).isEmpty())
    }

    // What a panel says

    private fun entry(title: String, from: Long, archived: String): String {
        val coded = Base64.getEncoder().encodeToString(title.toByteArray())
        return """{"title":"$coded","description":"","start_timestamp":"${now / 1000 + from}","stop_timestamp":${now / 1000 + from + 1800},"has_archive":$archived}"""
    }
    private fun reply(vararg entries: String) = """{"epg_listings":[${entries.joinToString(",")}]}"""

    @Test fun `only what the panel still has is kept, with what is not over`() {
        val listed = XtreamReply.listings(reply(entry("On now", -600, "0"), entry("Été", -7200, "1"), entry("Lost", -90_000, "\"0\""), entry("Été", -7200, "1"), """{"title":"broken"}"""), now)
        assertEquals(listOf("Été", "On now"), listed.map { it.title })
        assertNull(listed[0].about)
    }

    @Test fun `a panel that marks nothing keeps all, in base64 or not`() {
        val plain = """{"title":"Le journal !","start_timestamp":${now / 1000 - 7200},"stop_timestamp":${now / 1000 - 7100},"has_archive":0}"""
        val short = """{"title":"News","start_timestamp":${now / 1000 - 9000},"stop_timestamp":${now / 1000 - 8000}}"""
        assertEquals(listOf("News", "Le journal !"), XtreamReply.listings(reply(plain, short), now).map { it.title })
    }

    @Test fun `an empty answer is no error, and a wrong one says nothing of itself`() {
        assertTrue(XtreamReply.listings("[]", now).isEmpty())
        assertTrue(XtreamReply.listings("""{"epg_listings":null}""", now).isEmpty())
        val error = assertThrows(LiveError.NotAList::class.java) { XtreamReply.listings("<html>secret", now) }
        assertFalse("secret" in "$error ${error.cause}")
    }

    // Who is asked

    @Test fun `an address of a list gives the panel and the channel`() {
        val whole = LiveSource("http://host:8080/", "user", "p/ss")
        assertEquals(whole to "42", LiveSource.ofStream("http://host:8080/live/user/p%2Fss/42.ts"))
        assertEquals(whole to "42", LiveSource.ofStream("http://host:8080/user/p%2Fss/42"))
        assertEquals("http://host/panel/player_api.php?username=u&password=p", LiveSource.ofStream("http://host/panel/live/u/p/1.m3u8")!!.first.api(null).toString())
        assertNull(LiveSource.ofStream("http://host/42.ts"))
    }

    @Test fun `the guide goes further back only where no panel answers`() {
        val list = LiveSource("http://tv.example/list.m3u", isXtream = false)
        val shift = channel("A", ChannelArchive(30, "?utc={utc}"), "http://tv.example/live/u/p/1.ts")
        assertNull(ReplaySource.panel(list, shift)); assertEquals(14 * day, ReplaySource.keptFor(list, shift))
        val panels = channel("A", ChannelArchive(30), "http://tv.example/live/u/p/1.ts")
        assertEquals("1", ReplaySource.panel(list, panels)?.second); assertEquals(3 * day, ReplaySource.keptFor(list, panels))
        assertEquals(4 * hour, ReplaySource.keptFor(list, channel("A")))
        assertEquals("12", ReplaySource.panel(LiveSource("http://h/", "u", "p"), Channel("xc12", "B", null, null, null, emptyList(), archive = ChannelArchive(1)))?.second)
    }
}
