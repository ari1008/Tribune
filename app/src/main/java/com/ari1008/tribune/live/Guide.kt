// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.unit.sp
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.draw.alpha
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.LazyListScope
import java.time.temporal.ChronoUnit
import java.time.ZoneId
import java.time.Instant
import androidx.compose.animation.core.animate
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.rememberScrollableState
import androidx.compose.foundation.gestures.scrollable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key as keyOf
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.recording.RecordSheet
import com.ari1008.tribune.recording.Window
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Shelf
import com.ari1008.tribune.ui.Type
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

private const val MINUTE = 60_000L
private const val HALF_HOUR = 30 * MINUTE
private const val SHOWN_DAYS = 4

/** The moments the guide leads to: now, this evening while it is to come, then the evening of each day. The same as on the iPhone and the iPad. */
object GuidePeriods {
    const val NOW = 0
    /** Half past eight, [days] days from [now]: when people watch. */
    fun evening(now: Long, days: Int, zone: ZoneId = ZoneId.systemDefault()): Long =
        Instant.ofEpochMilli(now).atZone(zone).toLocalDate().plusDays(days.toLong()).atTime(20, 30).atZone(zone).toInstant().toEpochMilli()

    /** By their number: [NOW], 1 for this evening, 2 for tomorrow's and so on. */
    fun all(now: Long, days: Int, zone: ZoneId = ZoneId.systemDefault()): List<Pair<Int, Long>> =
        listOf(NOW to now) + (0 until days).map { 1 + it to evening(now, it, zone) }.filter { it.second > now }

    /** The one a moment belongs to. */
    fun of(time: Long, now: Long, zone: ZoneId = ZoneId.systemDefault()): Int {
        val days = ChronoUnit.DAYS.between(Instant.ofEpochMilli(now).atZone(zone).toLocalDate(), Instant.ofEpochMilli(time).atZone(zone).toLocalDate()).toInt()
        return when { days > 0 -> 1 + days; now < evening(now, 0, zone) && time >= evening(now, 0, zone) -> 1; else -> NOW }
    }
}

/**
 * The guide by time, which runs left to right. A finger drags the hours and the channels. With a remote the whole
 * guide is one stop that moves its own place in it, so that Up and Down keep the hour whatever the programmes' lengths.
 */
