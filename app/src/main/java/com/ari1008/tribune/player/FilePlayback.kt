// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.source.MediaSource
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.ServerError
import java.util.Locale

/** A file nobody converts or describes: its tracks are the ones the player finds in it. */
@OptIn(UnstableApi::class)
abstract class FilePlayback(context: Context, app: TribuneApp, sources: MediaSource.Factory) : TitlePlayback(context, app, sources) {
    /** The first subtitle was chosen: the player tells of its tracks again each time one changes. */
    private var isSettled = false

    protected fun play(item: MediaItem, startMs: Long) {
        isSettled = false
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().clearOverrides().setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).build()
        player.setMediaItem(item, startMs)
        player.playWhenReady = true
        player.prepare()
    }
    protected fun play(source: MediaSource, startMs: Long) {
        isSettled = false
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().clearOverrides().setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).build()
        player.setMediaSource(source, startMs)
        player.playWhenReady = true
        player.prepare()
    }

    override fun onTracksChanged(tracks: Tracks) {
        if (tracks.isEmpty) return
        val sounds = tracks.groups.filter { it.type == C.TRACK_TYPE_AUDIO }
        val texts = tracks.groups.filter { it.type == C.TRACK_TYPE_TEXT }
        audioTracks = sounds.mapIndexed { i, group -> track(i, group.getTrackFormat(0)) }
        subtitles = texts.mapIndexedNotNull { i, group -> if (group.isSupported) track(i, group.getTrackFormat(0)) else null }
        audioIndex = sounds.indexOfFirst { it.isSelected }.takeIf { it >= 0 }
        subtitleIndex = texts.indexOfFirst { it.isSelected }.takeIf { it >= 0 }
        isSilent = sounds.isNotEmpty() && sounds.none { it.isSupported }
        if (tracks.containsType(C.TRACK_TYPE_VIDEO) && !tracks.isTypeSupported(C.TRACK_TYPE_VIDEO, true)) {
            player.stop()
            error = ServerError.NotPlayable(); isWaiting = false
            return
        }
        if (!isSettled) {
            isSettled = true
            firstSound(audioIndex)?.takeIf { it != audioIndex && sounds[it].isSupported }?.let { audioIndex = it; chooseAudio(it) }
            firstSubtitle(null)?.let(::chooseSubtitle)
        }
    }

    private fun track(index: Int, format: Format) = Track(
        index, name(format), format.language,
        isForced = format.selectionFlags and C.SELECTION_FLAG_FORCED != 0 || SubtitleChoice.saysForced(format.label),
        isForHardOfHearing = format.roleFlags and (C.ROLE_FLAG_CAPTION or C.ROLE_FLAG_DESCRIBES_MUSIC_AND_SOUND) != 0 || SubtitleChoice.saysForHardOfHearing(format.label),
        isText = (format.codecs ?: format.sampleMimeType) !in PICTURES,
    )

    private fun name(format: Format): String? {
        val language = format.language?.takeIf { it != C.LANGUAGE_UNDETERMINED }?.let { Locale.forLanguageTag(it).displayLanguage.replaceFirstChar(Char::uppercase) }
        val channels = when (format.channelCount) { 6 -> "5.1"; 8 -> "7.1"; else -> null }
        return listOfNotNull(language, format.label?.takeIf { !it.equals(language, ignoreCase = true) }, channels).joinToString(" · ").ifEmpty { null }
    }

    override fun chooseAudio(index: Int) = choose(C.TRACK_TYPE_AUDIO, index)
    override fun chooseSubtitle(index: Int?) = choose(C.TRACK_TYPE_TEXT, index)

    private fun choose(type: Int, index: Int?) {
        val group = index?.let { i -> player.currentTracks.groups.filter { it.type == type }.getOrNull(i) }
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().clearOverridesOfType(type).setTrackTypeDisabled(type, group == null)
            .apply { if (group != null) addOverride(TrackSelectionOverride(group.mediaTrackGroup, 0)) }.build()
    }

    private companion object { val PICTURES = setOf(MimeTypes.APPLICATION_PGS, MimeTypes.APPLICATION_VOBSUB, MimeTypes.APPLICATION_DVBSUBS) }
}
