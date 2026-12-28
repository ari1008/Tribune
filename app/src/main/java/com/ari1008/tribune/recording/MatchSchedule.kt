// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.recording

import com.ari1008.tribune.sport.SportTeam
import kotlinx.serialization.Serializable

/** A match set to record because one of its teams is recorded. */
@Serializable
data class MatchBooking(
    /** The event's id. */
    val id: String, val name: String, val teams: List<String>, val kickOff: Long,
    val channel: ChannelRef,
    /** The programme's hours, as the guide gave them. */
    val start: Long, val end: Long,
    val maker: Maker,
    /** Its plan on this device. */
    val plan: String? = null,
    /** False when a recording made by hand already covers it: that one outlives the team's switch. */
    val isOurs: Boolean = true,
    /** Whose subscription, as for a plan. */
    val who: String? = null,
) {
    enum class Maker { /** This device, live. */ DEVICE, /** This device, from the channel's archive once the match is over. */ ARCHIVE, DISPATCHARR }

    val span get() = Window(start, end)
    /** An archive is read once the match is over, when nobody waits. */
    val takesStream get() = maker != Maker.ARCHIVE
    /** Whether the guide has moved the programme since. */
    fun isMovedFrom(start: Long, end: Long) = kotlin.math.abs(this.start - start) > 2 * MINUTE_MS || kotlin.math.abs(this.end - end) > 2 * MINUTE_MS
}

/** What becomes of a recorded team's coming match. */
sealed interface MatchState {
    data class Booked(val booking: MatchBooking) : MatchState
    /** No channel of the guide shows it yet. */
    data object Unlisted : MatchState
    /** Others have the subscription's streams at that time. [canReplace]: they are matches too, so this one can take their place. */
    data class Overlaps(val with: List<String>, val canReplace: Boolean) : MatchState
    /** Not wanted by the person. */
    data object Declined : MatchState
    data class Failed(val error: Throwable) : MatchState
}

/** What the person said of one match. */
enum class MatchChoice { PREFERRED, DECLINED }

@Serializable
data class RecordedTeam(val team: SportTeam, val who: String? = null)

/** What stays on this device: two of them recording the same match would take two streams. */
@Serializable
data class TeamRecordingFile(val teams: List<RecordedTeam> = emptyList(), val bookings: List<MatchBooking> = emptyList(), val choices: Map<String, Chosen> = emptyMap()) {
    @Serializable
    data class Chosen(val choice: MatchChoice, val kickOff: Long)

    fun records(team: SportTeam, who: String?) = teams.any { it.team == team && it.who == who }
    fun choice(event: String) = choices[event]?.choice
    fun choosing(event: String, kickOff: Long, choice: MatchChoice?) = copy(choices = if (choice == null) choices - event else choices + (event to Chosen(choice, kickOff)))
    fun adding(booking: MatchBooking) = copy(bookings = bookings.filterNot { it.id == booking.id } + booking)
    fun removing(booking: MatchBooking) = copy(bookings = bookings.filterNot { it.id == booking.id })
    /** Without the matches that are over. */
    fun pruned(now: Long) = copy(bookings = bookings.filter { it.end >= now }, choices = choices.filterValues { it.kickOff >= now - 86_400_000L })
}

/** Which matches can be recorded when a subscription gives few streams at a time. */
object MatchSchedule {
    /** What was picked over the others, what was already set, and the rest. */
    enum class Rank { PREFERRED, BOOKED, FOUND }

    class Entry(
        val id: String, val name: String, val span: Window,
        /** How many streams the subscription gives at a time. */
        val limit: Int,
        val takesStream: Boolean = true, val rank: Rank = Rank.FOUND,
        /** What else is set to record around it, and is no team's match. */
        val others: List<Other> = emptyList(),
    )
    data class Other(val name: String, val span: Window)

    sealed interface Verdict {
        data object Record : Verdict
        data class Overlaps(val with: List<String>, val canReplace: Boolean) : Verdict
    }

    /** For the matches of one subscription. */
    fun verdicts(entries: List<Entry>): Map<String, Verdict> {
        val verdicts = HashMap<String, Verdict>()
        val taken = ArrayList<Other>()
        for (entry in entries.sortedWith(compareBy({ it.rank }, { it.span.start }, { it.id }))) {
            if (!entry.takesStream) { verdicts[entry.id] = Verdict.Record; continue }
            val fixed = entry.others.filter { overlap(it.span, entry.span) }
            val matches = taken.filter { overlap(it.span, entry.span) }
            if (peak(fixed + matches, entry.span) < entry.limit) {
                verdicts[entry.id] = Verdict.Record
                taken += Other(entry.name, entry.span)
            } else verdicts[entry.id] = Verdict.Overlaps((matches + fixed).map { it.name }, canReplace = peak(fixed, entry.span) < entry.limit)
        }
        return verdicts
    }

    /** One that ends as the other starts is no trouble. */
    fun overlap(first: Window, second: Window) = first.start < second.end && second.start < first.end

    /** The most that run at once. It is reached when one of them starts, or at the start of [span]. */
    private fun peak(others: List<Other>, span: Window): Int =
        (others.map { it.span.start }.filter { it > span.start && it < span.end } + span.start).maxOf { moment -> others.count { moment in it.span } }

    /** How much longer than its programme a match may record: matches run late. Less when another one [starts] next. */
    fun margin(span: Window, starts: List<Long>): Long = minOf(LONGEST_MARGIN_MS, starts.filter { it >= span.end }.minOrNull()?.minus(span.end) ?: LONGEST_MARGIN_MS)

    private const val LONGEST_MARGIN_MS = 15 * MINUTE_MS
}
