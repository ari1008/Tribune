// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.recording

import com.ari1008.tribune.sport.Broadcast
import com.ari1008.tribune.sport.EventState
import com.ari1008.tribune.sport.SportEvent
import com.ari1008.tribune.sport.SportTeam
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** What a pass needs of the app. Every [who] names a subscription, as for a plan. */
interface MatchWorld {
    /** The matches of a team, in any state. Null when its source does not answer. */
    suspend fun matches(team: SportTeam): List<SportEvent>?
    /** Channels by event id. */
    suspend fun broadcasts(who: String?, events: List<SportEvent>): Map<String, List<Broadcast>>
    /** What would record it. Null when nothing can. */
    suspend fun maker(who: String?, broadcast: Broadcast): MatchBooking.Maker?
    /** The streams the subscription gives at a time. */
    fun limit(who: String?): Int
    /** What else is set to record during [span], less this programme on this channel and the [bookings]. */
    fun others(who: String?, span: Window, channel: String, bookings: List<MatchBooking>): List<MatchSchedule.Other>
    /** Sets it to record, [margin] past its end. */
    suspend fun book(who: String?, broadcast: Broadcast, event: SportEvent, maker: MatchBooking.Maker, margin: Long): MatchBooking
    /** [byHand]: this very match is not wanted, so what a person had set for it goes too. */
    suspend fun cancel(booking: MatchBooking, byHand: Boolean)
    /** Null when nobody can tell now: a server that is off. */
    fun isStillSet(booking: MatchBooking): Boolean?
    /** Reads again the guide and what the servers have. False when the subscription is gone. */
    suspend fun update(who: String?): Boolean = true
    fun now(): Long = System.currentTimeMillis()
}

data class TeamRecordingState(
    val file: TeamRecordingFile = TeamRecordingFile(),
    /** The coming matches of the recorded teams, soonest first. */
    val matches: List<SportEvent> = emptyList(),
    val states: Map<String, MatchState> = emptyMap(),
    val isLooking: Boolean = false,
)

/** Sets the coming matches of the recorded teams to record, as the guide comes to list them. Nothing is recorded until a team is switched on. */
class TeamRecordings(first: TeamRecordingFile, private val world: MatchWorld, private val scope: CoroutineScope, private val keep: (TeamRecordingFile) -> Unit) {
    private val _state = MutableStateFlow(TeamRecordingState(first))
    val state = _state.asStateFlow()
    val file get() = _state.value.file
    private var pass: Job? = null
    private var asksAgain = false

    private fun change(how: (TeamRecordingFile) -> TeamRecordingFile) {
        val changed = how(file)
        if (changed == file) return
        _state.update { it.copy(file = changed) }
        keep(changed)
    }

    // Choices

    /** Switched off, a team loses its coming matches; the one under way goes on. */
    suspend fun set(team: SportTeam, who: String?, isOn: Boolean) {
        if (file.records(team, who) == isOn) return
        change { it.copy(teams = if (isOn) it.teams + RecordedTeam(team, who) else it.teams.filterNot { one -> one.team == team && one.who == who }) }
        if (!isOn) dropOrphans()
        refresh()
    }

    private suspend fun dropOrphans() {
        for (booking in file.bookings) if (booking.start > world.now() && file.teams.none { it.who == booking.who && it.team.id in booking.teams }) cancel(booking)
    }

    /** Whoever added a subscription of their own was removed. */
    suspend fun forget(who: String) { change { it.copy(teams = it.teams.filterNot { one -> one.who == who }) }; file.bookings.filter { it.who == who }.forEach { cancel(it) } }

    suspend fun decline(event: String, kickOff: Long) {
        change { it.choosing(event, kickOff, MatchChoice.DECLINED) }
        file.bookings.firstOrNull { it.id == event }?.let { cancel(it, byHand = true) }
        _state.update { it.copy(states = it.states + (event to MatchState.Declined)) }
        refresh()
    }

    /** Records [event] whatever other match it overlaps, or takes back a refusal. */
    suspend fun prefer(event: SportEvent) {
        if (_state.value.states[event.id] is MatchState.Overlaps) {
            // Of two that were picked, the last one counts.
            for (other in _state.value.matches) if (other.id != event.id && file.choice(other.id) == MatchChoice.PREFERRED) change { it.choosing(other.id, other.start, null) }
            change { it.choosing(event.id, event.start, MatchChoice.PREFERRED) }
        } else change { it.choosing(event.id, event.start, null) }
        refresh()
    }

    // A pass

    /** Looks for new matches, and drops what has moved. Asked during a pass, another follows it. */
    suspend fun refresh() {
        pass?.takeIf { it.isActive }?.let { asksAgain = true; return it.join() }
        // Whoever asked may leave: a pass left halfway would forget what it just set.
        scope.launch {
            do {
                asksAgain = false
                try { run() } catch (e: CancellationException) { throw e } catch (_: Exception) { } finally { _state.update { it.copy(isLooking = false) } }
            } while (asksAgain)
        }.also { pass = it }.join()
    }

