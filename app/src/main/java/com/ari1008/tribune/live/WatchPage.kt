// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import androidx.compose.foundation.layout.height
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.lazy.LazyRow
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.PlayerView
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.cast.DevicePicker
import com.ari1008.tribune.cast.LiveCastSource
import com.ari1008.tribune.player.GrowingFile
import com.ari1008.tribune.player.SleepSheet
import com.ari1008.tribune.player.SleepTimer
import com.ari1008.tribune.player.WholeScreen
import com.ari1008.tribune.player.icon
import com.ari1008.tribune.player.rememberSmallWindow
import com.ari1008.tribune.player.summary
import com.ari1008.tribune.recording.LineFullPage
import com.ari1008.tribune.recording.LineQuestion
import com.ari1008.tribune.recording.lineFull
import com.ari1008.tribune.recording.RecordSheet
import com.ari1008.tribune.recording.RecordingDot
import com.ari1008.tribune.recording.rememberLineRisk
import com.ari1008.tribune.stutter.StutterSheet
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Form
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.ProgressLine
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import kotlinx.coroutines.delay

/** A channel on the whole screen. Up and Down on the remote go to the next one of the folder it was opened from. */
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
fun WatchPage(app: TribuneApp, page: Page.Watch, onCast: () -> Unit, onOpen: (Page) -> Unit, onClose: () -> Unit) {
    val live = app.live
    val state by live.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { live.open() }
    if (state.channels.isEmpty()) { if (state.opened && state.source == null) LaunchedEffect(Unit) { onClose() } else Waiting(); return }

    if (page.group.startsWith(COUNTRY_MARK) && state.lineup == null) { LaunchedEffect(Unit) { live.readCountries() }; Waiting(); return }

    val m = LocalMetrics.current
    val tv = m.isTv
    val context = LocalContext.current
    val playback = remember { LivePlayback(context.applicationContext, state.source, app.liveHttp(state.source), app.line, live = live, copies = live::copies, switches = { live.state.value.choices.switches }, lineFull = app::lineFull, recorded = { c -> app.recordings.running(c.id)?.let { r -> GrowingFile.Factory(app.recordings.file(r)) { app.recordings.running(c.id)?.id == r.id } } }) }
    // Fixed when the page opens: a star taken off must not move the channels under the remote.
    val channels = remember { live.listed(page.group).ifEmpty { state.channels } }
    var place by remember { mutableIntStateOf(channels.indexOfFirst { it.id == page.channel }.coerceAtLeast(0)) }
    var controls by remember { mutableStateOf(true) }
    // The remote is on the buttons, and no longer changes the channel with Up and Down.
    var handling by remember { mutableStateOf(false) }
    var picking by remember { mutableStateOf(false) }
    var uses by remember { mutableIntStateOf(0) }
    var recording by remember { mutableStateOf<Pair<Channel, Programme?>?>(null) }
    val picked = channels[place]
    // Another copy of the station may have taken over.
    val channel = playback.channel?.takeIf { playback.picked?.id == picked.id } ?: picked
    val copies by produceState(emptyList<Channel>(), picked) { value = emptyList(); value = live.copies(picked) }
    var qualities by remember { mutableStateOf(false) }
    var more by remember { mutableStateOf(false) }
    var sleeps by remember { mutableStateOf(false) }
    var stutters by remember { mutableStateOf(false) }
    val recordings by app.recordings.all.collectAsStateWithLifecycle()
    val own = recordings.firstOrNull { it.isRunning && it.channel.id == channel.id }?.id
    val risk = rememberLineRisk(app, channel.id)
    var played by remember { mutableIntStateOf(-1) }
    LaunchedEffect(place, own, risk?.key) {
        controls = true; uses++
        // Someone going through the channels only opens the one they stop on.
        if (playback.channel != null) { playback.stop(); if (played != place) delay(350) }
        if (risk != null) return@LaunchedEffect
        played = place
        playback.play(picked, channel)
    }
    DisposableEffect(channel.id) { live.watching = channel.id; onDispose { live.watching = null } }
    DisposableEffect(Unit) { onDispose { playback.release() } }
    var left by remember { mutableStateOf(false) }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { left = true; playback.stop() }
    LifecycleEventEffect(Lifecycle.Event.ON_START) { if (left) { left = false; if (risk == null) playback.retry() } }
    val small = rememberSmallWindow(playback.isPlaying, playback.size)
    WholeScreen(m.form == Form.PHONE, playback.isPlaying)
    // What was watched for a moment comes back on Home and on the live page.
    LaunchedEffect(picked.id, playback.isPlaying) { if (playback.isPlaying) { delay(5_000); live.watched(picked) } }
    fun step(by: Int) { place = (place + by).mod(channels.size) }

    LaunchedEffect(controls, uses, playback.isPlaying, picking, recording, qualities, more, sleeps, stutters) { if (controls && playback.isPlaying && !picking && !qualities && !more && !sleeps && !stutters && recording == null) { delay(if (handling) 8000 else 4000); controls = false } }
    BackHandler(tv && controls && playback.isPlaying) { controls = false }
    if (risk != null) { LineQuestion(app, risk, onClose); return }
    playback.full?.let { if (!small.isOpen) { LineFullPage(it, playback::retry, onClose); return } }
    val picture = remember { FocusRequester() }
    val button = remember { FocusRequester() }
    var onPicture by remember { mutableStateOf(false) }
    LaunchedEffect(controls, handling, playback.failed) {
        if (!controls) handling = false
        if (tv) runCatching { if (controls && handling && !playback.failed) button.requestFocus() else picture.requestFocus() }
    }

    Box(
        Modifier.fillMaxSize().background(Color.Black).onPreviewKeyEvent { event ->
            uses++
            if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
            when (event.key) {
                Key.ChannelUp, Key.PageUp -> { step(-1); true }
                Key.ChannelDown, Key.PageDown -> { step(1); true }
                else -> false
            }
        }.onKeyEvent { event ->
            if (event.type != KeyEventType.KeyDown || !onPicture) return@onKeyEvent false
            when (event.key) {
                Key.DirectionUp -> { step(-1); true }
                Key.DirectionDown -> { step(1); true }
                Key.DirectionCenter, Key.Enter, Key.NumPadEnter, Key.DirectionRight, Key.DirectionLeft -> { if (playback.failed) playback.retry() else { controls = true; handling = true }; true }
                else -> false
            }
        },
    ) {
        AndroidView({ PlayerView(it).apply { useController = false; player = playback.player; setShutterBackgroundColor(android.graphics.Color.BLACK); isFocusable = false } }, Modifier.fillMaxSize())
        Box(Modifier.fillMaxSize().focusRequester(picture).onFocusChanged { onPicture = it.isFocused }.focusable(tv).pointerInput(Unit) { detectTapGestures { controls = !controls } })
        if (!playback.failed && playback.isWaiting) CircularProgressIndicator(Modifier.align(Alignment.Center).size(56.dp), Palette.error, trackColor = Color.Transparent)
        val word = playback.switched?.let { stringResource(R.string.live_switched, it.title) } ?: if (playback.isSilent) stringResource(R.string.live_silent) else null
        if (word != null && !small.isOpen) Text(
            word, Modifier.align(Alignment.TopCenter).safeDrawingPadding().padding(top = 24.dp).background(Color(0xCC000000), CircleShape).padding(horizontal = 16.dp, vertical = 8.dp), style = Type.small,
        )
        AnimatedVisibility((controls || playback.failed) && !picking && !small.isOpen, enter = fadeIn(), exit = fadeOut()) {
            Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0f to Color(if (tv) 0x00000000 else 0xB3000000), 0.35f to Color.Transparent, 0.5f to Color.Transparent, 1f to Color(0xE6000000)))) {
                Box(Modifier.fillMaxSize().safeDrawingPadding().padding(vertical = if (tv) 24.dp else 12.dp)) {
                    val glass = Color(0x66000000)
                    val now by rememberNow()
                    val on = rememberProgrammes(live, channel, state.guide).firstOrNull { it.isOn(now) }
                    val copy = ChannelName(channel.provided).quality?.label?.takeIf { copies.size > 1 && !channel.title.endsWith(it) }
                    val what = @Composable { modifier: Modifier -> What(channel, on, now, own != null, copy, modifier) }
                    val buttons = @Composable {
                        val starred = channel.id in state.favorites
                        if (on != null && own == null && channel.keeps(on, now)) ActionButton(stringResource(R.string.live_start), { onOpen(Page.Play("${ReplayId(channel.replayId, on.start, on.stop, on.title)}")) }, icon = Icons.previous)
                        if (own != null) ActionButton(stringResource(R.string.recording_stop), { app.recordings.stop(own) }, icon = Icons.stop)
                        else ActionButton(stringResource(R.string.record), { recording = channel to on }, icon = Icons.record)
                        RoundButton(if (starred) Icons.star else Icons.starOutline, stringResource(if (starred) R.string.live_in_mine else R.string.live_add_mine), { live.toggleFavorite(channel) }, size = m.button, tint = Palette.raisedPanel)
                        if (copies.size > 1 && own == null) RoundButton(Icons.quality, stringResource(R.string.live_quality), { qualities = true }, size = m.button, tint = Palette.raisedPanel)
                        if (state.allowsMultiview) RoundButton(Icons.tiles, stringResource(R.string.multiview), { onOpen(Page.Multiview(listOf(picked.id))) }, size = m.button, tint = Palette.raisedPanel)
                        if (tv) RoundButton(Icons.info, stringResource(R.string.stutter), { stutters = true }, size = m.button, tint = Palette.raisedPanel)
                        if (tv) RoundButton(app.sleep.icon, stringResource(R.string.sleep_timer), { sleeps = true }, size = m.button, tint = Palette.raisedPanel)
                        else RoundButton(Icons.more, stringResource(R.string.player_more), { more = true }, size = m.button, tint = Palette.raisedPanel)
                    }
                    if (!tv) Row(Modifier.fillMaxWidth().padding(horizontal = m.margin), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                        RoundButton(Icons.close, stringResource(R.string.close), onClose, tint = glass)
                        small.open?.let { RoundButton(Icons.small, stringResource(R.string.small_window), it, tint = glass) }
                        what(Modifier.weight(1f))
                        if (own == null) RoundButton(Icons.cast, stringResource(R.string.cast_pick), { picking = true }, tint = glass)
                    }
                    Column(Modifier.align(Alignment.BottomStart), Arrangement.spacedBy(12.dp)) {
                        Row(Modifier.fillMaxWidth().padding(horizontal = m.margin), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                            if (tv) what(Modifier.weight(1f))
                            if (!playback.failed) buttons()
                        }
                        Row(Modifier.padding(horizontal = m.margin), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                            if (on != null) {
                                Text(hour(on.start), style = Type.note)
                                ProgressLine(on.progress(now), Modifier.weight(1f).clip(CircleShape))
                            }
                            LiveBadge()
                            if (on != null) Text(hour(on.stop), style = Type.note)
                        }
                        Strip(live, state, channels, place, Modifier.focusRequester(button)) { place = it }
                    }
                }
            }
        }
        // Over the buttons below, which leave it the middle.
        if (playback.failed && !picking && !small.isOpen) Message(stringResource(R.string.live_failed), Modifier.padding(bottom = 60.dp), stringResource(R.string.retry), onAction = playback::retry)
        if (qualities) SheetFrame(stringResource(R.string.live_quality), picked.title, { qualities = false }) { first ->
            copies.forEachIndexed { i, copy ->
                val isHere = copy.id == channel.id
                SheetLine(copy.copyLabel(), null, if (isHere || i == 0 && copies.none { it.id == channel.id }) Modifier.focusRequester(first) else Modifier, isOn = isHere) { qualities = false; if (!isHere) { playback.stop(); playback.play(picked, copy) } }
            }
        }
        if (stutters) StutterSheet(app, playback::subject) { stutters = false }
        if (more || sleeps) {
            val at = System.currentTimeMillis()
            val playing = rememberProgrammes(live, channel, state.guide).firstOrNull { it.isOn(at) }?.let { SleepTimer.Playing.Programme(it.stop) } ?: SleepTimer.Playing.Channel
            if (sleeps) SleepSheet(app.sleep, playing) { sleeps = false }
            else SheetFrame(stringResource(R.string.player_more), null, { more = false }) { first ->
                SheetLine(stringResource(R.string.stutter), Icons.info, Modifier.focusRequester(first)) { more = false; stutters = true }
                SheetLine(stringResource(R.string.sleep_timer), app.sleep.icon, about = app.sleep.summary(playing)) { more = false; sleeps = true }
            }
        }
        recording?.let { (channel, programme) -> RecordSheet(app, channel, programme, onClose = { recording = null }) }
        if (picking && !small.isOpen) DevicePicker(app, onClose = { picking = false }) { device ->
            // Its stream first: a subscription often allows one.
            playback.stop()
            app.cast.start(LiveCastSource(app, channel, page.group), device)
            onCast()
        }
    }
}

