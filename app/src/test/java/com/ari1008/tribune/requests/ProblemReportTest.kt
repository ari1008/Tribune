// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.Identity
import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.ServerTag
import com.ari1008.tribune.data.TaggedServer
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitleCopy
import com.ari1008.tribune.data.TitleDetail
import com.ari1008.tribune.data.owner
import com.ari1008.tribune.services.ServiceHttp
import com.ari1008.tribune.services.ServiceJson
import java.lang.reflect.Proxy
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonObject
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

/** A server with these titles, and [elsewhere] on another one. */
private class Shelf(name: String, private val titles: List<Title>, private val ids: Ids, private val elsewhere: MediaServer? = null) :
    MediaServer by (Proxy.newProxyInstance(MediaServer::class.java.classLoader, arrayOf(MediaServer::class.java)) { _, _, _ -> null } as MediaServer) {
    override val account = Account("http://$name.test", name, name, "u", "u", "t")
    override val owner get() = account.owner
    override fun of(id: String): MediaServer = elsewhere?.takeIf { it is TaggedServer && it.tag.isOn(id) } ?: this
    override fun label(of: MediaServer) = of.account.serverName
    override suspend fun identity(title: Title, version: String?) = Identity(title.name, null, ids, if (title.kind == Kind.EPISODE) Identity.Episode(title.seasonNumber!!, title.number!!) else null)
    override suspend fun detail(id: String) = TitleDetail(titles.first { it.id == id }, emptyList(), emptyList())
    override suspend fun copies(title: Title) = listOfNotNull(elsewhere?.let { TitleCopy(it.account.serverName, title.copy(id = (it as TaggedServer).tag.on("b1"))) })
}

class ProblemReportTest {
    private val web = MockWebServer()
    private val routes = HashMap<String, MockResponse>()
    private val asked = ArrayList<RecordedRequest>()
    @Before fun open() {
        web.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse { asked += request; return routes["${request.method} ${request.url.encodedPath.removePrefix("/api/v1/")}"] ?: MockResponse(404) }
        }
        web.start(); me(1 shl 22)
    }
    @After fun close() = web.close()
    private fun respond(route: String, body: String, code: Int = 200) { routes[route] = MockResponse.Builder().code(code).body(body).build() }
    private fun me(permissions: Int) = respond("GET auth/me", """{"id":3,"permissions":$permissions}""")
    private fun film(info: String) = respond("GET movie/7", """{"id":7,"title":"Dune","mediaInfo":{$info}}""")

    private val client by lazy { SeerrClient(web.url("/").toString().trimEnd('/'), SeerrCredential("c", false), ServiceHttp(OkHttpClient())) }
    private val account = SeerrAccount("http://seerr.test", "Demo Seerr", 3, "u", SeerrCredential("c", false))
    private val dune = Title("AB-12", Kind.MOVIE, "Dune")
    private val home = Shelf("nas", listOf(dune), Ids(tmdb = 7))
    private fun find(title: Title = dune, server: MediaServer = home) = runBlocking { ProblemTarget.find(title, server, account, client) }

    @Test fun `a film that Seerr has here can be reported`() {
        film(""""id":70,"status":5,"jellyfinMediaId":"ab12","issues":[{"issueType":1,"status":1},{"issueType":2,"status":2},{"issueType":99,"status":1}]""")
        val target = find()!!
        assertEquals(listOf("Dune", "Demo Seerr", "nas"), listOf(target.title, target.seerr, target.server))
        assertEquals("the fixed one is not said", setOf(Problem.PICTURE), target.reported)
        assertTrue(target.seasons.isEmpty())
    }

    @Test fun `nothing is offered about what Seerr does not look after`() {
        film(""""id":70,"status":5,"jellyfinMediaId":"other"""")
        assertNull("another copy", find())
        film(""""id":70,"status":3,"jellyfinMediaId":"ab12"""")
        assertNull("not there yet", find())
        film(""""status":5,"jellyfinMediaId":"ab12"""")
        assertNull("no number to report", find())
        assertNull("no number in the catalogs", find(server = Shelf("nas", listOf(dune), Ids())))
        assertTrue("who asks was never needed", asked.none { it.url.encodedPath.endsWith("auth/me") })
        routes.clear()
        assertNull("Seerr is off", find())
    }

    @Test fun `only who may report is offered to`() {
        film(""""id":70,"status":5,"ratingKey":"ab12"""")
        me(32); assertNull(find())
        for (allowed in listOf(2, 1 shl 20, 1 shl 22)) { me(allowed); assertNotNull(find()) }
    }

    @Test fun `the copy may be on another of the servers`() {
        val big = TaggedServer(Shelf("big", emptyList(), Ids()), ServerTag("big"))
        film(""""id":70,"status":5,"jellyfinMediaId4k":"B1"""")
        assertEquals("big", find(server = Shelf("nas", listOf(dune), Ids(tmdb = 7), big))!!.server)
    }

    @Test fun `an episode is reported through its series`() = runBlocking {
        val series = Title("s1", Kind.SERIES, "Severance")
        val episode = Title("e1", Kind.EPISODE, "Half Loop", seriesId = "s1", seriesName = "Severance", seasonNumber = 2, number = 4)
        respond("GET tv/9", """{"id":9,"name":"Severance","mediaInfo":{"id":90,"status":4,"jellyfinMediaId":"s1","issues":[{"issueType":1,"status":1}],"seasons":[{"seasonNumber":2,"status":4},{"seasonNumber":0,"status":5},{"seasonNumber":1,"status":5},{"seasonNumber":3,"status":2}]}}""")
        respond("POST issue", "{}", 201)
        val server = Shelf("nas", listOf(series, episode), Ids(tmdb = 9))
        val whole = find(series, server)!!
        assertEquals(listOf(1, 2), whole.seasons)
        assertTrue("which season is not known", whole.reported.isEmpty())
        whole.send(client, Problem.SOUND, "Son", null); whole.send(client, Problem.SOUND, "Son", 2)
        find(episode, server)!!.send(client, Problem.OTHER, "Coupé", null)
        val sent = asked.filter { it.method == "POST" }.map { ServiceJson.decodeFromString<JsonObject>(it.body!!.utf8()).mapValues { (_, value) -> value.toString() } }
        assertEquals(listOf("0" to "0", "2" to "0", "2" to "4"), sent.map { it["problemSeason"] to it["problemEpisode"] })
        assertEquals(mapOf("issueType" to "4", "message" to "\"Coupé\"", "mediaId" to "90", "problemSeason" to "2", "problemEpisode" to "4"), sent[2])
    }

    @Test fun `a refusal is said`() {
        film(""""id":70,"status":5,"jellyfinMediaId":"ab12"""")
        respond("POST issue", "{}", 403)
        val target = find()!!
        assertEquals(SeerrError.Reason.NOT_ALLOWED, assertThrows(SeerrError::class.java) { runBlocking { target.send(client, Problem.PICTURE, "Image", null) } }.reason)
    }

    @Test fun `only something else needs words`() {
        assertTrue(Problem.PICTURE.accepts("")); assertFalse(Problem.OTHER.accepts("  ")); assertTrue(Problem.OTHER.accepts("Coupé"))
        assertEquals(listOf(1, 2, 3, 4), Problem.entries.map { it.type })
    }
}
