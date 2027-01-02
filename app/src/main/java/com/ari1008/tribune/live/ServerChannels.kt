// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import com.ari1008.tribune.data.EmbyClient
import com.ari1008.tribune.data.EmbyJson
import com.ari1008.tribune.data.EmbySource
import com.ari1008.tribune.data.PlaybackInfo
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.TranscodingProfile
import java.time.Instant
import java.time.OffsetDateTime
import java.time.temporal.ChronoUnit
import kotlinx.serialization.Serializable

/** The TV a person's own server receives, with an aerial or a subscription set up on it. */
interface ServerChannels {
    suspend fun areThere(): Boolean
    suspend fun channels(): List<Channel>
    /** What they show between two times, by the channel's id. */
    suspend fun guide(from: Long, until: Long): Map<String, List<Programme>>
    /** Takes a tuner of the server. */
    suspend fun open(address: String): OpenedChannel
    suspend fun close(channel: OpenedChannel)
    /** Says that someone still watches. */
    suspend fun beat(channel: OpenedChannel, elapsedMs: Long) = Unit

    companion object {
        /** In place of an address: the real one exists only once the server has opened the channel. */
        const val SCHEME = "tribune-server:"
        /** What keeps its ids apart from a subscription's. */
        const val MARK = "sv"
    }
}

/** An address to play, which may hold the server's token: never log it. */
class OpenedChannel(val address: String, val channel: String, val stream: String? = null, val source: String? = null, val session: String? = null, val isConverted: Boolean = false)

/** Emby and Jellyfin, which ask for it in the same words. */
class EmbyChannels(private val client: EmbyClient, private val user: String, private val deviceId: String) : ServerChannels {
    override suspend fun areThere() = client.get<LiveItems>("LiveTv/Channels", "UserId" to user, "Limit" to "1").items.isNotEmpty()

    override suspend fun channels() = client.get<LiveItems>("LiveTv/Channels", "UserId" to user, "AddCurrentProgram" to "false", "EnableImageTypes" to "Primary").items.mapNotNull(::channel)

    private fun channel(item: LiveItem): Channel? {
        val name = item.name ?: return null
        val logo = item.imageTags["Primary"]?.let { client.url("Items/${item.id}/Images/Primary", listOf("tag" to it, "maxWidth" to "300")).toString() }
        // "5.1" is how an aerial counts.
        val number = (item.channelNumber ?: item.number)?.substringBefore('.')?.toIntOrNull()
        return Channel(ServerChannels.MARK + item.id, name, logo, null, number, listOf(name), url = ServerChannels.SCHEME + item.id)
    }

    override suspend fun guide(from: Long, until: Long): Map<String, List<Programme>> {
        fun day(at: Long) = Instant.ofEpochMilli(at).truncatedTo(ChronoUnit.SECONDS).toString()
        return client.get<LiveItems>(
            "LiveTv/Programs", "UserId" to user, "Fields" to "Overview,Genres", "EnableImageTypes" to "Primary,Thumb", "EnableUserData" to "false", "SortBy" to "StartDate",
            "MinEndDate" to day(from), "MaxStartDate" to day(until),
        ).items.filter { it.channelId != null }.groupBy({ ServerChannels.MARK + it.channelId }, ::programme).mapValues { (_, all) -> all.filterNotNull().sortedBy { it.start } }.filterValues { it.isNotEmpty() }
    }

    private fun programme(item: LiveItem): Programme? {
        val start = time(item.startDate) ?: return null
        val stop = time(item.endDate)?.takeIf { it > start } ?: return null
        val picture = (item.imageTags["Thumb"]?.let { "Thumb" to it } ?: item.imageTags["Primary"]?.let { "Primary" to it })?.let { (kind, tag) -> client.url("Items/${item.id}/Images/$kind", listOf("tag" to tag, "maxWidth" to "600")).toString() }
        val category = item.genres.orEmpty().joinToString(", ").ifEmpty { if (item.isSports) "Sports" else if (item.isNews) "News" else if (item.isKids) "Kids" else if (item.isMovie) "Movie" else null }
        return Programme(start, stop, item.name ?: return null, item.episodeTitle, item.overview, category, picture)
    }

