// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.year

import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Picture
import java.time.Instant
import java.time.LocalDate
import java.time.Month
import java.time.ZoneId

/** One thing seen or heard. [group] names its series or its artist, and [name] the title itself. */
data class Play(val at: Long, val kind: Kind, val id: String, val name: String, val group: String? = null, val season: Int? = null, val poster: Picture? = null, val art: Picture? = null)
/** How long something played from [at] on, in seconds. */
data class Spent(val at: Long, val kind: Kind, val seconds: Long)
/** What a server remembers of a year. Plex counts the plays and the hours apart. */
class YearPlays(val plays: List<Play>, val spent: List<Spent>)

/** Someone's year, told from what their server remembers. */
data class YearReview(
    val year: Int, val first: Top?, val seriesHours: Double, val filmHours: Double, val musicHours: Double,
    val show: Top?, val films: List<Top>, val longest: Day?, val moment: Moment?, val artist: Top?, val filmCount: Int, val episodeCount: Int, val songCount: Int,
) {
    data class Top(val name: String, val count: Int, val poster: Picture?, val art: Picture?, val at: Long = 0, /** Of a series. */ val seasons: Int = 0, val episode: String? = null)
    data class Day(val date: LocalDate, val hours: Double, val name: String?)
    enum class Part { MORNING, AFTERNOON, EVENING, NIGHT }
    data class Moment(val part: Part, val hour: Int)
    val hours get() = seriesHours + filmHours

    companion object {
        /** One play that soon after another was marked by hand, with a whole season perhaps. */
        private const val TOO_SOON = 120
        private const val LEAST_HOURS = 10.0
        private const val LEAST_MUSIC = 5.0

        /** In December the year so far, until mid-January the one that ended, and nothing the rest of the time. */
        fun yearOn(day: LocalDate): Int? = if (day.month == Month.DECEMBER) day.year else if (day.month == Month.JANUARY && day.dayOfMonth <= 15) day.year - 1 else null
        fun bounds(year: Int, zone: ZoneId): LongRange = LocalDate.of(year, 1, 1).atStartOfDay(zone).toEpochSecond() until LocalDate.of(year + 1, 1, 1).atStartOfDay(zone).toEpochSecond()

        /** Null when there is too little to tell. */
        fun of(all: YearPlays, year: Int, zone: ZoneId = ZoneId.systemDefault()): YearReview? {
            val inYear = bounds(year, zone)
            var last = Long.MIN_VALUE / 2
            val plays = all.plays.filter { it.at in inYear }.sortedBy { it.at }.filter { if (it.kind == Kind.MUSIC) true else (it.at - last >= TOO_SOON).also { _ -> last = it.at } }
            val spent = all.spent.filter { it.at in inYear }
            fun hours(kind: Kind) = spent.filter { it.kind == kind }.sumOf { it.seconds } / 3600.0
            val (episodes, films) = plays.filter { it.kind == Kind.EPISODE } to plays.filter { it.kind == Kind.MOVIE }
            val songs = plays.filter { it.kind == Kind.MUSIC }
            val seen = plays.filter { it.kind != Kind.MUSIC }
            fun day(at: Long) = Instant.ofEpochSecond(at).atZone(zone).toLocalDate()

            val show = ranked(episodes) { it.group }.firstOrNull()?.let { all -> Top(all.last().group.orEmpty(), all.size, all.last().poster, all.lastOrNull { it.art != null }?.art, seasons = all.mapNotNull { it.season }.distinct().size) }
            val best = ranked(films) { it.id }.take(5).map { all -> Top(all.last().name, all.size, all.lastOrNull { it.poster != null }?.poster, null) }
            val seriesHours = hours(Kind.EPISODE); val filmHours = hours(Kind.MOVIE); val musicHours = hours(Kind.MUSIC)
            if (seriesHours + filmHours < LEAST_HOURS || show == null && best.isEmpty()) return null
            val longest = spent.filter { it.kind != Kind.MUSIC }.groupBy { day(it.at) }.mapValues { (_, list) -> list.sumOf { it.seconds } }.entries.sortedWith(compareByDescending<Map.Entry<LocalDate, Long>> { it.value }.thenBy { it.key }).firstOrNull()?.let { (date, seconds) ->
                Day(date, seconds / 3600.0, ranked(seen.filter { day(it.at) == date }) { it.group ?: it.name }.firstOrNull()?.last()?.let { it.group ?: it.name })
            }
            val byHour = seen.groupingBy { Instant.ofEpochSecond(it.at).atZone(zone).hour }.eachCount()
            val moment = byHour.maxByOrNull { it.value }?.key?.let { peak ->
                fun part(hour: Int) = when (hour) { in 5..11 -> Part.MORNING; in 12..16 -> Part.AFTERNOON; in 17..21 -> Part.EVENING; else -> Part.NIGHT }
                Moment(byHour.entries.groupBy { part(it.key) }.maxBy { (_, hours) -> hours.sumOf { it.value } }.key, peak)
            }
            val artist = if (musicHours < LEAST_MUSIC) null else ranked(songs) { it.group }.firstOrNull()?.let { all -> Top(all.last().group.orEmpty(), all.size, all.lastOrNull { it.poster != null }?.poster, null) }
            val first = seen.firstOrNull()?.let { Top(it.group ?: it.name, 1, it.poster, it.art, it.at, episode = it.name.takeIf { _ -> it.group != null }) }
            return YearReview(year, first, seriesHours, filmHours, musicHours, show, best, longest, moment, artist, films.size, episodes.size, songs.size)
        }
        /** The most played first, then what was played last. */
        private fun ranked(plays: List<Play>, by: (Play) -> String?): List<List<Play>> = plays.groupBy(by).filterKeys { !it.isNullOrEmpty() }.values.sortedWith(compareByDescending<List<Play>> { it.size }.thenByDescending { it.last().at })
    }
}

