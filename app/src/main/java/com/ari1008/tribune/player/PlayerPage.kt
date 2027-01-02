// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import android.app.Activity
import android.content.pm.ActivityInfo
import android.graphics.Bitmap
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.annotation.OptIn
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.PlayerView
import androidx.media3.ui.SubtitleView
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.cast.DevicePicker
import com.ari1008.tribune.cast.EmbyCastSource
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.SkipRange
import com.ari1008.tribune.data.playable
import com.ari1008.tribune.films.PanelId
import com.ari1008.tribune.live.LiveError
import com.ari1008.tribune.live.ReplayId
import com.ari1008.tribune.live.SheetFrame
import com.ari1008.tribune.live.SheetLine
import com.ari1008.tribune.recording.LineFullPage
import com.ari1008.tribune.stutter.StutterSheet
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Artwork
import com.ari1008.tribune.ui.CARD_CORNER
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.episodeCode
import com.ari1008.tribune.ui.episodeName
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.facts
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull


@OptIn(UnstableApi::class)
@Composable
fun PlayerPage(app: TribuneApp, server: MediaServer, page: Page.Play, onClose: () -> Unit, onCast: () -> Unit, onOther: (Page.Play) -> Unit) {
    val context = LocalContext.current
    val tv = LocalMetrics.current.isTv
    val owner = app.downloads.owner(server, page.id)
    // A version picked by hand is asked of the server, unless it is the one kept here.
    val kept = remember { app.downloads.ready(owner, page.id)?.takeIf { page.version.isNullOrEmpty() || page.version == it.sourceId } }
    val playback = remember { if (RecordedId.isOne(page.id)) RecordingPlayback(context.applicationContext, app) else if (ReplayId.isOne(page.id)) ReplayPlayback(context.applicationContext, app) else if (kept != null) DownloadPlayback(context.applicationContext, app, kept.owner) else if (page.id.startsWith(PanelId.SOURCE)) PanelPlayback(context.applicationContext, app, app.films) else EmbyPlayback(context.applicationContext, app, server, server.of(page.id)) }
    DisposableEffect(Unit) { if (!page.isMixed) app.shuffle.stop(); onDispose { } }
    var opened by remember { mutableStateOf(false) }
    var openError by remember { mutableStateOf<Throwable?>(null) }
    var tries by remember { mutableIntStateOf(0) }
    LaunchedEffect(tries) {
        // Asked again rather than taken from the page: another device may have moved the resume point.
        runCatching {
            if (playback is RecordingPlayback) playback.title(page.id) ?: throw ServerError.NotFound()
            else if (playback is ReplayPlayback) playback.title(page.id) ?: throw ServerError.NotFound()
            else if (kept == null) app.source(server, page.id).playable(page.id)
            // With no network, or a server that is slow to say so, what is known here is enough.
            else app.downloads.title(kept, withTimeoutOrNull(2_500) { runCatching { app.source(server, page.id).detail(page.id).title }.getOrNull() })
        }
            .onSuccess { title ->
                // Another server has it: the episode a series goes on with, or the copy of a film whose server is off.
                if (playback is EmbyPlayback && server.of(title.id).owner != server.of(page.id).owner) return@LaunchedEffect onOther(page.copy(id = title.id, version = null))
                opened = true; openError = null; playback.open(title, page.version, page.atMs) }
            .onFailure { openError = it }
    }
    DisposableEffect(Unit) { onDispose { playback.release() } }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { playback.leave() }
    LaunchedEffect(playback.handOver) { playback.handOver?.let { onOther(Page.Play(it.id, atMs = 0, isMixed = page.isMixed)) } }
    LaunchedEffect(playback.finished) { if (playback.finished) { page.reveals?.let(app.sport::reveal); if (app.sleep.stopsAtEnd) app.sleep.finish() else onClose() } }
    WholeScreen(!tv && !LocalMetrics.current.form.let { it == com.ari1008.tribune.ui.Form.TABLET }, playback.isPlaying)

    val small = rememberSmallWindow(playback.isPlaying, playback.size)

    LaunchedEffect(small.isOpen) { playback.mayAsk = !small.isOpen }
    if (playback.asksIfThere) StillThere(playback::stillThere, onClose)

    var controls by remember { mutableStateOf(true) }
    var choosing by remember { mutableStateOf(false) }
    var picking by remember { mutableStateOf(false) }
    var sheet by remember { mutableStateOf<PlayerSheet?>(null) }
    // Counts touches and key presses, so that the controls stay while they are used.
    var uses by remember { mutableIntStateOf(0) }
    LaunchedEffect(controls, uses, playback.isPlaying, choosing, picking, sheet) {
        if (controls && playback.isPlaying && !choosing && !picking && sheet == null) { delay(4000); controls = false }
    }
    BackHandler(playback.offersNext && !choosing) { playback.refuseNext() }
    BackHandler(!choosing && !playback.offersNext && (tv && controls && playback.isPlaying)) { controls = false }

    val picture = remember { FocusRequester() }
    val playButton = remember { FocusRequester() }
    LaunchedEffect(controls, choosing, playback.offersNext) { if (tv && !choosing && !playback.offersNext) runCatching { if (controls) playButton.requestFocus() else picture.requestFocus() } }

    Box(
        Modifier.fillMaxSize().background(Color.Black).onPreviewKeyEvent { uses++; false }
            .onKeyEvent { event ->
                // Some remotes have a key for them.
                if (event.key == Key.Captions && event.type == KeyEventType.KeyDown && playback.mayHaveSubtitles) { playback.toggleSubtitles(); return@onKeyEvent true }
                if (controls || choosing || playback.offersNext || event.type != KeyEventType.KeyDown) return@onKeyEvent false
                when (event.key) {
                    Key.DirectionCenter, Key.Enter, Key.NumPadEnter -> { if (playback.skip != null) skip(playback) else { playback.toggle(); controls = true }; true }
                    Key.DirectionLeft -> { playback.jump(-1); controls = true; true }
                    Key.DirectionRight -> { playback.jump(1); controls = true; true }
                    Key.DirectionUp, Key.DirectionDown -> { controls = true; true }
                    else -> false
                }
            },
    ) {
        val taste by app.tastes.state.collectAsStateWithLifecycle()
        // Above the controls while they show.
        val lift by animateFloatAsState(if (controls && !small.isOpen) 0.28f else 0.08f, label = "lift")
        AndroidView({ PlayerView(it).apply { useController = false; player = playback.player; setShutterBackgroundColor(android.graphics.Color.BLACK); isFocusable = false } }, Modifier.fillMaxSize()) { it.subtitleView?.run { dress(taste); setBottomPaddingFraction(lift) } }
        if (playback.beside.chosen != null) {
            AndroidView({ SubtitleView(it) }, Modifier.fillMaxSize()) { it.dress(taste); it.setBottomPaddingFraction(lift); it.setCues(playback.beside.cues) }
        }
        Box(
            Modifier.fillMaxSize().focusRequester(picture).focusable(tv).pointerInput(Unit) {
                detectTapGestures(
                    onTap = { controls = !controls },
                    onDoubleTap = { at -> playback.jump(if (at.x < size.width / 2) -1 else 1) },
                )
            },
        )
        val error = openError ?: playback.error
        if (error is LiveError.LineFull) { LineFullPage(error, playback::retry, onClose); return@Box }
        if (error != null) {
            Message(explain(error), Modifier.background(Palette.background.copy(alpha = 0.8f)), stringResource(R.string.retry)) { if (opened) playback.retry() else tries++ }
            if (!tv) RoundButton(Icons.back, stringResource(R.string.back), onClose, Modifier.safeDrawingPadding().padding(16.dp))
            return@Box
        }
        if (playback.isWaiting) CircularProgressIndicator(Modifier.align(Alignment.Center).size(56.dp), Palette.progress, trackColor = Color.Transparent)
        if (playback.isSilent) Text(
            stringResource(R.string.title_silent), Modifier.align(Alignment.TopCenter).safeDrawingPadding().padding(top = 24.dp).background(Color(0xCC000000), CircleShape).padding(horizontal = 16.dp, vertical = 8.dp), style = Type.small,
        )
        if (!small.isOpen && !choosing) playback.notice?.let { SubtitleNotice(it, playback.noticeLanguage, Modifier.align(Alignment.TopCenter).safeDrawingPadding().padding(top = if (tv) 24.dp else 72.dp)) }
        AnimatedVisibility(controls && !playback.offersNext && !choosing && !picking && !small.isOpen, enter = fadeIn(), exit = fadeOut()) {
            // A panel converts nothing, and few of its files are what a Chromecast reads.
            Controls(playback, app.sleep, playButton, onClose, onTracks = { choosing = true }, small.open, onCast = { picking = true }.takeIf { !tv && playback !is PanelPlayback && playback !is RecordingPlayback && playback !is ReplayPlayback && !page.id.startsWith(PanelId.SOURCE) }) { sheet = it }
        }
        if (!small.isOpen) sheet?.let { open -> if (open == PlayerSheet.STUTTER) StutterSheet(app, playback::subject) { sheet = null } else PlayerSheets(playback, app.sleep, open, { sheet = PlayerSheet.STUTTER }) { sheet = null } }
        if (playback.offersNext && !small.isOpen && !choosing && !picking && sheet == null) NextCard(playback, Modifier.align(Alignment.BottomEnd).safeDrawingPadding().padding(if (tv) 32.dp else 20.dp))
        if (playback.skip != null && !controls && !small.isOpen) SkipButton(playback, Modifier.align(Alignment.BottomEnd).safeDrawingPadding().padding(32.dp))
        if (choosing && !small.isOpen) TrackPanel(app, playback) { choosing = false }
        if (picking && !small.isOpen) DevicePicker(app, onClose = { picking = false }) { device ->
            val title = playback.title ?: return@DevicePicker
            playback.leave()
            // The tracks of a file kept here are not numbered as the server's.
            val own = playback as? EmbyPlayback
            app.cast.start(EmbyCastSource(app, server, title, playback.versionId, playback.positionMs, own?.audioIndex, own?.subtitleIndex, hasChosen = own != null), device)
            onCast()
        }
    }
}

