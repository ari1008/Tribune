// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.recording

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Speaks up just before a match records over a stream that is in use, while the app is on the screen. With no answer
 * the match is recorded: that is what was asked for.
 */
class MatchStartWatch(private val bookings: () -> List<MatchBooking>, private val use: suspend (MatchBooking) -> Use?, private val now: () -> Long = System::currentTimeMillis, private val decline: suspend (MatchBooking) -> Unit) {
    enum class Use { HERE, ELSEWHERE }
    class Question(val booking: MatchBooking, val use: Use) {
        internal val answer = CompletableDeferred<Boolean>()
        fun answer(records: Boolean) { answer.complete(records) }
    }

    private val _question = MutableStateFlow<Question?>(null)
    val question = _question.asStateFlow()
    private val asked = HashSet<String>()

    /** Runs for as long as the app is on the screen. [stopPlaying] closes what plays here. */
    suspend fun follow(stopPlaying: () -> Unit) { while (true) { look(stopPlaying); delay(STEP_MS) } }

    /** Asks once about the match that starts within [LEAD_MS]. */
    suspend fun look(stopPlaying: () -> Unit) {
        val time = now()
        val booking = bookings().firstOrNull { it.takesStream && it.start > time && it.start - time <= LEAD_MS && it.id !in asked } ?: return
        val question = Question(booking, use(booking) ?: return)
        asked += booking.id
        _question.value = question
        val records = try { withTimeoutOrNull((booking.start - now() - EARLY_MS).coerceAtLeast(0)) { question.answer.await() } ?: true } finally { _question.value = null }
        if (!records) decline(booking) else if (question.use == Use.HERE) stopPlaying()
    }

    companion object {
        const val LEAD_MS = 120_000L
        private const val STEP_MS = 20_000L
        private const val EARLY_MS = 5_000L
    }
}
