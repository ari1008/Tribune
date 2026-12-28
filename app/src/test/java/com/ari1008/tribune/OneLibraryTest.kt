// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.AllServers
import com.ari1008.tribune.data.ChildSafeServer
import com.ari1008.tribune.data.GroupChoices
import com.ari1008.tribune.data.Home
import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.KnownTitles
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Refusals
import com.ari1008.tribune.data.Row
import com.ari1008.tribune.data.ServerDownloads
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.ServerTag
import com.ari1008.tribune.data.SignedIn
import com.ari1008.tribune.data.Sort
import com.ari1008.tribune.data.Stamps
import com.ari1008.tribune.data.TaggedServer
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitleCopies
import com.ari1008.tribune.data.TitleDetail
import com.ari1008.tribune.data.TitlePage
import com.ari1008.tribune.data.owner
import com.ari1008.tribune.data.playable
import com.ari1008.tribune.people.People
import com.ari1008.tribune.people.Viewer
import com.ari1008.tribune.requests.RequestLinks
import com.ari1008.tribune.requests.SeerrTitle
import com.ari1008.tribune.requests.TitleKey
import java.lang.reflect.Proxy
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

private fun film(id: String, name: String, tmdb: Int? = null, at: Long = 0, seen: Long = 0, played: Boolean = false, favorite: Boolean = false, rating: String? = null, added: Long = 0) =
    Title(id, Kind.MOVIE, name, positionMs = at, played = played, favorite = favorite, ageRating = rating, ids = Ids(tmdb = tmdb), stamps = Stamps(added, seen))
private fun series(id: String, name: String, tvdb: Int?, played: Boolean = false, rating: String? = null) = Title(id, Kind.SERIES, name, played = played, ageRating = rating, ids = Ids(tvdb = tvdb))
private fun season(id: String, series: String, number: Int) = Title(id, Kind.SEASON, "Saison $number", seriesId = series, seasonNumber = number)
private fun episode(id: String, series: String, season: Int, number: Int, played: Boolean = false, at: Long = 0, seen: Long = 0) =
    Title(id, Kind.EPISODE, "É$number", seriesId = series, seriesName = "x", seasonId = "s$season", seasonNumber = season, number = number, played = played, positionMs = at, stamps = Stamps(seen = seen))
private inline fun <reified T> none() = Proxy.newProxyInstance(T::class.java.classLoader, arrayOf(T::class.java)) { _, _, _ -> null } as T

/** A small server that keeps its marks. */
private class House(name: String, titles: List<Title>) :
    MediaServer by (Proxy.newProxyInstance(MediaServer::class.java.classLoader, arrayOf(MediaServer::class.java)) { _, method, _ -> if (method.name in listOf("getDownloads", "getMusic", "getPhotos")) null else throw UnsupportedOperationException(method.name) } as MediaServer) {
    override val account = Account("http://$name.test", name, name, "u", "u", "t")
    override val owner get() = account.owner
    override val parts get() = listOf<MediaServer>(this)
    override fun of(id: String): MediaServer = this
    override val changes = MutableStateFlow(0)
    override val downloads = none<ServerDownloads>()
    override val music = none<com.ari1008.tribune.data.MusicSource>()
    override val photos = none<com.ari1008.tribune.data.PhotoSource>()
    override fun changed() { changes.value++ }
    val titles = titles.toMutableList()
    var error: ServerError? = null
    var wait = 0L
    val marked = java.util.Collections.synchronizedList(ArrayList<String>())
    private suspend fun <T> say(what: () -> T): T { if (wait > 0) delay(wait); error?.let { throw it }; return what() }
    private fun of(kind: Kind) = titles.filter { it.kind == kind }
    var libraries = listOf(Library("films", "Films", Kind.MOVIE), Library("series", "Séries", Kind.SERIES))
    override suspend fun libraries() = say { libraries }
    override suspend fun home() = say { Home(null, titles.filter { it.positionMs > 0 }, listOf(Row(Library("films", "Films", Kind.MOVIE), of(Kind.MOVIE))), listOf(Library("films", "Films", Kind.MOVIE))) }
    override suspend fun titles(library: Library, sort: Sort, unwatchedOnly: Boolean, start: Int, limit: Int) = say { of(library.kind).let { all -> TitlePage((if (sort == Sort.ADDED) all.sortedByDescending { it.stamps.added } else all.sortedBy { it.name }).drop(start).take(limit), all.size) } }
    override suspend fun search(text: String) = say { titles.filter { text.lowercase() in it.name.lowercase() } }
    override suspend fun matching(title: Title) = say { titles.filter { TitleCopies.isSame(it, title) } }
    override suspend fun detail(id: String) = say { TitleDetail(titles.firstOrNull { it.id == id } ?: throw ServerError.NotFound(), emptyList(), emptyList()) }
    override suspend fun seasons(seriesId: String) = say { of(Kind.SEASON).filter { it.seriesId == seriesId } }
    override suspend fun episodes(seriesId: String, seasonId: String?) = say { of(Kind.EPISODE).filter { it.seriesId == seriesId && (seasonId == null || it.seasonId == seasonId) } }
    override suspend fun nextUp(seriesId: String) = say { of(Kind.EPISODE).firstOrNull { it.seriesId == seriesId && !it.played } }
    override suspend fun after(episode: Title) = episodes(episode.seriesId!!).let { all -> all.getOrNull(all.indexOfFirst { it.id == episode.id } + 1) }
    override suspend fun setPlayed(id: String, played: Boolean) { say {}; marked += "$id played=$played" }
    override suspend fun setFavorite(id: String, favorite: Boolean) { say {}; marked += "$id favorite=$favorite" }
}

