// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.live.Channel
import com.ari1008.tribune.live.Programme
import com.ari1008.tribune.recording.ChannelRef
import com.ari1008.tribune.recording.MINUTE_MS
import com.ari1008.tribune.recording.MatchBooking
import com.ari1008.tribune.recording.MatchSchedule
import com.ari1008.tribune.recording.MatchStartWatch
import com.ari1008.tribune.recording.MatchState
import com.ari1008.tribune.recording.MatchWorld
import com.ari1008.tribune.recording.RecordingPlan
import com.ari1008.tribune.recording.RecordingRules
import com.ari1008.tribune.recording.TeamRecordingFile
import com.ari1008.tribune.recording.TeamRecordings
import com.ari1008.tribune.recording.Window
import com.ari1008.tribune.sport.Broadcast
import com.ari1008.tribune.sport.EventState
import com.ari1008.tribune.sport.SportEvent
import com.ari1008.tribune.sport.SportJson
import com.ari1008.tribune.sport.SportTeam
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

private const val HOUR = 3_600_000L

class TeamRecordingTest {
    private fun span(from: Int, to: Int) = Window(from * MINUTE_MS, to * MINUTE_MS)
    private fun entry(id: String, from: Int, to: Int, limit: Int = 1, rank: MatchSchedule.Rank = MatchSchedule.Rank.FOUND, takesStream: Boolean = true, others: List<MatchSchedule.Other> = emptyList()) =
        MatchSchedule.Entry(id, id, span(from, to), limit, takesStream, rank, others)
    private fun recorded(vararg entries: MatchSchedule.Entry) = MatchSchedule.verdicts(entries.toList()).filterValues { it == MatchSchedule.Verdict.Record }.keys

    // Which

    @Test fun `with one stream the first match stays, unless another was picked or set`() {
        assertEquals(setOf("a", "c"), recorded(entry("a", 0, 120), entry("b", 60, 180), entry("c", 120, 240)))
        assertEquals(setOf("b"), recorded(entry("a", 0, 120), entry("b", 60, 180, rank = MatchSchedule.Rank.BOOKED)))
        assertEquals(setOf("a"), recorded(entry("a", 0, 120, rank = MatchSchedule.Rank.PREFERRED), entry("b", 60, 180, rank = MatchSchedule.Rank.BOOKED)))
    }

    @Test fun `streams are counted at their peak`() {
        // The two short ones never run at once.
        assertEquals(setOf("a", "b", "c"), recorded(entry("a", 0, 50, limit = 2), entry("b", 60, 110, limit = 2), entry("c", 20, 100, limit = 2)))
        assertEquals(setOf("a", "b"), recorded(entry("a", 0, 60, limit = 2), entry("b", 10, 70, limit = 2), entry("c", 20, 100, limit = 2)))
    }

    @Test fun `an archive takes no stream, and a recording made by hand is never replaced`() {
        assertEquals(setOf("a", "b"), recorded(entry("a", 0, 120), entry("b", 60, 180, takesStream = false)))
        val hand = MatchSchedule.Other("News", span(30, 60))
        assertEquals(MatchSchedule.Verdict.Overlaps(listOf("News"), canReplace = false), MatchSchedule.verdicts(listOf(entry("a", 0, 120, others = listOf(hand))))["a"])
        assertEquals(MatchSchedule.Verdict.Overlaps(listOf("a"), canReplace = true), MatchSchedule.verdicts(listOf(entry("a", 0, 120), entry("b", 60, 180)))["b"])
    }

    @Test fun `matches run late, but not into the next one`() {
        assertEquals(15 * MINUTE_MS, MatchSchedule.margin(span(0, 100), listOf(0)))
        assertEquals(5 * MINUTE_MS, MatchSchedule.margin(span(0, 100), listOf(105 * MINUTE_MS, 200 * MINUTE_MS)))
        assertEquals(0, MatchSchedule.margin(span(0, 100), listOf(100 * MINUTE_MS)))
    }

    @Test fun `an archive is read once the match is over, and shortens nobody`() {
        val channel = ChannelRef("xc1", "Sport")
        val later = RecordingPlan("later", channel, "Match", 0, 100, late = 15, fromArchive = true)
        assertEquals(Window(120 * MINUTE_MS, 115 * MINUTE_MS + 24 * HOUR), later.window(1))
        assertEquals(Window(0, 100 * MINUTE_MS), later.core(later.window(1)!!))
        assertNull(later.window(27 * HOUR))
        val live = RecordingPlan("live", channel, "Other", -100 * MINUTE_MS, 100, late = 15)
        assertEquals(15 * MINUTE_MS, RecordingRules.windows(listOf(later, live), -HOUR, oneStream = true).getValue(live).end)
    }

