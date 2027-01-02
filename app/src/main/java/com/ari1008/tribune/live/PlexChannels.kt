// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import com.ari1008.tribune.data.PlexServer
import com.ari1008.tribune.data.ServerError
import java.util.UUID
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import okhttp3.HttpUrl.Companion.toHttpUrl

/** What a Plex server's tuners receive. Its answers change shape from one version to the next, so they are searched rather than read. */
class PlexChannels(private val server: PlexServer) : ServerChannels {
    /** A tuner, or several with one list. [guide] is where its channels and programmes are. */
    private class Dvr(val key: String, val guide: String)

    private suspend fun ask(method: String, path: String, vararg query: Pair<String, String?>): JsonObject =
        try { Json.parseToJsonElement(server.send(method, path, *query)).let { (it as? JsonObject)?.get("MediaContainer") as? JsonObject } } catch (_: SerializationException) { null } ?: throw ServerError.NotFound()

    private suspend fun dvrs(): List<Dvr> = ask("GET", "livetv/dvrs").list("Dvr").mapNotNull { dvr -> dvr.text("key")?.let { key -> guide(dvr.text("lineup") ?: return@let null, key)?.let { Dvr(key, it) } } }

    override suspend fun areThere() = dvrs().isNotEmpty()

    override suspend fun channels(): List<Channel> = coroutineScope {
        dvrs().map { dvr -> async { ask("GET", "${dvr.guide}/lineups/dvr/channels").list("Channel").mapNotNull { channel(it, dvr) } } }.awaitAll().flatten().distinctBy { it.id }
    }

    private fun channel(item: JsonObject, dvr: Dvr): Channel? {
        val id = item.text("gridKey") ?: item.text("id") ?: return null
        val number = item.text("vcn")
        // "12 France 4": the number has its own place.
        val name = (item.text("title") ?: item.text("callSign") ?: return null).let { full -> if (number != null) full.removePrefix("$number ").ifBlank { full } else full }
        return Channel(id(id), name, picture(item.text("thumb")), null, number?.substringBefore('.')?.toIntOrNull(), listOfNotNull(name, item.text("callSign")), url = "${ServerChannels.SCHEME}${dvr.key}/$id")
    }
    private fun id(channel: String) = ServerChannels.MARK + channel
    private fun picture(path: String?) = path?.let { if (it.startsWith("http")) it else server.address(it.trimStart('/')) }

    override suspend fun guide(from: Long, until: Long): Map<String, List<Programme>> = coroutineScope {
        val answers = dvrs().map { dvr -> async { runCatching { ask("GET", "${dvr.guide}/grid", "type" to "1,4", "sort" to "beginsAt", "beginsAt<=" to "${until / 1000}", "endsAt>=" to "${from / 1000}") } } }.awaitAll()
        // One tuner that does not answer leaves the others their guide.
        if (answers.isNotEmpty() && answers.all { it.isFailure }) answers.first().getOrThrow()
        airings(answers.mapNotNull { it.getOrNull() }, ::picture).mapKeys { id(it.key) }
    }

    override suspend fun open(address: String): OpenedChannel {
        val (dvr, channel) = address.removePrefix(ServerChannels.SCHEME).split('/', limit = 2).takeIf { it.size == 2 } ?: throw ServerError.NotPlayable()
        // The same name on every request, or the server takes them for several viewers.
        val viewer = UUID.randomUUID().toString()
        val tuned = ask("POST", "livetv/dvrs/$dvr/channels/${channel.substringAfterLast('/')}/tune", "X-Plex-Session-Identifier" to viewer)
        // Refused with a polite "200": every tuner is busy, or the aerial receives nothing.
        val path = sessionPath(tuned) ?: throw ServerError.NotPlayable()
        val entry = tuned.find { it.text("ratingKey")?.takeIf { key -> key.all(Char::isDigit) } }
        val session = UUID.randomUUID().toString()
        fun opened(address: String, isConverted: Boolean) = OpenedChannel(address, path, entry, viewer, session, isConverted)
        val asIs = try { direct(ask("GET", TRANSCODER + "decision", *query(path, viewer, session, isDirect = true))) } catch (_: ServerError) { null }
        fun url(path: String) = server.address(path.trimStart('/')).toHttpUrl().newBuilder()
        if (asIs != null) return opened(url(asIs).addQueryParameter("X-Plex-Session-Identifier", viewer).build().toString(), false)
        return opened(url(TRANSCODER + "start.m3u8").apply { query(path, viewer, session, isDirect = false).forEach { (n, v) -> addQueryParameter(n, v) } }.build().toString(), true)
    }