/** Emby and Jellyfin remember it with the "Playback Reporting" plugin, which only answers who runs the server. */
object PlaybackReporting {
    const val OLDEST = "SELECT strftime('%s', MIN(DateCreated), 'utc') FROM PlaybackActivity"
    fun ofYear(user: String, year: Int): String? {
        val id = user.lowercase().replace("-", "")
        if (id.isEmpty() || !id.all { it in 'a'..'z' || it in '0'..'9' }) return null
        return "SELECT strftime('%s', DateCreated, 'utc'), ItemId, ItemType, ItemName, PlayDuration FROM PlaybackActivity WHERE REPLACE(LOWER(UserId), '-', '') = '$id' " +
            "AND DateCreated >= '${year - 1}-12-31' AND DateCreated < '${year + 1}-01-02' ORDER BY DateCreated"
    }
    /** It forgets after some months: half a year would pass for a whole one. */
    fun covers(year: Int, oldest: Long?, zone: ZoneId) = oldest != null && oldest <= YearReview.bounds(year, zone).first + 14 * 86_400

    class Line(val at: Long, val id: String, val type: String, val name: String, val seconds: Long)
    fun lines(rows: List<List<String?>>): List<Line> = rows.mapNotNull { row ->
        if (row.size < 5) null else Line(row[0]?.toLongOrNull() ?: return@mapNotNull null, row[1] ?: return@mapNotNull null, row[2].orEmpty(), row[3].orEmpty(), row[4]?.toLongOrNull() ?: 0)
    }
    /** One play for each title and day, whatever the number of sittings. What was only opened does not count. */
    fun plays(lines: List<Line>, zone: ZoneId): List<Line> = lines.groupBy { it.id to Instant.ofEpochSecond(it.at).atZone(zone).toLocalDate() }.values
        .map { all -> all.minBy { it.at }.let { Line(it.at, it.id, it.type, it.name, all.sumOf { one -> one.seconds }) } }.filter { it.seconds >= if (it.type == "Audio") 30 else 300 }.sortedBy { it.at }

    private val EPISODE = Regex(""" - s(\d+)e\d+ - """)
    /** "Show - s01e02 - Title", when the server no longer has it. */
    fun play(line: Line): Play? = when (line.type) {
        "Movie" -> Play(line.at, Kind.MOVIE, line.id, line.name)
        "Episode" -> EPISODE.findAll(line.name).lastOrNull().let { mark ->
            if (mark == null) Play(line.at, Kind.EPISODE, line.id, line.name) else Play(line.at, Kind.EPISODE, line.id, line.name.substring(mark.range.last + 1), line.name.substring(0, mark.range.first), mark.groupValues[1].toIntOrNull())
        }
        "Audio" -> Play(line.at, Kind.MUSIC, line.id, line.name, line.name.substringBefore(" - ").takeIf { " - " in line.name })
        else -> null
    }
}
