// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.catalog

import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.Title
import java.io.File
import java.io.IOException
import java.util.concurrent.ConcurrentLinkedQueue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

/** The collections only series make, and the choice between films and series. */
class ShowCollectionsTest {
    private lateinit var folder: File
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var clock = 1_000_000_000L
    @Before fun open() { folder = File.createTempFile("shows", "").apply { delete(); mkdirs() } }
    @After fun close() { scope.cancel(); folder.deleteRecursively() }

    private fun show(name: String, facts: ShowFacts? = ShowFacts(), ids: Ids = Ids.NONE, played: Boolean = false, id: String = name) = entry(name, kind = Kind.SERIES, id = id, ids = ids, played = played, show = facts)
    private fun SmartCollections.names(group: ShowGroup) = this[CollectionKind(CollectionKind.Group.SHOWS, group.name)]?.titles?.map { it.name }
    private val untouched = ShowFacts(isStarted = false, hasEpisodes = true)

    @Test fun `what is not known makes no collection`() =
        assertTrue(SmartCollections(listOf(show("A", ShowFacts(hasEpisodes = true)), show("B", null), entry("Film"))).shows.isEmpty())

    @Test fun `the server's word, until TMDB answers`() {
        val c = SmartCollections(
            listOf(show("Over", ShowFacts(isEnded = true)), show("On", ShowFacts(isEnded = false)), show("Ended since", ShowFacts(isEnded = false), Ids(tmdb = 1))),
            facts = mapOf("tv/1" to ShowFacts(isEnded = true, isMiniseries = true)),
        )
        assertEquals(listOf("Ended since", "Over"), c.names(ShowGroup.ENDED))
        assertEquals(listOf("On"), c.names(ShowGroup.AIRING))
        assertEquals(listOf("Ended since"), c.names(ShowGroup.MINISERIES))
    }
    @Test fun `the words of each server`() {
        assertEquals(listOf(true, true, false, false, null, null), listOf("Ended", "Canceled", "Continuing", "Returning Series", "Unreleased", null).map(ShowFacts::isEnded))
        assertEquals(true, ShowFacts.isMiniseries(listOf("Drama", "Mini-Series")))
        assertNull(ShowFacts.isMiniseries(listOf("Drama")))
    }
    @Test fun `to start needs episodes, and none watched on any server`() {
        val entries = listOf(
            show("New", untouched), show("Begun", untouched.copy(isStarted = true)), show("Unknown", ShowFacts(hasEpisodes = true)), show("Empty", ShowFacts(isStarted = false)), show("Seen", untouched, played = true),
            show("Begun elsewhere", untouched, Ids(tmdb = 5)), show("Begun elsewhere", untouched.copy(isStarted = true), Ids(tmdb = 5), id = "other"),
            show("Seen elsewhere", untouched, Ids(tmdb = 6)), show("Seen elsewhere", untouched, Ids(tmdb = 6), played = true, id = "another"),
        )
        assertEquals(listOf("New"), SmartCollections(ShowFacts.shared(entries)).names(ShowGroup.TO_START))
    }
    @Test fun `a copy fills in what the other does not know`() {
        // Plex keeps no status.
        val all = ShowFacts.shared(listOf(show("A", untouched, Ids(tmdb = 1)), show("A", ShowFacts(isEnded = true), Ids(tmdb = 1), id = "b")))
        assertEquals(untouched.copy(isEnded = true), all[0].show)
    }
    @Test fun `all, films or series`() {
        val entries = listOf(entry("Film", genres = listOf("Crime"), studios = listOf("Netflix")), show("Show", ShowFacts(isEnded = true)).copy(studios = listOf("Netflix")))
        fun names(about: CollectionScope) = SmartCollections(entries, scope = about).platforms.single().titles.map { it.name }
        assertEquals(listOf("Film", "Show"), names(CollectionScope.ALL))
        assertEquals(listOf("Film"), names(CollectionScope.FILMS))
        assertEquals(listOf("Show"), names(CollectionScope.SERIES))
        assertTrue(SmartCollections(entries, scope = CollectionScope.FILMS).shows.isEmpty())
        assertEquals(CollectionScope.entries, SmartCollections(entries, scope = CollectionScope.FILMS).scopes)
        assertEquals(listOf(CollectionScope.ALL), CollectionScope.choices(entries.take(1)))
    }

