// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import android.content.SharedPreferences
import androidx.core.content.edit
import com.ari1008.tribune.data.SkipRange
import com.ari1008.tribune.people.Viewer
import com.ari1008.tribune.services.ServiceJson
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable

/** How someone likes the player to behave. */
@Serializable
data class PlayTaste(
    /** Seconds before the next episode starts by itself; 0 waits for a press. */
    val countdown: Int = 5,
    val intro: Skip = Skip.BUTTON, val recap: Skip = Skip.BUTTON, val ads: Skip = Skip.BUTTON,
    val credits: Credits = Credits.NEXT,
    val back: Int = 10, val forward: Int = 10,
    /** Two sites say where the intros are when the server does not. */
    val asksOutside: Boolean = false,
    /** Two letters; null for the track the server or the file puts first. */
    val sound: String? = null,
    /** The most to ask of a server, in kilobits a second; null for the file as it is. */
    val homeKbps: Int? = null, val awayKbps: Int? = null,
) {
    enum class Skip { BUTTON, AUTO, OFF }
    /** What the credits bring: the next episode's card, a button, or nothing. */
    enum class Credits { NEXT, BUTTON, OFF }

    fun of(range: SkipRange): Skip = when (range.what) {
        SkipRange.What.INTRO -> intro
        SkipRange.What.RECAP -> recap
        SkipRange.What.AD -> ads
        SkipRange.What.CREDITS -> if (credits == Credits.BUTTON) Skip.BUTTON else Skip.OFF
    }

    companion object {
        val COUNTDOWNS = listOf(0, 5, 10, 20)
        val JUMPS = listOf(5, 10, 15, 30, 60)
        val LIMITS = listOf(null, 20_000, 10_000, 4_000, 2_000, 720)
        /** The sound in [language], the one the source prefers first. Null when there is none, or none was asked for. */
        fun sound(tracks: List<Track>, language: String?, usual: Int?): Int? {
            if (language == null) return null
            val fitting = tracks.filter { sameLanguage(it.language, language) }
            return (fitting.firstOrNull { it.index == usual } ?: fitting.firstOrNull { !DESCRIBED.containsMatchIn(it.name.orEmpty()) } ?: fitting.firstOrNull())?.index
        }
        /** Someone telling what is on screen, or talking over the film. */
        private val DESCRIBED = Regex("""audio.?descri|\bAD\b|comment""", RegexOption.IGNORE_CASE)
    }
}

class PlayTastes(private val saved: SharedPreferences, /** Whose: null for the first person. */ private val viewer: () -> String?) {
    private fun key(who: String?) = Viewer.key("play", who)
    private fun read() = saved.getString(key(viewer()), null)?.let { runCatching { ServiceJson.decodeFromString<PlayTaste>(it) }.getOrNull() } ?: PlayTaste()
    private val _state = MutableStateFlow(read())
    val state = _state.asStateFlow()

    fun change(taste: PlayTaste) { saved.edit { putString(key(viewer()), ServiceJson.encodeToString(PlayTaste.serializer(), taste)) }; _state.value = taste }
    /** Someone else took the app. */
    fun reload() { _state.value = read() }
    fun forget(who: String) = saved.edit { remove(key(who)) }
}