private fun skip(playback: TitlePlayback) {
    val range = playback.skip ?: return
    if (range.isCredits && playback.next != null) playback.playNext() else playback.seekTo(range.endMs)
}

@Composable
private fun SkipButton(playback: TitlePlayback, modifier: Modifier = Modifier) {
    val range = playback.skip ?: return
    if (range.isCredits && playback.next == null) return
    ActionButton(stringResource(when (range.what) { SkipRange.What.CREDITS -> R.string.next_episode; SkipRange.What.RECAP -> R.string.skip_recap; SkipRange.What.AD -> R.string.skip_ad; SkipRange.What.INTRO -> R.string.skip_intro }), { skip(playback) }, modifier, Icons.next, main = true)
}

/** Turned round for going forward; the length is written in it, since it can be changed. */
@Composable
private fun JumpButton(playback: TitlePlayback, way: Int, tint: Color) {
    val label = stringResource(if (way < 0) R.string.seek_back_by else R.string.seek_forward_by, playback.jumpSeconds(way))
    Pressable({ playback.jump(way) }, shape = CircleShape, outlined = false, label = label) {
        Box(Modifier.size(56.dp).background(tint, CircleShape), Alignment.Center) {
            Icon(Icons.replay, null, Modifier.size(34.dp).graphicsLayer { scaleX = if (way < 0) 1f else -1f }, Color.White)
            Text("${playback.jumpSeconds(way)}", Modifier.padding(top = 4.dp), Color.White, fontSize = 9.sp, fontWeight = FontWeight.Bold)
        }
    }
}

