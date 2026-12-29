// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.subtitles

import android.content.SharedPreferences
import androidx.core.content.edit
import com.ari1008.tribune.people.Viewer
import com.ari1008.tribune.services.ServiceJson
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString

/** How someone likes their subtitles. */
@Serializable
data class SubtitleTaste(
    val mode: Mode = Mode.SERVER,
    /** Two letters; null for the device's own language. */
    val language: String? = null,
    val size: Size = Size.NORMAL,
    /** Written on black rather than outlined. */
    val isBoxed: Boolean = true,
    /** Looks online when the title has none in the language. */
    val looksOnline: Boolean = true,
) {
    enum class Mode { SERVER, FOREIGN, ALWAYS }
    enum class Size(val scale: Float) { SMALL(0.8f), NORMAL(1f), LARGE(1.35f), HUGE(1.75f) }

    val wanted: String get() = language ?: Languages.preferred().first()
}

class SubtitleTastes(private val saved: SharedPreferences, /** Whose: null for the first person. */ private val viewer: () -> String?) {
    private fun key(who: String?) = Viewer.key("taste", who)
    private fun read() = saved.getString(key(viewer()), null)?.let { runCatching { ServiceJson.decodeFromString<SubtitleTaste>(it) }.getOrNull() } ?: SubtitleTaste()
    private val _state = MutableStateFlow(read())
    val state = _state.asStateFlow()

    fun change(taste: SubtitleTaste) { saved.edit { putString(key(viewer()), ServiceJson.encodeToString(taste)) }; _state.value = taste }
    /** Someone else took the app. */
    fun reload() { _state.value = read() }
    fun forget(who: String) = saved.edit { remove(key(who)) }
}
