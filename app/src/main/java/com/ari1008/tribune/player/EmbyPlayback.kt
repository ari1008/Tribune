// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import android.content.Context
import android.net.Uri
import androidx.annotation.OptIn
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.session.MediaSession
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.EmbyReports
import com.ari1008.tribune.data.EmbySource
import com.ari1008.tribune.data.EmbyStream
import com.ari1008.tribune.data.MAX_BITRATE
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.PlaybackInfoRequest
import com.ari1008.tribune.data.PlaybackReport
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.SkipRange
import com.ari1008.tribune.data.TICKS_PER_MS
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.films.WatchRules
import com.ari1008.tribune.stutter.StutterFacts
import com.ari1008.tribune.stutter.StutterSubject
import com.ari1008.tribune.subtitles.MovieHash
import com.ari1008.tribune.subtitles.of
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** What the server agreed to send: the file as it is, or a conversion. */
private data class Opening(val url: String, val source: EmbySource, val session: String?, val converted: Boolean)

/**
 * Plays one title after another from a server. Reads the file as it is whenever the device can, and
 * asks the server to convert when it cannot, or when reading it turned out to fail.
 */
@OptIn(UnstableApi::class)
class EmbyPlayback(context: Context, app: TribuneApp, private val all: MediaServer, private val server: MediaServer, override val bytes: ByteCount = ByteCount()) :
    TitlePlayback(context, app, DefaultMediaSourceFactory(DefaultDataSource.Factory(context, OkHttpDataSource.Factory { app.http.newCall(it) }.setTransferListener(bytes)))) {
    private val profile = deviceProfile(context)
    private var sounds: List<EmbyStream> = emptyList()
    private var texts: List<EmbyStream> = emptyList()

    private var opening: Opening? = null
    private var sourceId: String? = null
    private var loading: Job? = null
    private val reports = EmbyReports(app.background, server)

    override fun tick() { if (player.isPlaying) opening?.let(::state)?.let(reports::tick) }

    override fun open(title: Title, versionId: String?, atMs: Long?) {
        close()
        sourceId = versionId
        begin(title)
        // Chosen by hand, it holds for the episodes that follow.
        if (!hasLimited) limitKbps = app.playTastes.state.value.let { if (app.isMetered) it.awayKbps else it.homeKbps }
        load(atMs ?: title.positionMs, convert = false, first = true)
        // Neither holds the picture back.
        scope.launch {
            skips = runCatching { server.skips(title.id) }.getOrDefault(emptyList())
            val number = title.number
            if (app.playTastes.state.value.asksOutside && title.kind == com.ari1008.tribune.data.Kind.EPISODE && number != null && skips.none { it.what == com.ari1008.tribune.data.SkipRange.What.INTRO }) {
                val imdb = runCatching { server.identity(title) }.getOrNull()?.ids?.imdb ?: return@launch
                val more = app.introDb.of(imdb, title.seasonNumber ?: 1, number, title.runtimeMs)
                if (this@EmbyPlayback.title?.id == title.id) skips = IntroDb.merged(skips, more)
            }
        }
        scope.launch { chapters = runCatching { server.chapters(title.id) }.getOrDefault(emptyList()) }
        scope.launch { next = runCatching { app.shuffle.next(title, all) }.getOrNull() }
    }
    // Asked for when somebody first looks for a moment: on a phone's own line, they would cost too much.
    private var previews: Pair<String, kotlinx.coroutines.Deferred<com.ari1008.tribune.data.Previews?>>? = null
    override suspend fun preview(ms: Long): android.graphics.Bitmap? {
        val playing = title ?: return null
        val version = versionId
        val key = "${playing.id}|$version"
        if (previews?.first != key) { forgetPreviews(); previews = key to scope.async { if (app.isMetered) null else runCatching { server.previews(playing.id, version, app.cacheDir) }.getOrNull() } }
        return previews?.second?.await()?.at(ms)
    }
    private fun forgetPreviews() { previews?.second?.let { asked -> app.background.launch { runCatching { asked.await()?.close() } } }; previews = null }
    // Another server may have what follows.
    override fun playNext() {
        val following = next ?: return
        if (all.of(following.id).owner == server.owner) super.playNext() else { close(); handOver = following }
    }

    override fun subject(): StutterSubject {
        val ready = opening
        val rate = ready?.source?.mediaStreams?.firstOrNull { it.type == "Video" }?.realFrameRate
        return subject(StutterFacts.Origin.SERVER, server.tested, limitKbps ?: ready?.source?.bitrate?.let { (it / 1000).toInt() }, ready?.takeIf { it.converted }?.session?.let { StutterSubject.Conversion(it, rate) })
    }

    override val versionId get() = opening?.source?.id ?: sourceId
    override fun owner(title: Title) = server.owner
    override suspend fun fileHash(title: Title) = MovieHash.of(app.http) { server.file(title.id, versionId) }

    override fun retry() { load(positionMs, convert = opening?.converted ?: (limitKbps != null)) }

    /** Those that make it lighter. */
    override val qualities: List<Int> get() = opening?.source?.bitrate.let { own -> QUALITIES_KBPS.filter { own == null || it * 1000L < own } }
    private var hasLimited = false
    override fun limit(kbps: Int?) {
        hasLimited = true
        if (kbps == limitKbps) return
        limitKbps = kbps
        load(player.currentPosition, convert = kbps != null || pictureFailed)
    }

    /** Asks the server how to read the title and starts at [startMs]. */
    private fun load(startMs: Long, convert: Boolean, first: Boolean = false) {
        val playing = title ?: return
        error = null; isWaiting = true; positionMs = startMs
        loading?.cancel()
        loading = scope.launch {
            try {
                var ready = ask(playing, convert)
                // Some servers send the file as it is whatever the limit.
                val limit = limitKbps
                if (!ready.converted && limit != null && (ready.source.bitrate ?: 0) > limit * 1000L) ready = try { ask(playing, convert = true) } catch (_: ServerError.NotPlayable) { ready }
                stopReporting()
                opening = ready
                if (first) {
                    audioIndex = ready.source.defaultAudioStreamIndex ?: ready.source.mediaStreams.firstOrNull { it.type == "Audio" }?.index
                }
                sounds = ready.source.mediaStreams.filter { it.type == "Audio" && !it.isExternal }
                audioTracks = sounds.map { it.track() }
                // A picture subtitle beside the file cannot be fetched on its own.
                texts = ready.source.mediaStreams.filter { it.type == "Subtitle" && (it.isTextSubtitleStream || !it.isExternal) }
                subtitles = texts.map { it.track() }
                if (first) {
                    val sound = firstSound(audioIndex)
                    val isOther = sound != audioIndex
                    audioIndex = sound
                    val usual = ready.source.defaultSubtitleStreamIndex?.takeIf { it >= 0 && beside.chosen == null }
                    subtitleIndex = firstSubtitle(usual)
                    // The server is drawing another one on the picture.
                    if (ready.converted && (isOther || subtitleIndex != usual && (drawnByServer(usual) || drawnByServer(subtitleIndex)))) {
                        player.playWhenReady = true
                        return@launch load(startMs, convert = true)
                    }
                }
                show(ready, startMs, play = first || player.playWhenReady)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                error = e; isWaiting = false
            }
        }
    }

    private suspend fun ask(title: Title, convert: Boolean): Opening {
        val info = server.playback(title.id) { user ->
            PlaybackInfoRequest(
                user, sourceId, limitKbps?.let { it * 1000L } ?: MAX_BITRATE, audioStreamIndex = audioIndex, subtitleStreamIndex = if (convert) subtitleIndex ?: -1 else null,
                enableDirectPlay = !convert, deviceProfile = profile,
                // Copying a picture this device just failed to play would fail again.
                allowVideoStreamCopy = if (convert && pictureFailed) false else null,
            )
        }
        val source = info.mediaSources.firstOrNull { it.id == sourceId } ?: info.mediaSources.firstOrNull { it.supportsDirectPlay } ?: info.mediaSources.first()
        if (source.supportsDirectPlay && !convert) return Opening(server.fileUrl(title.id, source, info.playSessionId), source, info.playSessionId, false)
        val url = source.transcodingUrl ?: throw ServerError.NotPlayable()
        return Opening(server.resolve(url), source, info.playSessionId, true)
    }

    private fun EmbyStream.track() = Track(
        index, displayTitle ?: title ?: language, language, isForced || SubtitleChoice.saysForced(title, displayTitle),
        SubtitleChoice.saysForHardOfHearing(title, displayTitle), isText = isTextSubtitleStream,
    )
    private var pictureFailed = false

    private fun show(ready: Opening, startMs: Long, play: Boolean) {
        val playing = title ?: return
        val chosen = texts.firstOrNull { it.index == subtitleIndex }
        // One text file at a time: each one listed would be fetched before the picture starts.
        val beside = chosen?.takeIf { it.isTextSubtitleStream && (it.isExternal || ready.converted) }?.let {
            MediaItem.SubtitleConfiguration.Builder(Uri.parse(server.subtitleUrl(playing.id, ready.source, it.index)))
                .setMimeType(server.subtitleType(it)).setLanguage(it.language).setId(SIDE_FILE).setSelectionFlags(C.SELECTION_FLAG_DEFAULT).build()
        }
        val item = MediaItem.Builder().setUri(ready.url)
            .setMimeType(if (ready.converted) MimeTypes.APPLICATION_M3U8 else null)
            .setSubtitleConfigurations(listOfNotNull(beside))
            .setMediaMetadata(MediaMetadata.Builder().setTitle(playing.name).setArtist(playing.seriesName)
                .setArtworkUri((playing.backdrop ?: playing.poster)?.sized(640)?.let(Uri::parse)).build())
            .build()
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().clearOverrides()
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, subtitleIndex == null).build()
        stalls.expect()
        player.setMediaItem(item, startMs)
        player.playWhenReady = play
        player.prepare()
    }

    // Tracks

    override fun chooseAudio(index: Int) {
        if (index == audioIndex) return
        audioIndex = index
        // A conversion holds one sound track: the server has to make another.
        if (opening?.converted == true) load(player.currentPosition, convert = true) else applyTracks(player.currentTracks)
    }

    private fun drawnByServer(i: Int?) = texts.firstOrNull { it.index == i }?.isTextSubtitleStream == false

    override fun chooseSubtitle(index: Int?) {
        if (index == subtitleIndex) return
        val before = subtitleIndex
        subtitleIndex = index
        val ready = opening ?: return
        when {
            ready.converted && (drawnByServer(index) || drawnByServer(before)) -> load(player.currentPosition, convert = true)
            index != null && (ready.converted || texts.any { it.index == index && it.isExternal }) -> show(ready, player.currentPosition, player.playWhenReady)
            else -> applyTracks(player.currentTracks)
        }
    }

    /** Matches the server's list with what the player found in the file: same order, else same language. */
    private fun applyTracks(tracks: Tracks) {
        val ready = opening ?: return
        val choice = player.trackSelectionParameters.buildUpon().clearOverrides().setTrackTypeDisabled(C.TRACK_TYPE_TEXT, subtitleIndex == null)
        fun pick(type: Int, inFile: List<EmbyStream>, index: Int?) {
            val groups = tracks.groups.filter { it.type == type && it.getTrackFormat(0).id?.contains(SIDE_FILE) != true }
            val place = inFile.indexOfFirst { it.index == index }
            if (place < 0) return
            val group = if (groups.size == inFile.size) groups[place] else groups.firstOrNull { sameLanguage(it.getTrackFormat(0).language, inFile[place].language) }
            group?.let { choice.addOverride(TrackSelectionOverride(it.mediaTrackGroup, 0)) }
        }
        if (!ready.converted) {
            pick(C.TRACK_TYPE_AUDIO, sounds, audioIndex)
            if (texts.none { it.index == subtitleIndex && it.isExternal }) pick(C.TRACK_TYPE_TEXT, texts.filter { !it.isExternal }, subtitleIndex)
        }
        // Left to itself the player may keep a subtitle of the film's own file.
        if (subtitleIndex != null) tracks.groups.firstOrNull { it.type == C.TRACK_TYPE_TEXT && it.getTrackFormat(0).id?.contains(SIDE_FILE) == true }
            ?.let { choice.addOverride(TrackSelectionOverride(it.mediaTrackGroup, 0)) }
        val made = choice.build()
        if (made != player.trackSelectionParameters) player.trackSelectionParameters = made
    }

    // Player.Listener

    override fun onTracksChanged(tracks: Tracks) {
        if (tracks.isEmpty) return
        applyTracks(tracks)
        // The player goes on without a sound or a picture it cannot read, so silence has to be noticed here.
        val picture = tracks.containsType(C.TRACK_TYPE_VIDEO) && !tracks.isTypeSupported(C.TRACK_TYPE_VIDEO, true)
        val sound = tracks.containsType(C.TRACK_TYPE_AUDIO) && !tracks.isTypeSupported(C.TRACK_TYPE_AUDIO, true)
        if ((picture || sound) && opening?.converted == false) {
            pictureFailed = picture
            load(positionMs, convert = true)
        }
    }

    override fun onPlayerError(error: PlaybackException) {
        val decoding = error.errorCode in 3000..4999
        if (opening?.converted == false && decoding) {
            pictureFailed = true
            load(positionMs, convert = true)
        } else {
            this.error = error
            isWaiting = false
        }
    }

    override fun ready() { opening?.let(::state)?.let(reports::start) }
    override fun moved() { opening?.let(::state)?.let(reports::now) }

    // What the server is told. It writes the resume point and the watched mark from this alone.

    private fun state(ready: Opening): PlaybackReport? {
        return PlaybackReport(
            title?.id ?: return null, ready.source.id, ready.session ?: return null, positionMs * TICKS_PER_MS,
            isPaused = !player.playWhenReady, playMethod = if (ready.converted) "Transcode" else "DirectPlay",
        )
    }

    /** In the app's own scope: the screen is already leaving when this is sent. */
    private fun stopReporting() {
        val ready = opening ?: return
        opening = null
        title?.let { if (WatchRules.isFinished(positionMs, durationMs)) app.downloads.streamed(owner(it), it) }
        reports.stop(state(ready), ready.session.takeIf { ready.converted })
    }

    override fun close() {
        forgetPreviews()
        loading?.cancel()
        stopReporting()
        pictureFailed = false
        player.stop()
        player.clearMediaItems()
    }

    private companion object {
        const val SIDE_FILE = "tribune-side-file"
        val QUALITIES_KBPS = listOf(20_000, 10_000, 4_000, 2_000, 720)
    }
}

/** "fre", "fra" and "fr" are one language. */
internal fun sameLanguage(a: String?, b: String?): Boolean {
    fun short(code: String?): String? {
        val lower = code?.lowercase()?.takeIf { it.isNotEmpty() && it != "und" } ?: return null
        return BIBLIOGRAPHIC[lower] ?: java.util.Locale.getISOLanguages().firstOrNull { it == lower || java.util.Locale(it).isO3Language == lower } ?: lower
    }
    return short(a) != null && short(a) == short(b)
}

private val BIBLIOGRAPHIC = mapOf(
    "fre" to "fr", "ger" to "de", "dut" to "nl", "gre" to "el", "chi" to "zh", "cze" to "cs", "rum" to "ro", "slo" to "sk", "per" to "fa", "ice" to "is",
)
