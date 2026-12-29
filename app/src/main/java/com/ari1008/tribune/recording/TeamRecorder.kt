// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.recording

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import androidx.core.content.edit
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.live.Channel
import com.ari1008.tribune.live.Reading
import com.ari1008.tribune.live.ReplayId
import com.ari1008.tribune.sport.Broadcast
import com.ari1008.tribune.sport.SportEvent
import com.ari1008.tribune.sport.SportJson
import com.ari1008.tribune.sport.SportTeam
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.util.UUID
import kotlin.math.abs

private const val HOUR_MS = 3_600_000L

/** The app itself: the guide's channels, a Dispatcharr when there is one, and else this device. */
class AppMatchWorld(private val app: TribuneApp) : MatchWorld {
    private fun live(who: String?) = app.subscription(who).live

    override suspend fun update(who: String?): Boolean {
        val live = live(who)
        live.open()
        // Without its guide read, a subscription seems to show nothing.
        withTimeoutOrNull(120_000) { live.state.first { it.opened && it.reading == Reading.NOTHING } }
        if (live.state.value.source == null) return false
        if (who == null && app.dispatcharr.state.value.link != null) app.dispatcharr.reread()
        return true
    }

    override suspend fun matches(team: SportTeam): List<SportEvent>? = try { team.competition?.let { app.sports.schedule(team, it) } } catch (e: CancellationException) { throw e } catch (_: Exception) { null }
    override suspend fun broadcasts(who: String?, events: List<SportEvent>) = app.subscription(who).broadcasts.broadcasts(events)
    override fun limit(who: String?) = live(who).streamLimit

    // How

    override suspend fun maker(who: String?, broadcast: Broadcast): MatchBooking.Maker = when {
        who == null && app.dispatcharr.canRecord(broadcast.channel) -> MatchBooking.Maker.DISPATCHARR
        archive(who, broadcast.channel) != null -> MatchBooking.Maker.ARCHIVE
        else -> MatchBooking.Maker.DEVICE
    }

    /** What each channel's archive answered, by channel: asking takes a stream for a moment. */
    private val archives = HashMap<String, Pair<Channel?, Long>>()

    /** The copy of the station whose past was seen to play. Many panels promise one they do not have. */
    private suspend fun archive(who: String?, channel: Channel): Channel? {
        val now = System.currentTimeMillis()
        archives[channel.id]?.takeIf { now - it.second < 24 * HOUR_MS }?.let { return it.first }
        val live = live(who)
        val keepers = live.copies(channel).filter { it.archive?.covers(now - 24 * HOUR_MS, now) == true }.take(2).ifEmpty { return null }
        // Asking would cut what plays. A later match can ask; this one is set to record live.
        if (isUsed(who) || app.line.lingers()) return null
        val found = keepers.firstOrNull { keeper ->
            val address = live.replay(ReplayId(keeper.id, now - 3 * HOUR_MS, now - 2 * HOUR_MS, ""), evenHidden = true)?.opened(0, now)?.first ?: return@firstOrNull false
            app.line.take(this)
            try { withTimeoutOrNull(10_000) { LiveCapture(app.direct, keeper.headers).answers(address) } == true } finally { app.line.release(this) }
        }
        archives[channel.id] = found to now
        return found
    }

    private suspend fun isUsed(who: String?) = app.line.isTaken.value || app.downloads.takesLine || live(who).linesInUse()?.isFull == true

    // What else records

    /** [window] holds the whole of [span], on the same channel: it is the same recording. */
    private fun covers(window: Window, span: Window) = window.start <= span.start + 2 * MINUTE_MS && window.end >= span.end - 2 * MINUTE_MS
    private fun byHand(who: String?, channel: String, span: Window) = app.recordings.plans.value.firstOrNull { p -> p.who == who && p.channel.id == channel && p.window(span.start)?.let { covers(it, span) } == true }
    private fun ServerRecording.records(channel: String, start: Long) = channelId == channel && abs(this.start - start) < 2 * MINUTE_MS

    override fun others(who: String?, span: Window, channel: String, bookings: List<MatchBooking>): List<MatchSchedule.Other> {
        val ours = bookings.mapNotNullTo(HashSet()) { it.plan }
        val here = app.recordings.plans.value.filter { it.who == who && it.id !in ours && !it.fromArchive }.mapNotNull { plan ->
            val window = plan.window(span.start) ?: return@mapNotNull null
            if (!MatchSchedule.overlap(window, span) || plan.channel.id == channel && covers(window, span)) null else MatchSchedule.Other(plan.title, window)
        }
        if (who != null) return here
        return here + app.dispatcharr.state.value.recordings.filter { r -> !r.isOver && MatchSchedule.overlap(Window(r.start, r.end), span) && !r.records(channel, span.start) && bookings.none { r.records(it.channel.id, it.start) } }
            .map { MatchSchedule.Other(it.title.ifEmpty { it.channelName.orEmpty() }, Window(it.start, it.end)) }
    }

    // Setting

