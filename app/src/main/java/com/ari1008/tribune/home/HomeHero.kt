// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.home

import com.ari1008.tribune.data.Home
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitleCopies

/** Where the titles at the top of Home may come from, in the order they take turns. */
enum class HeroSource { TRENDING, RESUME, ADDED, WATCHLIST, FAVORITES }

/** Chooses the titles at the top of Home. The same rules as on the iPhone and the iPad. */
object HomeHero {
    const val CAP = 10
    private const val FROM_ROWS = 6

    /** The lists of [sources] in turn. With nothing in them trending, and with nothing there either Home's rows. */
    fun titles(sources: Set<HeroSource>, lists: Map<HeroSource, List<Title>>, home: Home): List<Title> {
        val chosen = HeroSource.entries.filter { it in sources }.map { source ->
            // What was begun is worth showing even when it was watched once before.
            lists[source].orEmpty().filter { hasPicture(it) && (source == HeroSource.RESUME || !it.played) }
        }
        return mixed(chosen).ifEmpty { mixed(listOf(lists[HeroSource.TRENDING].orEmpty().filter { hasPicture(it) && !it.played })) }.ifEmpty { fromRows(home) }
    }

    /** The newest of each row in turn, so that no library's arrivals bury another's. */
    fun added(home: Home): List<Title> = mixed(home.rows.map { row -> row.titles.filter { hasPicture(it) && !it.played } })

    private fun fromRows(home: Home): List<Title> {
        val rows = home.rows.map { row -> row.titles.filter(::hasPicture) }
        return mixed(rows.map { row -> row.filter { !it.played }.take(2) }).ifEmpty { mixed(rows) }.ifEmpty { mixed(listOf(home.resume.filter(::hasPicture))) }.take(FROM_ROWS)
    }

    fun hasPicture(title: Title) = title.backdrop != null

    /** The first of each list, then the second of each, a title or a series a single time, ten at most. */
    fun mixed(lists: List<List<Title>>): List<Title> {
        val turns = (0 until (lists.maxOfOrNull { it.size } ?: 0)).flatMap { i -> lists.mapNotNull { it.getOrNull(i) } }
        val series = HashSet<String>()
        return TitleCopies.once(turns).filter { series.add(it.seriesId ?: it.id) }.take(CAP)
    }
}

/** What is said under the name of a title at the top of Home: "Film · Drame · 2022". */
fun heroFacts(title: Title, kind: String?): String = listOfNotNull(kind, title.genres.firstOrNull(), title.year?.toString()).joinToString(" · ")

/** Good morning from five to six in the evening. */
fun isDaytime(hour: Int): Boolean = hour in 5..17

/** Whether it is one title, and not a part of one. */
val Title.isWhole get() = kind == Kind.MOVIE || kind == Kind.SERIES
