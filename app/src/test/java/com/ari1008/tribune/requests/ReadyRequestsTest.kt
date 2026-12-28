// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import com.ari1008.tribune.services.ServiceJson
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class ReadyRequestsTest {
    /** A server that answers what it is told to, and nothing else. */
    private class Fake : RequestServer {
        var requests = ArrayList<SeerrRequest>()
        val unreadable = HashSet<Int>()
        var isOff = false
        var asked = 0
        var meanwhile: () -> Unit = {}
        override val shelves = emptyList<SeerrClient.Shelf>()
        override suspend fun latest(user: Int): List<SeerrRequest> { asked++; if (isOff) throw SeerrError(SeerrError.Reason.SERVER); meanwhile(); return requests }
        override suspend fun title(key: TitleKey) = if (key.tmdb in unreadable) throw SeerrError(SeerrError.Reason.SERVER) else SeerrTitle(key, "Title ${key.tmdb}")
        override suspend fun shelf(shelf: SeerrClient.Shelf) = throw UnsupportedOperationException()
        override suspend fun search(text: String) = throw UnsupportedOperationException()
        override suspend fun requested(user: Int) = throw UnsupportedOperationException()
        override suspend fun request(key: TitleKey, seasons: List<Int>) = throw UnsupportedOperationException()
        override suspend fun cancel(request: Long) = throw UnsupportedOperationException()
        override suspend fun signOut() = throw UnsupportedOperationException()
    }

    private val server = Fake()
    private val store = HashMap<String, String>()
    private var isOn = true
    private fun account(id: Int) = SeerrAccount("http://seerr.test", "Demo", id, "u$id", SeerrCredential("c", false))
    private var here: ReadyRequests.Here? = ReadyRequests.Here(account(3), server, "ready")
    private val ready = ReadyRequests({ here }, { isOn }, store::get) { key, text -> if (text == null) store.remove(key) else store[key] = text }

    private fun request(id: Int, status: Int = 2, media: Int = 3, by: Int? = 3, is4k: Boolean = false, type: String = "movie", seasons: String = "[]") = ServiceJson.decodeFromString<SeerrRequest>(
        """{"id":$id,"status":$status,"type":"$type","is4k":$is4k,"seasons":$seasons,"media":{"tmdbId":${100 + id},"status":$media}${if (by == null) "" else ""","requestedBy":{"id":$by}"""}}""",
    )
    private fun set(vararg requests: SeerrRequest) { server.requests = arrayListOf(*requests) }
    private fun look() = runBlocking { ready.check() }.map { it.request.id }

    @Test fun `the first look tells nothing, and the next what arrived since`() {
        set(request(1, media = 5), request(2))
        assertEquals(emptyList<Long>(), look())
        set(request(1, media = 5), request(2, media = 5))
        assertEquals(listOf(2L), look())
    }

    @Test fun `news comes back until it was shown`() {
        set(request(1)); look()
        set(request(1, media = 5))
        val news = runBlocking { ready.check() }
        assertEquals(listOf(1L), look())
        ready.markTold(news)
        assertEquals(emptyList<Long>(), look())
    }

    @Test fun `each person hears of their own requests only`() {
        set(request(1), request(2, by = 9), request(3, by = null)); look()
        set(request(1, media = 5), request(2, media = 5, by = 9), request(3, media = 5, by = null))
        assertEquals(listOf(1L, 3L), look())
    }

    @Test fun `nothing for a child, nor without an account`() {
        here = null
        set(request(1, media = 5))
        assertEquals(emptyList<Long>(), look())
        assertEquals("the server is not even asked", 0, server.asked)
        assertFalse(ready.isWaiting)
    }

    @Test fun `someone who came in meanwhile does not get the news of the last person`() {
        set(request(1)); look()
        set(request(1, media = 5))
        val first = here
        server.meanwhile = { here = ReadyRequests.Here(account(4), server, "ready_viewer_a") }
        assertEquals(emptyList<Long>(), look())
        assertNull(store["ready_viewer_a"])
        server.meanwhile = {}; here = first
        assertEquals("kept for whom it is", listOf(1L), look())
    }

    @Test fun `another account starts afresh`() {
        set(request(1)); look()
        here = ReadyRequests.Here(account(4), server, "ready")
        set(request(1, media = 5, by = 4))
        assertEquals(emptyList<Long>(), look())
    }

    @Test fun `turned off, nothing is asked`() {
        isOn = false
        set(request(1)); look()
        assertEquals(0, server.asked); assertFalse(ready.isWaiting)
    }

    @Test fun `a server that is off changes nothing`() {
        set(request(1)); look()
        server.isOff = true
        assertEquals(emptyList<Long>(), look())
        assertTrue(ready.isWaiting)
        server.isOff = false; set(request(1, media = 5))
        assertEquals(listOf(1L), look())
    }

    @Test fun `a title that cannot be read is told at a later look`() {
        set(request(1), request(2)); look()
        set(request(1, media = 5), request(2, media = 5)); server.unreadable += 101
        val news = runBlocking { ready.check() }
        assertEquals(listOf(2L), news.map { it.request.id })
        ready.markTold(news); server.unreadable.clear()
        assertEquals(listOf(1L), look())
    }

    @Test fun `it waits while something may still arrive`() {
        set(request(1)); look(); assertTrue(ready.isWaiting)
        set(request(1, media = 5), request(2, status = 3), request(3, media = 7)); look(); assertFalse(ready.isWaiting)
    }

    @Test fun `ready means that what was asked for can be watched`() {
        assertTrue(request(1, media = 5).isReady); assertTrue(request(1, status = 5, media = 4).isReady)
        assertFalse(request(1, media = 4).isReady); assertFalse(request(1, status = 1).isReady); assertFalse(request(1, status = 3, media = 5).isReady)
        assertFalse("deleted", request(1, status = 5, media = 7).isReady)
        assertFalse("the ordinary copy is there, not the 4K one", request(1, media = 5, is4k = true).isReady)
        assertTrue(request(1, status = 5, media = 3, is4k = true).isReady)
    }

    @Test fun `more than three make one message`() {
        val news = (1..4).map { Requested(request(it), SeerrTitle(TitleKey(true, it), "T$it")) }
        assertEquals(listOf(1, 1, 1), ReadyRequests.messages(news.take(3)).map { it.size })
        assertEquals(listOf(4), ReadyRequests.messages(news).map { it.size })
        assertTrue(ReadyRequests.messages(emptyList()).isEmpty())
    }

    @Test fun `a notification names its title`() {
        for (key in listOf(TitleKey(true, 7), TitleKey(false, 95396))) assertEquals(key, TitleKey.read(key.path.replace('/', '-')))
        assertNull(TitleKey.read("all")); assertNull(TitleKey.read("person-7")); assertNull(TitleKey.read("movie-x"))
    }
}