class OneLibraryTest {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    @After fun close() = scope.cancel()
    private fun tagged(house: MediaServer, of: House) = TaggedServer(house, ServerTag.of(of.owner))
    private fun on(house: House, id: String) = ServerTag.of(house.owner).on(id)
    private fun together(first: House, second: House, known: KnownTitles? = null) = AllServers(listOf(first, tagged(second, second)), scope, patience = 300, shortPatience = 50, grace = 200, known = known)

    private val nas = House("nas", listOf(film("1", "Dune", 1, at = 5, seen = 10), film("2", "Seul", 2), series("9", "Lost", 7), season("s1", "9", 1), season("s2", "9", 2),
        episode("e1", "9", 1, 1, played = true, seen = 100), episode("e2", "9", 1, 2, played = true, seen = 200), episode("e3", "9", 2, 1)))
    private val big = House("big", listOf(film("1", "Dune : première partie", 1, at = 50, seen = 20, favorite = true), film("7", "Seul", 99), series("5", "Les disparus", 7), season("s2", "5", 2), season("s3", "5", 3),
        episode("a", "5", 2, 1, at = 30, seen = 50), episode("b", "5", 2, 2), episode("c", "5", 3, 1)))

    // The rules

    @Test fun `only a shared number makes two titles one, never a name`() {
        assertTrue(TitleCopies.isSame(film("1", "Dune", 1), film("2", "Autre nom", 1)))
        assertFalse(TitleCopies.isSame(film("1", "Dune", 1), film("2", "Dune", 2)))
        assertFalse(TitleCopies.isSame(film("1", "Dune"), film("2", "Dune")))
        // A film and a series may have the same number.
        assertFalse(TitleCopies.isSame(series("1", "x", 3), Title("2", Kind.MOVIE, "x", ids = Ids(tvdb = 3))))
        val any = Title("1", Kind.MOVIE, "x", ids = Ids("tt1", 5)); val other = Title("2", Kind.MOVIE, "y", ids = Ids("tt1"))
        assertTrue(TitleCopies.isSame(any, other))
    }
    @Test fun `an episode also needs its place`() {
        val one = episode("1", "9", 1, 1).copy(ids = Ids(tvdb = 5))
        assertTrue(TitleCopies.isSame(one, episode("2", "8", 1, 1).copy(ids = Ids(tvdb = 5))))
        assertFalse(TitleCopies.isSame(one, episode("2", "8", 1, 2).copy(ids = Ids(tvdb = 5))))
        // Without a number of its own, its series' does.
        val there = ServerTag.of("x|u")
        val pair = listOf(episode("1", "9", 1, 1), episode(there.on("1"), there.on("8"), 1, 1))
        assertEquals(1, TitleCopies.once(pair, show = { Ids(tvdb = 7) }).size)
        assertEquals(2, TitleCopies.once(pair).size)
    }
    @Test fun `two versions on one server both stay`() {
        val there = ServerTag.of("x|u")
        val list = listOf(film("1", "Dune", 1), film("2", "Dune 4K", 1), film(there.on("1"), "Dune", 1))
        assertEquals(listOf("1", "2"), TitleCopies.once(list).map { it.id })
    }
    @Test fun `the preferred copy shows in the first one's place, with the marks of both`() {
        val there = ServerTag.of("x|u")
        val list = listOf(film("1", "Dune", 1, at = 90, seen = 5, played = true), film("3", "Heat", 3), film(there.on("1"), "Dune VF", 1, at = 10, seen = 9, favorite = true))
        val shown = TitleCopies.once(list, rank = { if (ServerTag.nameOn(it) == null) 1 else 0 })
        assertEquals(listOf(there.on("1"), "3"), shown.map { it.id })
        // The resume point is that of the server used last.
        assertEquals(listOf(true, true, 10L), shown[0].let { listOf(it.played, it.favorite, it.positionMs) })
    }
    @Test fun `lists mix by date, or in turns when one says none`() {
        val a = listOf(film("a", "a", added = 9), film("b", "b", added = 3)); val b = listOf(film("c", "c", added = 5), film("d", "d", added = 1))
        assertEquals("acbd", TitleCopies.mixed(listOf(a, b)) { it.stamps.added }.joinToString("") { it.id })
        assertEquals("acbd", TitleCopies.mixed(listOf(a, b.map { it.copy(stamps = Stamps.NONE) })) { it.stamps.added }.joinToString("") { it.id })
    }
    @Test fun `a series goes on with the episode under way, or the first one after the last seen`() {
        val all = listOf(episode("1", "9", 1, 1, played = true, seen = 5), episode("2", "9", 1, 2, played = true, seen = 9), episode("3", "9", 2, 1), episode("0", "9", 0, 1))
        assertEquals("3", TitleCopies.next(all)?.id)
        assertEquals("1", TitleCopies.next(all.map { if (it.id == "1") it.copy(positionMs = 4, stamps = Stamps(seen = 20)) else it })?.id)
        assertNull(TitleCopies.next(all.map { it.copy(played = true) }))
        assertEquals("1", TitleCopies.next(listOf(episode("1", "9", 1, 1)))?.id)
    }