    // A pass

    private val psg = team("psg"); private val om = team("om")
    private fun team(id: String) = SportTeam(id, "ligue-1", id, id)
    private fun event(id: String, start: Long, home: SportTeam = psg, state: EventState = EventState.SCHEDULED) = SportEvent(id, "ligue-1", start = start, state = state, sides = listOf(SportEvent.Side(home), SportEvent.Side(team("other"))))
    private fun channel(id: String) = Channel(id, id, null, null, null, emptyList())

    private inner class World : MatchWorld {
        var time = 0L
        val events = HashMap<String, List<SportEvent>?>()
        val shown = HashMap<String, List<Broadcast>>()
        var streams = 1
        var way = MatchBooking.Maker.DEVICE
        var known: Boolean? = true
        val set = LinkedHashMap<String, Long>()
        var others = emptyList<MatchSchedule.Other>()
        var refuses = false
        fun show(event: SportEvent, from: Long = event.start, to: Long = event.start + 2 * HOUR, origin: Broadcast.Origin = Broadcast.Origin.GUIDE) { shown[event.id] = listOf(Broadcast(channel("c"), Programme(from, to, event.id), null, origin)) }

        override suspend fun matches(team: SportTeam) = events.getOrDefault(team.id, emptyList())
        override suspend fun broadcasts(who: String?, events: List<SportEvent>) = shown.filterKeys { id -> events.any { it.id == id } }
        override suspend fun maker(who: String?, broadcast: Broadcast) = way
        override fun limit(who: String?) = streams
        override fun others(who: String?, span: Window, channel: String, bookings: List<MatchBooking>) = others.filter { MatchSchedule.overlap(it.span, span) }
        override suspend fun book(who: String?, broadcast: Broadcast, event: SportEvent, maker: MatchBooking.Maker, margin: Long): MatchBooking {
            if (refuses) throw IOException()
            set[event.id] = margin
            return MatchBooking(event.id, event.id, event.sides.map { it.team.id }, event.start, ChannelRef(broadcast.channel), broadcast.programme.start, broadcast.programme.stop, maker, event.id, who = who)
        }
        override suspend fun cancel(booking: MatchBooking, byHand: Boolean) { set.remove(booking.id) }
        override fun isStillSet(booking: MatchBooking) = if (known == null) null else booking.id in set
        override fun now() = time
    }

    private fun running(work: suspend CoroutineScope.(World, TeamRecordings) -> Unit) = runBlocking {
        val world = World()
        work(world, TeamRecordings(TeamRecordingFile(), world, this) { file ->
            // What is kept can be read again.
            assertEquals(file, SportJson.decodeFromString(TeamRecordingFile.serializer(), SportJson.encodeToString(TeamRecordingFile.serializer(), file)))
        })
    }
    private val TeamRecordings.states get() = state.value.states

    @Test fun `nothing is recorded before a team is switched on, nor what is far or without its hour`() = running { world, teams ->
        val near = event("near", 24 * HOUR)
        world.events["psg"] = listOf(near, event("far", 8 * 24 * HOUR), event("day", 24 * HOUR).copy(hasTime = false), event("unlisted", 48 * HOUR), event("announced", 72 * HOUR))
        world.show(near); world.show(event("announced", 72 * HOUR), origin = Broadcast.Origin.ANNOUNCED)
        teams.refresh()
        assertTrue(world.set.isEmpty())
        teams.set(psg, null, true)
        assertEquals(mapOf("near" to 15 * MINUTE_MS), world.set)
        assertEquals(listOf("near", "unlisted", "announced"), teams.state.value.matches.map { it.id })
        assertEquals(MatchState.Unlisted, teams.states["unlisted"])
        assertEquals(MatchState.Unlisted, teams.states["announced"])
    }

    @Test fun `one of two at once is swapped on demand, and the last pick counts`() = running { world, teams ->
        val a = event("a", 24 * HOUR); val b = event("b", 25 * HOUR, om)
        world.events["psg"] = listOf(a); world.events["om"] = listOf(b)
        world.show(a); world.show(b)
        teams.set(psg, null, true); teams.set(om, null, true)
        assertEquals(setOf("a"), world.set.keys)
        assertEquals(MatchState.Overlaps(listOf("a"), true), teams.states["b"])
        teams.prefer(b)
        assertEquals(setOf("b"), world.set.keys)
        assertEquals(MatchState.Overlaps(listOf("b"), true), teams.states["a"].let { (it as MatchState.Overlaps).copy(with = listOf("b")) })
        teams.refresh()
        teams.prefer(a)
        assertEquals(setOf("a"), world.set.keys)
    }

