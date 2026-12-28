// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.data.ConvertingSession
import com.ari1008.tribune.data.EmbyJson
import com.ari1008.tribune.data.LinkSpeed
import com.ari1008.tribune.data.Place
import com.ari1008.tribune.data.PlexAnswer
import com.ari1008.tribune.data.PlexJson
import com.ari1008.tribune.data.TestedServer
import com.ari1008.tribune.stutter.StallLog
import com.ari1008.tribune.stutter.StutterCause
import com.ari1008.tribune.stutter.StutterCheck
import com.ari1008.tribune.stutter.StutterDiagnosis
import com.ari1008.tribune.stutter.StutterFacts
import com.ari1008.tribune.stutter.StutterFacts.Network
import com.ari1008.tribune.stutter.StutterFacts.Origin
import com.ari1008.tribune.stutter.StutterFacts.Playback
import com.ari1008.tribune.stutter.StutterFacts.Server
import com.ari1008.tribune.stutter.StutterSubject
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class StutterTest {
    private val nas = Server("NAS", Place.HOME, 5, 90_000)
    private val film = Playback(Origin.SERVER, neededKbps = 8_000)
    private val channel = Playback(Origin.SUBSCRIPTION, isLive = true, arrivingKbps = 5_000)
    private fun cause(playback: Playback?, vararg servers: Server, network: Network = Network.WIFI, conversion: StutterFacts.Conversion? = null) = StutterDiagnosis.cause(StutterFacts(network, servers.toList(), conversion, playback))

    // The cause

    @Test fun `the first cause that explains the rest is the one said`() {
        assertEquals(StutterCause.Offline, cause(film, network = Network.OFFLINE))
        assertEquals(StutterCause.ServerSilent("NAS", true), cause(film, nas.copy(answerMs = null)))
        assertEquals(StutterCause.Relay("NAS"), cause(film, nas.copy(place = Place.RELAY, kbps = null)))
        assertEquals(StutterCause.ConversionBehind("NAS", 0.6, false), cause(film.copy(pauses = 3), nas.copy(kbps = 100), conversion = StutterFacts.Conversion(0.6)))
        assertEquals(StutterCause.LinkTooSlow("NAS", true, Network.WIFI, 6_000, 8_000), cause(film, nas.copy(kbps = 6_000)))
        assertEquals(StutterCause.SlowHomeNetwork("NAS", Network.WIFI), cause(film, nas.copy(answerMs = 250)))
        assertEquals(StutterCause.ServerBusy("NAS"), cause(film.copy(pauses = 1), nas))
        assertEquals(StutterCause.DeviceBehind(false), cause(film.copy(droppedPerSecond = 2.0), nas))
        assertEquals(StutterCause.NothingWrong(true), cause(film, nas))
    }

    @Test fun `a server ahead is not blamed, and a picture that pauses needs more room`() {
        assertEquals(StutterCause.NothingWrong(true), cause(film, nas, conversion = StutterFacts.Conversion(0.1, isAhead = true)))
        assertEquals(StutterCause.NothingWrong(true), cause(film, nas.copy(kbps = 9_000)))
        assertEquals(StutterCause.LinkTooSlow("NAS", true, Network.WIFI, 9_000, 10_666), cause(film.copy(pauses = 1), nas.copy(kbps = 9_000)))
    }

    @Test fun `a channel is judged by its own numbers and the home network`() {
        assertEquals(StutterCause.NothingWrong(true), cause(channel.copy(arrivingKbps = 0)))
        assertEquals(StutterCause.ChannelStopped, cause(channel.copy(arrivingKbps = 0, isWaiting = true)))
        assertEquals(StutterCause.ChannelWithGaps(4, Network.CELLULAR), cause(channel.copy(pauses = 4), network = Network.CELLULAR))
        assertEquals(StutterCause.SlowHomeNetwork("NAS", Network.WIFI), cause(channel.copy(pauses = 4), nas.copy(answerMs = 400)))
        assertEquals(StutterCause.DeviceBehind(true), cause(channel.copy(droppedPerSecond = 5.0)))
        // A server at home that is off says nothing of the channel.
        assertEquals(StutterCause.NothingWrong(true), cause(channel, nas.copy(answerMs = null)))
    }

    @Test fun `a file of the device blames nobody else, and with nothing playing a link must carry HD`() {
        assertEquals(StutterCause.DeviceBehind(false), cause(Playback(Origin.DEVICE, pauses = 1), network = Network.OFFLINE))
        assertEquals(StutterCause.NothingToTest, cause(null))
        assertEquals(StutterCause.NothingWrong(false), cause(null, nas))
        assertEquals(StutterCause.LinkTooSlow("NAS", true, Network.WIFI, 7_000, null), cause(null, nas.copy(kbps = 7_000)))
    }

    // Pauses

    @Test fun `the start, a jump and what is old are no pauses`() {
        var time = 0L
        val log = StallLog { time }
        log.note(true); log.note(false); assertEquals(0, log.pauses)
        log.note(true); log.note(true); log.note(false); assertEquals(1, log.pauses)
        time = 1_000; log.expect(); log.note(true); log.note(false); assertEquals(1, log.pauses)
        // Told of the wait before the jump.
        time = 2_000; log.note(true); log.expect(); log.note(false); assertEquals(1, log.pauses)
        time = 300_000; assertEquals(0, log.pauses)
        log.note(true); log.begin(); assertEquals(0, log.pauses)
    }

    // The test itself

    private class Fake(override val name: String, override val place: Place = Place.HOME, val isSilent: Boolean = false) : TestedServer {
        var asked = 0; var measured = 0
        override suspend fun answer() { asked++; if (isSilent) awaitCancellation() }
        override suspend fun linkKbps(): Int { measured++; return 50_000 }
        override suspend fun conversion(session: String, frameRate: Double?) = StutterFacts.Conversion(frameRate)
    }
    private fun check(vararg servers: TestedServer, network: Network = Network.WIFI) = StutterCheck({ network }, { servers.toList() }, watchMs = 60, stepMs = 10, patienceMs = 80)
    private fun subject(origin: Origin, server: TestedServer? = null, conversion: StutterSubject.Conversion? = null): StutterSubject {
        var bytes = 0L
        return StutterSubject(origin, origin == Origin.SUBSCRIPTION, server, 8_000, conversion, { 2 }) { bytes += 100_000; StutterSubject.Look(false, bytes, 0) }
    }

    @Test fun `for a channel, only the servers at home are asked, and no speed is read`() = runBlocking {
        val home = Fake("NAS"); val away = Fake("Far", Place.AWAY)
        val facts = check(home, away).run(subject(Origin.SUBSCRIPTION))
        assertEquals(listOf("NAS"), facts.servers.map { it.name })
        assertEquals(0, home.measured + away.measured + away.asked)
        assertTrue(facts.playback!!.arrivingKbps!! > 0); assertEquals(2, facts.playback.pauses)
    }

    @Test fun `for a film, its own server is measured with what the player takes`() = runBlocking {
        val own = Fake("NAS"); val other = Fake("Big")
        val facts = check(own, other).run(subject(Origin.SERVER, own, StutterSubject.Conversion("s", 25.0)))
        assertEquals(50_000 + facts.playback!!.arrivingKbps!!, facts.servers.single().kbps)
        assertEquals(25.0, facts.conversion!!.speed!!, 0.0)
        assertEquals(0, other.asked)
    }

    @Test fun `a mute server is given up, and a file of the device or no network asks nobody`() = runBlocking {
        val mute = Fake("NAS", isSilent = true)
        assertNull(check(mute).run(null).servers.single().answerMs); assertEquals(0, mute.measured)
        val one = Fake("NAS")
        assertTrue(check(one).run(subject(Origin.DEVICE)).servers.isEmpty())
        assertTrue(check(one, network = Network.OFFLINE).run(null).servers.isEmpty())
        assertEquals(0, one.asked)
    }

    // What the servers say

    @Test fun `an address tells home from away and from the relay`() {
        for (home in listOf("http://192.168.1.5:8096/", "http://10.0.0.1/", "http://172.20.0.2/", "http://nas.local:8096/", "https://192-168-1-140.abc.plex.direct:32400/", "http://[fd00::1]:8096/", "http://100.64.0.1/")) assertEquals(home, Place.HOME, Place.of(home.toHttpUrl()))
        for (away in listOf("https://media.example.com/", "http://172.32.0.1/", "http://8.8.8.8/", "https://82-1-2-3.abc.plex.direct:32400/")) assertEquals(away, Place.AWAY, Place.of(away.toHttpUrl()))
        assertEquals(Place.RELAY, Place.of("https://82-1-2-3.abc.plex.direct:8443/".toHttpUrl()))
    }

    @Test fun `reads how a conversion goes`() {
        val sessions = EmbyJson.decodeFromString<List<ConvertingSession>>("""[{"PlaySessionId":"a","TranscodingInfo":{"IsVideoDirect":false,"Framerate":12.5,"HardwareAccelerationType":"none"}},{"PlaySessionId":"b"},{"PlaySessionId":"c","TranscodingInfo":{"IsVideoDirect":true,"Framerate":90,"VideoEncoderIsHardware":true,"CurrentThrottle":4}}]""")
        assertEquals(StutterFacts.Conversion(0.5), ConvertingSession.conversion("a", 25.0, sessions))
        assertEquals(StutterFacts.Conversion(null, isAhead = true, isHardware = true), ConvertingSession.conversion("c", 25.0, sessions))
        assertNull(ConvertingSession.conversion("z", 25.0, sessions))
        assertEquals(0.5, ConvertingSession.conversion("z", 25.0, sessions.take(2))!!.speed!!, 0.0)
        val plex = PlexJson.decodeFromString<PlexAnswer>("""{"MediaContainer":{"size":1,"TranscodeSession":[{"key":"/transcode/sessions/abc","throttled":false,"speed":0.8,"transcodeHwRequested":true}]}}""").box.conversions.single()
        assertEquals(0.8, plex.speed!!, 0.0); assertTrue(plex.isHardware)
    }

    @Test fun `times a few megabytes and stops there`() = runBlocking {
        MockWebServer().use { server ->
            server.start()
            server.enqueue(MockResponse.Builder().body(Buffer().write(ByteArray(6 shl 20))).build())
            server.enqueue(MockResponse.Builder().code(404).build())
            val request = Request.Builder().url(server.url("/")).build()
            assertTrue(LinkSpeed.kbps(OkHttpClient(), request)!! > 1_000)
            assertEquals("bytes=0-4194303", server.takeRequest().headers["Range"])
            assertNull(LinkSpeed.kbps(OkHttpClient(), request))
        }
        assertNull(LinkSpeed.rate(1_000, 0.1)); assertEquals(2, LinkSpeed.rate(1_000, 4.0)); assertEquals(640_000, LinkSpeed.rate(4_000_000, 0.001))
    }
}
