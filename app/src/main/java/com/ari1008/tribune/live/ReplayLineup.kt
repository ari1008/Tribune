// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** A day of what a channel kept, the latest programme first: it is what most people come back for. */
data class ReplayDay(val date: LocalDate, val programmes: List<Programme>) {
    companion object {
        /** The days [channel] still holds, today first. A programme belongs to the day it starts on. */
        fun of(programmes: List<Programme>, channel: Channel, now: Long, zone: ZoneId = ZoneId.systemDefault()): List<ReplayDay> =
            programmes.filter { channel.keeps(it, now) && !GuideBlend.isStandIn(it, channel) }.distinctBy { it.start }
                .groupBy { Instant.ofEpochMilli(it.start).atZone(zone).toLocalDate() }
                .map { (date, all) -> ReplayDay(date, all.sortedByDescending { it.start }) }.sortedByDescending { it.date }
    }
}

/** What a station kept. Its copies may differ: [channel] is the one that was read, and that plays. */
class ReplayListing(val channel: Channel, val days: List<ReplayDay>)

/** A station that can be seen again, with only the copies that keep their past. */
class ReplayStation(val id: String, val name: String, val logo: String?, val copies: List<Channel>) {
    /** The longest any copy goes back. */
    val days: Int = copies.maxOf { it.archive?.days ?: 0 }
    val channel: Channel = copies[0].shownAs(name, logo, copies[0])

    companion object {
        /** A channel by itself, when it is in no country's list. */
        fun of(channel: Channel) = ReplayStation(channel.id, channel.title, channel.logo, listOf(channel))
    }
}

/** [country] is null for the person's own channels. */
class ReplaySection(val country: Country?, val stations: List<ReplayStation>)

/** The channels that keep their programmes: the person's own first, then by country, each station once. */
object ReplayLineup {
    fun sections(channels: List<Channel>, favorites: Set<String>, home: List<String> = CountryLineup.homeCountries()): List<ReplaySection> {
        val stations = HashMap<String, ReplayStation>()
        // A favorite that keeps nothing may have a copy that does.
        val countries = CountryLineup(channels.filter { it.archive != null || it.id in favorites }, home).countries.mapNotNull { country ->
            country.stations.mapNotNull { station ->
                // The one that goes back furthest is asked first, then the best picture.
                val copies = station.copies.filter { it.archive != null }.sortedByDescending { it.archive!!.days }
                if (copies.isEmpty()) null
                else ReplayStation("${country.key}|${station.name}", station.name, station.logo, copies).also { kept -> station.copies.forEach { stations[it.id] = kept } }
            }.takeIf { it.isNotEmpty() }?.let { ReplaySection(country, it) }
        }
        val own = channels.filter { it.id in favorites }.mapNotNull { stations[it.id] }.distinctBy { it.id }
        return (if (own.isEmpty()) emptyList() else listOf(ReplaySection(null, own))) + countries
    }
}

/** Who tells what a channel showed. */
object ReplaySource {
    /** Guides hold their days on the device. */
    private const val LONGEST_MS = 14 * 86_400_000L

    /** The panel to ask, and the channel's number there; null when only the guide knows. */
    fun panel(source: LiveSource, channel: Channel): Pair<LiveSource, String>? {
        val archive = channel.archive ?: return null
        if (source.isXtream) return source to channel.id.removePrefix("xc")
        // A list taken from a panel carries its login in every address.
        val isPanels = archive.pattern == null || source.address.toHttpUrlOrNull()?.queryParameter("username") != null
        return if (isPanels) channel.url?.let(LiveSource::ofStream) else null
    }

    /** How far back a channel's guide is kept: longer where it is all there is to know the past by. */
    fun keptFor(source: LiveSource, channel: Channel): Long {
        val days = channel.archive?.days ?: return LiveTv.KEPT_BEFORE_MS
        return minOf(days * 86_400_000L, if (panel(source, channel) != null) LiveTv.ARCHIVE_MS else LONGEST_MS)
    }
}
