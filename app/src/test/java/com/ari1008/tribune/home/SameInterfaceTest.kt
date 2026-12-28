// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.home

import com.ari1008.tribune.catalog.CatalogEntry
import com.ari1008.tribune.catalog.ListedProvider
import com.ari1008.tribune.catalog.PlatformLogos
import com.ari1008.tribune.catalog.StreamingPlatform
import com.ari1008.tribune.data.Device
import com.ari1008.tribune.data.Home
import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.MyList
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.PlexError
import com.ari1008.tribune.data.PlexWatchlist
import com.ari1008.tribune.data.Row
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.Version
import com.ari1008.tribune.data.Wished
import com.ari1008.tribune.live.Channel
import com.ari1008.tribune.live.GuidePeriods
import com.ari1008.tribune.live.OnAir
import com.ari1008.tribune.live.OnAirRules
import com.ari1008.tribune.live.Programme
import com.ari1008.tribune.player.Shuffle
import com.ari1008.tribune.player.qualityOf
import com.ari1008.tribune.requests.TitleKey
import com.ari1008.tribune.ui.Space
import com.ari1008.tribune.ui.SpaceContent
import com.ari1008.tribune.ui.wholeOf
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.OkHttpClient
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime
import java.time.ZoneId

private val PARIS: ZoneId = ZoneId.of("Europe/Paris")

/** What the app decides so that every screen looks and answers as on the iPhone, the iPad and the Apple TV. */
class SameInterfaceTest {
    private fun film(id: String, tmdb: Int? = null, played: Boolean = false, picture: Boolean = true) =
        Title(id, Kind.MOVIE, "Film $id", backdrop = if (picture) Picture("https://pictures.test/$id") else null, played = played, ids = Ids(tmdb = tmdb))
    private fun episode(id: String, series: String, season: Int = 1) = Title(id, Kind.EPISODE, "Episode $id", seriesId = series, seasonNumber = season, backdrop = Picture("https://pictures.test/$id"))
    private fun home(vararg rows: Row, resume: List<Title> = emptyList()) = Home(null, resume, rows.toList(), rows.map { it.library })
    private fun row(id: String, vararg titles: Title) = Row(Library(id, id, Kind.MOVIE), titles.toList())
    private fun List<Title>.ids() = map { it.id }

    // The top of Home

    @Test fun listsTakeTurnsAtTheTop() {
        assertEquals(listOf("a1", "b1", "a2", "b2", "a3"), HomeHero.mixed(listOf(listOf(film("a1"), film("a2"), film("a3")), listOf(film("b1"), film("b2")))).ids())
        assertEquals(HomeHero.CAP, HomeHero.mixed(listOf(List(30) { film("$it") })).size)
        assertEquals(listOf("e1"), HomeHero.mixed(listOf(listOf(episode("e1", "s"), episode("e2", "s")))).ids())
    }

    @Test fun theTopFallsBackOnWhatThereIs() {
        val rows = home(row("films", film("seen", played = true), film("new"), film("bare", picture = false)))
        assertEquals(listOf("new"), HomeHero.titles(setOf(HeroSource.TRENDING), emptyMap(), rows).ids())
        val trending = mapOf(HeroSource.TRENDING to listOf(film("t")))
        assertEquals(listOf("t"), HomeHero.titles(setOf(HeroSource.FAVORITES), trending, rows).ids())
        // Everything was seen: better that than nothing.
        assertEquals(listOf("seen"), HomeHero.titles(emptySet(), emptyMap(), home(row("films", film("seen", played = true)))).ids())
        assertEquals(emptyList<String>(), HomeHero.titles(emptySet(), emptyMap(), home()).ids())
        // What was begun stays, even seen before.
        assertEquals(listOf("again"), HomeHero.titles(setOf(HeroSource.RESUME), mapOf(HeroSource.RESUME to listOf(film("again", played = true))), rows).ids())
    }

    @Test fun theDayBeginsAtFive() { assertFalse(isDaytime(4)); assertTrue(isDaytime(5)); assertTrue(isDaytime(17)); assertFalse(isDaytime(18)) }

    // Its rows

    private val rows = HomeRows.of(listOf("films", "series"))

