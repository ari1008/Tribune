// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ForwardingRenderer
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.text.TextOutput
import androidx.media3.exoplayer.video.VideoRendererEventListener

/** How late the subtitles are shown, as the person set it. Read by the player's own thread. */
class SubtitleShift { @Volatile var ms = 0L; /** The same for the picture: the sound leads the clock, so it is the picture that moves. */ @Volatile var pictureMs = 0L }

/** The usual renderers, but for the subtitles, which can be told another time than the picture's. */
@OptIn(UnstableApi::class)
class ShiftedRenderers(context: Context, private val shift: SubtitleShift) : DefaultRenderersFactory(context) {
    init { setExtensionRendererMode(EXTENSION_RENDERER_MODE_ON) }

    override fun buildVideoRenderers(
        context: Context, extensionRendererMode: Int, mediaCodecSelector: MediaCodecSelector, enableDecoderFallback: Boolean, eventHandler: Handler,
        eventListener: VideoRendererEventListener, allowedVideoJoiningTimeMs: Long, out: ArrayList<Renderer>,
    ) {
        val own = ArrayList<Renderer>()
        super.buildVideoRenderers(context, extensionRendererMode, mediaCodecSelector, enableDecoderFallback, eventHandler, eventListener, allowedVideoJoiningTimeMs, own)
        own.mapTo(out) { picture ->
            object : ForwardingRenderer(picture) {
                override fun render(positionUs: Long, elapsedRealtimeUs: Long) = super.render(positionUs - shift.pictureMs * 1000, elapsedRealtimeUs)
            }
        }
    }

    override fun buildTextRenderers(context: Context, output: TextOutput, outputLooper: Looper, extensionRendererMode: Int, out: ArrayList<Renderer>) {
        val own = ArrayList<Renderer>()
        super.buildTextRenderers(context, output, outputLooper, extensionRendererMode, own)
        own.mapTo(out) { text ->
            object : ForwardingRenderer(text) {
                override fun render(positionUs: Long, elapsedRealtimeUs: Long) = super.render(positionUs - shift.ms * 1000, elapsedRealtimeUs)
            }
        }
    }
}
