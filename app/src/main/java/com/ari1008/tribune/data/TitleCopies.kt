// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

/** A title that another of the servers has too. */
class TitleCopy(val server: String, val title: Title)

/**
 * The same title on several servers. Two copies are one only when they share a number of TMDB, IMDb or TVDB, and an
 * episode its place too: never by name, which two films can share.
 */
object TitleCopies {
    /** What a title shares with its copies. [show] is what its series is called, for an episode without numbers of its own. */
    fun keys(title: Title, show: Ids = Ids.NONE): List<String> = when (title.kind) {
        Kind.MOVIE, Kind.SERIES -> keys("${title.kind}", title.ids)
        Kind.EPISODE -> {
            val place = "${title.seasonNumber ?: return emptyList()}x${title.number ?: return emptyList()}"
            keys("EPISODE $place", title.ids) + keys("SERIES $place", show)
        }
        else -> emptyList()
    }
    private fun keys(what: String, ids: Ids) = listOfNotNull(ids.tmdb?.let { "$what|tmdb|$it" }, ids.imdb?.let { "$what|imdb|$it" }, ids.tvdb?.let { "$what|tvdb|$it" })

    fun isSame(a: Title, b: Title): Boolean = keys(a).let { mine -> keys(b).any { it in mine } }

    /** Watched on one is watched. The resume point is that of the server used last. */
    fun sum(shown: Title, other: Title): Title {
        val last = if (shown.stamps.seen == other.stamps.seen) maxOf(shown, other, compareBy { it.positionMs }) else if (shown.stamps.seen > other.stamps.seen) shown else other
        return shown.copy(played = shown.played || other.played, favorite = shown.favorite || other.favorite, positionMs = last.positionMs, stamps = shown.stamps.copy(seen = last.stamps.seen))
    }

    /** Which server an id is of. */
    private fun server(title: Title) = ServerTag.nameOn(title.id)

    /**
     * Each title once, where its first copy stands, as the copy of the server with the lowest [rank]. Two versions on one
     * server both stay: it is the one who keeps them apart.
     */
    fun once(titles: List<Title>, rank: (String) -> Int = { 0 }, show: (String) -> Ids = { Ids.NONE }): List<Title> {
        val kept = Gathered(rank, show)
        for (title in titles.distinctBy { it.id }) kept.add(title)
        return kept.titles
    }

    /** Titles put together one after the other. */
    class Gathered(private val rank: (String) -> Int, private val show: (String) -> Ids = { Ids.NONE }) {
        val titles = ArrayList<Title>()
        private val places = HashMap<String, Int>()
        /** Those before are on screen already: they stay the copy they are. */
        var settled = 0

        fun add(title: Title) {
            val keys = keys(title, if (title.kind == Kind.EPISODE) title.seriesId?.let(show) ?: Ids.NONE else Ids.NONE)
            val at = keys.firstNotNullOfOrNull { places[it] }?.takeIf { server(titles[it]) != server(title) }
            if (at == null) titles += title
            else if (at >= settled) titles[at] = titles[at].let { old -> if (rank(title.id) < rank(old.id)) sum(title, old) else sum(old, title) }
            for (key in keys) places.putIfAbsent(key, at ?: titles.lastIndex)
        }
    }

    /** Several lists as one, each keeping its own order: the most recent [moment] first, and in turns when some say none. */
    fun mixed(lists: List<List<Title>>, moment: (Title) -> Long): List<Title> {
        val left = lists.filter { it.isNotEmpty() }
        if (left.any { list -> list.all { moment(it) == 0L } }) return (0 until (left.maxOfOrNull { it.size } ?: 0)).flatMap { i -> left.mapNotNull { it.getOrNull(i) } }
        val at = IntArray(left.size)
        return buildList {
            while (true) {
                val next = left.indices.filter { at[it] < left[it].size }.ifEmpty { return@buildList }
                // One without a moment follows the one before it.
                val from = next.firstOrNull { moment(left[it][at[it]]) == 0L } ?: next.maxBy { moment(left[it][at[it]]) }
                add(left[from][at[from]++])
            }
        }
    }

    /** Seasons, or episodes, of one series on several servers. One that both have stays [own]'s; those without a number are [own]'s alone. */
    fun byNumber(own: List<Title>, others: List<Title>): List<Title> {
        fun place(title: Title) = title.seasonNumber?.let { season -> if (title.kind == Kind.SEASON) season to 0 else title.number?.let { season to it } }
        val all = ArrayList(own)
        val places = HashMap<Pair<Int, Int>, Int>()
        own.forEachIndexed { i, title -> place(title)?.let { places.putIfAbsent(it, i) } }
        for (title in others) {
            val place = place(title) ?: continue
            val at = places[place]
            if (at == null) { places[place] = all.size; all += title } else all[at] = if (title.kind == Kind.SEASON) all[at] else sum(all[at], title)
        }
        // Special episodes go last, as in the list of a single server.
        return if (all.size == own.size) all else all.sortedWith(compareBy({ it.seasonNumber?.takeIf { n -> n > 0 } ?: Int.MAX_VALUE }, { if (it.kind == Kind.SEASON) 0 else it.number ?: 0 }))
    }

    /** What a series goes on with: the episode under way that was watched last, or else the first one not seen after the last seen. */
    fun next(episodes: List<Title>): Title? {
        val usual = episodes.filter { (it.seasonNumber ?: 0) > 0 }
        val last = usual.indices.filter { usual[it].stamps.seen > 0 || usual[it].played || usual[it].positionMs > 0 }.maxWithOrNull(compareBy({ usual[it].stamps.seen }, { it })) ?: return usual.firstOrNull()
        return usual[last].takeIf { it.positionMs > 0 } ?: usual.drop(last).firstOrNull { !it.played }
    }
}

/** What the device knows of the titles beyond what a page just asked for. */
interface KnownTitles {
    fun find(id: String): Title?
    /** The copies of a film or a series on every server. */
    fun copies(title: Title): List<Title>
    /** One of the servers rates it above the age of the child here. */
    fun refuses(title: Title): Boolean
}

/** The titles rated above a child's age by any server: another may have them with a milder rating, or a wrong one. */
class Refusals {
    private val keys: MutableSet<String> = java.util.concurrent.ConcurrentHashMap.newKeySet()
    fun add(title: Title) { keys += TitleCopies.keys(title) }
    fun has(title: Title) = keys.isNotEmpty() && TitleCopies.keys(title).any { it in keys }
}