    // The servers as one

    @Test fun `one row of films, each once`() = runBlocking {
        val home = together(nas, big).home()
        assertEquals(listOf("1", "2", on(big, "7")), home.rows.single().titles.map { it.id })
        assertEquals(50L, home.rows.single().titles[0].positionMs)
    }
    @Test fun `a page says who has the title, and has the marks of all`() = runBlocking {
        val server = together(nas, big)
        val dune = server.detail("1").title
        assertEquals(listOf("1", 50L, true), listOf(dune.id, dune.positionMs, dune.favorite))
        assertEquals(listOf("big" to on(big, "1")), server.copies(dune).map { it.server to it.title.id })
        // The same name is not enough.
        assertTrue(server.copies(server.detail("2").title).isEmpty())
    }
    @Test fun `the seasons of both make one series, and each episode keeps its server`() = runBlocking {
        val server = together(nas, big)
        assertEquals(listOf("s1", "s2", on(big, "s3")), server.seasons("9").map { it.id })
        assertEquals(listOf("e3", on(big, "b")), server.episodes("9", "s2").map { it.id })
        // Begun on the other one.
        assertEquals(30L, server.episodes("9", "s2")[0].positionMs)
        assertEquals(listOf(on(big, "c")), server.episodes("9", on(big, "s3")).map { it.id })
        assertEquals(listOf(on(big, "a"), on(big, "b")), server.episodes(on(big, "5"), on(big, "s2")).map { it.id })
    }
    @Test fun `a season opened before the list of seasons`() = runBlocking {
        assertEquals(listOf(on(big, "c")), together(nas, big).episodes("9", on(big, "s3")).map { it.id })
    }
    @Test fun `what comes next may be on the other server`() = runBlocking {
        val server = together(nas, big)
        assertEquals("e3", server.nextUp("9")?.id)
        assertEquals("e2", server.after(server.episodes("9", "s1")[0])?.id)
        assertEquals(on(big, "b"), server.after(server.episodes("9", "s2")[0])?.id)
        assertEquals(on(big, "c"), server.after(server.episodes("9", "s2")[1])?.id)
        assertNull(server.after(server.episodes("9", on(big, "s3"))[0]))
    }
    @Test fun `one that is off leaves its place to the copy of the other`() = runBlocking {
        val server = together(nas, big)
        server.home()
        for (error in listOf(ServerError.Unreachable(), ServerError.Http(502))) {
            nas.error = error
            assertEquals(on(big, "1"), server.playable("1").id)
            assertEquals(listOf("nas"), server.silent.value)
        }
        // Nothing stands for a film it alone has.
        assertThrows(ServerError.Http::class.java) { runBlocking { server.detail("2") } }
        nas.error = null
        assertEquals("1", server.detail("1").title.id)
        assertEquals(emptyList<String>(), server.silent.value)
    }
    @Test fun `a refusal is not being off`() {
        val server = together(nas, big)
        runBlocking { server.home() }
        nas.error = ServerError.NotFound()
        assertThrows(ServerError.NotFound::class.java) { runBlocking { server.detail("1") } }
    }
    @Test fun `a slow one is not waited for by the other's pages`() = runBlocking {
        big.wait = 5_000
        val server = together(nas, big)
        val started = System.currentTimeMillis()
        assertEquals(5L, server.detail("1").title.positionMs)
        assertTrue(System.currentTimeMillis() - started < 2_000)
    }
    @Test fun `watched goes to one server, unwatched wherever it was watched`() = runBlocking {
        val server = together(nas, big)
        server.home()
        server.setPlayed("1", true); assertEquals(emptyList<String>(), big.marked)
        server.setPlayed("1", false); assertEquals(listOf("1 played=false"), big.marked)
        server.setFavorite("1", true); server.setFavorite("1", false)
        assertEquals("1 favorite=false", big.marked.last())
        assertEquals(listOf("1 played=true", "1 played=false", "1 favorite=true", "1 favorite=false"), nas.marked)
    }
    @Test fun `a series watched on one server alone is not all watched when the other has more`() = runBlocking {
        nas.titles.replaceAll { if (it.kind == Kind.SERIES) it.copy(played = true) else it }
        assertFalse(together(nas, big).detail("9").title.played)
        big.titles.removeAll { it.kind == Kind.EPISODE }; nas.titles.replaceAll { if (it.kind == Kind.EPISODE) it.copy(played = true) else it }
        assertTrue(together(nas, big).detail("9").title.played)
    }
    @Test fun `the preferred server changes in place`() = runBlocking {
        val server = together(nas, big)
        server.prefer("big")
        assertEquals(listOf("big", "nas"), server.parts.map { it.account.serverId })
        assertEquals(on(big, "1"), server.home().rows.single().titles.first { it.ids.tmdb == 1 }.id)
        assertEquals(listOf(Account("http://b", "b", "b", "u", "u", "t"), Account("http://a", "a", "a", "u", "u", "t")), SignedIn(first = "b").with(Account("http://a", "a", "a", "u", "u", "t")).with(Account("http://b", "b", "b", "u", "u", "t")).seenBy(emptyList()))
    }