/** What tells one copy of a station from another: its quality, and its folder. */
private fun Channel.copyLabel(): String = listOfNotNull(ChannelName(provided).quality?.label, group ?: provided).joinToString(" · ")

/** What is on, and the channel it is on. */
@Composable
private fun What(channel: Channel, on: Programme?, now: Long, isRecorded: Boolean, copy: String?, modifier: Modifier) {
    Row(modifier, Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
        Logo(channel, on?.progress(now), if (LocalMetrics.current.isTv) 58.dp else 48.dp)
        Column {
            Text(on?.title ?: channel.title, style = Type.heading, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                val words = listOfNotNull(channel.title.takeIf { on != null }, copy, on?.category)
                if (words.isNotEmpty()) Text(words.joinToString(" · "), style = Type.detail, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (isRecorded) RecordingDot()
            }
        }
    }
}

/** The channels around the one watched, which is white. On a TV white is where the remote is, so the one watched is only lighter there. */
@Composable
private fun Strip(live: LiveTv, state: LiveState, channels: List<Channel>, place: Int, here: Modifier, onPick: (Int) -> Unit) {
    val m = LocalMetrics.current
    val now by rememberNow()
    val row = rememberLazyListState((place - 1).coerceAtLeast(0))
    LaunchedEffect(place) { row.animateScrollToItem((place - 1).coerceAtLeast(0)) }
    LazyRow(Modifier.fillMaxWidth(), row, PaddingValues(horizontal = m.margin, vertical = 4.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        itemsIndexed(channels, key = { _, it -> it.id }) { i, channel ->
            val on = rememberProgrammes(live, channel, state.guide).firstOrNull { it.isOn(now) }
            Pressable({ onPick(i) }, Modifier.width(196.dp).then(if (i == place) here else Modifier).semantics { selected = i == place }, RoundedCornerShape(12.dp), grows = false, outlined = false) { focused ->
                val lit = if (m.isTv) focused else i == place
                Row(Modifier.fillMaxWidth().height(60.dp).background(if (lit) Color.White else if (i == place) Color(0xFF55555B) else Palette.raisedPanel).padding(horizontal = 10.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                    Logo(channel, on?.progress(now), 42.dp)
                    Column(Modifier.weight(1f)) {
                        val soft = if (lit) Color(0xFF55555B) else Palette.secondary
                        Text(channel.title, color = if (on != null) soft else if (lit) Palette.onWhite else Palette.text, style = Type.note, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (on != null) Text(on.title, color = if (lit) Palette.onWhite else Palette.text, style = Type.card, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}
