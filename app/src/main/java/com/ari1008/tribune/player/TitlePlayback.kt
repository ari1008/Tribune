// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import androidx.compose.runtime.mutableFloatStateOf
import android.content.Context
import androidx.annotation.OptIn
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.session.MediaSession
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Chapter
import com.ari1008.tribune.data.Identity
import com.ari1008.tribune.data.SkipRange
import com.ari1008.tribune.data.TestedServer
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.stutter.StallLog
import com.ari1008.tribune.stutter.StutterFacts
import com.ari1008.tribune.stutter.StutterSubject
import com.ari1008.tribune.subtitles.Languages
import com.ari1008.tribune.subtitles.RankedSubtitle
import com.ari1008.tribune.subtitles.SubtitleFile
import com.ari1008.tribune.subtitles.SubtitleQuery
import com.ari1008.tribune.subtitles.SubtitleSearch
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** A sound track or a subtitle, as the player's list shows it. */
data class Track(
    val index: Int, val name: String?, val language: String? = null,
    /** Only the lines in a foreign language. */ val isForced: Boolean = false, val isForHardOfHearing: Boolean = false,
    /** Words, and not pictures of them. */ val isText: Boolean = true,
)

/** Plays one title after another. What the player's page shows and presses is here; each source says how a title is opened and what it is told. */
@OptIn(UnstableApi::class)
abstract class TitlePlayback(context: Context, protected val app: TribuneApp, sources: MediaSource.Factory) : Player.Listener {
    protected val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val shift = SubtitleShift()
    val player: ExoPlayer = ExoPlayer.Builder(context, ShiftedRenderers(context, shift))
        .setMediaSourceFactory(sources)
        .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), true)
        .setHandleAudioBecomingNoisy(true)
        .setSeekBackIncrementMs(SEEK_MS).setSeekForwardIncrementMs(SEEK_MS)
        .build()
    // The remote's and the headset's play and pause keys come through the session.
    private val session = MediaSession.Builder(context, player).setId("tribune-${System.nanoTime()}").build()

    var title by mutableStateOf<Title?>(null); protected set
    var next by mutableStateOf<Title?>(null); protected set
    var error by mutableStateOf<Throwable?>(null); protected set
    var isPlaying by mutableStateOf(false); protected set
    var isWaiting by mutableStateOf(true); protected set
    var positionMs by mutableLongStateOf(0L); protected set
    var durationMs by mutableLongStateOf(0L); protected set
    var bufferedMs by mutableLongStateOf(0L); protected set
    var audioTracks by mutableStateOf<List<Track>>(emptyList()); protected set
    var subtitles by mutableStateOf<List<Track>>(emptyList()); protected set
    var audioIndex by mutableStateOf<Int?>(null); protected set
    /** Null is no subtitles. */
    var subtitleIndex by mutableStateOf<Int?>(null); protected set
    /** The device has no decoder for the title's sound, and nobody can convert it. */
    var isSilent by mutableStateOf(false); protected set
    /** The next title is played from elsewhere than this one: the page opens it anew. */
    var handOver by mutableStateOf<Title?>(null); protected set
    var size by mutableStateOf(VideoSize.UNKNOWN); private set
    var finished by mutableStateOf(false); protected set
    protected var skips by mutableStateOf<List<SkipRange>>(emptyList())
    private val here: SkipRange? get() = skips.firstOrNull { positionMs in it.startMs until it.endMs - 1500 }
    /** What a press would skip, for who wants to be asked. */
    val skip: SkipRange? get() = here?.takeIf { app.playTastes.state.value.of(it) == PlayTaste.Skip.BUTTON }
    /** Skipped by themselves already: who goes back to one wants to see it. */
    private val skipped = HashSet<Long>()
    var chapters by mutableStateOf<List<Chapter>>(emptyList()); protected set
    /** What is on screen at that moment; null when nobody made pictures of it. */
    open suspend fun preview(ms: Long): android.graphics.Bitmap? = null

    /** The card of the next episode is up, from the credits or at the end. */
    var offersNext by mutableStateOf(false); private set
    /** Seconds before it starts; null while it waits for a press. */
    var nextIn by mutableStateOf<Int?>(null); private set
    private var wantsCredits = false
    private var countdown: Job? = null

    private fun offerNext() {
        if (offersNext || next == null || app.sleep.stopsAtEnd) return
        offersNext = true
        val seconds = app.playTastes.state.value.countdown.takeIf { it > 0 } ?: return
        nextIn = seconds
        countdown = scope.launch {
            while ((nextIn ?: 0) > 0) { delay(1_000); if (player.playWhenReady) nextIn = nextIn?.minus(1) }
            followAlone()
        }
    }
    private fun withdrawNext() { countdown?.cancel(); countdown = null; offersNext = false; nextIn = null }
    /** The credits are watched to their end. */
    fun refuseNext() { wantsCredits = true; withdrawNext(); if (player.playbackState == Player.STATE_ENDED) { close(); finished = true } }
    /** The next one starts without anybody having asked. */
    private fun followAlone() {
        if (app.sleep.stopsAtEnd) return withdrawNext()
        if (mayAsk && app.stillWatching.mustAsk) { player.pause(); withdrawNext(); wantsCredits = true; asksIfThere = true } else { app.stillWatching.episodeStartedAlone(); playNext() }
    }

    private fun watchMarks() {
        val range = here
        val taste = app.playTastes.state.value
        if (range == null || range.what != SkipRange.What.CREDITS) { if (player.playbackState != Player.STATE_ENDED) { wantsCredits = false; if (offersNext) withdrawNext() } }
        else if (taste.credits == PlayTaste.Credits.NEXT && !wantsCredits && player.isPlaying) offerNext()
        if (range != null && player.isPlaying && taste.of(range) == PlayTaste.Skip.AUTO && skipped.add(range.startMs)) seekTo(range.endMs)
    }

    // Here and not in the class that uses it: the clock below starts before its own fields exist.
    protected val pictures = PictureWatch(limitMs = 3_000, restMs = 5_000)

    /** Tells the person's tracking accounts, from what they do and nothing else. */
    private val scrobbler = app.scrobbler()
    private fun scrobble() {
        val playing = title ?: return
        // Nobody tracks a recording.
        if (owner(playing) != null && player.playbackState == Player.STATE_READY) scrobbler.report(playing, player.playWhenReady, positionMs, durationMs)
    }

    /** Where in the title the player's own zero is: a replay is opened again at each jump. */
    protected var startsAt = 0L

    // Why it stutters

    protected val stalls = StallLog()
    protected open val bytes: ByteCount? get() = null
    /** What plays, for the test. */
    abstract fun subject(): StutterSubject?
    protected fun subject(origin: StutterFacts.Origin, server: TestedServer? = null, neededKbps: Int? = null, conversion: StutterSubject.Conversion? = null) =
        StutterSubject(origin, false, server, neededKbps, conversion, { stalls.pauses }) { StutterSubject.Look(isWaiting, bytes?.total, player.droppedSoFar()) }

    init {
        player.addListener(StallListener(player, stalls))
        player.addListener(this)
        scope.launch {
            while (true) {
                if (!isWaiting || player.isPlaying) positionMs = startsAt + player.currentPosition.coerceAtLeast(0)
                bufferedMs = startsAt + player.bufferedPosition
                watchMarks()
                tick()
                delay(400)
            }
        }
    }

    /** The subtitles of this device, drawn over whatever plays. */
    val beside = BesideText(scope) { player.currentPosition }

    /** One subtitle at a time, from the title or from this device. */
    fun pickSubtitle(index: Int?) {
        search?.leave(); notice = null
        asked = index != null
        subtitles.firstOrNull { it.index == index }?.let { t -> Languages.alpha2(t.language)?.let { askedLanguage = it } }
        turnOn(index)
    }
    fun pickBeside(id: String) {
        search?.leave(); notice = null
        asked = true
        beside.files.firstOrNull { it.id == id }?.let { f -> Languages.alpha2(f.language)?.let { askedLanguage = it } }
        turnOnBeside(id)
    }
    private fun turnOn(index: Int?) {
        beside.choose(null); chooseSubtitle(index)
        key?.let { app.added.select(it, null) }
        applyDelay()
    }
    private fun turnOnBeside(id: String) {
        if (subtitleIndex != null) chooseSubtitle(null)
        beside.choose(id)
        key?.let { app.added.select(it, id) }
        applyDelay()
    }

    // Subtitles without looking for them

    /** What the person asked for here, on or off. It lasts for the episodes that follow. */
    private var asked: Boolean? = null
    private var askedLanguage: String? = null
    private val language get() = askedLanguage ?: app.tastes.state.value.wanted

    /** What the page says of a subtitle that was looked for. */
    enum class Notice { SEARCHING, FOUND, NOTHING, NO_SOURCE, FAILED }
    var notice by mutableStateOf<Notice?>(null); private set
    /** In whose language it was looked for. */
    var noticeLanguage by mutableStateOf(""); private set
    private var noticeEnd: Job? = null
    private fun say(what: Notice) {
        notice = what; noticeLanguage = language
        noticeEnd?.cancel()
        if (what != Notice.SEARCHING) noticeEnd = scope.launch { delay(6_000); notice = null }
    }

    /** The dialogue is written on screen; a few foreign lines are not that. */
    val hasSubtitles: Boolean get() = beside.chosen != null || subtitleIndex?.let { i -> subtitles.firstOrNull { it.index == i }?.isForced != true } ?: false
    /** Some can be turned on, or looked for. */
    val mayHaveSubtitles: Boolean get() = search != null || subtitles.isNotEmpty() || beside.files.isNotEmpty()
    /** The one on screen came from a service, which may have others in better time. */
    val isFromOnline: Boolean get() = onlineId != null
    private val onlineId: String? get() = beside.chosen?.let { id -> key?.let { k -> app.added.of(k).files.firstOrNull { it.id == id }?.onlineId } }

    /** One press: on, whatever that takes, or off. */
    fun toggleSubtitles() {
        if (search?.isBringing == true) { search?.leave(); notice = null; asked = false; return }
        if (hasSubtitles) return pickSubtitle(null)
        asked = true
        val own = SubtitleChoice.best(subtitles, language)
        if (own != null) turnOn(own) else lookElsewhere(byHand = true)
    }

    /** Those on screen are out of time: others are tried, one after the other. */
    fun nextOnline() = bring(byHand = true)

    /** The sound a title starts with: the language the person always wants, else [usual]. */
    protected fun firstSound(usual: Int?): Int? = PlayTaste.sound(audioTracks, app.playTastes.state.value.sound, usual) ?: usual

    /** The subtitle a title starts with, once its tracks are known. [usual] is the server's choice. */
    protected fun firstSubtitle(usual: Int?): Int? {
        // One was picked for this very title.
        if (beside.chosen != null) return null
        val spoken = audioTracks.firstOrNull { it.index == audioIndex }?.language
        return when (SubtitleChoice.wants(app.tastes.state.value.mode, asked, spoken, language)) {
            null -> usual
            false -> SubtitleChoice.forced(subtitles, language)
            true -> SubtitleChoice.best(subtitles, language, usual) ?: run { lookElsewhere(byHand = false); null }
        }
    }

    /** The title has none of its own in the language. */
    private fun lookElsewhere(byHand: Boolean) {
        beside.files.firstOrNull { Languages.alpha2(it.language) == language && !SubtitleChoice.saysForced(it.name) }?.let { return turnOnBeside(it.id) }
        if (byHand || app.tastes.state.value.looksOnline) bring(byHand)
    }

    private fun bring(byHand: Boolean) {
        val playing = title ?: return
        val search = search ?: return nothingFound(byHand, Notice.NOTHING)
        say(Notice.SEARCHING)
        scope.launch {
            val may = mayBeNamed(playing)
            if (title != playing || notice != Notice.SEARCHING) return@launch
            if (!may) return@launch nothingFound(byHand, Notice.NOTHING)
            // Alone, only one that should be in time: a late one is worse than none for who did not ask.
            search.bring(language, { byHand || it.match != RankedSubtitle.Match.OTHER_RELEASE && !it.subtitle.isMachineMade }) { outcome ->
                when (outcome) {
                    SubtitleSearch.Outcome.FOUND -> say(Notice.FOUND)
                    SubtitleSearch.Outcome.NOTHING -> nothingFound(byHand, Notice.NOTHING)
                    // Who did not ask has no account to add.
                    SubtitleSearch.Outcome.NO_SOURCE -> nothingFound(byHand, if (byHand) Notice.NO_SOURCE else Notice.NOTHING)
                    SubtitleSearch.Outcome.FAILED -> nothingFound(byHand, Notice.FAILED)
                }
            }
        }
    }

    private fun nothingFound(byHand: Boolean, why: Notice) {
        val nameless = if (hasSubtitles) null else SubtitleChoice.nameless(subtitles)
        if (byHand && nameless != null) { notice = null; turnOn(nameless) } else say(why)
    }

    /** Whether the services may hear of this title without the person asking for a search. */
    protected open suspend fun mayBeNamed(title: Title): Boolean = true

    // The delay belongs to one subtitle: another file has its own timing.
    private val track get() = beside.chosen ?: subtitleIndex?.let { "own:$it" }
    private fun applyDelay() { showDelay(track?.let { t -> key?.let { app.added.of(it).delays[t] } } ?: 0) }
    private fun showDelay(ms: Long) { beside.delayMs = ms; shift.ms = ms }
    /** How late the sound is heard; below zero is early. For this viewing alone: it makes up for a screen or a speaker. */
    var soundDelayMs by mutableLongStateOf(0L); private set
    fun delaySound(ms: Long) { soundDelayMs = ms.coerceIn(-MAX_SOUND_DELAY_MS, MAX_SOUND_DELAY_MS); shift.pictureMs = -soundDelayMs }

    /** Above zero shows them later. */
    fun delaySubtitles(ms: Long) {
        val kept = ms.coerceIn(-MAX_DELAY_MS, MAX_DELAY_MS)
        showDelay(kept)
        app.added.delay(key ?: return, track ?: return, kept)
    }

    // Subtitles the person adds

    /** Names the title for what is added to it, the same streamed or downloaded. */
    private var key: String? = null
    protected abstract fun owner(title: Title): String?
    open val versionId: String? get() = null
    /** Null when the file cannot be read again: a subscription may allow a single stream. */
    protected open suspend fun fileHash(title: Title): String? = null
    /** What is found online for this title. Nothing is asked before its page opens. */
    var search by mutableStateOf<SubtitleSearch?>(null); private set

    fun addSubtitle(file: SubtitleFile, name: String, language: String?, onlineId: String? = null) {
        val key = key ?: return
        val added = app.added.add(key, file, name, language, onlineId)
        beside.also(listOf(BesideFile(added.id, app.added.file(key, added), added.name, added.language, isAdded = true)))
        turnOnBeside(added.id)
    }

    fun removeSubtitle(id: String) { beside.remove(id); key?.let { app.added.remove(it, id) }; applyDelay() }

    /** What the services are asked. A server that does not answer still leaves the title's name. */
    suspend fun subtitleQuery(languages: List<String>): SubtitleQuery? {
        val playing = title ?: return null
        val server = app.server.value ?: return null
        val known = withTimeoutOrNull(5_000) { runCatching { app.source(server, playing.id).identity(playing, versionId) }.getOrNull() } ?: Identity.of(playing) ?: return null
        return SubtitleQuery(known, withTimeoutOrNull(5_000) { runCatching { fileHash(playing) }.getOrNull() }, languages)
    }

    protected fun begin(title: Title) {
        scrobbler.stop(positionMs, durationMs)
        search?.stop(); noticeEnd?.cancel(); notice = null
        withdrawNext(); wantsCredits = false; skipped.clear(); chapters = emptyList()
        beside.clear(); shift.ms = 0; stalls.begin()
        audioTracks = emptyList(); subtitles = emptyList()
        this.title = title
        val key = owner(title)?.let { "$it|${title.id}" }.also { key = it }
        // Nobody makes subtitles for a recording.
        search = if (key == null) null else SubtitleSearch(scope, (listOf(language) + app.subtitles.languages).distinct().take(2), { app.subtitles.sources }, ::subtitleQuery, { file, from, name -> addSubtitle(file, name, from.language, from.id) }, { onlineId })
        audioIndex = null; subtitleIndex = null; next = null; skips = emptyList(); finished = false; isSilent = false
        durationMs = title.runtimeMs
        if (key != null) {
            val added = app.added.of(key)
            beside.also(added.files.map { BesideFile(it.id, app.added.file(key, it), it.name, it.language, isAdded = true) })
            added.selected?.let(beside::choose)
            applyDelay()
        }
    }

    /** Without [atMs], starts where it was left. */
    abstract fun open(title: Title, versionId: String?, atMs: Long?)
    abstract fun retry()
    var speed by mutableFloatStateOf(1f); private set
    fun play(at: Float) { speed = at; player.setPlaybackSpeed(at) }
    /** The most the server may send, in kilobits a second; null for the file as it is. Empty where nothing can convert it. */
    open val qualities: List<Int> get() = emptyList()
    var limitKbps by mutableStateOf<Int?>(null); protected set
    open fun limit(kbps: Int?) = Unit
    abstract fun chooseAudio(index: Int)
    abstract fun chooseSubtitle(index: Int?)
    /** Lets the title go, once its source knows where it was left. */
    protected abstract fun close()
    /** Twice a second or so. */
    protected open fun tick() = Unit
    /** The picture is there. */
    protected open fun ready() = Unit
    /** Played, paused or moved: the source may want to know. */
    protected open fun moved() = Unit
    protected open fun ended() = Unit

    /** The next episode waits for someone to say they are still there. */
    var asksIfThere by mutableStateOf(false); private set
    /** Nobody can answer in a small window. */
    var mayAsk = true
    fun stillThere() { asksIfThere = false; app.stillWatching.touched(); playNext() }

    open fun playNext() { next?.let { open(it, null, atMs = 0) } }

    override fun onPlaybackStateChanged(state: Int) {
        isWaiting = state == Player.STATE_BUFFERING || (state == Player.STATE_IDLE && error == null)
        if (state == Player.STATE_READY) {
            player.duration.takeIf { it != C.TIME_UNSET && it > 0 }?.let { durationMs = it }
            ready()
            scrobble()
        }
        if (state == Player.STATE_ENDED) {
            positionMs = durationMs
            ended()
            scrobbler.stop(positionMs, durationMs)
            when {
                next == null || app.sleep.stopsAtEnd -> { close(); finished = true }
                mayAsk && app.stillWatching.mustAsk -> { withdrawNext(); asksIfThere = true }
                // Nobody sees the card in a small window.
                !mayAsk && app.playTastes.state.value.countdown > 0 -> followAlone()
                else -> offerNext()
            }
        }
    }

    override fun onVideoSizeChanged(videoSize: VideoSize) { if (videoSize.width > 0) size = videoSize }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        this.isPlaying = isPlaying
        if (!isWaiting) moved()
    }

    override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) { moved(); scrobble() }

    open fun toggle() { if (player.isPlaying || player.playWhenReady && isWaiting) player.pause() else player.play() }

    /** The app leaves the screen. */
    open fun leave() = player.pause()

    open fun seekTo(ms: Long) {
        val target = ms.coerceIn(0, (durationMs - 1000).coerceAtLeast(0))
        player.seekTo(target)
        positionMs = target
        moved()
    }

    fun jumpSeconds(way: Int) = app.playTastes.state.value.let { if (way < 0) it.back else it.forward }
    /** [way] is -1 for back and 1 for forward. */
    fun jump(way: Int) = seekTo(positionMs + way * jumpSeconds(way) * 1_000L)

    fun release() {
        withdrawNext()
        scrobbler.stop(positionMs, durationMs)
        close()
        scope.cancel()
        session.release()
        player.release()
    }

    private companion object { const val SEEK_MS = 10_000L; const val MAX_DELAY_MS = 15_000L; const val MAX_SOUND_DELAY_MS = 1_000L }
}
