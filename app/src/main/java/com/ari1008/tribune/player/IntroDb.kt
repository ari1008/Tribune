// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import com.ari1008.tribune.data.SkipRange
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.services.ServiceHttp
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import okhttp3.Request

/**
 * Where the intros are, when the server does not say: two sites that viewers fill. They are told the episode's number
 * and nothing of who asks, and only for who turned this on.
 */
class IntroDb(private val http: ServiceHttp, private val first: String = "https://api.introdb.app/segments", private val second: String = "https://api.theintrodb.org/v2/media") {
    suspend fun of(imdb: String, season: Int, episode: Int, durationMs: Long): List<SkipRange> = coroutineScope {
        val one = async { ask<Agreed>(first, imdb, season, episode)?.let(::read).orEmpty() }
        val two = async { ask<Told>(second, imdb, season, episode)?.let { read(it, durationMs) }.orEmpty() }
        merged(one.await(), two.await())
    }
    private suspend inline fun <reified T> ask(address: String, imdb: String, season: Int, episode: Int): T? = withTimeoutOrNull(8_000) {
        try { http.ask(Request.Builder().url(ServiceHttp.url(address, "imdb_id" to imdb, "season" to "$season", "episode" to "$episode")).build()).checked().read<T>() } catch (_: ServiceError) { null }
    }

    @Serializable class Agreed(val intro: Part? = null, val recap: Part? = null, val outro: Part? = null)
    @Serializable class Part(@SerialName("start_sec") val start: Double? = null, @SerialName("end_sec") val end: Double? = null, /** From 0 to 1: how far those who told it agree. */ val confidence: Double? = null)
    @Serializable class Told(val intro: List<Piece> = emptyList(), val recap: List<Piece> = emptyList(), val credits: List<Piece> = emptyList())
    @Serializable class Piece(@SerialName("start_ms") val start: Long? = null, @SerialName("end_ms") val end: Long? = null)

    companion object {
        private fun range(start: Long, end: Long, what: SkipRange.What) = if (start < 0 || end <= start) null else SkipRange(start, end, what == SkipRange.What.CREDITS, what)
        /** One lone wrong answer would jump over the story. */
        fun read(said: Agreed): List<SkipRange> = listOfNotNull(said.intro to SkipRange.What.INTRO, said.recap to SkipRange.What.RECAP, said.outro to SkipRange.What.CREDITS).mapNotNull { (part, what) ->
            if (part?.start == null || part.end == null || (part.confidence ?: 1.0) < 0.5) null else range((part.start * 1000).toLong(), (part.end * 1000).toLong(), what)
        }
        /** No start is the episode's, and no end is its end. */
        fun read(said: Told, durationMs: Long): List<SkipRange> = listOf(said.intro to SkipRange.What.INTRO, said.recap to SkipRange.What.RECAP, said.credits to SkipRange.What.CREDITS).mapNotNull { (pieces, what) ->
            pieces.firstOrNull()?.let { range(it.start ?: 0, it.end ?: durationMs, what) }
        }
        /** [more] only for the kinds that [known] lacks. */
        fun merged(known: List<SkipRange>, more: List<SkipRange>) = known + more.filter { one -> known.none { it.what == one.what } }
    }
}
