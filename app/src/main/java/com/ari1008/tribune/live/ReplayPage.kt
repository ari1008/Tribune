// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageHeader
import com.ari1008.tribune.ui.PageScroll
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.Shelf
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import com.ari1008.tribune.ui.remembersFocus
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

/** What a remote rests on this long is opened: a sweep down the list does not ask for every channel. */
private const val REST_MS = 300L

/** The channels that keep their programmes. Beside them on a wide screen, what the open one kept. */
@Composable
fun ReplayPage(app: TribuneApp, navigator: Navigator) {
    val m = LocalMetrics.current
    val live = app.live
    val state by live.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { live.open() }
    val sections by produceState(live.knownReplays(), state.channels, state.favorites) { value = live.replays() }
    Column(Modifier.fillMaxSize().statusBarsPadding().padding(top = if (m.isTv) 28.dp else 16.dp), Arrangement.spacedBy(8.dp)) {
        PageHeader(stringResource(R.string.live_catch_up), navigator::back)
        val all = sections
        when {
            all == null || state.source != null && state.channels.isEmpty() && state.error == null -> Waiting()
            all.isEmpty() -> Message(stringResource(R.string.replay_none))
            m.isPhone -> Stations(all, null, Modifier.fillMaxSize()) { _, it -> navigator.open(Page.CatchUp(it.copies[0].id)) }
            else -> Beside(app, all, navigator)
        }
    }
}

/** What one channel kept, on a page of its own. */
@Composable
fun CatchUpPage(app: TribuneApp, id: String, navigator: Navigator) {
    val m = LocalMetrics.current
    val live = app.live
    val state by live.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { live.open() }
    val channel = remember(state.channels) { state.channels.firstOrNull { it.id == id } }
    // The lock closed while it was open.
    LaunchedEffect(state.opened, channel) { if (state.opened && state.channels.isNotEmpty() && channel == null) navigator.back() }
    val station by produceState<ReplayStation?>(null, channel) {
        value = channel?.let { c -> live.replays().flatMap { it.stations }.firstOrNull { s -> s.copies.any { it.id == c.id } } ?: ReplayStation.of(c) }
    }
    Column(Modifier.fillMaxSize().statusBarsPadding().padding(top = if (m.isTv) 28.dp else 16.dp), Arrangement.spacedBy(8.dp)) {
        PageHeader(station?.name ?: stringResource(R.string.live_catch_up), navigator::back)
        station?.let { Days(app, it, Modifier.fillMaxSize(), navigator, isAlone = true) } ?: Waiting()
    }
}

@Composable
private fun Beside(app: TribuneApp, sections: List<ReplaySection>, navigator: Navigator) {
    val m = LocalMetrics.current
    val lines = remember(sections) { sections.flatMap { section -> section.stations.map { section.line(it) to it } } }
    var picked by rememberSaveable { mutableStateOf<String?>(null) }
    val (open, station) = lines.firstOrNull { it.first == picked } ?: lines.first()
    var resting by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(resting) { resting?.let { delay(REST_MS); picked = it } }
    // The open line, and the programme to come back to.
    val list = remember { FocusRequester() }
    val programmes = remember { FocusRequester() }
    var isInDays by remember { mutableStateOf(false) }
    // The station whose days can take the remote. OK or Right before that goes to them once they are read.
    var ready by remember { mutableStateOf<String?>(null) }
    var entering by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(entering, ready, open) { if (entering == open && ready == station.id) { entering = null; runCatching { programmes.requestFocus() } } }
    fun enter(line: String) { resting = line; picked = line; entering = line }
    BackHandler(m.isTv && isInDays) { if (!runCatching { list.requestFocus() }.getOrDefault(false)) navigator.back() }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val wide = if (m.isTv) m.margin + 280.dp else min(maxWidth * 0.38f, 420.dp)
        Row(Modifier.fillMaxSize()) {
            Stations(
                sections, open,
                // The chips of the days are nearer to the first lines than the programmes are.
                Modifier.width(wide).focusProperties { onExit = { if (requestedFocusDirection == FocusDirection.Right) { cancelFocusChange(); enter(resting ?: open) } } }.focusGroup(),
                list, onRest = { resting = it; if (entering != it) entering = null },
            ) { line, _ -> if (m.isTv) enter(line) else picked = line }
            Column(
                Modifier.weight(1f).padding(start = if (m.isTv) 16.dp else 8.dp).onFocusChanged { isInDays = it.hasFocus }
                    .focusProperties { onExit = { if (requestedFocusDirection == FocusDirection.Left) runCatching { list.requestFocus() } } }.focusGroup(),
                Arrangement.spacedBy(8.dp),
            ) {
                Text(station.name, Modifier.padding(horizontal = 8.dp).semantics { heading() }, style = Type.heading, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Days(app, station, Modifier.fillMaxSize(), navigator, isAlone = false, programmes, onReady = { ready = if (it) station.id else null }) { runCatching { list.requestFocus() } }
            }
        }
    }
}

