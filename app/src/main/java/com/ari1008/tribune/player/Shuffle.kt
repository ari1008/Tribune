// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitleSource

/** The episodes of a series in an order of chance, one after the other until something else is played. */
class Shuffle {
    private var order: List<String> = emptyList()

    /** The first to play, or null without any. Special episodes stay out, unless there is nothing else. */
    fun start(episodes: List<Title>, mix: (List<Title>) -> List<Title> = { it.shuffled() }): Title? {
        val all = mix(episodes.filter { it.seasonNumber != 0 }.ifEmpty { episodes })
        order = all.map { it.id }
        return all.firstOrNull()
    }
    fun stop() { order = emptyList() }
    fun isMixed(id: String) = id in order
    fun after(id: String): String? = order.indexOf(id).takeIf { it >= 0 }?.let { order.getOrNull(it + 1) }

    /** What follows [title]: the usual one when nothing is mixed. */
    suspend fun next(title: Title, source: TitleSource): Title? = if (isMixed(title.id)) after(title.id)?.let { source.detail(it).title } else source.after(title)
}