    @Test fun rowsMoveAndHide() {
        val usual = HomeLayout()
        assertEquals(rows, usual.shown(rows))
        val moved = usual.moved(HomeRows.LIVE, -1, rows)
        assertEquals(listOf(HomeRows.RESUME, HomeRows.LIVE, HomeRows.PLATFORMS), moved.shown(rows).take(3))
        assertEquals(usual, usual.moved(HomeRows.RESUME, -1, rows))
        assertEquals(usual, usual.moved(HomeRows.PANEL, 1, rows))
        assertFalse(HomeRows.LIVE in moved.toggled(HomeRows.LIVE).shown(rows))
        assertEquals(moved, moved.toggled(HomeRows.LIVE).toggled(HomeRows.LIVE))
        assertTrue(usual.isDefault); assertFalse(moved.isDefault)
    }

    @Test fun aNewRowTakesItsUsualPlace() {
        val before = HomeRows.of(listOf("films"))
        val arranged = HomeLayout().moved(HomeRows.FAVORITES, -1, before)
        val now = arranged.arranged(rows)
        assertEquals(now.indexOf(HomeRows.library("films")) + 1, now.indexOf(HomeRows.library("series")))
        assertEquals(rows.toSet(), now.toSet())
    }

    @Test fun aServerThatIsOffKeepsItsRowsInPlace() {
        // The series are first, then their server goes off while another row is moved.
        var layout = HomeLayout()
        repeat(4) { layout = layout.moved(HomeRows.library("series"), -1, rows) }
        assertEquals(HomeRows.library("series"), layout.shown(rows).first())
        val fewer = HomeRows.of(listOf("films"))
        layout = layout.moved(HomeRows.PANEL, -1, fewer)
        assertEquals(fewer.size, layout.shown(fewer).size)
        assertEquals(HomeRows.library("series"), layout.shown(rows).first())
    }

    // Trending

    @Test fun trendingIsWhatTheServersHave() {
        val keys = listOf(TitleKey(true, 1), TitleKey(false, 1), TitleKey(true, 2), TitleKey(true, 3))
        val entries = listOf(CatalogEntry(film("three", 3), ids = Ids(tmdb = 3)), CatalogEntry(film("one", 1), ids = Ids(tmdb = 1)), CatalogEntry(film("bare", 2, picture = false), ids = Ids(tmdb = 2)))
        assertEquals(listOf("one", "three"), Trending.owned(keys, entries).ids())
        assertEquals(listOf(1, 10, 2, 3), Trending.interleaved(listOf(1, 2, 3), listOf(10)))
    }

    @Test fun trendingIsAskedOnceAnHour(): Unit = runBlocking {
        var time = 1_000L; var asked = 0; var isOff = false
        val trending = Trending({ time }) { { asked++; if (isOff) throw ServerError.NotFound(); listOf(TitleKey(true, asked)) } }
        assertEquals(1, trending.keys().single().tmdb)
        time += 3_000_000; assertEquals(1, trending.keys().single().tmdb)
        time += 1_000_000; assertEquals(2, trending.keys().single().tmdb)
        isOff = true; time += 4_000_000; assertEquals(2, trending.keys().single().tmdb)
        assertEquals(emptyList<TitleKey>(), Trending { null }.keys())
    }

    @Test fun aServiceShowsItsOwnLogo() {
        val listed = listOf(ListedProvider("Netflix Standard with Ads", "/ads.jpg", 1), ListedProvider("Netflix", "/netflix.jpg", 5), ListedProvider("Disney Plus", "/disney.jpg", 2), ListedProvider("Paramount Plus Apple TV Channel", "/channel.jpg", 0), ListedProvider("Canal+", "nowhere", 0), ListedProvider("Netflixou", "/other.jpg", 0))
        val logos = PlatformLogos.pick(listed)
        assertEquals("https://image.tmdb.org/t/p/w185/netflix.jpg", logos[StreamingPlatform.NETFLIX]?.address)
        assertEquals(setOf(StreamingPlatform.NETFLIX, StreamingPlatform.DISNEY, StreamingPlatform.PARAMOUNT), logos.keys)
        var asked = 0; var isOff = true
        val store = PlatformLogos { { asked++; if (isOff) throw ServerError.NotFound(); listed } }
        runBlocking { store.load(); isOff = false; store.load(); store.load() }
        assertEquals(2, asked); assertEquals(logos, store.logos.value)
    }

    // My Space

    @Test fun noChipLeadsToAnEmptyPage() {
        val nothing = SpaceContent(false, false, false, false, false, false, false, false, true)
        assertEquals(listOf(Space.LIBRARIES), nothing.chips)
        assertEquals(listOf(Space.FILMS, Space.SERIES, Space.LIST, Space.FAVORITES, Space.LIBRARIES), nothing.copy(films = true, series = true, list = true, favorites = true).chips)
        assertEquals(Space.LIBRARIES, Space.of("a library")); assertEquals(Space.FILMS, Space.of("space:films"))
    }

