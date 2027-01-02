// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.catalog.entry
import com.ari1008.tribune.data.BifIndex
import com.ari1008.tribune.data.EmbyJson
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.PlexArranged
import com.ari1008.tribune.data.ReportAnswer
import com.ari1008.tribune.data.ReportQuestion
import com.ari1008.tribune.data.SkipRange
import com.ari1008.tribune.data.Sort
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.Trickplay
import com.ari1008.tribune.discover.Discover
import com.ari1008.tribune.player.IntroDb
import com.ari1008.tribune.player.PlayTaste
import com.ari1008.tribune.player.Shuffle
import com.ari1008.tribune.requests.SeerrTitle
import com.ari1008.tribune.requests.TitleKey
import com.ari1008.tribune.services.ServiceHttp
import com.ari1008.tribune.services.TmdbClient
import com.ari1008.tribune.ui.TitleFilter
import com.ari1008.tribune.year.Play
import com.ari1008.tribune.year.PlaybackReporting
import com.ari1008.tribune.year.Spent
import com.ari1008.tribune.year.YearPlays
import com.ari1008.tribune.year.YearReview
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneOffset
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.OkHttpClient
import org.junit.Assert.*
import org.junit.Test

class ParityTest {
    // How the player behaves

    @Test fun `each mark does what its person asked`() {
        val taste = PlayTaste(intro = PlayTaste.Skip.AUTO, recap = PlayTaste.Skip.OFF)
        fun of(what: SkipRange.What) = taste.of(SkipRange(0, 10, what == SkipRange.What.CREDITS, what))
        assertEquals(PlayTaste.Skip.AUTO, of(SkipRange.What.INTRO))
        assertEquals(PlayTaste.Skip.OFF, of(SkipRange.What.RECAP))
        assertEquals(PlayTaste.Skip.BUTTON, of(SkipRange.What.AD))
        // The card of the next episode stands for the button.
        assertEquals(PlayTaste.Skip.OFF, of(SkipRange.What.CREDITS))
        // One kept by a version that only knew of credits.
        assertEquals(SkipRange.What.INTRO, SkipRange(0, 10, false).what)
    }
    @Test fun `a list plays in its order, and a title twice in it only once`() {
        val order = Shuffle()
        val list = listOf("a", "b", "a", "c").map { Title(it, Kind.MOVIE, it) }
        assertEquals("b", order.follow(list, "b")?.id)
        assertEquals("c", order.after("b")); assertEquals("b", order.after("a")); assertNull(order.after("c"))
        assertNull(order.follow(list, "z"))
    }
    @Test fun `the intros two sites agree on`() = runBlocking {
        MockWebServer().use { server ->
            server.dispatcher = object : mockwebserver3.Dispatcher() {
                override fun dispatch(request: mockwebserver3.RecordedRequest): MockResponse {
                    assertTrue(request.target.endsWith("?imdb_id=tt1&season=2&episode=3"))
                    return if (request.target.startsWith("/one")) MockResponse(200, body = """{"intro":{"start_sec":10.5,"end_sec":60,"confidence":0.9},"outro":{"start_sec":900,"end_sec":950,"confidence":0.2}}""")
                    else MockResponse(200, body = """{"intro":[{"start_ms":1,"end_ms":2}],"credits":[{"start_ms":1000000,"end_ms":null}]}""")
                }
            }
            server.start()
            val found = IntroDb(ServiceHttp(OkHttpClient()), server.url("/one").toString(), server.url("/two").toString()).of("tt1", 2, 3, 1_200_000)
            assertEquals(listOf(SkipRange(10_500, 60_000, false, SkipRange.What.INTRO), SkipRange(1_000_000, 1_200_000, true, SkipRange.What.CREDITS)), found)
        }
    }

    // Pictures of a film's moments

