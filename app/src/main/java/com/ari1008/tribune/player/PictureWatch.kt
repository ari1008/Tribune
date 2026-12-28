// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import androidx.annotation.OptIn
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.TransferListener
import androidx.media3.exoplayer.ExoPlayer
import com.ari1008.tribune.stutter.StallLog

/** Some decoders stop for good on a picture broken by a drop in the stream, and the sound goes on alone. Nothing reports it. */
class PictureWatch(private val limitMs: Long = 6_000, private val restMs: Long = 20_000) {
    private var count = -1
    private var movedAt = 0L
    private var toldAt = Long.MIN_VALUE / 2

    /** [pictures] is how many were shown so far, or null when none is expected. True once for each freeze. */
    fun isFrozen(pictures: Int?, now: Long): Boolean {
        if (pictures == null || pictures == 0 || pictures != count) { count = pictures ?: -1; movedAt = now; return false }
        if (now - movedAt < limitMs || now - toldAt < restMs) return false
        toldAt = now; movedAt = now
        return true
    }
}

/** Skipped ones count too: with nowhere to show them, the decoder still works. */
@OptIn(UnstableApi::class)
fun ExoPlayer.picturesSoFar(): Int? = if (!isPlaying || videoFormat == null) null else videoDecoderCounters?.let { it.renderedOutputBufferCount + it.skippedOutputBufferCount + it.droppedBufferCount }

/** How much came from the network since the player exists. */
@OptIn(UnstableApi::class)
class ByteCount : TransferListener {
    @Volatile var total = 0L; private set
    override fun onTransferInitializing(source: DataSource, spec: DataSpec, isNetwork: Boolean) = Unit
    override fun onTransferStart(source: DataSource, spec: DataSpec, isNetwork: Boolean) = Unit
    @Synchronized override fun onBytesTransferred(source: DataSource, spec: DataSpec, isNetwork: Boolean, bytes: Int) { if (isNetwork) total += bytes }
    override fun onTransferEnd(source: DataSource, spec: DataSpec, isNetwork: Boolean) = Unit
}

/** Tells [stalls] when the picture stops for lack of data. */
class StallListener(private val player: ExoPlayer, private val stalls: StallLog) : Player.Listener {
    override fun onPlaybackStateChanged(playbackState: Int) {
        if (playbackState == Player.STATE_READY) stalls.note(false) else if (playbackState == Player.STATE_BUFFERING && player.playWhenReady) stalls.note(true)
    }
    override fun onPositionDiscontinuity(oldPosition: Player.PositionInfo, newPosition: Player.PositionInfo, reason: Int) { if (reason == Player.DISCONTINUITY_REASON_SEEK) stalls.expect() }
}

@OptIn(UnstableApi::class)
fun ExoPlayer.droppedSoFar(): Int? = videoDecoderCounters?.droppedBufferCount