@Composable
fun Guide(app: TribuneApp, live: LiveTv, state: LiveState, channels: List<Channel>, onReplay: (ReplayId) -> Unit, onWatch: (Channel) -> Unit, lead: LazyListScope.() -> Unit = {}) {
    // The guide opens on what is on, not on its buttons.
    val grid = remember { FocusRequester() }
    val onTv = LocalMetrics.current.isTv
    LaunchedEffect(Unit) { if (onTv) { withFrameNanos { }; runCatching { grid.requestFocus() } } }
    val m = LocalMetrics.current
    val density = LocalDensity.current
    val now by rememberNow()
    val opened = rememberSaveable { System.currentTimeMillis() }
    val start = remember { opened - opened % HALF_HOUR }
    // The past is there for the channels that keep it, as far as the longest of them.
    val back = remember(channels) { minOf(channels.maxOfOrNull { it.archive?.days ?: 0 } ?: 0, (LiveTv.ARCHIVE_MS / 86_400_000L).toInt()) * 86_400_000L }
    val first = start - back
    val last = start + SHOWN_DAYS * 86_400_000L - 6 * 3_600_000L
    val perMinute = with(density) { (if (m.isTv) 4.6.dp else 4.2.dp).toPx() }
    val names = if (m.isPhone) 92.dp else 168.dp
    val rowHeight = if (m.isTv) 50.dp else 78.dp
    val list = rememberLazyListState()
    val scope = rememberCoroutineScope()

    var scroll by rememberSaveable { mutableFloatStateOf(back / MINUTE * perMinute) }
    var hadBack by rememberSaveable { mutableLongStateOf(back) }
    // Another folder can begin days earlier: the same hours stay in sight.
    if (hadBack != back) { scroll = (scroll + (back - hadBack) / MINUTE * perMinute).coerceAtLeast(0f); hadBack = back }
    var width by remember { mutableIntStateOf(0) }
    val end = ((last - first) / MINUTE * perMinute - width).coerceAtLeast(0f)
    var moving by remember { mutableStateOf<Job?>(null) }
    fun x(time: Long) = (time - first) / MINUTE.toFloat() * perMinute
    fun move(time: Long) { moving?.cancel(); moving = scope.launch { animate(scroll, x(time).coerceIn(0f, end)) { value, _ -> scroll = value } } }

    var row by rememberSaveable { mutableIntStateOf(0) }
    var at by rememberSaveable { mutableLongStateOf(opened) }
    var focused by remember { mutableStateOf(false) }
    var open by remember { mutableStateOf<Pair<Channel, Programme>?>(null) }
    var recording by remember { mutableStateOf<Pair<Channel, Programme>?>(null) }
    val marks = rememberRecordingMarks(app)
    // Another folder starts at its top; coming back from a channel does not.
    var shown by remember { mutableStateOf(channels) }
    LaunchedEffect(channels) { if (shown !== channels) { shown = channels; row = 0; list.scrollToItem(0) } }
    val here = channels.getOrNull(row)
    val hereProgrammes = rememberProgrammes(live, here, state.guide)
    val chosen = hereProgrammes.firstOrNull { it.isOn(at) }

    fun press(channel: Channel, programme: Programme?) { if (programme == null || programme.isOn(System.currentTimeMillis())) onWatch(channel) else open = channel to programme }

    // The hour in sight, a little after the left edge: a jump leaves half an hour before it.
    val period by remember(back) { derivedStateOf { GuidePeriods.of(first + (scroll / perMinute).toLong() * MINUTE + HALF_HOUR + 1, opened) } }

    Column(Modifier.fillMaxSize()) {
        Shelf(Modifier.padding(top = 10.dp), gap = 8.dp, vertical = 0.dp) {
            lead()
            items(GuidePeriods.all(opened, SHOWN_DAYS), key = { it.first }) { (kind, time) ->
                val label = when (kind) { GuidePeriods.NOW -> stringResource(R.string.live_now); 1 -> stringResource(R.string.live_tonight); 2 -> stringResource(R.string.live_tomorrow); else -> dayName(time) }
                Chip(label, period == kind, { at = if (kind == GuidePeriods.NOW) System.currentTimeMillis() else time; move(if (kind == GuidePeriods.NOW) start else time - HALF_HOUR) })
            }
        }
        if (m.isTv) Details(here, chosen, now)
        val drag = rememberScrollableState { by -> val before = scroll; moving?.cancel(); scroll = (scroll - by).coerceIn(0f, end); before - scroll }
        Column(
            Modifier.fillMaxSize().padding(top = 8.dp)
                .onFocusChanged { focused = it.isFocused }
                .onKeyEvent { event ->
                    if (!m.isTv || !focused || event.type != KeyEventType.KeyDown) return@onKeyEvent false
                    val screen = (width / perMinute).toLong() * MINUTE
                    when (event.keyOf) {
                        Key.DirectionUp, Key.ChannelUp, Key.PageUp -> {
                            if (row == 0) return@onKeyEvent false
                            row = (row - if (event.keyOf == Key.DirectionUp) 1 else 6).coerceAtLeast(0)
                        }
                        Key.DirectionDown, Key.ChannelDown, Key.PageDown -> row = (row + if (event.keyOf == Key.DirectionDown) 1 else 6).coerceAtMost(channels.lastIndex)
                        Key.DirectionRight -> at = (chosen?.stop ?: (at + HALF_HOUR)).coerceAtMost(last - 1)
                        Key.DirectionLeft -> {
                            val earlier = (chosen?.start ?: (at - HALF_HOUR + 1)) - 1
                            if (earlier < first) return@onKeyEvent false
                            at = if (at > opened && earlier < opened && back == 0L) opened else if (back == 0L && at <= opened) return@onKeyEvent false else earlier
                        }
                        // What is on now is watched at once: these keys give its page, with the button that records it.
                        Key.MediaRecord, Key.Menu, Key.Info -> { if (here != null && chosen != null) open = here to chosen; return@onKeyEvent true }
                        Key.DirectionCenter, Key.Enter, Key.NumPadEnter -> { here?.let { press(it, chosen) }; return@onKeyEvent true }
                        else -> return@onKeyEvent false
                    }
                    if (event.keyOf == Key.DirectionLeft || event.keyOf == Key.DirectionRight) {
                        val left = first + (scroll / perMinute).toLong() * MINUTE
                        if (at < left || at > left + screen * 2 / 3) move(at - screen / 4)
                    } else scope.launch {
                        val seen = list.layoutInfo.visibleItemsInfo
                        val rows = (seen.size - 2).coerceAtLeast(1)
                        if (row <= list.firstVisibleItemIndex || row >= list.firstVisibleItemIndex + rows) list.scrollToItem((row - rows / 2).coerceAtLeast(0))
                    }
                    true
                }
                .focusRequester(grid).focusable(m.isTv),
        ) {
            BoxWithConstraints(Modifier.fillMaxWidth().padding(start = names).height(26.dp).clipToBounds()) {
                val wide = constraints.maxWidth
                LaunchedEffect(wide) { width = wide }
                val slot = HALF_HOUR / MINUTE * perMinute
                val from by remember { derivedStateOf { (scroll / slot).toInt() } }
                for (i in from..from + (wide / slot).toInt() + 1) {
                    val time = first + i * HALF_HOUR
                    Text(hour(time), Modifier.offset { IntOffset((x(time) - scroll).toInt(), 0) }.padding(start = 8.dp), Palette.secondary, style = Type.small)
                }
            }
            Box(Modifier.fillMaxSize()) {
                LazyColumn(Modifier.fillMaxSize().scrollable(drag, Orientation.Horizontal), list) {
                    itemsIndexed(channels, key = { _, it -> it.id }) { i, channel ->
                        Row(Modifier.fillMaxWidth().height(rowHeight).padding(vertical = 1.dp), verticalAlignment = Alignment.CenterVertically) {
                            val programmes = rememberProgrammes(live, channel, state.guide)
                            val logo = @Composable { Logo(channel, programmes.firstOrNull { it.isOn(now) }?.progress(now), if (m.isPhone) 40.dp else 38.dp) }
                            val beside = Modifier.width(names).fillMaxHeight().clickable(enabled = !m.isTv) { onWatch(channel) }
                            Box { if (m.isPhone) Column(beside.padding(horizontal = 6.dp), Arrangement.spacedBy(4.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
                                logo()
                                Text(channel.title, style = Type.note, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            } else Row(beside.padding(start = m.margin, end = 8.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                                logo()
                                Text(channel.title, style = Type.note, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            }
                            if (channel.archive != null) Icon(Icons.history, stringResource(R.string.live_catch_up), Modifier.align(Alignment.TopEnd).padding(4.dp).size(if (m.isTv) 11.dp else 13.dp), Palette.secondary) }
                            Programmes(programmes, first, last, width, perMinute, { scroll }, now, if (focused && i == row) at else null, !m.isTv, marks[channel.id].orEmpty(), { if (it != null) open = channel to it }) { press(channel, it) }
                        }
                    }
                }
                // Where now is, across every row.
                Box(Modifier.padding(start = names).fillMaxSize().clipToBounds()) {
                    Box(Modifier.offset { IntOffset((x(now) - scroll).toInt(), 0) }.width(2.dp).fillMaxHeight().background(Palette.progress))
                }
            }
        }
    }
    open?.let { (channel, programme) -> ProgrammeSheet(app, channel, programme, onClose = { open = null }, onRecord = { open = null; recording = channel to programme }, onReplay = { open = null; onReplay(it) }) { open = null; onWatch(channel) } }
    recording?.let { (channel, programme) -> RecordSheet(app, channel, programme, onClose = { recording = null }) }
}

/** What will record or does, by channel, to mark it in the guide. */
@Composable
private fun rememberRecordingMarks(app: TribuneApp): Map<String, List<Window>> {
    val plans by app.recordings.plans.collectAsStateWithLifecycle()
    val server by app.dispatcharr.state.collectAsStateWithLifecycle()
    return remember(plans, server.recordings) {
        val now = System.currentTimeMillis()
        val subscription = app.subscription.value
        val own = plans.filter { it.who == subscription.who }.mapNotNull { plan -> plan.window(now)?.let { plan.channel.id to plan.core(it) } }
        val there = server.recordings.filter { subscription.isHome && !it.isOver && it.channelId != null }.map { it.channelId!! to Window(it.start, it.end) }
        (own + there).groupBy({ it.first }, { it.second })
    }
}
private fun List<Window>.cover(programme: Programme) = any { it.start <= programme.start + 60_000 && it.end >= programme.stop - 60_000 }

/** One channel's programmes. Only the ones near the screen exist, and they move without being drawn again. */
@Composable
private fun Programmes(
    programmes: List<Programme>, first: Long, last: Long, width: Int, perMinute: Float, scroll: () -> Float, now: Long, cursor: Long?, touch: Boolean, marks: List<Window>, onLong: (Programme?) -> Unit, onPress: (Programme?) -> Unit,
) {
    val density = LocalDensity.current
    Box(Modifier.fillMaxSize().clipToBounds()) {
        if (width == 0) return@Box
        val screen by remember(width) { derivedStateOf { (scroll() / width).toInt() } }
        val from = first + ((screen - 1).coerceAtLeast(0) * width / perMinute).toLong() * MINUTE
        val until = first + ((screen + 2) * width / perMinute).toLong() * MINUTE
        val near = programmes.filter { it.stop > from && it.start < until && it.stop > first && it.start < last }
        if (near.isEmpty()) Cell(stringResource(R.string.live_no_programme), null, null, null, false, cursor != null, touch, Modifier.fillMaxSize()) { onPress(null) }
        near.forEach { programme ->
            key(programme.start) {
                val left = (maxOf(programme.start, first) - first) / MINUTE.toFloat() * perMinute
                val right = (minOf(programme.stop, last) - first) / MINUTE.toFloat() * perMinute
                // Wider than the screen when it lasts long, which a plain width would cut.
                Cell(
                    programme.title, "${hour(programme.start)} – ${hour(programme.stop)}", programme.about.takeIf { touch }, if (programme.isOn(now)) programme.progress(now) else null, programme.stop <= now, cursor != null && programme.isOn(cursor), touch,
                    Modifier.offset { IntOffset((left - scroll()).toInt(), 0) }.wrapContentWidth(Alignment.Start, unbounded = true).width(with(density) { (right - left).toDp() }).fillMaxHeight(),
                    // A long programme keeps its name in sight while its start is off the screen.
                    { (scroll() - left).coerceIn(0f, (right - left - 60 * perMinute / 4).coerceAtLeast(0f)).toInt() },
                    marks.cover(programme), { onLong(programme) },
                ) { onPress(programme) }
            }
        }
    }
}

@Composable
private fun Cell(title: String, time: String?, about: String?, progress: Float?, isOver: Boolean, selected: Boolean, touch: Boolean, modifier: Modifier, shift: () -> Int = { 0 }, isMarked: Boolean = false, onLong: () -> Unit = {}, onClick: () -> Unit) {
    val shape = RoundedCornerShape(8.dp)
    Box(
        modifier.padding(end = 2.dp).clip(shape).background(if (selected) Color.White else if (progress != null) Palette.raised else Palette.surface).alpha(if (isOver && !selected) 0.5f else 1f)
            .then(if (touch) Modifier.combinedClickable(onLongClick = onLong, onClick = onClick) else Modifier),
        Alignment.CenterStart,
    ) {
        Column(Modifier.offset { IntOffset(shift(), 0) }.padding(horizontal = 10.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                if (isMarked) Box(Modifier.size(9.dp).background(Palette.live, CircleShape))
                Text(title, color = if (selected) Palette.onWhite else Palette.text, style = Type.card, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            if (time != null) Text(time, color = if (selected) Color(0xFF55555B) else Palette.secondary, style = Type.note, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (about != null) Text(about, color = Palette.secondary, style = Type.note, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        // How far it is, along the bottom.
        if (progress != null) Box(Modifier.align(Alignment.BottomStart).fillMaxWidth(progress).height(3.dp).background(Palette.progress))
    }
}

@Composable
private fun Details(channel: Channel?, programme: Programme?, now: Long) {
    Column(Modifier.fillMaxWidth().height(82.dp).padding(horizontal = LocalMetrics.current.margin).padding(top = 10.dp), Arrangement.spacedBy(3.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            if (programme?.isOn(now) == true) LiveBadge()
            Text(programme?.title ?: channel?.title.orEmpty(), style = Type.section, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (programme != null) {
            val day = if (programme.start - now > 12 * 3_600_000L) dayName(programme.start) else null
            Text(listOfNotNull(day, "${hour(programme.start)} – ${hour(programme.stop)}", channel?.title, programme.subtitle, programme.category).joinToString(" · "), color = Palette.secondary, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
            programme.about?.let { Text(it, Modifier.widthIn(max = 760.dp), style = Type.small, maxLines = 2, overflow = TextOverflow.Ellipsis) }
        }
    }
}