/** What follows, with the time left to say no. */
@Composable
private fun NextCard(playback: TitlePlayback, modifier: Modifier) {
    val next = playback.next ?: return
    val m = LocalMetrics.current
    val play = remember { FocusRequester() }
    LaunchedEffect(Unit) { if (m.isTv) { withFrameNanos { }; runCatching { play.requestFocus() } } }
    Column(modifier.width(if (m.isTv) 300.dp else 320.dp).background(Palette.panel, RoundedCornerShape(CARD_CORNER)).border(0.75.dp, Palette.edge, RoundedCornerShape(CARD_CORNER)).padding(14.dp), Arrangement.spacedBy(10.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Artwork(next.still ?: next.backdrop ?: next.poster, 120.dp, "", Modifier.width(112.dp).aspectRatio(16f / 9).clip(RoundedCornerShape(10.dp)))
            Column(Modifier.weight(1f), Arrangement.spacedBy(3.dp)) {
                Text(stringResource(R.string.next_episode), style = Type.label)
                Text(listOfNotNull(episodeCode(next), episodeName(next)).joinToString(" · "), color = Palette.secondary, style = Type.small, maxLines = 2, overflow = TextOverflow.Ellipsis)
                playback.nextIn?.let { Text(stringResource(R.string.next_in, it), color = Palette.progress, style = Type.small) }
            }
        }
        ActionButton(stringResource(R.string.next_start), playback::playNext, Modifier.fillMaxWidth().focusRequester(play), Icons.play, main = true)
        ActionButton(stringResource(R.string.next_refuse), playback::refuseNext, Modifier.fillMaxWidth())
    }
}

