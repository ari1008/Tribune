// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.catalog

import com.ari1008.tribune.R
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.TitleCopies
import kotlinx.serialization.Serializable

/** Collections only series make. */
enum class ShowGroup(val title: Int) {
    TO_START(R.string.shows_to_start), AIRING(R.string.shows_airing), ENDED(R.string.shows_ended), MINISERIES(R.string.shows_miniseries);

    companion object {
        /** Those a series is in. [told] is what TMDB says of it, more often up to date than the server. */
        fun of(entry: CatalogEntry, told: ShowFacts?): List<ShowGroup> {
            if (entry.title.kind != Kind.SERIES) return emptyList()
            val isEnded = told?.isEnded ?: entry.show?.isEnded
            return listOfNotNull(
                TO_START.takeIf { entry.show?.isStarted == false && entry.show.hasEpisodes && !entry.title.played },
                if (isEnded == null) null else if (isEnded) ENDED else AIRING,
                MINISERIES.takeIf { told?.isMiniseries == true || entry.show?.isMiniseries == true },
            )
        }
    }
}

/** What a server or TMDB says of a series as a whole. Null is not known, and puts the series in no collection. */
@Serializable
data class ShowFacts(
    /** No episode will follow; false while it goes on. */
    val isEnded: Boolean? = null,
    /** Made as one short story. A series canceled after a season is not one. */
    val isMiniseries: Boolean? = null,
    /** An episode was watched, wholly or in part. */
    val isStarted: Boolean? = null,
    val hasEpisodes: Boolean = false,
) {
    /** What two copies of the series say together: started on one is started. */
    operator fun plus(other: ShowFacts) = ShowFacts(
        isEnded ?: other.isEnded, isMiniseries ?: other.isMiniseries,
        if (isStarted == true || other.isStarted == true) true else isStarted ?: other.isStarted, hasEpisodes || other.hasEpisodes,
    )

    companion object {
        /** In the words of Emby, Jellyfin and TMDB. Those of a series not out yet say neither. */
        fun isEnded(status: String?): Boolean? = when (status) {
            "Ended", "Canceled" -> true
            "Continuing", "Returning Series", "In Production" -> false
            else -> null
        }
        /** TheTVDB lists it among the genres, which the servers copy. */
        fun isMiniseries(genres: List<String>): Boolean? = true.takeIf { genres.any { it.lowercase() in setOf("mini-series", "miniseries", "mini series") } }

        /** Every copy of a series, on any server or in any library, with what all of them say. */
        fun shared(entries: List<CatalogEntry>): List<CatalogEntry> {
            val known = HashMap<String, ShowFacts>()
            for (entry in entries) if (entry.show != null) {
                val own = if (entry.title.played) entry.show.copy(isStarted = true) else entry.show
                for (key in TitleCopies.keys(entry.title)) known[key] = known[key]?.plus(own) ?: own
            }
            if (known.isEmpty()) return entries
            return entries.map { entry ->
                val all = entry.show?.let { TitleCopies.keys(entry.title).mapNotNull(known::get).fold(it, ShowFacts::plus) }
                if (all == entry.show) entry else entry.copy(show = all)
            }
        }
    }
}

/** Which titles the Collections page is about. */
@Serializable
enum class CollectionScope(val title: Int, private val kind: Kind?) {
    ALL(R.string.search_all, null), FILMS(R.string.search_films, Kind.MOVIE), SERIES(R.string.search_series, Kind.SERIES);

    fun includes(entry: CatalogEntry) = kind == null || entry.title.kind == kind
    /** What the server is asked for its own collections. */
    val libraries: Kind? get() = kind

    companion object {
        /** What there is to choose from: nothing when the libraries hold one kind only. */
        fun choices(entries: List<CatalogEntry>): List<CollectionScope> =
            if (entries.any(FILMS::includes) && entries.any(SERIES::includes)) CollectionScope.entries else listOf(ALL)
    }
}
