// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.Device
import com.ari1008.tribune.data.PlexError
import com.ari1008.tribune.data.PlexPeople
import com.ari1008.tribune.data.PlexSignIn
import com.ari1008.tribune.data.ServerKind
import java.util.Collections
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.runBlocking
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Before
import org.junit.Test

class PlexPeopleTest {
    private val web = MockWebServer()
    private val answers = ConcurrentHashMap<String, Pair<Int, String>>()
    private val revoked = Collections.synchronizedList(mutableListOf<String?>())

    @Before fun start() {
        web.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                if (request.method == "DELETE") { revoked += request.headers["X-Plex-Token"]; return MockResponse(code = 204) }
                val (code, body) = answers[request.url.encodedPath] ?: return MockResponse(code = 404)
                return MockResponse(code = code, body = body)
            }
        }
        web.start()
        answers["/identity"] = 200 to """{"MediaContainer":{"machineIdentifier":"nas"}}"""
        answers["/api/v2/user"] = 200 to """{"uuid":"lea","title":"Léa"}"""
        shares("nas")
    }
    @After fun stop() = web.close()

    private val address get() = "http://${web.hostName}:${web.port}"
    private fun shares(vararg servers: String, token: String = "lea-nas") {
        answers["/api/v2/resources"] = 200 to servers.joinToString(",", "[", "]") { """{"name":"NAS","clientIdentifier":"$it","provides":"server","accessToken":"$token","connections":[{"uri":"$address"}]}""" }
    }
    private val people get() = PlexPeople(PlexSignIn(OkHttpClient(), OkHttpClient(), Device("d", "TV"), "$address/api/v2/".toHttpUrl(), waitMs = 1))
    private fun home(server: String) = Account("http://home", server, "NAS", "me", "Me", "home", ServerKind.PLEX, "tv-me")
    private val lea = Account("http://home", "nas", "NAS", "lea", "Léa", "old", ServerKind.PLEX, "tv-lea")
    private fun link(known: Set<String> = setOf("me")) = runBlocking { people.link("tv-lea", "nas", listOf(home("nas"), home("chalet")), known) }

    @Test fun `an account opens the home's server with its own token`() {
        val one = link().single()
        assertEquals(listOf("lea", "Léa", "lea-nas", "tv-lea", "$address/"), listOf(one.userId, one.userName, one.token, one.plexToken, one.serverUrl))
        assertEquals(emptyList<String>(), revoked)
    }
    @Test fun `one code is enough for all the home's Plex servers, even one that is off`() {
        shares("nas", "chalet", "stranger")
        assertEquals(listOf("nas" to "$address/", "chalet" to "http://home"), link().map { it.serverId to it.serverUrl })
    }
    @Test fun `the app's own account is refused, and left signed in`() {
        answers["/api/v2/user"] = 200 to """{"uuid":"me","title":"Me"}"""
        assertEquals("Me", assertThrows(PlexError.HomeAccount::class.java) { link() }.name)
        assertEquals(emptyList<String>(), revoked)
    }
    @Test fun `an account without the server is told so and forgotten`() {
        // The only server it has is not the home's, though it has its name.
        shares("stranger")
        val refusal = assertThrows(PlexError.NoAccess::class.java) { link() }
        assertEquals("Léa" to "NAS", refusal.name to refusal.server)
        assertEquals(listOf("tv-lea"), revoked)
    }
    @Test fun `an account someone uses already stays signed in when linking it again fails`() {
        shares("stranger")
        assertThrows(PlexError.NoAccess::class.java) { link(known = setOf("me", "lea")) }
        assertEquals(emptyList<String>(), revoked)
    }

    @Test fun `the server's token is asked again when someone comes in`() = runBlocking {
        assertEquals(lea.copy(token = "lea-nas"), people.renewed(lea))
    }
    @Test fun `plex tv being away does not keep anyone out`() = runBlocking {
        answers["/api/v2/resources"] = 503 to ""
        assertEquals(lea, people.renewed(lea))
    }
    @Test fun `an account signed out elsewhere or no longer shared does not come in`() {
        answers["/api/v2/resources"] = 401 to ""
        assertNull(runBlocking { people.renewed(lea) })
        shares("stranger")
        assertThrows(PlexError.NoAccess::class.java) { runBlocking { people.renewed(lea) } }
    }
}