    @Test fun `a refusal lasts until it is taken back`() = running { world, teams ->
        val a = event("a", 24 * HOUR); world.events["psg"] = listOf(a); world.show(a)
        teams.set(psg, null, true)
        teams.decline(a.id, a.start); teams.refresh()
        assertTrue(world.set.isEmpty()); assertEquals(MatchState.Declined, teams.states["a"])
        teams.prefer(a)
        assertEquals(setOf("a"), world.set.keys)
        // Cancelled on the page of recordings.
        world.set.clear(); teams.refresh()
        assertTrue(world.set.isEmpty()); assertEquals(MatchState.Declined, teams.states["a"])
    }

    @Test fun `a silent source changes nothing`() = running { world, teams ->
        val a = event("a", 24 * HOUR); world.events["psg"] = listOf(a); world.show(a)
        teams.set(psg, null, true)
        world.events["psg"] = null; world.shown.clear(); world.known = null
        teams.refresh()
        assertEquals(setOf("a"), world.set.keys)
        assertTrue(teams.states["a"] is MatchState.Booked)
        assertEquals(listOf("a"), teams.state.value.matches.map { it.id })
    }

    @Test fun `a match that moves is set again, one put off is not`() = running { world, teams ->
        val a = event("a", 24 * HOUR); world.events["psg"] = listOf(a); world.show(a)
        teams.set(psg, null, true)
        world.show(a, to = a.start + 3 * HOUR); teams.refresh()
        assertEquals(a.start + 3 * HOUR, teams.file.bookings.single().end)
        val later = event("a", 30 * HOUR); world.events["psg"] = listOf(later); world.show(later); teams.refresh()
        assertEquals(30 * HOUR, teams.file.bookings.single().start)
        world.events["psg"] = listOf(event("a", 30 * HOUR, state = EventState.POSTPONED)); teams.refresh()
        assertTrue(world.set.isEmpty())
    }

    @Test fun `switched off, a team keeps the match under way only`() = running { world, teams ->
        val a = event("a", 24 * HOUR); val b = event("b", 48 * HOUR); world.events["psg"] = listOf(a, b); world.show(a); world.show(b)
        teams.set(psg, null, true)
        world.time = 25 * HOUR
        teams.set(psg, null, false)
        assertEquals(setOf("a"), world.set.keys)
        assertFalse(teams.file.records(psg, null))
        world.time = 30 * HOUR; teams.refresh()
        assertTrue(teams.file.bookings.isEmpty())
    }

    @Test fun `a refusal of the server is said, and asked again`() = running { world, teams ->
        val a = event("a", 24 * HOUR); world.events["psg"] = listOf(a); world.show(a); world.refuses = true
        teams.set(psg, null, true)
        assertTrue(teams.states["a"] is MatchState.Failed)
        world.refuses = false; teams.refresh()
        assertEquals(setOf("a"), world.set.keys)
    }

    // Just before

    private fun booking(maker: MatchBooking.Maker = MatchBooking.Maker.DEVICE, start: Long = 60_000) = MatchBooking("a", "a", listOf("psg"), start, ChannelRef("c", "c"), start, start + HOUR, maker)

    @Test fun `asks once when the stream is in use, and closes what plays`() = runBlocking {
        var stopped = 0; var declined = 0; var uses = 0
        val watch = MatchStartWatch({ listOf(booking()) }, { uses++; MatchStartWatch.Use.HERE }, { 0L }) { declined++ }
        val look = async { watch.look { stopped++ } }
        while (watch.question.value == null) yield()
        watch.question.value!!.answer(true); look.await()
        assertEquals(1 to 0, stopped to declined)
        watch.look { stopped++ }
        assertEquals(1 to 1, stopped to uses)
    }

    @Test fun `no answer records, and a refusal cancels`() = runBlocking {
        var stopped = 0; var declined = 0
        MatchStartWatch({ listOf(booking(start = 5_050)) }, { MatchStartWatch.Use.HERE }, { 0L }) { declined++ }.look { stopped++ }
        assertEquals(1 to 0, stopped to declined)
        val watch = MatchStartWatch({ listOf(booking()) }, { MatchStartWatch.Use.ELSEWHERE }, { 0L }) { declined++ }
        val look = async { watch.look { stopped++ } }
        while (watch.question.value == null) yield()
        watch.question.value!!.answer(false); look.await()
        assertEquals(1 to 1, stopped to declined)
    }

    @Test fun `asks nothing for an archive, too early, or when the stream is free`() = runBlocking {
        for (one in listOf(booking(MatchBooking.Maker.ARCHIVE), booking(start = 200_000), booking(start = -1))) MatchStartWatch({ listOf(one) }, { error("asked") }, { 0L }) { }.look { }
        MatchStartWatch({ listOf(booking()) }, { null }, { 0L }) { }.look { error("stopped") }
    }
}