    private inner class Server(var started: Set<String>? = setOf("1")) : CatalogSource {
        override val owner = "s|u"
        val asked = ConcurrentLinkedQueue<Int>()
        var failures = 0
        override suspend fun libraries() = listOf(Library("tv", "Series", Kind.SERIES))
        override suspend fun entries(library: Library, start: Int, limit: Int): CatalogPage {
            asked += limit
            return CatalogPage((start until minOf(3, start + limit)).map { show("Show $it", ShowFacts(isEnded = it == 0, hasEpisodes = true), id = "$it") }, 3, minOf(3 - start, limit))
        }
        override suspend fun startedShows(library: Library, recent: Boolean): Set<String>? { if (failures-- > 0) throw IOException(); return started }
    }
    private fun catalog() = LibraryCatalog(CatalogFiles(folder) { clock }, null, { FilmAwards() }, scope, { clock }, retryDelay = 1, saveEvery = 0)

    @Test fun `what the server says is kept, and an episode watched here counts at once`() = runBlocking {
        catalog().apply { follow(Server().apply { failures = 1 }); waitForReading() }
        val catalog = catalog().apply { follow(Server()); waitForReading() }
        assertEquals(listOf("Show 0", "Show 2"), catalog.collections()!!.names(ShowGroup.TO_START))
        assertEquals(listOf("Show 0"), catalog.collections()!!.names(ShowGroup.ENDED))
        catalog.replace(Title("e", Kind.EPISODE, "Episode", seriesId = "2"))
        assertEquals(2, catalog.collections()!!.names(ShowGroup.TO_START)!!.size)
        catalog.replace(Title("e", Kind.EPISODE, "Episode", seriesId = "2", positionMs = 5))
        assertEquals(listOf("Show 0"), catalog.collections()!!.names(ShowGroup.TO_START))
        catalog.replace(catalog.find("0")!!, isStarted = true)
        assertNull(catalog.collections()!!.names(ShowGroup.TO_START))
    }
    @Test fun `a series begun on another device leaves at the next check, for good`() = runBlocking {
        val server = Server()
        val catalog = catalog().apply { follow(server); waitForReading() }
        server.started = setOf("2"); server.asked.clear(); clock += 16 * 60_000
        catalog.refresh(); catalog.waitForReading()
        assertEquals(listOf(1), server.asked.toList())
        assertEquals(listOf("Show 0"), catalog.collections()!!.names(ShowGroup.TO_START))
        val again = catalog().apply { follow(server.apply { failures = 1 }); waitForReading() }
        assertEquals(listOf("Show 0"), again.collections()!!.names(ShowGroup.TO_START))
    }
    @Test fun `a server that does not say puts nothing among those to start`() = runBlocking {
        val catalog = catalog().apply { follow(Server().apply { failures = 9 }); waitForReading() }
        assertNull(catalog.collections()!!.names(ShowGroup.TO_START))
        assertFalse(catalog.state.value.isUnfinished)
    }
    @Test fun `series kept by an earlier version are read again, once`() = runBlocking {
        val old = CatalogSnapshot(listOf(CatalogSnapshot.Shelf("tv", clock, null, 3, (0..2).map { show("Show $it", null, id = "$it") }, hasShowFacts = false)))
        CatalogFiles(folder) { clock }.save(old, "s|u")
        val server = Server()
        catalog().apply { follow(server); waitForReading(); assertNotNull(collections()!!.names(ShowGroup.TO_START)) }
        assertEquals(listOf(300), server.asked.toList())
        server.asked.clear()
        catalog().apply { follow(server); waitForReading() }
        assertEquals(listOf(1), server.asked.toList())
    }
    @Test fun `a series answered without its facts is asked again, a film is not`() = runBlocking {
        val file = folder.resolve("guide.json").apply { writeText("""{"movie/1":{"platforms":["NETFLIX"],"at":$clock},"tv/2":{"platforms":["NETFLIX"],"at":$clock}}""") }
        val asked = ConcurrentLinkedQueue<Int>()
        val guide = StreamingGuide(file, scope, { clock }) { FactSource { isFilm, id -> asked += id; TitleFacts(setOf(StreamingPlatform.HULU), if (isFilm) null else ShowFacts(isEnded = true)) } }
        val entries = listOf(entry("Film", ids = Ids(tmdb = 1)), show("Show", ids = Ids(tmdb = 2)))
        repeat(2) { guide.update(entries) {}; guide.waitForUpdate() }
        assertEquals(listOf(2), asked.toList())
        assertEquals(mapOf("tv/2" to ShowFacts(isEnded = true)), guide.shows())
    }
}
