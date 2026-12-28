// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import com.ari1008.tribune.sport.BroadcastLanguage
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneId

/** What a channel shows. [programme] is null when the guide says nothing of it. */
class OnAir(val channel: Channel, val programme: Programme?)

/** What live TV puts forward, on its own page and on Home. The same rules as on the iPhone and the iPad. */
object OnAirRules {
    private const val ROW = 30
    private val SPORT = Regex("\\b(sports?|foot(ball)?|soccer|rugby|basket(ball)?|hand(ball)?|tennis|formule 1|formula 1|f1|moto ?gp|cyclisme|cycling|golf|boxe|boxing|mma|athletisme|natation|biathlon|ski)\\b")

    /** The guide's own word first. Without one, the folder the channel is in. */
    fun isSport(channel: Channel, programme: Programme): Boolean = SPORT.containsMatchIn(plain(programme.category?.ifBlank { null } ?: channel.group.orEmpty()))

    /** The sport on now: the person's channels first, then the French ones, the English ones and the rest. A station or a programme shows once. */
    fun sport(airings: List<Pair<Channel, Programme>>, favorites: Set<String>, countries: Map<String, String?>, now: Long): List<OnAir> {
        val ranked = airings.filter { (channel, programme) -> programme.isOn(now) && isSport(channel, programme) && CountryLineup.isStation(channel) }
            .sortedBy { (channel, _) -> if (channel.id in favorites) 0 else 1 + (BroadcastLanguage.of(countries[channel.id])?.ordinal ?: 3) }
        val stations = HashSet<String>()
        val shown = HashSet<String>()
        return ranked.filter { (channel, programme) -> stations.add("${countries[channel.id]}|${ChannelName.of(channel).station}") && shown.add("${programme.start}|${programme.title}") }
            .take(ROW).map { OnAir(it.first, it.second) }
    }

    /** The longest programme of the evening on each channel, of those that start between a quarter past eight and a quarter to eleven and have yet to begin. */
    fun tonight(programmes: List<Pair<Channel, List<Programme>>>, now: Long, zone: ZoneId = ZoneId.systemDefault()): List<OnAir> {
        val day = Instant.ofEpochMilli(now).atZone(zone).toLocalDate()
        fun at(hour: Int, minute: Int) = day.atTime(LocalTime.of(hour, minute)).atZone(zone).toInstant().toEpochMilli()
        val prime = at(20, 15)..at(22, 45)
        return programmes.mapNotNull { (channel, all) ->
            all.filter { it.start > now && it.start in prime }.maxWithOrNull(compareBy<Programme> { it.stop - it.start }.thenByDescending { it.start })?.let { OnAir(channel, it) }
        }
    }

    /** What to show largest: a match the person follows, else the channel watched last, their own, then the others watched lately. One with something on goes first. */
    fun featured(match: OnAir?, lately: List<OnAir>, favorites: List<OnAir>): OnAir? {
        if (match != null) return match
        val all = lately.take(1) + favorites + lately.drop(1)
        return all.firstOrNull { it.programme != null } ?: all.firstOrNull()
    }
}