    @Test fun filmsOfSeveralServersAreOneList() {
        val a = Library("a", "Films", Kind.MOVIE); val b = Library("b", "Dessins animés", Kind.MOVIE); val s = Library("s", "Séries", Kind.SERIES)
        assertEquals(listOf(a, b), wholeOf(listOf(a, b, s), Kind.MOVIE))
        val all = Library("all", "", Kind.MOVIE)
        assertEquals(listOf(all), wholeOf(listOf(a, all, b, s), Kind.MOVIE))
    }

    // Shuffle

    @Test fun aSeriesPlaysInAnOrderOfChance() {
        val shuffle = Shuffle()
        val first = shuffle.start(listOf(episode("special", "s", 0), episode("1", "s"), episode("2", "s"), episode("3", "s"))) { it.reversed() }
        assertEquals("3", first?.id); assertEquals("2", shuffle.after("3")); assertEquals("1", shuffle.after("2")); assertNull(shuffle.after("1"))
        assertFalse(shuffle.isMixed("special"))
        shuffle.stop(); assertFalse(shuffle.isMixed("1"))
        assertEquals("special", shuffle.start(listOf(episode("special", "s", 0)))?.id)
        assertNull(shuffle.start(emptyList()))
    }

    // Plex's list

    private fun plex(web: MockWebServer) = PlexWatchlist(OkHttpClient(), Device("d1", "Télé"), web.url("/"), web.url("/"))

    @Test fun thePlexListIsReadWithItsTokenInAHeader(): Unit = MockWebServer().use { web ->
        web.start()
        web.enqueue(MockResponse(body = """{"MediaContainer":{"totalSize":3,"Metadata":[
            {"ratingKey":"k1","title":"Un film","year":2022,"type":"movie","thumb":"https://pictures.test/1","Guid":[{"id":"tmdb://11"},{"id":"imdb://tt1"}]},
            {"ratingKey":"k2","title":"Une série","type":"show","thumb":"/library/2","Guid":[{"id":"tmdb://12"}]},
            {"ratingKey":"k3","title":"Un acteur","type":"person"}]}}"""))
        val all = runBlocking { plex(web).all("secret") }
        assertEquals(listOf("Un film", "Une série"), all.map { it.name })
        assertEquals(TitleKey(true, 11), all[0].key); assertEquals(TitleKey(false, 12), all[1].key)
        assertNull(all[1].poster)
        val request = web.takeRequest()
        assertEquals("secret", request.headers["X-Plex-Token"]); assertFalse("secret" in request.url.toString())
        assertEquals("/library/sections/watchlist/all", request.url.encodedPath)
    }

    @Test fun aTitleIsAddedByPlexsOwnNumber(): Unit = MockWebServer().use { web ->
        web.start()
        // Not known by its first number, known by the second.
        web.enqueue(MockResponse(body = """{"MediaContainer":{}}"""))
        web.enqueue(MockResponse(body = """{"MediaContainer":{"Metadata":[{"ratingKey":"k9"}]}}"""))
        web.enqueue(MockResponse(body = ""))
        runBlocking { plex(web).set(film("x").copy(ids = Ids(tmdb = 5, imdb = "tt5")), true, "secret") }
        assertEquals("tmdb://5", web.takeRequest().url.queryParameter("guid")); assertEquals("imdb://tt5", web.takeRequest().url.queryParameter("guid"))
        val put = web.takeRequest()
        assertEquals("PUT", put.method); assertEquals("/actions/addToWatchlist", put.url.encodedPath); assertEquals("k9", put.url.queryParameter("ratingKey"))
        assertThrows(ServerError.NotFound::class.java) { runBlocking { plex(web).set(film("none"), true, "secret") } }
    }

    @Test fun aRefusedChangeIsUndone(): Unit = MockWebServer().use { web ->
        web.start()
        web.enqueue(MockResponse(body = """{"MediaContainer":{"totalSize":1,"Metadata":[{"title":"Un film","type":"movie","Guid":[{"id":"tmdb://11"}]}]}}"""))
        var token: String? = "secret"
        val mine = MyList(plex(web)) { token }
        runBlocking { mine.load() }
        assertTrue(mine.has(film("here", 11))); assertFalse(mine.has(film("other", 99)))
        web.enqueue(MockResponse(code = 500))
        assertThrows(PlexError.Unavailable::class.java) { runBlocking { mine.set(film("here", 11), false) } }
        assertTrue(mine.has(film("here", 11)))
        token = null; runBlocking { mine.load() }
        assertNull(mine.titles.value)
    }