@Composable
private fun Controls(playback: TitlePlayback, sleep: SleepTimer, playButton: FocusRequester, onClose: () -> Unit, onTracks: () -> Unit, onSmall: (() -> Unit)?, onCast: (() -> Unit)?, onSheet: (PlayerSheet) -> Unit) {
    val m = LocalMetrics.current
    val title = playback.title
    val glass = Color(0x66000000)
    Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0f to Color(0x99000000), 0.3f to Color(0x33000000), 0.6f to Color(0x33000000), 1f to Color(0xE6000000)))) {
        Box(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = m.margin, vertical = if (m.isTv) 28.dp else 12.dp)) {
            val toggle = stringResource(if (playback.isPlaying) R.string.pause else R.string.play)
            val toggleIcon = if (playback.isPlaying) Icons.pause else Icons.play
            if (!m.isTv) {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    RoundButton(Icons.close, stringResource(R.string.close), onClose, tint = glass)
                    if (onSmall != null) RoundButton(Icons.small, stringResource(R.string.small_window), onSmall, tint = glass)
                }
                Row(Modifier.align(Alignment.TopEnd), Arrangement.spacedBy(10.dp)) {
                    if (onCast != null) RoundButton(Icons.cast, stringResource(R.string.cast_pick), onCast, tint = glass)
                    if (title != null) RoundButton(Icons.info, stringResource(R.string.details), { onSheet(PlayerSheet.DETAILS) }, tint = glass)
                }
                Row(Modifier.align(Alignment.Center), Arrangement.spacedBy(36.dp), Alignment.CenterVertically) {
                    JumpButton(playback, -1, glass)
                    // Its place is kept while the picture is waited for.
                    if (playback.isWaiting) Box(Modifier.size(76.dp)) else RoundButton(toggleIcon, toggle, playback::toggle, size = 76.dp, tint = glass)
                    JumpButton(playback, 1, glass)
                }
            }
            Column(Modifier.align(Alignment.BottomStart), Arrangement.spacedBy(if (m.isTv) 8.dp else 6.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.Bottom) {
                    Column(Modifier.weight(1f)) {
                        val small = when (title?.kind) {
                            Kind.EPISODE -> listOfNotNull(episodeCode(title), episodeName(title)).joinToString(" · ")
                            // The channel a replay or a recording comes from.
                            Kind.VIDEO -> title.seriesName?.takeIf { it != title.headline }
                            else -> null
                        }
                        if (small != null) Text(small, color = Palette.text.copy(alpha = 0.8f), style = Type.detail, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(title?.headline.orEmpty(), style = Type.page, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    SkipButton(playback)
                }
                ScrubBar(playback.positionMs, playback.durationMs, playback.bufferedMs, playback::seekTo, playback::preview)
                Row(Modifier.horizontalScroll(rememberScrollState()), Arrangement.spacedBy(10.dp)) {
                    if (m.isTv) ActionButton(toggle, playback::toggle, Modifier.focusRequester(playButton), toggleIcon)
                    if (playback.mayHaveSubtitles) ActionButton(stringResource(if (playback.hasSubtitles) R.string.subtitles_remove else R.string.subtitles_put), playback::toggleSubtitles, icon = Icons.subtitles)
                    if (playback.isFromOnline) ActionButton(stringResource(R.string.online_next), playback::nextOnline, icon = Icons.replay)
                    ActionButton(if (playback.speed == 1f) stringResource(R.string.speed) else speedName(playback.speed), { onSheet(PlayerSheet.SPEED) }, icon = Icons.speed)
                    if (playback.qualities.isNotEmpty() || playback.limitKbps != null) ActionButton(playback.limitKbps?.let { qualityOf(it) } ?: stringResource(R.string.live_quality), { onSheet(PlayerSheet.QUALITY) }, icon = Icons.quality)
                    ActionButton(stringResource(R.string.audio_subtitles), onTracks, icon = Icons.volume)
                    if (playback.chapters.size > 1) ActionButton(stringResource(R.string.chapters), { onSheet(PlayerSheet.CHAPTERS) }, icon = Icons.list)
                    if (m.isTv && title != null) ActionButton(stringResource(R.string.details), { onSheet(PlayerSheet.DETAILS) }, icon = Icons.info)
                    if (playback.next != null) ActionButton(stringResource(R.string.next_episode), playback::playNext, icon = Icons.next)
                    ActionButton(sleep.summary(SleepTimer.Playing.of(title)) ?: stringResource(R.string.sleep_timer), { onSheet(PlayerSheet.SLEEP) }, icon = sleep.icon)
                }
            }
        }
    }
}