/** A station of the person's own is also under its country. */
private fun ReplaySection.line(station: ReplayStation) = "${country?.key ?: "mine"}:${station.id}"

@Composable
private fun Stations(sections: List<ReplaySection>, open: String?, modifier: Modifier, opened: FocusRequester? = null, onRest: (String) -> Unit = {}, onOpen: (String, ReplayStation) -> Unit) {
    val m = LocalMetrics.current
    PageScroll {
        LazyColumn(modifier, rememberLazyListState(), PaddingValues(start = m.margin - 8.dp, end = if (m.isPhone) m.margin - 8.dp else 8.dp, top = 4.dp, bottom = 32.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            sections.forEachIndexed { i, section ->
                item("title:${section.country?.key}") {
                    Text(section.country?.label() ?: stringResource(R.string.live_mine), Modifier.padding(start = 8.dp, top = if (i == 0) 0.dp else 14.dp, bottom = 6.dp).semantics { heading() }, style = Type.section)
                }
                itemsIndexed(section.stations, key = { _, it -> section.line(it) }) { n, station ->
                    val line = section.line(station)
                    val spot = (if (line == open && opened != null) Modifier.focusRequester(opened) else Modifier).onFocusChanged { if (it.isFocused) onRest(line) }
                    StationLine(station, line == open, spot.remembersFocus(line, first = i == 0 && n == 0)) { onOpen(line, station) }
                }
            }
        }
    }
}

@Composable
private fun StationLine(station: ReplayStation, isOpen: Boolean, spot: Modifier, onClick: () -> Unit) {
    val m = LocalMetrics.current
    Pressable(onClick, spot.fillMaxWidth().semantics { selected = isOpen }, RoundedCornerShape(12.dp), grows = false, outlined = false) { focused ->
        val lit = focused && m.isTv
        Row(Modifier.fillMaxWidth().background(if (lit) Color.White else if (isOpen) Palette.raised else Color.Transparent).padding(8.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            Logo(station.channel, null, if (m.isTv) 38.dp else 44.dp)
            Column(Modifier.weight(1f), Arrangement.spacedBy(1.dp)) {
                Text(if (station.days > 1) stringResource(R.string.replay_days, station.days) else stringResource(R.string.replay_one_day), color = if (lit) SOFT_ON_WHITE else Palette.secondary, style = Type.note, maxLines = 1)
                Text(station.name, color = if (lit) Palette.onWhite else Palette.text, style = Type.card, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

private val SOFT_ON_WHITE = Color(0xFF55555B)

private sealed interface Kept {
    data object Reading : Kept
    data object Failed : Kept
    class Read(val listing: ReplayListing) : Kept
}

/**
 * The days a station kept, as chips, and the programmes of the one picked. A press plays; a long one says more.
 * The day stays from one station to the next: the same evening elsewhere is a usual thing to look for.
 */
@Composable
private fun Days(app: TribuneApp, station: ReplayStation, modifier: Modifier, navigator: Navigator, isAlone: Boolean, programmes: FocusRequester? = null, onReady: (Boolean) -> Unit = {}, onRetry: () -> Unit = {}) {
    val m = LocalMetrics.current
    val live = app.live
    val state by live.state.collectAsStateWithLifecycle()
    val now by rememberNow()
    var attempt by remember { mutableIntStateOf(0) }
    var picked by rememberSaveable { mutableStateOf<String?>(null) }
    val kept by key(station.id, attempt) {
        produceState<Kept>(live.knownPast(station)?.let(Kept::Read) ?: Kept.Reading, state.guide) {
            // The guide that came in meanwhile may know what nothing said before.
            value = try { Kept.Read(live.past(station)) } catch (e: CancellationException) { throw e } catch (_: Exception) { Kept.Failed }
        }
    }
    val listing = (kept as? Kept.Read)?.listing
    LaunchedEffect(kept) { onReady(kept is Kept.Failed || listing?.days?.isNotEmpty() == true) }
    var asked by remember { mutableStateOf<Programme?>(null) }
    val inset = if (isAlone) m.margin else 8.dp
    if (listing == null) return Box(modifier, Alignment.Center) {
        if (kept is Kept.Failed) Message(stringResource(R.string.replay_failed), (if (programmes != null) Modifier.focusRequester(programmes) else Modifier).focusGroup(), stringResource(R.string.retry)) { onRetry(); attempt++ } else Waiting()
    }
    if (listing.days.isEmpty()) return Box(modifier, Alignment.Center) { Message(stringResource(R.string.replay_unknown)) }
    val channel = listing.channel
    val day = listing.days.firstOrNull { "${it.date}" == picked } ?: listing.days.first()
    Column(modifier, Arrangement.spacedBy(8.dp)) {
        Shelf(gap = 8.dp, vertical = 0.dp, inset = inset, opensLeft = !isAlone) {
            items(listing.days, key = { "${it.date}" }) { Chip(dayTitle(it.date), it == day, { picked = "${it.date}" }, Modifier.remembersFocus("day:${it.date}")) }
        }
        PageScroll {
            // Another day or channel starts from its top.
            key(channel.id, day.date) {
                // Where the remote was, or the first.
                var last by rememberSaveable { mutableLongStateOf(0) }
                val back = day.programmes.firstOrNull { it.start == last } ?: day.programmes.first()
                LazyColumn(Modifier.fillMaxSize(), rememberLazyListState(), PaddingValues(inset - 8.dp, 4.dp, if (isAlone) inset - 8.dp else m.margin - 8.dp, 32.dp), verticalArrangement = Arrangement.spacedBy(if (m.isTv) 6.dp else 4.dp)) {
                    itemsIndexed(day.programmes, key = { _, it -> it.start }) { i, programme ->
                        val spot = (if (programme == back && programmes != null) Modifier.focusRequester(programmes) else Modifier).onFocusChanged { if (it.isFocused) last = programme.start }
                        ReplayLine(programme, programme.isOn(now), spot.remembersFocus("at:${programme.start}", first = isAlone && i == 0), { asked = programme }) {
                            navigator.open(Page.Play("${ReplayId(channel.id, programme.start, programme.stop, programme.title)}"))
                        }
                    }
                }
            }
        }
    }
    asked?.let { p ->
        ProgrammeSheet(app, channel, p, onClose = { asked = null }, onRecord = { asked = null; navigator.open(Page.Watch(channel.id, channel.group ?: EVERY_CHANNEL)) }, onReplay = { asked = null; navigator.open(Page.Play("$it")) }) {
            asked = null; navigator.open(Page.Watch(channel.id, channel.group ?: EVERY_CHANNEL))
        }
    }
}

@Composable
private fun dayTitle(date: LocalDate): String {
    val today = LocalDate.now()
    return when (date) {
        today -> stringResource(R.string.today)
        today.minusDays(1) -> stringResource(R.string.replay_yesterday)
        else -> dayName(date.atTime(12, 0).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli())
    }
}

@Composable
private fun ReplayLine(programme: Programme, isOn: Boolean, spot: Modifier, onLong: () -> Unit, onClick: () -> Unit) {
    val m = LocalMetrics.current
    val again = stringResource(if (isOn) R.string.live_from_start else R.string.sport_again)
    Pressable(onClick, spot.fillMaxWidth(), RoundedCornerShape(12.dp), grows = false, outlined = false, onLongClick = onLong) { focused ->
        val lit = focused && m.isTv
        val ink = if (lit) Palette.onWhite else Palette.text
        val soft = if (lit) SOFT_ON_WHITE else Palette.secondary
        Row(Modifier.fillMaxWidth().background(if (lit) Color.White else if (m.isTv) Palette.surface else Color.Transparent).heightIn(min = 66.dp).padding(horizontal = if (m.isTv) 12.dp else 8.dp, vertical = 6.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            Text(hour(programme.start), Modifier.width(if (m.isTv) 46.dp else 52.dp), soft, style = Type.label, maxLines = 1)
            Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
                Text(programme.title, color = ink, style = Type.programme, maxLines = if (m.isPhone) 2 else 1, overflow = TextOverflow.Ellipsis)
                if (isOn) Text(stringResource(R.string.live_until, hour(programme.stop)), color = soft, style = Type.note)
                (programme.about ?: programme.subtitle)?.let { Text(it, color = soft, style = Type.note, maxLines = if (m.isTv && isOn) 1 else 2, overflow = TextOverflow.Ellipsis) }
            }
            if (isOn) LiveBadge()
            programme.picture?.let { WebPicture(it, Modifier.width(if (m.isPhone) 88.dp else 96.dp).aspectRatio(16f / 9f).clip(RoundedCornerShape(8.dp)).background(Palette.surface)) }
            Icon(if (isOn) Icons.history else Icons.play, again, Modifier.size(if (m.isTv) 18.dp else 22.dp), ink)
        }
    }
}