    override suspend fun book(who: String?, broadcast: Broadcast, event: SportEvent, maker: MatchBooking.Maker, margin: Long): MatchBooking {
        val programme = broadcast.programme
        val span = Window(programme.start, programme.stop)
        fun booking(maker: MatchBooking.Maker, plan: String?, isOurs: Boolean) =
            MatchBooking(event.id, event.name(app.resources), event.sides.map { it.team.id }, event.start, ChannelRef(broadcast.channel), span.start, span.end, maker, plan, isOurs, who)
        if (maker == MatchBooking.Maker.DISPATCHARR) {
            if (app.dispatcharr.state.value.recordings.any { !it.isOver && it.records(broadcast.channel.id, span.start) }) return booking(maker, null, isOurs = false)
            try {
                app.dispatcharr.record(broadcast.channel, programme, maxOf(span.start, System.currentTimeMillis()), span.end + margin)
                return booking(maker, null, isOurs = true)
            } catch (_: DispatcharrError.NoStream) { /* It reads other subscriptions than this one. */ }
        }
        byHand(who, broadcast.channel.id, span)?.let { return booking(if (it.fromArchive) MatchBooking.Maker.ARCHIVE else MatchBooking.Maker.DEVICE, it.id, isOurs = false) }
        val keeper = archive(who, broadcast.channel).takeIf { maker != MatchBooking.Maker.DEVICE }
        val plan = RecordingPlan(
            UUID.randomUUID().toString(), ChannelRef(keeper ?: broadcast.channel), event.name(app.resources), span.start,
            ((span.end - span.start + MINUTE_MS - 1) / MINUTE_MS).toInt().coerceAtLeast(1), late = (margin / MINUTE_MS).toInt(), who = who, fromArchive = keeper != null,
        )
        app.recordings.schedule(plan)
        return booking(if (keeper != null) MatchBooking.Maker.ARCHIVE else MatchBooking.Maker.DEVICE, plan.id, isOurs = true)
    }

    override suspend fun cancel(booking: MatchBooking, byHand: Boolean) {
        if (!booking.isOurs && !byHand) return
        if (booking.maker == MatchBooking.Maker.DISPATCHARR) {
            app.dispatcharr.state.value.recordings.firstOrNull { !it.isOver && it.records(booking.channel.id, booking.start) }?.let { try { app.dispatcharr.remove(it) } catch (e: CancellationException) { throw e } catch (_: DispatcharrError) { } }
        // One that comes back every week is more than this match.
        } else app.recordings.plans.value.firstOrNull { it.id == booking.plan && it.weekdays.isEmpty() }?.let(app.recordings::cancel)
    }

    override fun isStillSet(booking: MatchBooking): Boolean? {
        if (booking.maker != MatchBooking.Maker.DISPATCHARR) return app.recordings.plans.value.any { it.id == booking.plan }
        val state = app.dispatcharr.state.value
        if (state.link == null) return false
        if (state.error != null || !state.wasRead) return null
        return state.recordings.any { it.records(booking.channel.id, booking.start) }
    }
}

/** The recorded teams of this device, and what makes the app look for their matches again. */
class TeamRecorder(private val app: TribuneApp) {
    private val saved = app.getSharedPreferences("teamRecordings", Context.MODE_PRIVATE)
    val teams = TeamRecordings(
        saved.getString("file", null)?.let { runCatching { SportJson.decodeFromString(TeamRecordingFile.serializer(), it) }.getOrNull() } ?: TeamRecordingFile(),
        AppMatchWorld(app), app.background,
    ) { file -> saved.edit { putString("file", SportJson.encodeToString(TeamRecordingFile.serializer(), file)) }; TeamJob.follow(app, file) }
    val watch = MatchStartWatch({ teams.file.bookings }, ::use) { teams.decline(it.id, it.kickOff) }
    private var askedAt = 0L

    private val isIdle get() = teams.file.teams.isEmpty() && teams.file.bookings.isEmpty()

    fun start() {
        TeamJob.follow(app, teams.file)
        // A new guide lists more of them.
        app.background.launch {
            app.subscription.flatMapLatest { it.live.state }.filter { it.opened && it.reading == Reading.NOTHING }.map { it.guide }.distinctUntilChanged().collectLatest { delay(3_000); if (!isIdle) teams.refresh() }
        }
    }

    /** The app is on the screen again. */
    fun cameForward() {
        val now = System.currentTimeMillis()
        if (isIdle || now - askedAt < 10 * MINUTE_MS) return
        askedAt = now
        app.background.launch { teams.refresh() }
    }

    /** Who has the stream the match needs. Null when one is free, or when the match takes none. */
    private suspend fun use(booking: MatchBooking): MatchStartWatch.Use? {
        val live = app.subscription(booking.who).live
        if (live.streamLimit != 1) return null
        val watches = app.subscription.value.who == booking.who && app.line.isTaken.value && app.recordings.all.value.none { it.takesLine }
        // The channel that records here can be watched from its file.
        if (watches) return if (booking.maker == MatchBooking.Maker.DEVICE && live.watching == booking.channel.id) null else MatchStartWatch.Use.HERE
        return if (!app.line.isOurs() && live.linesInUse()?.isFull == true) MatchStartWatch.Use.ELSEWHERE else null
    }
}

/** Looks for matches a few times a day with the app closed, for as long as a team is recorded. */
class TeamJob : JobService() {
    private var work: Job? = null
    override fun onStartJob(params: JobParameters): Boolean {
        val app = application as TribuneApp
        work = app.background.launch { app.teamRecorder.teams.refresh(); jobFinished(params, false) }
        return true
    }
    override fun onStopJob(params: JobParameters): Boolean { work?.cancel(); return true }

    companion object {
        private const val ID = 6
        fun follow(context: Context, file: TeamRecordingFile) {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            if (file.teams.isEmpty()) return scheduler.cancel(ID)
            if (scheduler.allPendingJobs.any { it.id == ID }) return
            scheduler.schedule(JobInfo.Builder(ID, ComponentName(context, TeamJob::class.java)).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setPeriodic(4 * HOUR_MS).setPersisted(true).build())
        }
    }
}