    private fun query(path: String, viewer: String, session: String, isDirect: Boolean): Array<Pair<String, String>> = (server.names + listOfNotNull(
        "hasMDE" to "1", "path" to path, "mediaIndex" to "0", "partIndex" to "0", "protocol" to "hls", "fastSeek" to "1", "directPlay" to if (isDirect) "1" else "0", "directStream" to "1", "directStreamAudio" to "1",
        "subtitleSize" to "100", "audioBoost" to "100", "location" to "lan", "autoAdjustQuality" to "0", "mediaBufferSize" to "157286", "session" to session, "subtitles" to if (isDirect) "none" else "auto", "copyts" to "0",
        "X-Plex-Session-Identifier" to viewer, "X-Plex-Client-Profile-Name" to "Generic", "X-Plex-Client-Profile-Extra" to PROFILE, if (isDirect) "X-Plex-Incomplete-Segments" to "1" else null,
    )).toTypedArray()

    /** Without news for five minutes, the server takes its tuner back. */
    override suspend fun beat(channel: OpenedChannel, elapsedMs: Long) = tell(channel, "playing", elapsedMs)
    private suspend fun tell(channel: OpenedChannel, state: String, elapsedMs: Long) {
        server.send("GET", ":/timeline", "ratingKey" to channel.stream, "key" to channel.channel, "state" to state, "hasMDE" to "1", "time" to "0", "duration" to "0", "playbackTime" to "$elapsedMs", "X-Plex-Session-Identifier" to channel.source)
    }
    override suspend fun close(channel: OpenedChannel) {
        try { tell(channel, "stopped", 0) } catch (_: ServerError) {}
        if (channel.isConverted) channel.session?.let { server.stopConversion(it) }
    }

    internal companion object {
        private const val TRANSCODER = "video/:/transcode/universal/"
        private const val READS = "videoCodec=h264,hevc,mpeg2video&audioCodec=aac,ac3,eac3,mp2,mp3,dts&subtitleCodec=dvb_teletext,dvb_subtitle,eia_608"
        private const val PROFILE = "add-direct-play-profile(type=videoProfile&protocol=hls&container=mpegts&$READS)+add-direct-play-profile(type=videoProfile&protocol=http&container=mpegts&$READS)" +
            "+add-transcode-target(type=videoProfile&context=streaming&protocol=hls&container=mpegts&videoCodec=h264,hevc&audioCodec=aac,ac3,eac3,mp3&replace=true)"

        /** "lineup://tv.plex.providers.epg.xmltv/…" of the recorder 28 is asked at "tv.plex.providers.epg.xmltv:28". */
        fun guide(lineup: String, key: String): String? = lineup.removePrefix("lineup://").substringBefore('/').substringBefore('#').ifEmpty { null }?.let { "$it:$key" }

        /** A programme holds every time it is on, each with its channel. */
        fun airings(answers: List<JsonObject>, picture: (String?) -> String?): Map<String, List<Programme>> {
            val found = HashMap<String, MutableList<Programme>>()
            for (item in answers.flatMap { it.list("Metadata") }) for (airing in item.list("Media")) {
                val channel = airing.text("channelIdentifier") ?: continue
                val start = airing.text("beginsAt")?.toLongOrNull() ?: continue
                val stop = airing.text("endsAt")?.toLongOrNull()?.takeIf { it > start } ?: continue
                val series = item.text("grandparentTitle")
                val title = series ?: item.text("title") ?: continue
                val about = picture(item.text("grandparentArt") ?: item.text("art") ?: item.text("grandparentThumb") ?: item.text("thumb"))
                found.getOrPut(channel) { ArrayList() } += Programme(start * 1000, stop * 1000, title, if (series != null) item.text("title") else null, item.text("summary"), item.list("Genre").mapNotNull { it.text("tag") }.joinToString(", ").ifEmpty { null }, about)
            }
            return found.mapValues { (_, all) -> all.sortedBy { it.start }.distinctBy { it.start } }
        }

        /** The stream opened for this viewer. Its list of pieces has the same beginning and is not it. */
        fun sessionPath(tuned: JsonObject): String? =
            tuned.find { it.text("key")?.takeIf { key -> key.startsWith("/livetv/sessions/") && ".m3u8" !in key.lowercase() } } ?: tuned.find { node -> node.list("Media").firstNotNullOfOrNull { it.text("uuid") } }?.let { "/livetv/sessions/$it" }

        /** Where the broadcast is as it came, when the server lets it through. */
        fun direct(decision: JsonObject): String? =
            if (decision.text("mdeDecisionCode") != "1000") null else decision.find { if (it.text("decision") == "directplay") it.text("key")?.takeIf { key -> key.startsWith("/livetv/sessions/") } else null }

        private fun JsonObject.text(name: String) = (get(name) as? JsonPrimitive)?.contentOrNull?.ifEmpty { null }
        /** One alone is sometimes not in a list. */
        private fun JsonObject.list(name: String): List<JsonObject> = when (val found = get(name)) { is JsonArray -> found.filterIsInstance<JsonObject>(); is JsonObject -> listOf(found); else -> emptyList() }
        private fun JsonElement.find(what: (JsonObject) -> String?): String? = when (this) {
            is JsonObject -> what(this) ?: values.firstNotNullOfOrNull { it.find(what) }
            is JsonArray -> firstNotNullOfOrNull { it.find(what) }
            else -> null
        }
    }
}