    // Long lists

    @Test fun `the libraries of both are read as one, in order and to the end`() = runBlocking {
        val a = House("a", (0 until 50 step 2).map { film("$it", "%02d".format(it), it + 1) } + film("x", "zz", 500))
        val b = House("b", (0 until 50 step 3).map { film("$it", "%02d".format(it), it + 1) })
        val server = together(a, b)
        val library = server.libraries().first()
        assertEquals(AllServers.FILMS, library.id)
        val read = ArrayList<Title>()
        while (true) { val page = server.titles(library, Sort.TITLE, false, read.size, 7); read += page.titles; if (page.titles.isEmpty() || read.size >= page.total) break }
        val wanted = (0 until 50).filter { it % 2 == 0 || it % 3 == 0 }.map { "%02d".format(it) } + "zz"
        assertEquals(wanted, read.map { it.name })
        assertEquals(listOf("0", "2", on(b, "3")), read.take(3).map { it.id })
    }
    @Test fun `one that is off leaves the list to the other`() = runBlocking {
        big.error = ServerError.Unreachable()
        val server = together(nas, big)
        assertEquals(listOf("Dune", "Seul"), server.titles(Library(AllServers.FILMS, "", Kind.MOVIE), Sort.TITLE, false, 0, 60).titles.map { it.name })
        nas.error = ServerError.Unreachable()
        assertThrows(ServerError.Unreachable::class.java) { runBlocking { server.titles(Library(AllServers.FILMS, "", Kind.MOVIE), Sort.TITLE, false, 0, 60) } }
        Unit
    }

    // Libraries put together

