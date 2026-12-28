// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.stutter

import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import com.ari1008.tribune.data.Place
import com.ari1008.tribune.data.TestedServer
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull

/** The playback's pauses for lack of data, so a test opened just after one still knows of it. */
class StallLog(private val now: () -> Long = System::currentTimeMillis) {
    private val starts = ArrayDeque<Long>()
    private var hasPlayed = false
    private var isWaiting = false

    /** Another title or channel: its own pauses count, not the last one's. */
    fun begin() { starts.clear(); expect() }

    /** The person jumped, or picked another sound or quality: the wait that follows is theirs. */
    fun expect() {
        hasPlayed = false; isWaiting = false
        // The player may tell of the wait before it tells of the jump.
        starts.lastOrNull()?.let { if (now() - it < 500) starts.removeLast() }
    }

    /** The first wait of a play is its start, not a pause. */
    fun note(waiting: Boolean) {
        if (!waiting) hasPlayed = true else if (hasPlayed && !isWaiting) starts += now()
        isWaiting = waiting
    }

    val pauses: Int get() { while (starts.isNotEmpty() && now() - starts.first() >= MEMORY_MS) starts.removeFirst(); return starts.size }

    /** Older pauses say little about now. */
    private companion object { const val MEMORY_MS = 300_000L }
}

/** What plays when the test is asked for, told by its player. */
class StutterSubject(
    val origin: StutterFacts.Origin, val isLive: Boolean = false,
    /** The media server it comes from. Null for a subscription, which is never asked anything. */
    val server: TestedServer? = null, val neededKbps: Int? = null, val conversion: Conversion? = null, val pauses: () -> Int, val look: () -> Look,
) {
    /** The film's own pictures a second tell the conversion's speed from its rate. */
    class Conversion(val session: String, val frameRate: Double?)
    /** The counters only grow; their difference over the test is what counts. */
    class Look(val isWaiting: Boolean, val bytes: Long?, val dropped: Int?)
}

/**
 * Looks at the network, asks the person's servers, watches what plays. An IPTV stream is only watched: a second one,
 * opened to measure the first, would cut it, so nothing here takes the channel's address.
 */
class StutterCheck(private val network: () -> StutterFacts.Network, private val servers: () -> List<TestedServer>, private val watchMs: Long = 5_000, private val stepMs: Long = 500, private val patienceMs: Long = 6_000) {
    suspend fun run(subject: StutterSubject?): StutterFacts = coroutineScope {
        val network = network()
        // A file of this device needs nobody, and with no network nobody answers.
        val asks = network != StutterFacts.Network.OFFLINE && subject?.origin != StutterFacts.Origin.DEVICE
        val watched = async { subject?.let { watch(it) } }
        val answers = async { if (asks) ask(asked(subject), readsSpeed = subject?.origin != StutterFacts.Origin.SUBSCRIPTION && subject?.isLive != true) else emptyList() }
        val conversion = async { subject?.conversion?.takeIf { asks }?.let { c -> quiet { subject.server?.conversion(c.session, c.frameRate) } } }
        val playback = watched.await()
        // The player reads the same server meanwhile, so the link carries both.
        val also = playback?.takeIf { it.origin == StutterFacts.Origin.SERVER }?.arrivingKbps ?: 0
        StutterFacts(network, answers.await().map { if (it.kbps == null) it else it.copy(kbps = it.kbps + also) }, conversion.await(), playback)
    }

    /** What plays from a server concerns that one alone. For a channel, the servers at home tell how the home network does. */
    private fun asked(subject: StutterSubject?): List<TestedServer> = when (subject?.origin) {
        StutterFacts.Origin.SERVER -> listOfNotNull(subject.server)
        StutterFacts.Origin.SUBSCRIPTION -> servers().filter { it.place == Place.HOME }
        StutterFacts.Origin.DEVICE -> emptyList()
        null -> servers()
    }

    /** One after the other: two speeds read at once would share the link. */
    private suspend fun ask(servers: List<TestedServer>, readsSpeed: Boolean) = servers.map { server ->
        val answer = answerMs(server)
        // Plex's relay refuses files, and its speed is known to be low.
        StutterFacts.Server(server.name, server.place, answer, if (readsSpeed && answer != null && server.place != Place.RELAY) quiet { server.linkKbps() } else null)
    }

    /** The middle of three answers, so one hiccup does not pass for a slow network. The first opens the connection and is not timed. */
    private suspend fun answerMs(server: TestedServer): Long? {
        suspend fun once(): Long? { val from = System.nanoTime(); return quiet { server.answer(); (System.nanoTime() - from) / 1_000_000 } }
        once() ?: return null
        return List(3) { once() }.filterNotNull().sorted().let { it.getOrNull(it.size / 2) }
    }

    private suspend fun <T> quiet(work: suspend () -> T?): T? = withTimeoutOrNull(patienceMs) { try { work() } catch (e: CancellationException) { throw e } catch (_: Exception) { null } }

    private suspend fun watch(subject: StutterSubject): StutterFacts.Playback {
        val from = System.nanoTime()
        val first = subject.look()
        var last = first
        while (System.nanoTime() - from < watchMs * 1_000_000) { delay(stepMs); last = subject.look() }
        val seconds = (System.nanoTime() - from) / 1e9
        // A counter that went back belongs to another stream.
        val bytes = if (first.bytes != null && last.bytes != null && last.bytes >= first.bytes) last.bytes - first.bytes else null
        val dropped = if (first.dropped != null && last.dropped != null && last.dropped >= first.dropped) last.dropped - first.dropped else null
        return StutterFacts.Playback(subject.origin, subject.isLive, subject.neededKbps, bytes?.let { (it * 8 / seconds / 1000).toInt() }, last.isWaiting, subject.pauses(), dropped?.let { it / seconds })
    }

    companion object {
        fun network(manager: ConnectivityManager): StutterFacts.Network {
            val now = manager.activeNetwork?.let(manager::getNetworkCapabilities) ?: return StutterFacts.Network.OFFLINE
            return when {
                now.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> StutterFacts.Network.ETHERNET
                now.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> StutterFacts.Network.WIFI
                now.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> StutterFacts.Network.CELLULAR
                else -> StutterFacts.Network.OTHER
            }
        }
    }
}