    @Test fun `the picture at a moment, in a BIF file`() {
        val head = ByteBuffer.allocate(64).order(ByteOrder.LITTLE_ENDIAN).put(byteArrayOf(0x89.toByte(), 0x42, 0x49, 0x46, 0x0D, 0x0A, 0x1A, 0x0A)).putInt(0).putInt(3).putInt(10_000).array()
        val index = ByteBuffer.allocate(32).order(ByteOrder.LITTLE_ENDIAN).apply { for ((at, offset) in listOf(0 to 96, 1 to 100, 2 to 110, -1 to 115)) putInt(at).putInt(offset) }.array()
        assertEquals(32, BifIndex.length(head))
        val bif = BifIndex.read(head, index)!!
        assertEquals(96 to 4, bif.find(9_999)); assertEquals(100 to 10, bif.find(10_000)); assertEquals(110 to 5, bif.find(9_000_000))
        assertNull(BifIndex.length(ByteArray(64)))
    }
    @Test fun `the picture at a moment, in Jellyfin's sheets`() {
        val info = Trickplay(320, 180, 10, 10, 250, 10_000)
        assertEquals(Trickplay.Place(0, 0, 0), info.find(0))
        assertEquals(Trickplay.Place(1, 640, 180), info.find(1_120_000))
        assertEquals(Trickplay.Place(2, 2880, 720), info.find(99_999_999))
        assertEquals(320, Trickplay.of(mapOf("v" to mapOf("160" to info.copy(width = 160), "320" to info)), "other")?.width)
        assertNull(Trickplay.of(mapOf("v" to mapOf("320" to Trickplay())), "v"))
    }

    // What there is to discover

    private fun found(id: Int, isFilm: Boolean, wide: Boolean = true) = SeerrTitle(TitleKey(isFilm, id), "$id", backdrop = if (wide) Picture("x") else null)
    @Test fun `films and series in turn at the top`() {
        val rows = listOf(Discover.Row("a", 0, listOf(found(1, true), found(2, true, wide = false), found(3, true))), Discover.Row("b", 0, listOf(found(1, false))))
        assertEquals(listOf(TitleKey(true, 1), TitleKey(false, 1), TitleKey(true, 3)), Discover.heroes(rows).map { it.key })
    }
    @Test fun `the genres of who watched enough`() {
        fun seen(n: Int, vararg genres: String) = entry("$n", genres = genres.toList(), played = true)
        assertTrue(Discover.favouriteGenres(listOf(seen(1, "Drame"))).isEmpty())
        assertEquals(listOf("drame", "action", "comédie"), Discover.favouriteGenres(listOf(seen(1, "Drame", "Action"), seen(2, "drame"), seen(3, "Action", "Drame"), seen(4, "Comédie"), seen(5, "Zombies"), entry("6", genres = List(9) { "Zombies" }))))
    }
    @Test fun `a title's page on TMDB, with the trailer in one's own language first`() = runBlocking {
        MockWebServer().use { server ->
            server.start()
            val own = java.util.Locale.getDefault().language
            server.enqueue(MockResponse(200, body = """{"id":5,"title":"A","release_date":"1999-02-01","poster_path":"/p.jpg","genres":[{"id":1,"name":"Drame"}],"runtime":90,"vote_average":7.5,
                "credits":{"cast":[{"id":8,"name":"B","character":"C","profile_path":null}]},
                "videos":{"results":[{"key":"teaser","site":"YouTube","type":"Teaser","iso_639_1":"$own"},{"key":"mine","site":"YouTube","type":"Trailer","iso_639_1":"$own"},{"key":"vimeo","site":"Vimeo","type":"Trailer","iso_639_1":"$own"},{"key":"other","site":"YouTube","type":"Trailer","iso_639_1":"zz"}]},
                "recommendations":{"results":[{"id":6,"title":"D"}]}}"""))
            val whole = TmdbClient("k", ServiceHttp(OkHttpClient()), server.url("/").toString().trimEnd('/')).whole(TitleKey(true, 5))
            assertEquals("mine", whole.trailer); assertEquals("1999", whole.title.year); assertEquals(listOf("Drame"), whole.title.genres)
            assertEquals("B" to "C", whole.people.single().let { it.name to it.role }); assertEquals(TitleKey(true, 6), whole.similar.single().key)
        }
    }

    // Arranging