    @Test fun `libraries of the same name are one, and those chosen by hand too`() = runBlocking {
        big.libraries = listOf(Library("1", "Movies", Kind.MOVIE), Library("2", "Anime", Kind.SERIES))
        val choices = MutableStateFlow(GroupChoices())
        val server = AllServers(listOf(nas, tagged(big, big)), scope, 300, 50, 200, choices = choices)
        assertEquals(listOf("", "", "Films", "Séries · nas", "Anime · big"), server.libraries().map { it.name })
        val films = server.libraries()[2]
        assertEquals(listOf("Dune", "Seul", "Seul"), server.titles(films, Sort.TITLE, false, 0, 60).titles.map { it.name })

        val groups = server.groups()
        choices.value = choices.value.joining(groups.first { it.title == "Anime" }.members[0], groups.first { it.title == "Séries" })
        val series = server.libraries().single { it.kind == Kind.SERIES && it.name.isNotEmpty() }
        assertEquals("Séries", series.name)
        assertEquals(listOf("Lost"), server.titles(series, Sort.TITLE, false, 0, 60).titles.map { it.name })

        // One off: what the other has is still there, under the same name.
        big.error = ServerError.Unreachable()
        assertEquals("Séries", server.libraries().single { it.id == series.id }.name)
        assertEquals(listOf("Lost"), server.titles(series, Sort.TITLE, false, 0, 60).titles.map { it.name })
        assertEquals(listOf("big"), server.groups().single { it.id == series.id }.absent)
        assertEquals(listOf("Dune", "Seul"), server.titles(films, Sort.TITLE, false, 0, 60).titles.map { it.name })
    }

    // Children

    @Test fun `too old on one server is hidden on all`() = runBlocking {
        val mild = House("mild", listOf(film("1", "Scream", 1, rating = "FR-TP"), film("2", "Totoro", 2, rating = "FR-TP")))
        val strict = House("strict", listOf(film("1", "Scream", 1, rating = "FR-16"), film("2", "Mon voisin", 2)))
        val refusals = Refusals()
        val server = AllServers(listOf(ChildSafeServer(mild, 10, refusals), tagged(ChildSafeServer(strict, 10, refusals), strict)), scope, 300, 50, 200, refusals = refusals)
        // Its page asks the other one, whatever led there.
        assertThrows(ServerError.NotFound::class.java) { runBlocking { server.detail("1") } }
        assertEquals("Totoro", server.detail("2").title.name)
        assertEquals(listOf("Totoro"), server.home().rows.single().titles.map { it.name })
    }
    @Test fun `a server added later waits to be given to a child`() {
        val people = People(listOf(Viewer(Viewer.FIRST, "Moi"), Viewer("kid", "Léa", childAge = 10), Viewer("big", "Tom")))
        val after = people.beforeNewServer(setOf("nas"))
        assertEquals(listOf(null, setOf("nas"), null), after.viewers.map { it.servers })
        assertEquals(setOf("nas"), after.beforeNewServer(setOf("nas", "big")).viewers[1].servers)
        val all = SignedIn().with(nas.account).with(big.account)
        assertEquals(listOf("nas"), all.seenBy(emptyList(), after.viewers[1].servers).map { it.serverId })
        assertEquals(setOf("nas", "big"), after.givingServers("kid", setOf("nas", "big")).viewers[1].servers)
        // Only the first person gives.
        assertEquals(after.copy(activeId = "big"), after.copy(activeId = "big").givingServers("kid", emptySet()))
    }

    // Where a server takes requests

    @Test fun `a link is taken as typed, and nothing else is`() {
        assertEquals("https://discord.gg/abc", RequestLinks.link("discord.gg/abc"))
        assertEquals("https://films.example.org/ask?x=1", RequestLinks.link("https://films.example.org/ask?x=1"))
        assertEquals("discord://discord.com/channels/1/2", RequestLinks.link("discord://discord.com/channels/1/2"))
        for (bad in listOf("abc", "demande à Tom", "ftp://a.org", "javascript:alert(1)", "https://", "file:///etc/hosts", "intent://a.org#Intent;end")) assertNull(bad, RequestLinks.link(bad))
        assertTrue(RequestLinks.isDiscord("https://ptb.discord.com/x")); assertTrue(RequestLinks.isDiscord("discord://-/x"))
        assertFalse(RequestLinks.isDiscord("https://notdiscord.com/x"))
    }
    @Test fun `what is pasted names the title without a doubt`() {
        assertEquals("Dune (2021)\nhttps://www.themoviedb.org/movie/438631", RequestLinks.message(SeerrTitle(TitleKey(true, 438631), "Dune", "2021")))
        assertEquals("Lost\nhttps://www.themoviedb.org/tv/4607", RequestLinks.message(SeerrTitle(TitleKey(false, 4607), "Lost", null)))
    }
    @Test fun `only the servers with a link are offered`() {
        val places = RequestLinks.places(mapOf("big" to "https://discord.gg/abc"), listOf(nas.account, big.account)) { it.serverName }
        assertEquals(listOf("big" to true), places.map { it.name to it.isDiscord })
    }
}
