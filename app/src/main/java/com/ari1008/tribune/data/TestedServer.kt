// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import com.ari1008.tribune.stutter.StutterFacts
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.IOException
import java.net.InetAddress

/** Where a server sits relative to this device, judged from its address alone. */
enum class Place {
    HOME, AWAY, /** Plex's own tunnel, for a server that cannot be reached. */ RELAY;

    companion object {
        fun of(url: HttpUrl): Place {
            val host = url.host.lowercase()
            val isPlex = host.endsWith(".plex.direct")
            if (isPlex && url.port == 8443) return RELAY
            if (host == "localhost" || host.endsWith(".local")) return HOME
            // "192-168-1-140.….plex.direct" holds the server's address.
            val number = if (isPlex) host.substringBefore('.').let { if (it.count { c -> c == '-' } == 3) it.replace('-', '.') else it.replace('-', ':') } else host
            return if (isPrivate(number)) HOME else AWAY
        }

        private fun isPrivate(host: String): Boolean {
            // Only digits: a name would be looked up.
            if (!host.matches(Regex("[0-9.]+|[0-9a-f:.]*:[0-9a-f:.]*"))) return false
            val b = try { InetAddress.getByName(host).address } catch (_: IOException) { return false }
            val first = b[0].toInt() and 0xFF
            val second = b[1].toInt() and 0xFF
            if (b.size == 4) return first == 10 || first == 127 || first == 192 && second == 168 || first == 169 && second == 254 || first == 172 && second in 16..31 || first == 100 && second in 64..127
            return first and 0xFE == 0xFC || first == 0xFE && second and 0xC0 == 0x80 || b.dropLast(1).all { it.toInt() == 0 } && b.last().toInt() == 1
        }
    }
}

/** A server the "Why is it stuttering?" test may ask: one the person signed in to. An IPTV provider must never be one, since anything asked of it could take the subscription's only stream. */
interface TestedServer {
    val name: String
    val place: Place
    /** Asks something small; throws when nothing useful comes back. */
    suspend fun answer()
    /** How fast a few megabytes come from it, without starting a playback there. */
    suspend fun linkKbps(): Int?
    /** How the conversion of [session] goes; null when the server does not say. */
    suspend fun conversion(session: String, frameRate: Double?): StutterFacts.Conversion?
}

/** Times a few megabytes. A read cut off by its time still measures, so a slow link reads slow, not failed. */
object LinkSpeed {
    const val BYTES = 4 shl 20
    private const val LIMIT_MS = 4_000L

    suspend fun kbps(http: OkHttpClient, request: Request): Int? = withContext(Dispatchers.IO) {
        http.newCall(request.newBuilder().header("Range", "bytes=0-${BYTES - 1}").header("Accept-Encoding", "identity").build()).await().use { answer ->
            if (!answer.isSuccessful) return@use null
            runInterruptible {
                val from = System.nanoTime()
                val piece = ByteArray(64 * 1024)
                var total = 0L
                val body = answer.body.byteStream()
                while (total < BYTES && System.nanoTime() - from < LIMIT_MS * 1_000_000) { val read = body.read(piece); if (read < 0) break; total += read }
                rate(total, (System.nanoTime() - from) / 1e9)
            }
        }
    }

    /** One too quick to time counts as 50 ms. */
    fun rate(bytes: Long, seconds: Double): Int? = if (bytes < 64 * 1024 && seconds < LIMIT_MS / 1000) null else (bytes * 8 / maxOf(seconds, 0.05) / 1000).toInt()
}

/** The part of an Emby or Jellyfin `Sessions` entry that tells how a conversion goes. */
@Serializable data class ConvertingSession(val playSessionId: String? = null, val transcodingInfo: Info? = null) {
    @Serializable data class Info(
        val isVideoDirect: Boolean? = null, val framerate: Double? = null,
        /** Emby: above 0 while the server holds the conversion back. */ val currentThrottle: Double? = null,
        /** Emby. */ val videoEncoderIsHardware: Boolean? = null, /** Jellyfin: "none" when the processor does the work. */ val hardwareAccelerationType: String? = null,
    )

    companion object {
        /** The conversion of [session], or the device's only one: a server may leave the id out. */
        fun conversion(session: String, frameRate: Double?, sessions: List<ConvertingSession>): StutterFacts.Conversion? {
            val converting = sessions.filter { it.transcodingInfo != null }
            val info = (converting.firstOrNull { it.playSessionId == session } ?: converting.singleOrNull())?.transcodingInfo ?: return null
            // Sound alone is always converted fast enough.
            val speed = if (info.isVideoDirect == true || info.framerate == null || info.framerate <= 0 || frameRate == null || frameRate <= 0) null else info.framerate / frameRate
            return StutterFacts.Conversion(speed, (info.currentThrottle ?: 0.0) > 0, info.videoEncoderIsHardware ?: info.hardwareAccelerationType?.let { !it.equals("none", true) } ?: false)
        }
    }
}

class EmbyTested(private val server: EmbyServer, private val http: OkHttpClient) : TestedServer {
    override val name get() = server.account.serverName
    override val place get() = Place.of(server.client.base)
    override suspend fun answer() { server.client.send("GET", "System/Info/Public") }
    /** Both makes send random bytes of the asked size, which is what a speed test needs. */
    override suspend fun linkKbps() = LinkSpeed.kbps(http, server.client.request("Playback/BitrateTest", listOf("Size" to "${LinkSpeed.BYTES}")).build())
    override suspend fun conversion(session: String, frameRate: Double?) = ConvertingSession.conversion(session, frameRate, server.client.get<List<ConvertingSession>>("Sessions", "DeviceId" to server.deviceId))
}

class PlexTested(private val server: PlexServer, private val http: OkHttpClient) : TestedServer {
    override val name get() = server.account.serverName
    override val place get() = Place.of(PlexRoute.base(server.account.serverUrl))
    override suspend fun answer() { server.get("identity") }
    /** Plex has no speed test: the start of a recent file is read. */
    override suspend fun linkKbps(): Int? {
        val key = server.get("library/recentlyAdded", "X-Plex-Container-Start" to "0", "X-Plex-Container-Size" to "20").items.firstNotNullOfOrNull { it.media.firstOrNull()?.parts?.firstOrNull()?.key } ?: return null
        return LinkSpeed.kbps(http, Request.Builder().url(server.address(key)).build())
    }
    /** Each key ends with the session the start address carried. */
    override suspend fun conversion(session: String, frameRate: Double?) =
        server.get("transcode/sessions").conversions.firstOrNull { it.key?.endsWith(session) == true }?.let { StutterFacts.Conversion(it.speed, it.throttled, it.isHardware) }
}
