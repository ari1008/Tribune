// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitleCopies
import com.ari1008.tribune.data.TitleDetail
import com.ari1008.tribune.services.ServiceJson
import java.lang.reflect.Proxy
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class StandingTest {
    private class House(var titles: List<Title> = emptyList(), var episodes: List<Title> = emptyList(), var error: ServerError? = null, var isStuck: Boolean = false) :
        MediaServer by (Proxy.newProxyInstance(MediaServer::class.java.classLoader, arrayOf(MediaServer::class.java)) { _, _, _ -> null } as MediaServer) {
        override val parts get() = listOf<MediaServer>(this)
        override fun of(id: String): MediaServer = this
        private suspend fun <T> say(what: () -> T): T { if (isStuck) awaitCancellation(); error?.let { throw it }; return what() }
        override suspend fun matching(title: Title) = say { titles.filter { TitleCopies.isSame(it, title) && it.name == title.name } }
        override suspend fun detail(id: String) = say { TitleDetail(titles.firstOrNull { it.id == id } ?: throw ServerError.NotFound(), emptyList(), emptyList()) }
        override suspend fun episodes(seriesId: String, seasonId: String?) = say { episodes.filter { it.seriesId == seriesId } }
    }
    private val asked = MediaInfo(status = 3)
    private val film = SeerrTitle(TitleKey(true, 5), "Heat", media = asked)
    private val heat = Title("1", Kind.MOVIE, "Heat", ids = Ids(tmdb = 5))
    private fun episode(season: Int, number: Int) = Title("$season-$number", Kind.EPISODE, "É", seriesId = "s", seasonNumber = season, number = number)
    private fun request(json: String) = ServiceJson.decodeFromString<SeerrRequest>(json)
    private fun find(title: SeerrTitle, house: House, known: List<Title> = emptyList()) = runBlocking { ServerCopies.find(title, house, known, patience = 50) }

    @Test fun `what is under way says how far it is`() {
        fun part(size: Int, left: Int, id: String, season: Int) = """{"size":$size,"sizeLeft":$left,"downloadId":"$id","status":"downloading","episode":{"seasonNumber":$season}}"""
        fun show(vararg parts: String) = request("""{"id":1,"status":2,"type":"tv","seasons":[{"seasonNumber":1}],"media":{"tmdbId":5,"status":3,"downloadStatus":[${parts.joinToString(",")}]}}""").standing
        assertEquals(Standing(Availability.APPROVED), show())
        // Two episodes of one file count once.
        assertEquals(Standing(Availability.DOWNLOADING, 15), show(part(100, 40, "a", 1), part(100, 40, "a", 1), part(300, 300, "b", 1)))
        // Another request's season.
        assertEquals(Standing(Availability.APPROVED), show(part(100, 40, "a", 2)))
        assertEquals(Standing(Availability.DOWNLOADING, 0), show("""{"status":"queued"}"""))
        assertTrue(show().isExpected); assertFalse(Standing(Availability.PARTIAL).isExpected)
    }
    @Test fun `a film a server has is available, whatever Seerr still says`() {
        assertEquals(Availability.APPROVED, find(film, House()).standing(film).state)
        val here = find(film, House(listOf(heat)))
        assertEquals(Availability.AVAILABLE, here.standing(film).state)
        assertEquals(Availability.AVAILABLE, here.standing(film, request("""{"id":1,"status":2,"type":"movie","media":{"tmdbId":5,"status":3}}""")).state)
        // The ordinary copy says nothing of a 4K one.
        assertEquals(Availability.APPROVED, here.standing(film, request("""{"id":1,"status":2,"type":"movie","is4k":true,"media":{"tmdbId":5,"status":3}}""")).state)
        assertFalse(here.canRequest(film.copy(media = null)))
    }
    @Test fun `a series is available once every episode asked for is there`() {
        val show = SeerrTitle(TitleKey(false, 7), "Ted", seasons = listOf(SeerrSeason(1, episodeCount = 16), SeerrSeason(2, episodeCount = 4), SeerrSeason(3, episodeCount = 0)), media = asked)
        val house = House(listOf(Title("s", Kind.SERIES, "Ted", ids = Ids(tmdb = 7))), (1..8).map { episode(1, it) })
        assertEquals(Availability.PARTIAL, find(show, house).standing(show).state)
        val first = request("""{"id":1,"status":2,"type":"tv","seasons":[{"seasonNumber":1}],"media":{"tmdbId":7,"status":3}}""")
        val second = request("""{"id":2,"status":2,"type":"tv","seasons":[{"seasonNumber":2}],"media":{"tmdbId":7,"status":3}}""")
        house.episodes = (1..16).map { episode(1, it) }
        val here = find(show, house)
        assertEquals(Availability.PARTIAL, here.standing(show).state)
        assertEquals(Availability.AVAILABLE, here.standing(show, first).state)
        assertEquals("none of what was asked for", Availability.APPROVED, here.standing(show, second).state)
        assertEquals(listOf(2, 3), here.missing(show.copy(media = null)).map { it.seasonNumber })
    }
    @Test fun `a copy the device knows is found in another language, and not once it has left`() {
        val house = House(listOf(heat.copy(name = "Tension")))
        assertTrue(find(film, house).titles.isEmpty())
        assertEquals(listOf("1"), find(film, house, listOf(heat)).titles.map { it.id })
        house.titles = emptyList()
        assertTrue(find(film, house, listOf(heat)).let { it.titles.isEmpty() && !it.isUnsure })
    }
    @Test fun `a server that is off or slow says nothing`() {
        for (house in listOf(House(listOf(heat), error = ServerError.Unreachable()), House(listOf(heat), isStuck = true))) assertTrue(find(film, house).let { it.isUnsure && it.titles.isEmpty() })
    }

    // A server chosen for requests

    private class Home(name: String, val house: House) : MediaServer by house {
        override val account = Account("http://$name.test", name, name, "u", "u", "t")
        override val parts get() = listOf<MediaServer>(this)
        override fun of(id: String): MediaServer = this
    }
    private class Street(override val parts: List<Home>) : MediaServer by parts[0] {
        override fun of(id: String): MediaServer = parts.first { home -> home.house.titles.any { it.id == id } }
    }
    private val big = Home("big", House())
    private val nas = Home("nas", House())
    private val street = Street(listOf(big, nas))
    private fun lookFor(title: SeerrTitle, target: String?) = runBlocking { ServerCopies.find(title, street, emptyList(), RequestTarget.among(street, target), patience = 50) }

    @Test fun `what the chosen server lacks can be asked for, and is watched elsewhere`() {
        val film = film.copy(media = null)
        big.house.titles = listOf(heat)
        for (none in listOf(null, "gone")) assertFalse("$none", lookFor(film, none).canRequest(film))
        val lacked = lookFor(film, "nas")
        assertTrue(lacked.canRequest(film))
        assertEquals(listOf("1"), lacked.titles.map { it.id })
        assertEquals(Availability.NOT_REQUESTED, lacked.standing(film).state)
        assertEquals("asked for, it is not there yet", Availability.APPROVED, lacked.standing(this.film).state)
        nas.house.titles = listOf(heat.copy(id = "2"))
        val here = lookFor(film, "nas")
        assertFalse(here.canRequest(film))
        assertEquals(Availability.AVAILABLE, here.standing(this.film).state)
        assertEquals(listOf("1", "2"), here.titles.map { it.id })
    }
    @Test fun `only the seasons of the chosen server count`() {
        val show = SeerrTitle(TitleKey(false, 7), "Ted", seasons = listOf(SeerrSeason(1, episodeCount = 2), SeerrSeason(2, episodeCount = 2)))
        fun ted(id: String) = Title(id, Kind.SERIES, "Ted", ids = Ids(tmdb = 7))
        big.house.titles = listOf(ted("s")); big.house.episodes = (1..2).flatMap { season -> (1..2).map { episode(season, it) } }
        assertFalse(lookFor(show, null).canRequest(show))
        assertEquals(listOf(1, 2), lookFor(show, "nas").missing(show).map { it.seasonNumber })
        nas.house.titles = listOf(ted("n")); nas.house.episodes = (1..2).map { episode(1, it).copy(seriesId = "n") }
        assertEquals(listOf(2), lookFor(show, "nas").missing(show).map { it.seasonNumber })
    }
    @Test fun `only the chosen server holds a request back`() {
        val film = film.copy(media = null)
        big.house.error = ServerError.Unreachable()
        assertTrue(lookFor(film, "nas").canRequest(film))
        big.house.error = null; big.house.titles = listOf(heat); nas.house.error = ServerError.Unreachable()
        val unsure = lookFor(film, "nas")
        assertTrue(unsure.holdsBack)
        assertFalse(unsure.canRequest(film))
        assertEquals(listOf("1"), unsure.titles.map { it.id })
    }
    @Test fun `the choice is kept, and taken back`() {
        val kept = ArrayList<String?>()
        val target = RequestTarget(null, kept::add)
        target.choose("nas"); target.choose("nas"); target.choose(null)
        assertEquals(listOf("nas", null), kept)
        assertEquals(null, target.id.value)
    }
}