    override suspend fun open(address: String): OpenedChannel {
        val id = address.removePrefix(ServerChannels.SCHEME)
        val info = client.post<PlaybackInfo>("Items/$id/PlaybackInfo", EmbyJson.encodeToString(LiveRequest(user)))
        val source = info.mediaSources.firstOrNull() ?: throw ServerError.NotPlayable()
        val stream = source.liveStreamId ?: throw ServerError.NotPlayable()
        fun opened(address: String, isConverted: Boolean) = OpenedChannel(address, id, stream, source.id, info.playSessionId, isConverted)
        if (source.supportsDirectStream) return opened(client.streamUrl("Videos/$id/stream.ts", listOfNotNull("static" to "true", source.id?.let { "mediaSourceId" to it }, "liveStreamId" to stream, info.playSessionId?.let { "playSessionId" to it })), false)
        elsewhere(source)?.let { address ->
            // Played from where it comes from: nobody watches what the server opened.
            try { close(opened(address, false)) } catch (_: ServerError) {}
            return OpenedChannel(address, id)
        }
        return opened(converted(source.transcodingUrl ?: throw ServerError.NotPlayable(), stream), true)
    }
    private fun elsewhere(source: EmbySource) = source.path?.takeIf { source.container == "hls" && (it.startsWith("http://") || it.startsWith("https://")) }
    private fun converted(path: String, stream: String): String = client.resolve(path).let { if ("livestreamid=" in it.lowercase()) it else it + (if ('?' in it) "&" else "?") + "LiveStreamId=" + java.net.URLEncoder.encode(stream, "UTF-8") }

    /** The tuner goes back to the others. Emby frees it on the report, Jellyfin on the second question. */
    override suspend fun close(channel: OpenedChannel) {
        val stream = channel.stream ?: return
        if (!client.kind.speaksJellyfin) try { client.send("POST", "Sessions/Playing/Stopped", body = EmbyJson.encodeToString(LiveStop(channel.channel, channel.source, channel.session, stream))) } catch (_: ServerError) {}
        try { client.send("POST", "LiveStreams/Close", listOf("liveStreamId" to stream)) } catch (_: ServerError) {}
        if (channel.isConverted && channel.session != null) client.send("DELETE", "Videos/ActiveEncodings", listOf("DeviceId" to deviceId, "PlaySessionId" to channel.session))
    }

    private companion object { fun time(text: String?): Long? = text?.let { runCatching { OffsetDateTime.parse(it).toInstant().toEpochMilli() }.getOrNull() } }
}

@Serializable class LiveItems(val items: List<LiveItem> = emptyList())
@Serializable class LiveItem(
    val id: String, val name: String? = null, val number: String? = null, val channelNumber: String? = null, val imageTags: Map<String, String> = emptyMap(),
    val channelId: String? = null, val episodeTitle: String? = null, val overview: String? = null, val startDate: String? = null, val endDate: String? = null, val genres: List<String>? = null,
    val isSports: Boolean = false, val isNews: Boolean = false, val isKids: Boolean = false, val isMovie: Boolean = false,
)
@Serializable class LiveRequest(
    val userId: String, val autoOpenLiveStream: Boolean = true, val isPlayback: Boolean = true, val enableDirectPlay: Boolean = true, val enableDirectStream: Boolean = true, val enableTranscoding: Boolean = true,
    val maxStreamingBitrate: Long = 400_000_000, val deviceProfile: LiveProfile = LiveProfile(),
)
/** Any picture as it is, which spares the server; the other is for a tuner it cannot pass on. */
@Serializable class LiveProfile(
    val maxStreamingBitrate: Long = 400_000_000, val directPlayProfiles: List<Map<String, String>> = listOf(mapOf("Type" to "Video")),
    val transcodingProfiles: List<TranscodingProfile> = listOf(TranscodingProfile(videoCodec = "h264,hevc", audioCodec = "aac,ac3,eac3")), val subtitleProfiles: List<String> = emptyList(),
)
@Serializable class LiveStop(val itemId: String, val mediaSourceId: String?, val playSessionId: String?, val liveStreamId: String, val positionTicks: Long = 0)
