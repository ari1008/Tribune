// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.stutter

import com.ari1008.tribune.data.Place

/** What the "Why is it stuttering?" test found out, each part null when it could not be read. */
data class StutterFacts(val network: Network, val servers: List<Server> = emptyList(), val conversion: Conversion? = null, val playback: Playback? = null) {
    enum class Network { WIFI, ETHERNET, CELLULAR, OTHER, OFFLINE }

    /** One of the person's own media servers. An IPTV provider is never one. */
    data class Server(val name: String, val place: Place, /** Null when nothing came back. */ val answerMs: Long?, /** How fast its data reaches this device. */ val kbps: Int? = null)

    data class Conversion(/** Times real time: under 1, the server falls behind the picture. */ val speed: Double?, /** It paused because it is far enough ahead. */ val isAhead: Boolean = false, val isHardware: Boolean = false)

    data class Playback(
        val origin: Origin, val isLive: Boolean = false, /** What has to arrive for the picture to go on. */ val neededKbps: Int? = null, val arrivingKbps: Int? = null,
        /** The picture stood still, waiting for data, while the test looked. */ val isWaiting: Boolean = false, /** Those of the last minutes. */ val pauses: Int = 0, val droppedPerSecond: Double? = null,
    )
    enum class Origin { SERVER, SUBSCRIPTION, DEVICE }
}

/** Where the trouble comes from, as far as [StutterFacts] can tell. */
sealed interface StutterCause {
    data object Offline : StutterCause
    data class ServerSilent(val server: String, val atHome: Boolean) : StutterCause
    /** Plex's relay is the only way to the server, and it carries little. */
    data class Relay(val server: String) : StutterCause
    data class ConversionBehind(val server: String, val speed: Double?, val isHardware: Boolean) : StutterCause
    /** [needed] is what the video takes to play well, null when nothing plays and the link would not carry HD. */
    data class LinkTooSlow(val server: String, val atHome: Boolean, val network: StutterFacts.Network, val kbps: Int, val needed: Int?) : StutterCause
    data class SlowHomeNetwork(val server: String, val network: StutterFacts.Network) : StutterCause
    /** The data is there; drawing it takes too long. */
    data class DeviceBehind(val isLive: Boolean) : StutterCause
    data object ChannelStopped : StutterCause
    data class ChannelWithGaps(val pauses: Int, val network: StutterFacts.Network) : StutterCause
    /** The link is fast enough, and yet the file comes in fits and starts. */
    data class ServerBusy(val server: String) : StutterCause
    data class NothingWrong(val isPlaying: Boolean) : StutterCause
    data object NothingToTest : StutterCause
}

object StutterDiagnosis {
    /** What a film in HD takes, for a link judged with nothing playing. */
    private const val HD_KBPS = 8_000
    /** A server at home answers in a few milliseconds; past this the network between struggles. */
    private const val SLOW_ANSWER_MS = 250
    const val VISIBLE_DROPS = 2.0
    /** A film's rate is an average: a picture that already pauses needs room for its busy scenes. */
    private const val HEADROOM = 0.75

    /** The first cause that fits, from the one that explains everything after it to the vaguest. */
    fun cause(facts: StutterFacts): StutterCause {
        val playback = facts.playback
        if (playback?.origin == StutterFacts.Origin.DEVICE) return if (struggles(playback) || drops(playback)) StutterCause.DeviceBehind(false) else StutterCause.NothingWrong(true)
        if (facts.network == StutterFacts.Network.OFFLINE) return StutterCause.Offline
        if (playback?.origin == StutterFacts.Origin.SUBSCRIPTION) return subscription(facts, playback)
        if (playback == null && facts.servers.isEmpty()) return StutterCause.NothingToTest
        return server(facts) ?: StutterCause.NothingWrong(playback != null)
    }

    /** Nobody asks the provider anything: the player's own numbers and a server at home say what they can. */
    private fun subscription(facts: StutterFacts, playback: StutterFacts.Playback): StutterCause = when {
        struggles(playback) -> slowHome(facts)
            // A channel that never started has no counter at all.
            ?: if (playback.isWaiting && (playback.arrivingKbps ?: 0) == 0) StutterCause.ChannelStopped else StutterCause.ChannelWithGaps(playback.pauses, facts.network)
        drops(playback) -> StutterCause.DeviceBehind(playback.isLive)
        else -> StutterCause.NothingWrong(true)
    }

    private fun server(facts: StutterFacts): StutterCause? {
        val playback = facts.playback
        facts.servers.firstOrNull { it.answerMs == null }?.let { return StutterCause.ServerSilent(it.name, it.place == Place.HOME) }
        facts.servers.firstOrNull { it.place == Place.RELAY }?.let { return StutterCause.Relay(it.name) }
        val first = facts.servers.firstOrNull()
        facts.conversion?.takeIf(::isBehind)?.let { if (first != null) return StutterCause.ConversionBehind(first.name, it.speed, it.isHardware) }
        (slowLink(facts) ?: slowHome(facts))?.let { return it }
        if (struggles(playback) && first != null) return StutterCause.ServerBusy(first.name)
        return if (drops(playback)) StutterCause.DeviceBehind(playback?.isLive == true) else null
    }

    private fun slowLink(facts: StutterFacts): StutterCause? {
        val needed = (if (facts.playback == null) HD_KBPS else facts.playback.neededKbps) ?: return null
        val comfortable = if (struggles(facts.playback)) (needed / HEADROOM).toInt() else needed
        val slow = facts.servers.firstOrNull { it.kbps != null && it.kbps < comfortable } ?: return null
        return StutterCause.LinkTooSlow(slow.name, slow.place == Place.HOME, facts.network, slow.kbps!!, comfortable.takeIf { facts.playback != null })
    }

    private fun slowHome(facts: StutterFacts): StutterCause? =
        facts.servers.firstOrNull { it.place == Place.HOME && it.answerMs != null && it.answerMs >= SLOW_ANSWER_MS }?.let { StutterCause.SlowHomeNetwork(it.name, facts.network) }

    fun isBehind(conversion: StutterFacts.Conversion) = !conversion.isAhead && conversion.speed != null && conversion.speed > 0 && conversion.speed < 0.95
    private fun struggles(playback: StutterFacts.Playback?) = playback != null && (playback.isWaiting || playback.pauses > 0)
    private fun drops(playback: StutterFacts.Playback?) = (playback?.droppedPerSecond ?: 0.0) >= VISIBLE_DROPS
}