    @Test fun `a genre, some years, or both`() {
        val all = listOf(entry("B", 1994, id = "1", genres = listOf("Drame")), entry("A", 1999, id = "2", genres = listOf("drame", "Action"), played = true), entry("C", 2003, id = "3", genres = listOf("Action")))
        assertEquals(listOf("2", "1"), TitleFilter("Drame").of(all, Sort.TITLE, false).map { it.id })
        assertEquals(listOf("1"), TitleFilter("Drame", 1990).of(all, Sort.TITLE, true).map { it.id })
        assertEquals(listOf("3", "2", "1"), TitleFilter().of(all, Sort.RELEASED, false).map { it.id })
        assertEquals(listOf(2000, 1990), TitleFilter.decades(all))
    }
    @Test fun `a Plex folder is named by the address it opens`() {
        assertEquals("42", PlexArranged.parent("/library/sections/1/folder?parent=42")); assertNull(PlexArranged.parent(null))
    }

    // A year

    private fun at(month: Int, day: Int, hour: Int, minute: Int = 0) = LocalDateTime.of(2026, month, day, hour, minute).toEpochSecond(ZoneOffset.UTC)
    @Test fun `a year told from its plays`() {
        fun episode(at: Long, n: Int, season: Int = 1) = Play(at, Kind.EPISODE, "e$n", "E$n", "Show", season)
        val plays = YearPlays(
            listOf(episode(at(3, 1, 21), 1), episode(at(3, 1, 22), 2), episode(at(3, 2, 21), 3, 2), /* Marked with the one before. */ episode(at(3, 2, 21, 1), 4, 3), Play(at(1, 5, 15), Kind.MOVIE, "f", "Film"), Play(at(1, 5, 15) - 86_400 * 30, Kind.MOVIE, "old", "Old")),
            listOf(Spent(at(3, 1, 0), Kind.EPISODE, 7 * 3600), Spent(at(1, 5, 0), Kind.MOVIE, 4 * 3600)),
        )
        val year = YearReview.of(plays, 2026, ZoneOffset.UTC)!!
        assertEquals("Film", year.first?.name); assertEquals(3, year.show?.count); assertEquals(2, year.show?.seasons); assertEquals(11.0, year.hours, 0.01)
        assertEquals(LocalDate.of(2026, 3, 1), year.longest?.date); assertEquals("Show", year.longest?.name); assertEquals(YearReview.Moment(YearReview.Part.EVENING, 21), year.moment)
        assertNull(YearReview.of(YearPlays(plays.plays, plays.spent.take(1)), 2026, ZoneOffset.UTC))
    }
    @Test fun `the plugin's words, whatever their letters`() {
        assertEquals("""{"CustomQueryString":"q","ReplaceUserId":false}""", EmbyJson.encodeToString(ReportQuestion("q")))
        for (word in listOf("results", "Results")) assertEquals("1", EmbyJson.decodeFromString<ReportAnswer>("""{"colums":["a"],"$word":[["1",null]]}""").results?.first()?.first())
    }
    @Test fun `its season`() {
        assertEquals(2026, YearReview.yearOn(LocalDate.of(2027, 1, 15))); assertEquals(2026, YearReview.yearOn(LocalDate.of(2026, 12, 1)))
        assertNull(YearReview.yearOn(LocalDate.of(2027, 1, 16))); assertNull(YearReview.yearOn(LocalDate.of(2026, 11, 30)))
    }
    @Test fun `what the server's plugin wrote down`() {
        val lines = PlaybackReporting.lines(listOf(listOf("${at(3, 1, 20)}", "1", "Episode", "A - B - s01e02 - C - D", "200"), listOf("${at(3, 1, 21)}", "1", "Episode", "A - B - s01e02 - C - D", "200"), listOf("${at(3, 1, 22)}", "2", "Movie", "M", "20"), listOf(null, "3")))
        val one = PlaybackReporting.plays(lines, ZoneOffset.UTC).single()
        assertEquals(400, one.seconds)
        assertEquals(Play(at(3, 1, 20), Kind.EPISODE, "1", "C - D", "A - B", 1), PlaybackReporting.play(one))
        assertNull(PlaybackReporting.ofYear("x' OR 1", 2026))
        assertFalse(PlaybackReporting.covers(2026, at(6, 1, 0), ZoneOffset.UTC)); assertTrue(PlaybackReporting.covers(2026, at(1, 10, 0), ZoneOffset.UTC))
    }
}
