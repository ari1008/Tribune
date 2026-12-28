// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import com.ari1008.tribune.data.Device
import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.EmbyServer
import com.ari1008.tribune.data.EmbySignIn
import com.ari1008.tribune.data.EmbySource
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.ServerKind
import com.ari1008.tribune.data.Silo
import com.ari1008.tribune.requests.SeerrError.Reason
import com.ari1008.tribune.services.ServiceHttp
import com.ari1008.tribune.services.ServiceJson
import java.util.Collections
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.runBlocking
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

/** Silo's answers are cut from a real server's, built from its main branch on 2026-12-27. */
class SiloTest {
    private val web = MockWebServer()
    private val routes = HashMap<String, Pair<Int, String>>()
    private val asked = Collections.synchronizedList(ArrayList<RecordedRequest>())
    /** The token the server takes now; null takes any. */
    private var current: String? = null
    @Before fun open() {
        web.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                asked += request
                val path = request.url.encodedPath
                if (current != null && "/auth/" !in path && request.headers["Authorization"] != "Bearer $current") return MockResponse(401)
                val (code, body) = routes["${request.method} ${path.removePrefix("/api/v2/")}"] ?: return MockResponse(404)
                return MockResponse(code = code, body = body)
            }
        }
        web.start()
    }
    @After fun close() = web.close()
    private fun respond(route: String, body: String = "{}", code: Int = 200) { routes[route] = code to body }
    private val http = ServiceHttp(OkHttpClient())
    private val address get() = "http://${web.hostName}:${web.port}/".toHttpUrl()
    private fun silo(access: String? = "a1", renewed: (SeerrCredential) -> Unit = {}) = SiloRequests(address, SeerrCredential("r1", false, "p1"), http, access, renewed)
    private fun refused(reason: Reason, work: suspend () -> Unit) = assertEquals(reason, assertThrows(SeerrError::class.java) { runBlocking { work() } }.reason)
    private fun problem(type: String) = """{"type":"https://siloserver.org/docs/api/v2/problems/$type","detail":""}"""
    private val inception = TitleKey(true, 27205)

    @Test fun `a search says what can be asked for`() = runBlocking {
        respond("GET requests/search", """{"page":1,"results":[
          {"media_type":"movie","tmdb_id":949,"title":"Heat","year":1995,"poster_path":"/p.jpg","release_date":"1995-12-15","availability":"available","request":{"requestable":false,"reason":"already_available"}},
          {"media_type":"movie","tmdb_id":605,"title":"Revolutions","availability":"missing","request":{"state":"pending","requestable":false,"reason":"already_requested"}},
          {"media_type":"movie","tmdb_id":155,"title":"Dark","availability":"missing","request":{"requestable":true}},
          {"media_type":"movie","tmdb_id":156,"title":"Full","availability":"missing","request":{"requestable":false,"reason":"quota_exceeded"}},
          {"media_type":"movie","tmdb_id":157,"title":"Off","availability":"missing","request":{"requestable":false,"reason":"blocked"}},
          {"media_type":"person","tmdb_id":1,"title":"Someone"}]}""")
        val found = silo().search("l'été & moi")
        assertEquals(listOf("Heat", "Revolutions", "Dark", "Full", "Off"), found.map { it.name })
        assertEquals(listOf(Availability.AVAILABLE, Availability.WAITING, Availability.NOT_REQUESTED, Availability.NOT_REQUESTED, Availability.NOT_REQUESTED), found.map { it.availability })
        // Over the limit the button stays: the refusal says why.
        assertEquals(listOf(false, false, true, true, false), found.map { it.canRequest })
        assertEquals("1995", found[0].year)
        assertEquals("https://image.tmdb.org/t/p/w500/p.jpg", found[0].poster?.address)
        assertEquals("l'été & moi", asked[0].url.queryParameter("q"))
        assertEquals("Bearer a1", asked[0].headers["Authorization"])
        assertEquals("p1", asked[0].headers["X-Profile-Id"])
    }
    @Test fun `only the seasons that lack something are offered`() = runBlocking {
        respond("GET requests/detail/series/95396", """{"media_type":"series","tmdb_id":95396,"title":"Severance","genres":["Drama"],"release_date":"2022-02-17","availability":"available","request":{"requestable":true},"seasons":[
          {"season_number":1,"name":"Season 1","episode_count":9,"availability":"available","requested":false},
          {"season_number":2,"episode_count":10,"availability":"partial","requested":false},
          {"season_number":3,"episode_count":8,"availability":"missing","requested":true},
          {"season_number":4,"episode_count":0,"availability":"missing","requested":false},
          {"season_number":5,"episode_count":8,"availability":"missing","requested":false}]}""")
        val title = silo().title(TitleKey(false, 95396))
        assertEquals(listOf(2, 5), title.requestable.map { it.seasonNumber })
        assertTrue(title.canRequest)
    }
    @Test fun `a series already asked for takes no other request`() = runBlocking {
        respond("GET requests/detail/series/1", """{"media_type":"series","tmdb_id":1,"title":"Show","availability":"missing","request":{"state":"approved","requestable":false,"reason":"already_requested"},"seasons":[{"season_number":1,"episode_count":9,"requested":true},{"season_number":2,"episode_count":9}]}""")
        val title = silo().title(TitleKey(false, 1))
        assertEquals(Availability.PROCESSING, title.availability); assertFalse(title.canRequest)
    }
    @Test fun `trending takes films and series in turn`() = runBlocking {
        respond("GET requests/discover/trending_movies", """{"results":[{"media_type":"movie","tmdb_id":1,"title":"A"},{"media_type":"movie","tmdb_id":2,"title":"B"}]}""")
        respond("GET requests/discover/trending_series", """{"results":[{"media_type":"series","tmdb_id":3,"title":"C"}]}""")
        assertEquals(listOf("A", "C", "B"), silo().shelf(SeerrClient.Shelf.TRENDING).map { it.name })
        assertFalse(SeerrClient.Shelf.UPCOMING_SERIES in silo().shelves)
    }
    @Test fun `my requests name their titles and leave out those taken back`() = runBlocking {
        fun one(id: String, state: String, type: String = "movie", seasons: String = "[]") = """{"id":"$id","media_type":"$type","tmdb_id":27205,"title":"Inception","year":2010,"state":"$state","seasons":$seasons}"""
        respond("GET requests/mine", """{"items":[${one("158285539114486411", "approved")},${one("2", "pending")},${one("3", "declined", "series", "[2,1]")},${one("4", "cancelled")},${one("5", "available")},${one("6", "failed")},${one("7", "partially_available")},${one("8", "brand_new")}]}""")
        val mine = silo().requested(0)
        assertEquals(listOf(158285539114486411, 2, 3, 5, 6, 7, 8), mine.map { it.request.id })
        assertEquals(
            listOf(Availability.PROCESSING, Availability.WAITING, Availability.DECLINED, Availability.AVAILABLE, Availability.FAILED, Availability.PARTIAL, Availability.PROCESSING),
            mine.map { it.request.availability },
        )
        assertEquals(listOf(2L), mine.filter { it.request.canCancel }.map { it.request.id })
        assertEquals("Inception", mine[0].title.name); assertEquals(listOf(1, 2), mine[2].request.seasonNumbers)
    }

    @Test fun `a request carries the name with the number`() = runBlocking {
        respond("GET requests/detail/movie/27205", """{"media_type":"movie","tmdb_id":27205,"title":"Inception","release_date":"2010-07-15"}""")
        respond("POST requests", code = 201)
        silo().request(inception)
        assertEquals(ServiceJson.parseToJsonElement("""{"media_type":"movie","tmdb_id":27205,"title":"Inception","year":2010}"""), ServiceJson.parseToJsonElement(asked.last().body!!.utf8()))
    }
    @Test fun `each refusal says why`() {
        respond("GET requests/detail/movie/27205", """{"media_type":"movie","tmdb_id":27205,"title":"Inception"}""")
        for ((code, type, reason) in listOf(Triple(409, "conflict", Reason.ALREADY), Triple(409, "capability_disabled", Reason.TURNED_OFF), Triple(429, "rate_limited", Reason.QUOTA), Triple(403, "permission_denied", Reason.NOT_ALLOWED))) {
            respond("POST requests", problem(type), code)
            refused(reason) { silo().request(inception) }
        }
    }
    @Test fun `a request is taken back by its long number`() = runBlocking {
        respond("POST requests/158285539114486411/cancel")
        silo().cancel(158285539114486411)
        assertEquals("/api/v2/requests/158285539114486411/cancel", asked.single().url.encodedPath)
    }

    @Test fun `a refused token is replaced once for all and kept`() = runBlocking {
        current = "a2"
        respond("POST auth/refresh", """{"access_token":"a2","refresh_token":"r2"}"""); respond("GET requests/mine", """{"items":[]}""")
        val kept = ArrayList<SeerrCredential>()
        val silo = silo { kept += it }
        listOf(async { silo.requested(0) }, async { silo.requested(0) }).awaitAll()
        assertEquals(1, asked.count { it.url.encodedPath.endsWith("/refresh") })
        assertEquals(listOf(SeerrCredential("r2", false, "p1")), kept)
        assertTrue("r1" in asked.first { it.url.encodedPath.endsWith("/refresh") }.body!!.utf8())
    }
    @Test fun `a sign-in that ran out says so`() {
        respond("POST auth/refresh", problem("session_expired"), 401)
        val silo = silo(access = null)
        repeat(3) { refused(Reason.SIGNED_OUT) { silo.requested(0) } }
        assertEquals(1, asked.size)
    }
    @Test fun `requests turned off are said at once`() {
        respond("GET requests/status", """{"allowed":false,"requests_enabled":false}"""); refused(Reason.TURNED_OFF) { silo().check() }
        respond("GET requests/status", """{"allowed":false,"requests_enabled":true}"""); refused(Reason.NOT_ALLOWED) { silo().check() }
    }

    @Test fun `the profile comes after the name`() = runBlocking {
        respond("POST auth/login", """{"access_token":"a1","refresh_token":"r1","user":{"id":"2","username":"ari"}}""")
        respond("GET profiles", """{"items":[{"id":"p1","name":"ari","has_pin":false,"is_primary":true},{"id":"p2","name":"Lea","has_pin":false}]}""")
        val lea = SiloRequests.signIn(address, "ari#lea", "pw", http)
        assertEquals("Lea", lea.userName); assertEquals(SeerrCredential("r1", false, "p2"), lea.credential)
        assertTrue(""""username":"ari"""" in asked[0].body!!.utf8())
        assertEquals("p1", SiloRequests.signIn(address, "ari", "pw", http).credential.profile)
        respond("POST auth/login", code = 401); refused(Reason.WRONG_ACCOUNT) { SiloRequests.signIn(address, "ari", "no", http) }
    }
    @Test fun `a profile with a PIN is never chosen by itself`() {
        val all = listOf(SiloRequests.Profile("1", "Papa", hasPin = true, isPrimary = true), SiloRequests.Profile("2", "Ari"))
        assertEquals("2", SiloRequests.choose(null, all).id)
        refused(Reason.PROFILE_LOCKED) { SiloRequests.choose("papa", all) }
        refused(Reason.WRONG_ACCOUNT) { SiloRequests.choose("Nobody", all) }
    }
    @Test fun `a saved Seerr is still read, and a Silo stays on its device`() {
        val old = """{"address":"http://s","serverName":"Home","userId":4,"userName":"Ana","credential":{"value":"k","isKey":true}}"""
        assertFalse(ServiceJson.decodeFromString<SeerrAccount>(old).credential.isSilo)
        assertFalse(RequestCenter.isOneDevice("seerr", old))
        assertTrue(RequestCenter.isOneDevice("seerr_viewer_1", old.replace(""""isKey":true""", """"isKey":false,"profile":"p1"""")))
    }

    // As a server of films

    private val signIn get() = EmbySignIn(OkHttpClient(), Device("d1", "TV"), asking = http)
    private fun appsSide() {
        respond("GET /System/Info/Public", """{"Id":"s","ServerName":"Maison","Version":"12.1.0","ProductName":"Jellyfin Server"}""")
        respond("GET system/identity", problem("jellyfin_compat_endpoint"), 404)
    }
    @Test fun `a Silo is told from the Jellyfin it says it is`() {
        appsSide()
        respond("POST /Users/AuthenticateByName", """{"AccessToken":"t","ServerId":"s","User":{"Id":"u1","Name":"ari"}}""")
        assertEquals(ServerKind.SILO, runBlocking { signIn.withPassword(address.toString(), "ari#Lea", "p") }.kind)
        assertTrue("ari#Lea" in asked.last().body!!.utf8())
        respond("GET system/identity", "", 404)
        assertEquals(ServerKind.JELLYFIN, runBlocking { signIn.withPassword(address.toString(), "ari", "p") }.kind)
    }
    @Test fun `a refused password speaks of profiles`() {
        appsSide(); respond("POST /Users/AuthenticateByName", code = 401)
        assertThrows(ServerError.WrongSiloPassword::class.java) { runBlocking { signIn.withPassword(address.toString(), "ari", "p") } }
    }
    @Test fun `each address leads to the other`() = runBlocking {
        assertEquals("http://nas:8096/", Silo.forApps("http://nas:8090/".toHttpUrl()).toString())
        assertEquals(listOf("http://nas:8096/jelly", "http://nas:8096/", "http://nas:8090/"), Silo.own("http://nas:8096/jelly".toHttpUrl()).map { it.toString() })
        respond("GET system/identity", """{"server_id":"x"}""")
        assertEquals(address, SiloRequests.find(listOf(address), http))
        assertEquals(Silo.Side.OWN, Silo.side(address, http))
    }
    @Test fun `a Silo is asked as a Jellyfin but makes no smaller file`() {
        val server = EmbyServer(Account(address.toString(), "s", "Maison", "u1", "ari", "secret", ServerKind.SILO), Device("d1", "TV"), OkHttpClient())
        assertTrue("ApiKey=secret" in server.fileUrl("m", EmbySource(id = "m"), "p1"))
        assertFalse(server.downloads.convertsInPieces)
        assertNull(runBlocking { server.downloads.convert("m", null, 4000) })
    }
}
