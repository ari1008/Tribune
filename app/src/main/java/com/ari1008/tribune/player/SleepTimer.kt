// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ari1008.tribune.R
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Title
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Closes playback by itself: after half an hour, or when what plays now ends. Goes on through the next episodes and channels, and is never kept for another time. */
class SleepTimer(private val scope: CoroutineScope, private val halfHourMs: Long = 30 * 60_000L, private val now: () -> Long = System::currentTimeMillis) {
    enum class Choice { OFF, HALF_HOUR, END }

    /** What plays, which names the "end" choice. */
    sealed interface Playing {
        val choices: List<Choice> get() = if (this == Channel) listOf(Choice.OFF, Choice.HALF_HOUR) else Choice.entries
        data object Episode : Playing
        data object Movie : Playing
        data object Video : Playing
        /** A channel never ends, so its programme gives the time. */
        data class Programme(val end: Long) : Playing
        /** A channel with no guide. */
        data object Channel : Playing

        companion object {
            fun of(title: Title?): Playing = when (title?.kind) { Kind.EPISODE -> Episode; Kind.MOVIE -> Movie; else -> Video }
        }
    }

    var choice by mutableStateOf(Choice.OFF); private set
    /** Null while off, and for the end of a title, which has no fixed time: it can be paused. */
    var stopsAt by mutableStateOf<Long?>(null); private set
    /** The last minute has begun. */
    var isSoon by mutableStateOf(false); private set
    /** Closes every player. */
    var onStop: () -> Unit = {}
    private var countdown: Job? = null

    /** The player closes when the title ends, in place of going on to the next. */
    val stopsAtEnd get() = choice == Choice.END && stopsAt == null

    fun choose(choice: Choice, playing: Playing) {
        cancel()
        if (choice !in playing.choices) return
        this.choice = choice
        when {
            choice == Choice.HALF_HOUR -> stop(now() + halfHourMs)
            choice == Choice.END && playing is Playing.Programme -> stop(playing.end)
        }
    }

    fun cancel() {
        countdown?.cancel(); countdown = null
        choice = Choice.OFF; stopsAt = null; isSoon = false
    }

    /** The title that was to be the last has ended. */
    fun finish() { cancel(); onStop() }

    private fun stop(at: Long) {
        stopsAt = at
        countdown = scope.launch {
            val left = (at - now()).coerceAtLeast(0)
            delay(left - WARNING_MS)
            isSoon = true
            delay(minOf(left, WARNING_MS))
            countdown = null
            finish()
        }
    }

    companion object {
        const val WARNING_MS = 60_000L
        fun name(choice: Choice, playing: Playing): Int = when (choice) {
            Choice.OFF -> R.string.sleep_off
            Choice.HALF_HOUR -> R.string.sleep_half
            Choice.END -> when (playing) { Playing.Episode -> R.string.sleep_episode; Playing.Movie -> R.string.sleep_movie; Playing.Video -> R.string.sleep_video; else -> R.string.sleep_programme }
        }
    }
}

/** Whether someone is still there. Once three episodes have played in a row without a touch, the next one waits for an answer. */
class StillWatching {
    private var startedAlone = 0
    /** Asked when an episode ends, which counts with those before it. */
    val mustAsk get() = startedAlone + 1 >= EPISODES
    fun touched() { startedAlone = 0 }
    fun episodeStartedAlone() { startedAlone++ }

    companion object { const val EPISODES = 3; const val ANSWER_MS = 120_000L }
}
