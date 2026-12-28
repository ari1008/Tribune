// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import java.text.Collator
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * The libraries of several servers as one long list, read as it scrolls. Each server sorts its own; the next title is
 * always the first of all those that come next. [sources] give a page of a library from a place in it.
 */
internal class JoinedListing(sources: List<suspend (start: Int) -> TitlePage>, sort: Sort, rank: (String) -> Int, private val suits: (Title) -> Boolean = { true }) {
    private class Source(val ask: suspend (Int) -> TitlePage) {
        val waiting = ArrayDeque<Title>()
        var asked = 0
        var total = Int.MAX_VALUE
        var hasAnswered = false
        val isDone get() = asked >= total
    }
    private val sources = sources.map(::Source)
    private val order = order(sort)
    private val found = TitleCopies.Gathered(rank)
    private val turn = Mutex()

    suspend fun page(start: Int, limit: Int): TitlePage = turn.withLock {
        while (found.titles.size < start + limit) {
            fill()
            val next = sources.filter { it.waiting.isNotEmpty() }.minWithOrNull { a, b -> order.compare(a.waiting.first(), b.waiting.first()) } ?: break
            next.waiting.removeFirst().let { if (suits(it)) found.add(it) }
        }
        val page = found.titles.drop(start).take(limit)
        found.settled = maxOf(found.settled, start + page.size)
        // Until the end is reached the count is a guess, since what several have counts once.
        val isWhole = sources.all { it.isDone && it.waiting.isEmpty() }
        TitlePage(page, if (isWhole) found.titles.size else maxOf(found.titles.size + 1, sources.sumOf { if (it.total == Int.MAX_VALUE) 0 else it.total }))
    }

    /** Asks those that have nothing left waiting. One that fails is asked once more, then left out; an error only when none ever answered. */
    private suspend fun fill() = coroutineScope {
        val errors = sources.filter { it.waiting.isEmpty() && !it.isDone }.map { source ->
            async {
                try {
                    val page = try { source.ask(source.asked) } catch (e: CancellationException) { throw e } catch (e: ServerError) { if (source.hasAnswered) source.ask(source.asked) else throw e }
                    source.hasAnswered = true
                    source.waiting += page.titles
                    source.asked += page.titles.size
                    source.total = if (page.titles.isEmpty()) source.asked else page.total
                    null
                } catch (e: ServerError) { source.total = source.asked; e }
            }
        }.awaitAll().filterNotNull()
        if (errors.isNotEmpty() && sources.none { it.hasAnswered }) { sources.forEach { it.total = Int.MAX_VALUE }; throw errors.first() }
    }

    private companion object {
        fun order(sort: Sort): Comparator<Title> = when (sort) {
            Sort.TITLE -> { val words = Collator.getInstance().apply { strength = Collator.PRIMARY }; Comparator { a, b -> words.compare(name(a), name(b)) } }
            Sort.ADDED -> compareByDescending { it.stamps.added }
            Sort.RELEASED -> compareByDescending { it.stamps.released ?: it.year?.toString().orEmpty() }
            Sort.RATING -> compareByDescending { it.score ?: 0.0 }
        }
        fun name(title: Title) = title.stamps.sorted?.ifEmpty { null } ?: title.name
    }
}