internal enum class PlayerSheet { CHAPTERS, SPEED, QUALITY, DETAILS, SLEEP, STUTTER }
private val SPEEDS = listOf(0.5f, 0.75f, 1f, 1.25f, 1.5f, 2f)

@Composable
private fun speedName(speed: Float): String = String.format(LocalConfiguration.current.locales[0], if (speed % 1 == 0f) "%.0f×" else if (speed * 10 % 5 == 0f) "%.1f×" else "%.2f×", speed)
internal fun qualityOf(kbps: Int): String = if (kbps < 1000) "$kbps kb/s" else "${kbps / 1000} Mb/s"

@Composable
private fun PlayerSheets(playback: TitlePlayback, sleep: SleepTimer, open: PlayerSheet, onStutter: () -> Unit, onClose: () -> Unit) = when (open) {
    PlayerSheet.CHAPTERS -> SheetFrame(stringResource(R.string.chapters), null, onClose) { first ->
        val now = playback.chapters.indexOfLast { it.startMs <= playback.positionMs }.coerceAtLeast(0)
        playback.chapters.forEachIndexed { i, one ->
            SheetLine(one.name ?: stringResource(R.string.chapter_number, i + 1), null, if (i == now) Modifier.focusRequester(first) else Modifier, i == now, clock(one.startMs)) { onClose(); playback.seekTo(one.startMs) }
        }
    }
    PlayerSheet.SPEED -> SheetFrame(stringResource(R.string.speed), null, onClose) { first ->
        for (one in SPEEDS) SheetLine(if (one == 1f) stringResource(R.string.speed_normal) else speedName(one), null, if (one == playback.speed) Modifier.focusRequester(first) else Modifier, one == playback.speed) { onClose(); playback.play(one) }
    }
    PlayerSheet.QUALITY -> SheetFrame(stringResource(R.string.live_quality), stringResource(R.string.quality_about), onClose) { first ->
        for (one in listOf(null) + playback.qualities) SheetLine(one?.let(::qualityOf) ?: stringResource(R.string.quality_original), null, if (one == playback.limitKbps) Modifier.focusRequester(first) else Modifier, one == playback.limitKbps) { onClose(); playback.limit(one) }
    }
    PlayerSheet.SLEEP -> SleepSheet(sleep, SleepTimer.Playing.of(playback.title), onClose)
    PlayerSheet.DETAILS -> SheetFrame(playback.title?.headline.orEmpty(), playback.title?.let { t -> listOfNotNull(if (t.kind == Kind.EPISODE) episodeCode(t) else null, facts(t).ifEmpty { null }).joinToString(" · ") }, onClose) { first ->
        SheetLine(stringResource(R.string.stutter), Icons.info, Modifier.focusRequester(first), onClick = onStutter)
        playback.title?.overview?.let { Text(it, Modifier.padding(horizontal = 8.dp, vertical = 8.dp), style = Type.detail) }
        SheetLine(stringResource(R.string.close), Icons.close, onClick = onClose)
    }
    // Shown by the page, which knows the servers.
    PlayerSheet.STUTTER -> Unit
}