    private suspend fun run() {
        val now = world.now()
        change { it.pruned(now) }
        if (file.teams.isEmpty() && file.bookings.isEmpty()) return _state.update { it.copy(matches = emptyList(), states = emptyMap()) }
        _state.update { it.copy(isLooking = true) }
        val matches = HashMap<String, SportEvent>()
        val states = HashMap<String, MatchState>()
        for (who in (file.teams.map { it.who } + file.bookings.map { it.who }).distinct()) {
            if (!world.update(who)) continue
            val found = coming(who, now)
            dropStale(who, found, now)
            val events = found.values.filter { it.state == EventState.SCHEDULED }.sortedWith(compareBy({ it.start }, { it.id }))
            val broadcasts = world.broadcasts(who, events)
            for (booking in bookings(who)) if (booking.start > now) {
                val shown = broadcasts[booking.id]?.firstOrNull { it.channel.id == booking.channel.id }?.programme
                if (shown != null && booking.isMovedFrom(shown.start, shown.stop)) cancel(booking)
            }
            states += settle(who, events, broadcasts, now)
            events.associateByTo(matches) { it.id }
        }
        // A match already under way keeps what is said of it.
        for (booking in file.bookings) if (booking.start <= now || booking.id !in states) states[booking.id] = MatchState.Booked(booking)
        _state.update { it.copy(matches = matches.values.sortedWith(compareBy({ e -> e.start }, { e -> e.id })), states = states) }
    }

    private fun bookings(who: String?) = file.bookings.filter { it.who == who }

    private suspend fun coming(who: String?, now: Long): Map<String, SportEvent> {
        val found = HashMap<String, SportEvent>()
        for ((team, _) in file.teams.filter { it.who == who })
            // A source that does not answer changes nothing.
            for (event in world.matches(team) ?: _state.value.matches.filter { it.involves(team.id) }) if (event.hasTime && !event.isRace && event.start > now && event.start < now + HORIZON_MS) found[event.id] = event
        return found
    }

    /** Follows what changed outside: a recording cancelled by hand, a match put off. */
    private suspend fun dropStale(who: String?, found: Map<String, SportEvent>, now: Long) {
        for (booking in bookings(who)) {
            val event = found[booking.id]
            if (world.isStillSet(booking) == false) change { it.removing(booking).choosing(booking.id, booking.kickOff, MatchChoice.DECLINED) }
            else if (booking.start > now && event != null && (event.state != EventState.SCHEDULED || kotlin.math.abs(event.start - booking.kickOff) > 15 * MINUTE_MS)) cancel(booking)
        }
    }

    private class Candidate(val event: SportEvent, val broadcast: Broadcast, val maker: MatchBooking.Maker) { val span = Window(broadcast.programme.start, broadcast.programme.stop) }

    private suspend fun settle(who: String?, events: List<SportEvent>, broadcasts: Map<String, List<Broadcast>>, now: Long): Map<String, MatchState> {
        val states = HashMap<String, MatchState>()
        val candidates = LinkedHashMap<String, Candidate>()
        val limit = world.limit(who)
        val bookings = bookings(who)
        val entries = bookings.mapTo(ArrayList()) { b ->
            // One under way is not stopped for another.
            val isFirst = b.start <= now || file.choice(b.id) == MatchChoice.PREFERRED
            MatchSchedule.Entry(b.id, b.name, b.span, limit, b.takesStream, if (isFirst) MatchSchedule.Rank.PREFERRED else MatchSchedule.Rank.BOOKED, world.others(who, b.span, b.channel.id, bookings))
        }
        for (event in events) if (bookings.none { it.id == event.id }) {
            if (file.choice(event.id) == MatchChoice.DECLINED) { states[event.id] = MatchState.Declined; continue }
            val candidate = candidate(who, event, broadcasts[event.id].orEmpty())
            if (candidate == null) { states[event.id] = MatchState.Unlisted; continue }
            candidates[event.id] = candidate
            entries += MatchSchedule.Entry(event.id, name(event), candidate.span, limit, candidate.maker != MatchBooking.Maker.ARCHIVE,
                if (file.choice(event.id) == MatchChoice.PREFERRED) MatchSchedule.Rank.PREFERRED else MatchSchedule.Rank.FOUND, world.others(who, candidate.span, candidate.broadcast.channel.id, bookings))
        }
        val verdicts = MatchSchedule.verdicts(entries)
        // What gives way goes first: a server can refuse two at once.
        for (booking in bookings) if (booking.start > now) (verdicts[booking.id] as? MatchSchedule.Verdict.Overlaps)?.let {
            // Beside a recording made by hand it stays set: the person decides.
            if (it.canReplace) cancel(booking)
            states[booking.id] = MatchState.Overlaps(it.with, it.canReplace)
        }
        val starts = entries.filter { it.takesStream && verdicts[it.id] == MatchSchedule.Verdict.Record }.map { it.span.start } + entries.flatMap { it.others }.map { it.span.start }
        for ((id, candidate) in candidates) states[id] = when (val verdict = verdicts.getValue(id)) {
            is MatchSchedule.Verdict.Overlaps -> MatchState.Overlaps(verdict.with, verdict.canReplace)
            MatchSchedule.Verdict.Record -> try {
                val booking = world.book(who, candidate.broadcast, candidate.event, candidate.maker, MatchSchedule.margin(candidate.span, starts))
                change { it.adding(booking) }
                MatchState.Booked(booking)
            } catch (e: CancellationException) { throw e } catch (e: Exception) { MatchState.Failed(e) }
        }
        return states
    }

    private fun name(event: SportEvent) = listOfNotNull(event.home, event.away).joinToString(" – ") { it.team.shortName }

    /** The best channel that can be recorded. One only announced by its broadcaster has no hours to trust. */
    private suspend fun candidate(who: String?, event: SportEvent, broadcasts: List<Broadcast>): Candidate? {
        for (broadcast in broadcasts) if (broadcast.origin != Broadcast.Origin.ANNOUNCED) world.maker(who, broadcast)?.let { return Candidate(event, broadcast, it) }
        return null
    }

    private suspend fun cancel(booking: MatchBooking, byHand: Boolean = false) { change { it.removing(booking) }; world.cancel(booking, byHand) }

    companion object { /** Guides rarely go further. */ const val HORIZON_MS = 7 * 86_400_000L }
}