    @Test fun theListIsSplitByWhatTheServersHave() {
        val here = Wished(Kind.MOVIE, "Ici", 2020, null, Ids(tmdb = 1)); val away = Wished(Kind.MOVIE, "Ailleurs", 2021, null, Ids(tmdb = 2))
        val (owned, others) = MyList.sorted(listOf(away, here), listOf(CatalogEntry(film("one", 1), ids = Ids(tmdb = 1))))
        assertEquals(listOf("one"), owned.ids()); assertEquals(listOf(away), others)
    }

    // Live TV

    private fun at(hour: Int, minute: Int = 0, day: Int = 28) = LocalDateTime.of(2026, 12, day, hour, minute).atZone(PARIS).toInstant().toEpochMilli()
    private fun channel(id: String, group: String? = null, name: String = "Chaîne $id") = Channel(id, name, null, group, null, emptyList())
    private fun show(from: Long, to: Long, name: String, category: String? = null) = Programme(from, to, name, category = category)

    @Test fun theEveningIsTheLongestProgrammeAroundNine() {
        val c = channel("1")
        val all = listOf(show(at(20), at(20, 40), "Journal"), show(at(20, 45), at(20, 50), "Météo"), show(at(21), at(23), "Film"), show(at(23), at(23, 59), "Tard"))
        assertEquals("Film", OnAirRules.tonight(listOf(c to all), at(18), PARIS).single().programme?.title)
        assertEquals(emptyList<OnAir>(), OnAirRules.tonight(listOf(c to all), at(22), PARIS))
    }

    @Test fun sportIsWhatTheGuideCallsSport() {
        val now = at(21)
        val game = show(at(20), at(22), "Match", "Football")
        assertTrue(OnAirRules.isSport(channel("1"), game))
        assertFalse(OnAirRules.isSport(channel("1", "Sports"), show(0, 1, "Débat", "Magazine")))
        assertTrue(OnAirRules.isSport(channel("1", "FR | Sports"), show(0, 1, "Débat")))
        val all = listOf(channel("a", name = "beIN SPORTS 1") to game, channel("b", name = "beIN SPORTS 1 HD") to game, channel("c", name = "Eurosport 1") to show(at(18), at(20), "Fini", "Tennis"))
        assertEquals(listOf("b"), OnAirRules.sport(all, setOf("b"), emptyMap(), now).map { it.channel.id })
    }

    @Test fun theLargestIsWhatWasWatchedLast() {
        val last = OnAir(channel("last"), show(0, 1, "x")); val own = OnAir(channel("own"), show(0, 1, "y")); val quiet = OnAir(channel("quiet"), null)
        assertEquals("last", OnAirRules.featured(null, listOf(last), listOf(own))?.channel?.id)
        assertEquals("own", OnAirRules.featured(null, listOf(quiet), listOf(own))?.channel?.id)
        assertEquals("quiet", OnAirRules.featured(null, listOf(quiet), emptyList())?.channel?.id)
        assertNull(OnAirRules.featured(null, emptyList(), emptyList()))
    }

    @Test fun theGuideLeadsToHalfPastEight() {
        val noon = at(12)
        assertEquals(listOf(0 to noon, 1 to at(20, 30), 2 to at(20, 30, 29), 3 to at(20, 30, 30)), GuidePeriods.all(noon, 3, PARIS))
        // The evening has begun: only now and the days to come.
        assertEquals(listOf(0, 2, 3), GuidePeriods.all(at(21), 3, PARIS).map { it.first })
        assertEquals(0, GuidePeriods.of(at(14), noon, PARIS)); assertEquals(1, GuidePeriods.of(at(20, 30), noon, PARIS)); assertEquals(2, GuidePeriods.of(at(9, 0, 29), noon, PARIS))
        assertEquals(0, GuidePeriods.of(at(22), at(21), PARIS)); assertEquals(0, GuidePeriods.of(at(9, 0, 27), noon, PARIS))
    }

    // Words

    @Test fun picturesAndSpeedsAreNamed() {
        assertEquals("2.39:1", Version("v", "v", 1600, false, 3840, 1607).shape); assertNull(Version("v", "v", 1080, false).shape)
        assertEquals("720 kb/s", qualityOf(720)); assertEquals("10 Mb/s", qualityOf(10_000))
        assertEquals("Film · Drame · 2022", heroFacts(film("x").copy(year = 2022, genres = listOf("Drame", "Guerre")), "Film"))
    }
}
