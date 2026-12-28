// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.downloads

import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.films.PanelId
import com.ari1008.tribune.locks.AdultShield
import kotlinx.serialization.Serializable

/** A series on one server, named as its downloads are. */
@Serializable data class ShowCopy(val owner: String, val id: String)

/** An episode's place in the order. */
@Serializable data class EpisodePlace(val season: Int, val number: Int) : Comparable<EpisodePlace> {
    override fun compareTo(other: EpisodePlace) = compareValuesBy(this, other, EpisodePlace::season, EpisodePlace::number)
}

/**
 * A series whose downloads follow what is watched: a watched episode leaves the device, and the next takes its place.
 * About the copies on this device alone: it is never sent to another.
 */
@Serializable data class SmartShow(
    val name: String,
    /** The series on each server that has it. The first is asked for what follows. */
    val copies: List<ShowCopy>,
    /** The episodes whose replacement is still to come, in the order they were watched. */
    val watched: List<EpisodePlace> = emptyList(),
    /** Where a subscription's series is, for the lock. */
    val folders: List<String> = emptyList(),
    val isAdult: Boolean = false,
) {
    fun holds(copy: ShowCopy) = copy in copies
    fun isHidden(shield: AdultShield) = copies.any { it.id.startsWith(PanelId.SOURCE) } && shield.hides(folders, isAdult)
    fun learned(others: Collection<ShowCopy>) = copy(copies = (copies + others).distinct())

    /** Its server is asked first for what follows. Nothing follows a special. */
    fun watched(place: EpisodePlace?, on: ShowCopy): SmartShow {
        val first = copy(copies = listOf(on) + (copies - on))
        return if (place == null || place.season <= 0) first else first.copy(watched = watched - place + place)
    }

    /** What replaces the watched ones: after the last, neither seen nor on the device yet. */
    fun next(episodes: List<Title>, onDevice: Set<EpisodePlace>): List<Title> {
        val last = watched.lastOrNull() ?: return emptyList()
        return episodes.mapNotNull { one -> one.place?.let { it to one } }
            .filter { (place, one) -> place > last && !one.played && place !in onDevice && place !in watched }
            .distinctBy { it.first }.sortedBy { it.first }.take(watched.size).map { it.second }
    }

    /** That many have begun. The rest waits for episodes that are not out yet. */
    fun replaced(count: Int) = copy(watched = watched.drop(count))
}

/** Null for an episode with no number: it has no place in the order. */
val Title.place: EpisodePlace? get() = if (kind != Kind.EPISODE) null else EpisodePlace(seasonNumber ?: return null, number ?: return null)
/** The series a downloaded episode is of. */
val Download.show: ShowCopy? get() = title.seriesId?.takeIf { title.kind == Kind.EPISODE }?.let { ShowCopy(owner, it) }
