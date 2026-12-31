// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitleCopies
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable

/** The steps of a title or a request, as the app shows them. */
enum class Availability { NOT_REQUESTED, WAITING, APPROVED, DOWNLOADING, PARTIAL, AVAILABLE, DECLINED, FAILED, BLOCKED }

/** Where a title or a request stands. [percent] is how much of it has come, while it downloads. */
data class Standing(val state: Availability, val percent: Int? = null) {
    /** Nothing to watch yet, and something to wait for: a page that shows it reads it again. */
    val isExpected get() = state == Availability.WAITING || state == Availability.APPROVED || state == Availability.DOWNLOADING

    companion object {
        /** Accepted, and coming in when the server says how far that is. */
        fun onItsWay(downloads: List<Download>?, seasons: Set<Int> = emptySet()): Standing =
            Download.percent(downloads.orEmpty(), seasons)?.let { Standing(Availability.DOWNLOADING, it) } ?: Standing(Availability.APPROVED)
    }
}

/** One download under way, a film's or an episode's. Seerr lists them only when its Radarr or Sonarr has scanning turned on. */
@Serializable
class Download(val size: Double? = null, val sizeLeft: Double? = null, /** A season that comes as one file is listed once for each episode, under one id. */ val downloadId: String? = null, private val episode: Episode? = null) {
    @Serializable class Episode(val seasonNumber: Int? = null)

    companion object {
        /** How much has come of what is under way for [seasons], or for the whole title when empty. Null when nothing is. */
        fun percent(all: List<Download>, seasons: Set<Int> = emptySet()): Int? {
            val seen = HashSet<String>()
            val wanted = all.filter { one -> (one.episode?.seasonNumber?.let { seasons.isEmpty() || it in seasons } ?: true) && (one.downloadId?.let(seen::add) ?: true) }
            if (wanted.isEmpty()) return null
            val size = wanted.sumOf { it.size ?: 0.0 }
            return if (size <= 0) 0 else ((size - wanted.sumOf { it.sizeLeft ?: 0.0 }) / size * 100).toInt().coerceIn(0, 100)
        }
    }
}

/** What the person's own servers have of a title. They know of a new file at once; the server for requests hears of it at its next scan. */
class ServerCopies(
    /** Every copy there is to watch, wherever it is. */
    val titles: List<Title> = emptyList(),
    /** How many episodes of each season the fullest server has. */
    val episodes: Map<Int, Int> = emptyMap(),
    /** A server was off or took too long: what it has is not known. */
    val isUnsure: Boolean = false,
    /** The server requests are made for ([RequestTarget]): [here], [episodes] and [isUnsure] then speak of it alone. Null for all of them together. */
    val target: String? = null,
    /** The copies where requests are made for. */
    val here: List<Title> = titles,
) {
    /** The server asked for may have it already: nothing is offered until it answers. */
    val holdsBack get() = target != null && isUnsure

    /** Where [title] stands, or one [request] for it. */
    fun standing(title: SeerrTitle, request: SeerrRequest? = null): Standing {
        val said = request?.standing ?: title.standing
        // The copy here says nothing of the 4K one that was asked for.
        if (here.isEmpty() || said.state == Availability.AVAILABLE || request?.is4k == true) return said
        if (title.key.isFilm) return Standing(Availability.AVAILABLE)
        val asked = request?.seasonNumbers.orEmpty()
        val wanted = title.seasons.filter { it.seasonNumber > 0 && it.episodeCount != 0 && (asked.isEmpty() || it.seasonNumber in asked) }
        if (wanted.none { it.seasonNumber in episodes }) return said
        return Standing(if (wanted.all(::isWhole)) Availability.AVAILABLE else Availability.PARTIAL)
    }

    private fun isWhole(season: SeerrSeason) = episodes[season.seasonNumber]?.let { it >= (season.episodeCount ?: 1) } == true

    /** The seasons left to ask for. */
    fun missing(title: SeerrTitle): List<SeerrSeason> = title.requestable.filterNot(::isWhole)
    fun canRequest(title: SeerrTitle) = title.canRequest && !holdsBack && if (title.key.isFilm) here.isEmpty() else missing(title).isNotEmpty()

    companion object {
        /** Asks every server at once, and waits [patience] for each. [known] are the copies the device already heard of. */
        suspend fun find(title: SeerrTitle, server: MediaServer, known: List<Title>, target: String? = null, patience: Long = 5_000): ServerCopies = coroutineScope {
            val wanted = Title("", if (title.key.isFilm) Kind.MOVIE else Kind.SERIES, title.name, ids = Ids(tmdb = title.key.tmdb))
            val concerned = server.parts.map { target == null || it.account.serverId == target }
            val answers = server.parts.mapIndexed { i, part -> async {
                try {
                    withTimeoutOrNull(patience) {
                        val copies = copies(wanted, part, known.firstOrNull { server.of(it.id) === part })
                        copies to if (title.key.isFilm || !concerned[i]) emptyList() else copies.flatMap { part.episodes(it.id) }
                    }
                } catch (e: CancellationException) { throw e } catch (_: ServerError) { null }
            } }.awaitAll()
            val counts = HashMap<Int, Int>()
            for ((_, episodes) in answers.filterNotNull())
                for ((season, all) in episodes.groupBy { it.seasonNumber }) if (season != null) counts.merge(season, all.distinctBy { it.number ?: it.id }.size, ::maxOf)
            val there = answers.filterIndexed { i, _ -> concerned[i] }
            ServerCopies(answers.flatMap { it?.first.orEmpty() }, counts, isUnsure = there.any { it == null }, target, here = there.flatMap { it?.first.orEmpty() })
        }

        /** One [known] is found whatever language that server names it in, unless it has left. */
        private suspend fun copies(wanted: Title, part: MediaServer, known: Title?): List<Title> {
            if (known != null) try { return listOf(part.detail(known.id).title) } catch (_: ServerError.NotFound) {}
            return part.matching(wanted).filter { TitleCopies.isSame(it, wanted) }
        }
    }
}
