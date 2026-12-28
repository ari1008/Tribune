// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.home

import com.ari1008.tribune.catalog.CatalogEntry
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.requests.TitleKey
import kotlinx.coroutines.CancellationException

/** What many people watch these days, as [source] tells it, kept an hour. */
class Trending(private val now: () -> Long = System::currentTimeMillis, private val source: () -> (suspend () -> List<TitleKey>)?) {
    private var kept: List<TitleKey> = emptyList()
    private var at = 0L

    /** Empty without an account that tells it. The last answer stands in for one that does not come. */
    suspend fun keys(): List<TitleKey> {
        val ask = source() ?: return emptyList()
        if (kept.isNotEmpty() && now() - at < LASTS) return kept
        try { ask().takeIf { it.isNotEmpty() }?.let { kept = it; at = now() } } catch (e: CancellationException) { throw e } catch (_: Exception) {}
        return kept
    }

    companion object {
        private const val LASTS = 3_600_000L

        /** Those of [keys] the servers have, in the same order. */
        fun owned(keys: List<TitleKey>, entries: List<CatalogEntry>): List<Title> {
            if (keys.isEmpty()) return emptyList()
            val wanted = keys.toHashSet()
            val found = HashMap<TitleKey, Title>()
            for (entry in entries) {
                val key = TitleKey(entry.title.kind == Kind.MOVIE, entry.ids.tmdb ?: continue)
                if (key in wanted) found.putIfAbsent(key, entry.title)
            }
            return keys.mapNotNull(found::get).filter(HomeHero::hasPicture)
        }

        /** A film, a series, a film… */
        fun <T> interleaved(a: List<T>, b: List<T>): List<T> = (0 until maxOf(a.size, b.size)).flatMap { listOfNotNull(a.getOrNull(it), b.getOrNull(it)) }
    }
}
