// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import com.ari1008.tribune.R
import com.ari1008.tribune.data.Device
import com.ari1008.tribune.data.PlexApproval
import com.ari1008.tribune.requests.SeerrError.Reason
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.services.ServiceHttp
import kotlinx.coroutines.runBlocking
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

/** One made-up machine plays both the Seerr and plex.tv. */
class SeerrPlexTest {
    private val server = MockWebServer()
    private val asked = ArrayList<RecordedRequest>()
    private var info = """{"initialized":true,"applicationTitle":"Demandes","mediaServerType":1,"mediaServerLogin":true,"plexClientIdentifier":"seerr-id"}"""
    private var entry = MockResponse.Builder().body("""{"id":4,"displayName":"Lea"}""").addHeader("Set-Cookie", "connect.sid=s%3Aone; Path=/; HttpOnly").build()
    private var link = 200
    /** How many times plex.tv is asked before someone has approved; the account here approves at once. */
    private var waits = 0
    private var pinStatus = 200
    private val shown = ArrayList<String>()

    @Before fun open() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                asked += request
                return when (request.url.encodedPath) {
                    "/api/v1/settings/public" -> MockResponse(body = info)
                    "/api/v1/auth/plex" -> entry
                    "/plex/pins" -> MockResponse(201, body = """{"id":77,"code":"k7pz","authToken":null}""")
                    "/plex/pins/link" -> { if (link == 200) waits = 0; MockResponse(link) }
                    "/plex/pins/77" -> if (pinStatus != 200) MockResponse(pinStatus) else MockResponse(body = """{"id":77,"code":"k7pz","authToken":${if (waits-- > 0) "null" else "\"for-seerr\""}}""")
                    else -> MockResponse(404)
                }
            }
        }
        server.start()
    }
    @After fun close() = server.close()

    private val http = ServiceHttp(OkHttpClient())
    private fun signIn(account: String?, tries: Int = 5) = runBlocking {
        val approval = PlexApproval(http, Device("tribune-id", "Tablette"), server.url("/plex/"), waitMs = 1, tries = tries)
        SeerrClient.signInWithPlex(server.url("/").toString(), http) { id -> approval.grant(PlexApproval.Asker(id ?: "new-id", "Seerr"), account) { shown += it } }
    }
    private fun paths() = asked.map { "${it.method} ${it.url.encodedPath}" }
    private fun sent(path: String) = asked.first { it.url.encodedPath == path }
    private fun refused(reason: Reason, account: String? = "mine") = assertEquals(reason, assertThrows(SeerrError::class.java) { signIn(account) }.reason)

    @Test fun `the account signed in here approves by itself, and its token never reaches Seerr`() {
        waits = 9
        val (found, user, credential) = signIn("mine")
        assertEquals("Demandes", found.name); assertEquals("Lea", user.displayName); assertEquals(SeerrCredential("s%3Aone", false), credential)
        assertTrue(shown.isEmpty())
        assertEquals(listOf("GET /api/v1/settings/public", "POST /plex/pins", "PUT /plex/pins/link", "GET /plex/pins/77", "POST /api/v1/auth/plex"), paths())
        for (path in listOf("/plex/pins", "/plex/pins/77")) {
            assertEquals("seerr-id", sent(path).headers["X-Plex-Client-Identifier"]); assertEquals("Seerr", sent(path).headers["X-Plex-Product"]); assertNull(sent(path).headers["X-Plex-Token"])
        }
        val approval = sent("/plex/pins/link")
        assertEquals("mine", approval.headers["X-Plex-Token"]); assertEquals("tribune-id", approval.headers["X-Plex-Client-Identifier"]); assertEquals("Plex SSO", approval.headers["X-Plex-Product"])
        assertEquals("code=k7pz", approval.body!!.utf8())
        assertEquals("""{"authToken":"for-seerr"}""", sent("/api/v1/auth/plex").body!!.utf8())
        for (request in asked.filter { it.url.encodedPath.startsWith("/api") }) assertFalse("$request ${request.headers} ${request.body?.utf8()}".contains("mine"))
    }
    @Test fun `anyone else types a code`() {
        waits = 2
        signIn(null)
        assertEquals(listOf("k7pz"), shown)
        assertFalse(paths().contains("PUT /plex/pins/link"))
        assertEquals(3, paths().count { it == "GET /plex/pins/77" })
    }
    @Test fun `when plex refuses the account here, the code takes over in silence`() {
        waits = 1; link = 401
        assertEquals("Lea", signIn("mine").second.displayName)
        assertEquals(listOf("k7pz"), shown)
    }
    @Test fun `plex is asked nothing before the server is known to take it`() {
        for ((answer, reason) in listOf(
            """{"initialized":false,"mediaServerType":1}""" to Reason.NOT_SEERR, """{"initialized":true,"mediaServerType":3}""" to Reason.NOT_FOR_PLEX,
            """{"initialized":true,"mediaServerType":4}""" to Reason.NOT_FOR_PLEX, """{"initialized":true,"mediaServerType":1,"mediaServerLogin":false}""" to Reason.SIGN_IN_DISABLED,
        )) { asked.clear(); info = answer; refused(reason); assertEquals(listOf("GET /api/v1/settings/public"), paths()) }
    }
    @Test fun `an Overseerr gives neither a type nor a name`() {
        info = """{"initialized":true}"""
        assertTrue(signIn("mine").first.isForPlex)
        assertEquals("new-id", sent("/plex/pins").headers["X-Plex-Client-Identifier"])
    }
    @Test fun `someone the server does not know`() {
        entry = MockResponse(403, body = """{"message":"Access denied."}"""); refused(Reason.PLEX_NOT_INVITED)
        entry = MockResponse(500, body = """{"message":"Plex sign-in is disabled."}"""); refused(Reason.SIGN_IN_DISABLED)
    }
    @Test fun `a code nobody typed`() {
        waits = 99
        fun text() = assertThrows(ServiceError.Explained::class.java) { signIn(null) }.text
        assertEquals(R.string.error_code_expired, text())
        pinStatus = 404
        assertEquals(R.string.error_code_expired, text())
    }
}
