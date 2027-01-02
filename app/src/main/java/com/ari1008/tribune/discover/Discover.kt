// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.discover

import com.ari1008.tribune.catalog.CatalogEntry
import com.ari1008.tribune.home.Trending
import com.ari1008.tribune.requests.RequestServer
import com.ari1008.tribune.requests.SeerrTitle
import com.ari1008.tribune.requests.TitleKey
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.services.TmdbClient
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope

/**
 * What there is to see beyond the servers: TMDB's lists with the person's key, or those of their Seerr without one.
 * Kept for some hours, as these lists move once a day.
 */
class Discover(private val tmdb: () -> TmdbClient?, private val requests: () -> RequestServer?, private val entries: () -> List<CatalogEntry>, private val now: () -> Long = System::currentTimeMillis) {
    /** [title] is a string's number. */
    data class Row(val id: String, val title: Int, val titles: List<SeerrTitle>)
    class Found(val rows: List<Row>, val heroes: List<SeerrTitle>, /** In the genres the person watches most, without what they have. */ val forYou: List<SeerrTitle>)

    /** Nobody to ask: neither a TMDB key nor a Seerr. */
    val isOffered get() = tmdb() != null || requests() != null
    val knowsTitles get() = tmdb() != null

    private var kept: Triple<String, Long, Found>? = null
    private val pages = HashMap<TitleKey, TmdbClient.Whole>()

    /** Throws only when no list came at all. */
    suspend fun load(fresh: Boolean = false): Found {
        val tmdb = tmdb()
        val source = if (tmdb != null) "tmdb" else "seerr"
        kept?.let { (from, at, found) -> if (!fresh && from == source && now() - at < LASTS) return found }
        val rows = if (tmdb != null) all(TmdbClient.Shelf.entries) { Row(it.name, it.title, tmdb.shelf(it)) }
        else requests()?.let { server -> all(server.shelves) { Row(it.name, it.title, server.shelf(it)) } }.orEmpty()
        val shown = rows.map { it.copy(titles = it.titles.filter { one -> one.poster != null }) }.filter { it.titles.isNotEmpty() }
        val found = Found(shown, heroes(shown), if (tmdb == null) emptyList() else try { forYou(tmdb) } catch (_: ServiceError) { emptyList() })
        if (shown.isNotEmpty()) kept = Triple(source, now(), found)
        return found
    }
    private suspend fun <T> all(of: List<T>, ask: suspend (T) -> Row): List<Row> = coroutineScope {
        val answers = of.map { one -> async { try { Result.success(ask(one)) } catch (e: ServiceError) { Result.failure(e) } } }.awaitAll()
        if (answers.isNotEmpty() && answers.all { it.isFailure }) throw answers[0].exceptionOrNull()!!
        answers.mapNotNull { it.getOrNull() }
    }

    private suspend fun forYou(tmdb: TmdbClient): List<SeerrTitle> = coroutineScope {
        val entries = entries()
        val liked = favouriteGenres(entries)
        if (liked.isEmpty()) return@coroutineScope emptyList()
        val (films, series) = listOf(true, false).map { isFilm ->
            async {
                val numbers = tmdb.genres(isFilm)
                liked.mapNotNull { numbers[it] }.distinct().let { if (it.isEmpty()) emptyList() else tmdb.inGenres(isFilm, it) }
            }
        }.awaitAll()
        val owned = entries.mapNotNullTo(HashSet()) { entry -> entry.ids.tmdb?.let { TitleKey(entry.show == null, it) } }
        Trending.interleaved(films, series).filter { it.key !in owned && it.poster != null }.take(MOST)
    }

    suspend fun whole(key: TitleKey): TmdbClient.Whole? = pages[key] ?: tmdb()?.whole(key)?.also { pages[key] = it }
    suspend fun trailer(key: TitleKey): String? = try { whole(key)?.trailer } catch (_: ServiceError) { null }
    suspend fun filmography(person: Int): List<SeerrTitle> = tmdb()?.filmography(person).orEmpty()
    /** Of someone a server names. */
    suspend fun filmography(name: String): List<SeerrTitle> = try { tmdb()?.let { it.person(name)?.let { number -> it.filmography(number) } }.orEmpty() } catch (_: ServiceError) { emptyList() }

    companion object {
        private const val LASTS = 6 * 3_600_000L
        private const val MOST = 20
        /** Fewer would only tell of chance. */
        const val ENOUGH = 5

        /** The three genres most watched, in small letters; none for who watched too little. */
        fun favouriteGenres(entries: List<CatalogEntry>): List<String> {
            val seen = entries.filter { it.title.played }.distinctBy { it.key }
            if (seen.size < ENOUGH) return emptyList()
            return seen.flatMap { it.title.genres }.groupingBy { it.lowercase() }.eachCount().entries.sortedWith(compareByDescending<Map.Entry<String, Int>> { it.value }.thenBy { it.key }).take(3).map { it.key }
        }

        /** A popular film, a popular series… those with a wide picture. */
        fun heroes(rows: List<Row>, most: Int = 9): List<SeerrTitle> {
            fun first(isFilm: Boolean) = rows.firstOrNull { row -> row.titles.all { it.key.isFilm == isFilm } }?.titles.orEmpty().filter { it.backdrop != null }
            return Trending.interleaved(first(true), first(false)).distinctBy { it.key }.take(most)
        }
    }
}
