// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import com.ari1008.tribune.subtitles.Languages
import com.ari1008.tribune.subtitles.SubtitleTaste

/** Which subtitle to turn on, so that nobody has to look through a list. */
object SubtitleChoice {
    /**
     * Whether subtitles are wanted under a title spoken in [spoken]; null leaves it to the server.
     * What was [asked] in the player counts first, and lasts from one episode to the next.
     */
    fun wants(mode: SubtitleTaste.Mode, asked: Boolean?, spoken: String?, language: String): Boolean? = asked ?: when (mode) {
        SubtitleTaste.Mode.SERVER -> null
        SubtitleTaste.Mode.ALWAYS -> true
        // A file that does not say its language is left as it is.
        SubtitleTaste.Mode.FOREIGN -> Languages.alpha2(spoken)?.let { it != language }
    }

    /** The whole dialogue in that language. [usual] is the server's pick, kept when it will do. */
    fun best(tracks: List<Track>, language: String, usual: Int? = null): Int? {
        val fitting = tracks.filter { !it.isForced && Languages.alpha2(it.language) == language }
        // A drawn one can be neither enlarged nor moved in time.
        return (fitting.firstOrNull { it.index == usual } ?: fitting.minByOrNull { (if (it.isText) 0 else 2) + (if (it.isForHardOfHearing) 1 else 0) })?.index
    }

    /** Only the lines in another language: they stay when the dialogue needs no subtitle. */
    fun forced(tracks: List<Track>, language: String): Int? = tracks.firstOrNull { it.isForced && Languages.alpha2(it.language) == language }?.index

    /** When nothing says its language, one of these may still be the right one. */
    fun nameless(tracks: List<Track>): Int? = tracks.firstOrNull { !it.isForced && Languages.alpha2(it.language) == null }?.index

    private val FORCED = Regex("""\b(forced|forc[ée]s?)\b""", RegexOption.IGNORE_CASE)
    private val HEARING = Regex("""\b(sdh|cc|hearing|malentendants?|sourds?)\b""", RegexOption.IGNORE_CASE)
    /** Many files only say it in a name. */
    fun saysForced(vararg names: String?) = names.any { it != null && FORCED.containsMatchIn(it) }
    fun saysForHardOfHearing(vararg names: String?) = names.any { it != null && HEARING.containsMatchIn(it) }
}