/** Where the film is, dragged with a finger or moved with the remote's left and right. */
@Composable
internal fun ScrubBar(positionMs: Long, durationMs: Long, bufferedMs: Long, onSeek: (Long) -> Unit, preview: (suspend (Long) -> Bitmap?)? = null) {
    val duration = durationMs.coerceAtLeast(1)
    // The gestures outlive what they were given.
    val seek by rememberUpdatedState(onSeek)
    var dragged by remember { mutableStateOf<Float?>(null) }
    var focused by remember { mutableStateOf(false) }
    // A held key goes faster and faster.
    var streak by remember { mutableIntStateOf(0) }
    val shown = dragged ?: (positionMs.toFloat() / duration).coerceIn(0f, 1f)
    val label = stringResource(R.string.position)
    val tv = LocalMetrics.current.isTv
    // The picture of where the finger is, or of where the remote just went.
    var glance by remember { mutableStateOf(false) }
    if (tv) LaunchedEffect(glance, positionMs / 5_000) { if (glance) { delay(1_500); glance = false } }
    val looksAt = if (dragged != null || glance) (shown * duration).toLong() / 1_000 else null
    var picture by remember { mutableStateOf<Bitmap?>(null) }
    LaunchedEffect(looksAt) { if (looksAt == null) picture = null else if (preview != null) { delay(60); preview(looksAt * 1_000)?.let { picture = it } } }
    Column {
        BoxWithConstraints(
            Modifier.fillMaxWidth().height(if (tv) 24.dp else 32.dp)
                .semantics { contentDescription = label; progressBarRangeInfo = ProgressBarRangeInfo(shown, 0f..1f); setProgress { seek((it * duration).toLong()); true } }
                .onFocusChanged { focused = it.isFocused }
                .onKeyEvent { event ->
                    val way = when (event.key) { Key.DirectionLeft -> -1; Key.DirectionRight -> 1; else -> return@onKeyEvent false }
                    if (event.type == KeyEventType.KeyUp) streak = 0 else { streak++; glance = true; seek(positionMs + way * 10_000L * (1 + streak / 8)) }
                    true
                }
                .focusable(tv)
                .pointerInput(duration) { detectTapGestures { seek((it.x / size.width * duration).toLong()) } }
                .pointerInput(duration) {
                    var x = 0f
                    detectHorizontalDragGestures(
                        onDragStart = { x = it.x; dragged = (x / size.width).coerceIn(0f, 1f) },
                        onDragEnd = { dragged?.let { seek((it * duration).toLong()) }; dragged = null },
                        onDragCancel = { dragged = null },
                    ) { _, by -> x += by; dragged = (x / size.width).coerceIn(0f, 1f) }
                },
            Alignment.CenterStart,
        ) {
            val thick = if (focused || dragged != null) 8.dp else 4.dp
            Box(Modifier.fillMaxWidth().height(thick).background(Color(0x59FFFFFF), CircleShape))
            Box(Modifier.fillMaxWidth((bufferedMs.toFloat() / duration).coerceIn(0f, 1f)).height(thick).background(Color(0x59FFFFFF), CircleShape))
            Box(Modifier.fillMaxWidth(shown).height(thick).background(Palette.progress, CircleShape))
            picture?.let { Image(it.asImageBitmap(), null, Modifier.align(Alignment.TopStart).above(shown).width(if (tv) 200.dp else 168.dp).aspectRatio(it.width / it.height.coerceAtLeast(1).toFloat()).clip(RoundedCornerShape(10.dp)).border(1.dp, Color(0x66FFFFFF), RoundedCornerShape(10.dp))) }
            if (!tv || focused) Box(Modifier.offset(x = (maxWidth - 16.dp) * shown).size(16.dp).background(Color.White, CircleShape))
        }
        Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) {
            Text(clock((shown * duration).toLong()), color = Palette.text.copy(alpha = 0.8f), style = Type.note)
            Text("-" + clock(duration - (shown * duration).toLong()), color = Palette.text.copy(alpha = 0.8f), style = Type.note)
        }
    }
}

/** Over the bar, without taking room in it, and never past its ends. */
private fun Modifier.above(share: Float) = layout { measurable, room ->
    val placed = measurable.measure(Constraints())
    layout(0, 0) { placed.place(((room.maxWidth * share).toInt() - placed.width / 2).coerceIn(0, (room.maxWidth - placed.width).coerceAtLeast(0)), -placed.height - 12.dp.roundToPx()) }
}

internal fun clock(ms: Long): String {
    val s = ms / 1000
    return if (s >= 3600) "%d:%02d:%02d".format(s / 3600, s / 60 % 60, s % 60) else "%d:%02d".format(s / 60, s % 60)
}

/** No bars, no sleep while it plays, and a phone turned on its side. */
@Composable
internal fun WholeScreen(turns: Boolean, awake: Boolean) {
    val activity: Activity = LocalActivity.current ?: return
    DisposableEffect(activity) {
        val bars = WindowCompat.getInsetsController(activity.window, activity.window.decorView)
        bars.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        bars.hide(WindowInsetsCompat.Type.systemBars())
        val before = activity.requestedOrientation
        if (turns) activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        onDispose {
            bars.show(WindowInsetsCompat.Type.systemBars())
            activity.requestedOrientation = before
            activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }
    DisposableEffect(awake) {
        if (awake) activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose { }
    }
}
