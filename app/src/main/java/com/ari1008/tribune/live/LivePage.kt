// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil3.compose.SubcomposeAsyncImage
import coil3.request.ImageRequest
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.locks.LockedFolders
import com.ari1008.tribune.recording.RecordSheet
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.Form
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalFocusMemory
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.MainHeader
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageScroll
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.ProgressLine
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Shelf
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.glassOver
import com.ari1008.tribune.ui.remembersFocus
import com.ari1008.tribune.ui.underBar
import java.util.Date
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** What a page of channels shows: a folder of the subscription, or one of these. */
const val EVERY_CHANNEL = ""
const val MY_CHANNELS = "\u2605"
/** Before the id of a list the person made, and before the code of a country. */
const val LIST_MARK = "\u2605l:"
const val COUNTRY_MARK = "\u2605c:"
/** Every station the guide says something of at this moment. */
const val ON_NOW = "\u2605n"

fun LiveState.inGroup(group: String): List<Channel> = when (group) {
    EVERY_CHANNEL -> channels
    MY_CHANNELS -> channels.filter { it.id in favorites }
    else -> when {
        group.startsWith(LIST_MARK) -> {
            val wanted = choices.lists.firstOrNull { it.id == group.removePrefix(LIST_MARK) }?.channels.orEmpty()
            val ids = wanted.toHashSet()
            val found = channels.filter { it.id in ids }.associateBy { it.id }
            wanted.mapNotNull(found::get)
        }
        group.startsWith(COUNTRY_MARK) -> lineup?.channels(group.removePrefix(COUNTRY_MARK)).orEmpty()
        else -> channels.filter { it.group == group }
    }
}

/** The channels of [group], in the order a page shows them. */
fun LiveTv.listed(group: String): List<Channel> = if (group == ON_NOW) onNow else state.value.inGroup(group)

/** Whether [group] still exists. A country is not known to be gone before they were read. */
fun LiveState.has(group: String): Boolean = when {
    group == EVERY_CHANNEL || group == ON_NOW -> true
    group == MY_CHANNELS -> favorites.isNotEmpty()
    group.startsWith(LIST_MARK) -> choices.lists.any { LIST_MARK + it.id == group }
    group.startsWith(COUNTRY_MARK) -> lineup == null || lineup.countries.any { COUNTRY_MARK + it.key == group }
    else -> group in groups
}

@Composable
internal fun Country.label(): String {
    val name = name(LocalConfiguration.current.locales[0]) ?: return stringResource(R.string.live_no_country)
    return "$flag $name"
}

/** The time, moving twice a minute. */
@Composable
fun rememberNow(): State<Long> = produceState(System.currentTimeMillis()) { while (true) { delay(30_000); value = System.currentTimeMillis() } }

@Composable
fun rememberProgrammes(live: LiveTv, channel: Channel?, guide: Int): List<Programme> {
    val programmes by produceState(channel?.let(live::known).orEmpty(), channel, guide) { value = if (channel == null) emptyList() else live.programmes(channel) }
    return programmes
}

@Composable
fun hour(time: Long): String {
    val context = LocalContext.current
    // As the device writes it, 24 hours or not.
    return android.text.format.DateFormat.getTimeFormat(context).format(Date(time))
}

/** The day and its number, as in "Monday 29". */
fun dayName(time: Long): String = android.text.format.DateFormat.format("EEEE d", Date(time)).toString().replaceFirstChar { it.uppercase() }

@Composable
fun LivePage(app: TribuneApp, navigator: Navigator) {
    val live = app.live
    val state by live.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { live.open() }
    when {
        !state.opened -> Waiting()
        // With its own memory, so that the remote lands on the first channel once they are read.
        state.source == null -> CompositionLocalProvider(LocalFocusMemory provides remember { mutableStateOf(null) }) { AddSource(app, live) }
        state.channels.isEmpty() && state.error != null -> Message(explain(state.error!!), action = stringResource(R.string.retry), onAction = live::refresh)
        state.channels.isEmpty() -> Waiting()
        else -> LiveContent(app, live, state, navigator)
    }
}

@Composable
private fun LiveContent(app: TribuneApp, live: LiveTv, state: LiveState, navigator: Navigator) {
    val m = LocalMetrics.current
    // A remote starts on something it can open.
    var group by rememberSaveable { mutableStateOf(if (state.favorites.isEmpty() && m.isTv) EVERY_CHANNEL else MY_CHANNELS) }
    var asGuide by rememberSaveable { mutableStateOf(false) }
    var choosing by rememberSaveable { mutableStateOf(false) }
    // A folder the list no longer has must not leave an empty page.
    val shown = if (state.has(group) || group == MY_CHANNELS && !m.isTv) group else if (m.isTv) EVERY_CHANNEL else MY_CHANNELS
    val inside = if (asGuide && (shown == ON_NOW || shown == MY_CHANNELS && state.favorites.isEmpty())) EVERY_CHANNEL else shown
    val now by rememberNow()
    val onNow by produceState(live.onNow, state.channels, state.guide, inside == ON_NOW, now / 60_000) { if (inside == ON_NOW) value = live.readOnNow() }
    val channels = remember(state.channels, inside, if (inside == MY_CHANNELS) state.favorites else null, state.choices.lists, state.lineup, if (inside == ON_NOW) onNow else null) { if (inside == ON_NOW) onNow else state.inGroup(inside) }
    LaunchedEffect(state.channels) { live.readCountries() }
    LaunchedEffect(channels) { delay(1_500); live.looksAt(channels) }
    val hasReplay = remember(state.channels) { state.channels.any { it.archive != null } }
    var held by remember { mutableStateOf<Channel?>(null) }
    var heldScope by remember { mutableStateOf<String?>(null) }
    val locked by app.folderLock.state.collectAsStateWithLifecycle()
    held?.let { c -> ChannelSheet(app, navigator, state.channels.firstOrNull { it.id == c.id } ?: c, inside, channels) { held = null } }
    heldScope?.let { ScopeSheet(app, navigator, it) { heldScope = null } }

    if (choosing) {
        BackHandler { choosing = false }
        Folders(app, state, navigator, locked, onHold = { heldScope = it }, onHoldChannel = { held = it }, onPick = { group = it; choosing = false })
        return
    }
    BackHandler(asGuide) { asGuide = false }
    val watch = { channel: Channel -> navigator.open(Page.Watch(channel.id, inside)) }
    Column(Modifier.fillMaxSize().underBar()) {
        if (asGuide) {
            // My channels, or all of them.
            val star = @Composable { RoundButton(if (inside == MY_CHANNELS) Icons.star else Icons.starOutline, stringResource(if (inside == MY_CHANNELS) R.string.live_every else R.string.live_mine), { group = if (inside == MY_CHANNELS) EVERY_CHANNEL else MY_CHANNELS }) }
            if (m.isPhone) Row(Modifier.fillMaxWidth().padding(horizontal = m.margin), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                RoundButton(Icons.back, stringResource(R.string.back), { asGuide = false })
                Text(stringResource(R.string.live_guide), Modifier.weight(1f), style = Type.page)
                RoundButton(Icons.search, stringResource(R.string.live_find), { choosing = true })
                if (state.favorites.isNotEmpty()) star()
            }
            Notice(state)
            Guide(app, live, state, channels, { navigator.open(Page.Play("$it")) }, watch) {
                if (!m.isPhone) {
                    item("back") { RoundButton(Icons.back, stringResource(R.string.back), { asGuide = false }) }
                    item("find") { RoundButton(Icons.search, stringResource(R.string.live_find), { choosing = true }) }
                    if (state.favorites.isNotEmpty()) item("star") { star() }
                }
            }
            return@Column
        }
        val folders = @Composable { RoundButton(Icons.folder, stringResource(R.string.live_folders_lists), { choosing = true }) }
        val guide = @Composable { RoundButton(Icons.calendar, stringResource(R.string.live_guide), { asGuide = true }) }
        if (m.isPhone) MainHeader(app, navigator, stringResource(R.string.tab_live), Modifier.padding(bottom = 12.dp)) { folders(); guide() }
        // A new list or a folder kept at the front comes before what is in sight: back to the start to show it.
        key(state.choices.lists.size, state.choices.pins.size) {
            Shelf(gap = 8.dp, vertical = 0.dp) {
                if (!m.isPhone) {
                    item("folders") { folders() }
                    item("guide") { guide() }
                    if (state.allowsMultiview) item("multiview") { RoundButton(Icons.tiles, stringResource(R.string.multiview), { navigator.open(Page.Multiview()) }, Modifier.remembersFocus("multiview")) }
                }
                if (state.favorites.isNotEmpty() || !m.isTv) item("mine") { Chip(stringResource(R.string.live_mine), shown == MY_CHANNELS, { group = MY_CHANNELS }) }
                item("sport") { Chip(stringResource(R.string.sport), false, { navigator.open(Page.Sport) }, Modifier.remembersFocus("sport")) }
                if (hasReplay) item("replay") { Chip(stringResource(R.string.live_catch_up), false, { navigator.open(Page.Replay) }, Modifier.remembersFocus("replay")) }
                // The nearest countries: the others are a press away.
                val near = state.lineup?.countries.orEmpty().filter { it.code != null }.take(NEAR)
                items(near, key = { "c:${it.key}" }) { c -> Chip(c.label(), shown == COUNTRY_MARK + c.key, { group = COUNTRY_MARK + c.key }) }
                if (state.lineup?.countries.orEmpty().size > NEAR) item("countries") { Chip(stringResource(R.string.live_countries), false, { choosing = true }) }
                item("now") { Chip(stringResource(R.string.live_on_now), shown == ON_NOW, { group = ON_NOW }) }
                items(state.choices.lists, key = { "l:${it.id}" }) { list -> val scope = LIST_MARK + list.id; Chip(list.name, shown == scope, { group = scope }, onLong = { heldScope = scope }) }
                val pinned = state.choices.pins.filter { it in state.groups }
                items(pinned, key = { "p:$it" }) { Chip(it, shown == it, { group = it }, icon = Icons.star, onLong = { heldScope = it }) }
                // What was chosen in the folders, when no chip above is for it.
                if (shown == EVERY_CHANNEL) item("every") { Chip(stringResource(R.string.live_every), true, {}) }
                else if (shown.startsWith(COUNTRY_MARK)) state.lineup?.countries?.firstOrNull { COUNTRY_MARK + it.key == shown && it !in near }?.let { c -> item("chosen") { Chip(c.label(), true, {}) } }
                else if (!shown.startsWith("\u2605") && shown !in pinned) item("chosen") { Chip(shown, true, {}, onLong = { heldScope = shown }) }
            }
        }
        Notice(state)
        when {
            m.isPhone && shown == MY_CHANNELS -> LiveHome(app, live, state, navigator, { held = it }, { group = it })
            channels.isEmpty() -> if (shown == MY_CHANNELS) Message(stringResource(R.string.no_favorites_hint), action = stringResource(R.string.live_every), icon = null) { group = EVERY_CHANNEL }
                else if (shown == ON_NOW && live.onNow.isEmpty() && state.reading != null) Waiting() else Message(stringResource(R.string.live_no_channel))
            m.isPhone -> ChannelList(live, state, channels, shown, null, Modifier.fillMaxSize(), {}, { held = it }, watch)
            else -> {
                var over by remember(shown) { mutableStateOf<Channel?>(null) }
                val beside = over?.let { o -> channels.firstOrNull { it.id == o.id } } ?: channels.first()
                val wide = LocalConfiguration.current.screenWidthDp.dp
                Row(Modifier.fillMaxSize()) {
                    // A finger shows a channel before it watches it; a remote does so by moving.
                    ChannelList(live, state, channels, shown, beside.takeIf { !m.isTv }, Modifier.width(minOf(420.dp, wide * 0.44f)).fillMaxHeight(), { over = it }, { held = it }) { if (m.isTv || it.id == beside.id) watch(it) else over = it }
                    Preview(app, live, state, beside, Modifier.weight(1f).fillMaxHeight(), { navigator.open(Page.Play("$it")) }, watch)
                }
            }
        }
    }
}
private const val NEAR = 3

/** Live TV as a phone opens on it: one programme large, the person's channels, the sport on now and the evening. */
@Composable
private fun LiveHome(app: TribuneApp, live: LiveTv, state: LiveState, navigator: Navigator, onHold: (Channel) -> Unit, onScope: (String) -> Unit) {
    val m = LocalMetrics.current
    val now by rememberNow()
    val air by rememberOnAir(live, state, now)
    var ahead by remember { mutableStateOf<OnAir?>(null) }
    var recording by remember { mutableStateOf<OnAir?>(null) }
    val watch = { one: OnAir -> navigator.open(Page.Watch(one.channel.id, if (one.channel.id in state.favorites) MY_CHANNELS else one.channel.group ?: EVERY_CHANNEL)) }
    val open = { one: OnAir -> if (one.programme == null || one.programme.isOn(System.currentTimeMillis())) watch(one) else ahead = one }
    val lists by produceState(emptyList<Pair<ChannelList, List<OnAir>>>(), state.choices.lists, state.channels, state.guide, now / 60_000) {
        value = state.choices.lists.map { list -> list to state.inGroup(LIST_MARK + list.id).filter(live::isPresentable).take(30).map { c -> OnAir(c, live.programmes(c).firstOrNull { it.isOn(System.currentTimeMillis()) }) } }.filter { it.second.isNotEmpty() }
    }
    LazyColumn(Modifier.fillMaxSize(), rememberLazyListState(), PaddingValues(top = 14.dp, bottom = 24.dp)) {
        air?.featured?.let { one -> item("featured") { Featured(one, now, Modifier.padding(horizontal = m.margin), { onHold(one.channel) }) { watch(one) } } }
        if (state.favorites.isEmpty()) item("none") {
            Column(Modifier.padding(horizontal = m.margin).padding(top = m.rowGap), Arrangement.spacedBy(12.dp)) {
                Text(stringResource(R.string.no_favorites), style = Type.section)
                Text(stringResource(R.string.no_favorites_hint), color = Palette.secondary, style = Type.detail)
                ActionButton(stringResource(R.string.live_every), { onScope(EVERY_CHANNEL) })
            }
        } else air?.mine?.takeIf { it.isNotEmpty() }?.let { all -> item("mine") { RingRow("live-mine", stringResource(R.string.live_mine), all, now, onHold = onHold, onOpen = open) } }
        items(lists, key = { "list:${it.first.id}" }) { (list, all) -> RingRow("list-${list.id}", list.name, all, now, { onScope(LIST_MARK + list.id) }, onHold, open) }
        air?.sport?.takeIf { it.isNotEmpty() }?.let { all -> item("sport") { OnAirRow("live-sport", stringResource(R.string.live_sport), all, now, { navigator.open(Page.Sport) }, onHold, open) } }
        air?.tonight?.takeIf { it.isNotEmpty() }?.let { all -> item("tonight") { OnAirRow("live-tonight", stringResource(R.string.live_tonight_plain), all, now, null, onHold, open) } }
    }
    ahead?.let { one -> ProgrammeSheet(app, one.channel, one.programme!!, { ahead = null }, { ahead = null; recording = one }, { ahead = null; navigator.open(Page.Play("$it")) }) { ahead = null; watch(one) } }
    recording?.let { one -> RecordSheet(app, one.channel, one.programme, onClose = { recording = null }) }
}

@Composable
private fun Featured(one: OnAir, now: Long, modifier: Modifier, onHold: () -> Unit, onWatch: () -> Unit) {
    val on = one.programme
    Box(modifier.fillMaxWidth().aspectRatio(0.95f).clip(RoundedCornerShape(20.dp)).background(Palette.surface).combinedClickable(onLongClick = onHold, onClick = onWatch)) {
        if (on?.picture != null) WebPicture(on.picture, Modifier.fillMaxSize())
        LiveBadge(Modifier.align(Alignment.TopStart).padding(14.dp))
        Column(Modifier.align(Alignment.BottomStart).padding(10.dp).fillMaxWidth().glassOver(RoundedCornerShape(18.dp)).padding(14.dp), Arrangement.spacedBy(12.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Logo(one.channel, on?.progress(now), 52.dp)
                Column {
                    Text(on?.title ?: one.channel.title, style = Type.heading, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    if (on != null) Text("${one.channel.title} · ${stringResource(R.string.live_until, hour(on.stop))}", style = Type.detail, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
            if (on != null) ProgressLine(on.progress(now), Modifier.clip(CircleShape))
            ActionButton(stringResource(R.string.watch), onWatch, Modifier.fillMaxWidth(), Icons.play, main = true)
        }
    }
}

/** What is being read, or why the guide is missing, in one quiet line. */
@Composable
private fun Notice(state: LiveState) {
    val text = when {
        state.reading == Reading.CHANNELS -> stringResource(R.string.live_reading_channels)
        state.reading == Reading.GUIDE -> stringResource(R.string.live_reading_guide)
        state.error != null -> stringResource(R.string.live_old_list)
        state.guideError != null -> stringResource(R.string.live_no_guide)
        else -> null
    }
    if (text != null) Text(text, Modifier.padding(horizontal = LocalMetrics.current.margin).padding(top = 8.dp), Palette.secondary, style = Type.small)
}

@OptIn(ExperimentalComposeUiApi::class)
@Composable
private fun ChannelList(live: LiveTv, state: LiveState, channels: List<Channel>, key: String, chosen: Channel?, modifier: Modifier, onOver: (Channel) -> Unit, onHold: (Channel) -> Unit, onWatch: (Channel) -> Unit) {
    val m = LocalMetrics.current
    val now by rememberNow()
    val list = rememberSaveable(key, saver = androidx.compose.foundation.lazy.LazyListState.Saver) { androidx.compose.foundation.lazy.LazyListState() }
    PageScroll {
        LazyColumn(if (m.isTv) modifier.focusRestorer() else modifier, list, PaddingValues(start = m.margin - 8.dp, end = if (m.isPhone) m.margin - 8.dp else 8.dp, top = 10.dp, bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            itemsIndexed(channels, key = { _, it -> it.id }) { i, channel ->
                val spot = Modifier.remembersFocus("channel:${channel.id}", first = i == 0).onFocusChanged { if (it.isFocused) onOver(channel) }
                ChannelLine(live, state, channel, now, spot, channel.id == chosen?.id, onLong = { onHold(channel) }) { onWatch(channel) }
            }
        }
    }
}

@Composable
private fun ChannelLine(live: LiveTv, state: LiveState, channel: Channel, now: Long, spot: Modifier, isChosen: Boolean = false, onLong: () -> Unit, onClick: () -> Unit) {
    val m = LocalMetrics.current
    val on = rememberProgrammes(live, channel, state.guide).firstOrNull { it.isOn(now) }
    Pressable(onClick, spot.fillMaxWidth().semantics { selected = isChosen }, RoundedCornerShape(12.dp), grows = false, outlined = false, onLongClick = onLong) { focused ->
        val lit = focused && m.isTv
        val ink = if (lit) Palette.onWhite else Palette.text
        val soft = if (lit) Color(0xFF55555B) else Palette.secondary
        Row(Modifier.fillMaxWidth().background(if (lit) Color.White else if (isChosen) Palette.chosen else Color.Transparent).padding(8.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            when {
                m.isTv -> Logo(channel, on?.progress(now), 38.dp)
                on?.picture != null -> Box(Modifier.width(if (m.isPhone) 156.dp else 112.dp).aspectRatio(16f / 9f)) {
                    WebPicture(on.picture, Modifier.fillMaxSize().clip(RoundedCornerShape(10.dp)).background(Palette.surface))
                    if (m.isPhone) Logo(channel, on.progress(now), 46.dp, Modifier.align(Alignment.BottomStart).padding(6.dp))
                }
                m.isPhone -> Logo(channel, on?.progress(now), 48.dp)
            }
            Column(Modifier.weight(1f), Arrangement.spacedBy(1.dp)) {
                Text(channel.title, color = if (on != null) soft else ink, style = if (on != null) Type.note else Type.card, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (on != null) {
                    Text(on.title, color = ink, style = Type.card, fontWeight = FontWeight.Bold, maxLines = if (m.isPhone) 2 else 1, overflow = TextOverflow.Ellipsis)
                    if (!m.isTv) Text(stringResource(R.string.live_until, hour(on.stop)), color = soft, style = Type.note)
                }
            }
            if (channel.id in state.favorites && !m.isTv) Icon(Icons.star, stringResource(R.string.live_mine), Modifier.size(16.dp), soft)
            if (m.isTv && on != null) Text(hour(on.stop), color = soft, style = Type.note)
            if (!m.isTv && !m.isPhone) Logo(channel, on?.progress(now), 44.dp)
        }
    }
}

/** The channel's logo on a white disc, inside a ring that shows how far its programme is. */
@Composable
fun Logo(channel: Channel, progress: Float?, size: Dp, modifier: Modifier = Modifier) {
    Box(
        modifier.size(size).drawBehind {
            val line = 3.dp.toPx()
            val box = Size(this.size.width - line, this.size.height - line)
            val stroke = Stroke(line, cap = StrokeCap.Round)
            drawArc(Palette.track, 0f, 360f, false, Offset(line / 2, line / 2), box, style = stroke)
            if (progress != null) drawArc(Palette.progress, -90f, 360f * progress, false, Offset(line / 2, line / 2), box, style = stroke)
        }.padding(4.dp).background(Color.White, CircleShape),
        Alignment.Center,
    ) {
        val initials = @Composable { Text(channel.title.filter { it.isLetterOrDigit() || it == '+' }.take(3).uppercase(), color = Palette.onWhite, style = Type.small, fontSize = 11.sp, maxLines = 1, softWrap = false) }
        if (channel.logo == null) initials()
        else SubcomposeAsyncImage(
            ImageRequest.Builder(LocalContext.current).data(channel.logo).size(160).build(), null, Modifier.fillMaxSize().padding(size / 9),
            contentScale = ContentScale.Fit, error = { Box(Modifier.fillMaxSize(), Alignment.Center) { initials() } },
        )
    }
}

/** A picture from the guide, which comes from anywhere at any size. */
@Composable
fun WebPicture(address: String?, modifier: Modifier) {
    if (address == null) Box(modifier)
    else coil3.compose.AsyncImage(ImageRequest.Builder(LocalContext.current).data(address).size(960, 540).build(), null, modifier, contentScale = ContentScale.Crop)
}

@Composable
fun LiveBadge(modifier: Modifier = Modifier) {
    Text(stringResource(R.string.live_badge), modifier.background(Palette.live, RoundedCornerShape(6.dp)).padding(horizontal = 8.dp, vertical = 3.dp), Color.White, style = Type.small)
}

/** Beside the list on a wide screen. Only words and a picture of the guide: opening the channel would take the subscription's stream. */
@Composable
private fun Preview(app: TribuneApp, live: LiveTv, state: LiveState, channel: Channel, modifier: Modifier, onReplay: (ReplayId) -> Unit, onWatch: (Channel) -> Unit) {
    val m = LocalMetrics.current
    val now by rememberNow()
    val programmes = rememberProgrammes(live, channel, state.guide)
    val on = programmes.firstOrNull { it.isOn(now) }
    val next = programmes.filter { it.start > now }.take(3)
    var ahead by remember { mutableStateOf<Programme?>(null) }
    var recording by remember { mutableStateOf<Pair<Channel, Programme?>?>(null) }
    val starred = channel.id in state.favorites
    LazyColumn(modifier.navigationBarsPadding(), rememberLazyListState(), PaddingValues(start = 20.dp, end = m.margin, top = 10.dp, bottom = 20.dp)) {
        item("now") {
            // The buttons below stay in sight on a tablet held sideways.
            val tall = LocalConfiguration.current.screenHeightDp.dp * 0.42f
            BoxWithConstraints { Box(Modifier.fillMaxWidth().height(if (m.isTv) maxWidth / 2.6f else minOf(maxWidth * 9 / 16, tall)).clip(RoundedCornerShape(16.dp)).background(Palette.surface)) {
                if (on?.picture != null) WebPicture(on.picture, Modifier.fillMaxSize()) else Logo(channel, on?.progress(now), 84.dp, Modifier.align(Alignment.Center))
                LiveBadge(Modifier.align(Alignment.TopStart).padding(12.dp))
            } }
        }
        item("words") {
            Column(Modifier.padding(top = if (m.isTv) 10.dp else 16.dp), Arrangement.spacedBy(if (m.isTv) 6.dp else 10.dp)) {
                Text(on?.title ?: channel.title, style = Type.heading, maxLines = if (m.isTv) 1 else 2, overflow = TextOverflow.Ellipsis)
                if (on != null) {
                    Text("${channel.title} · ${stringResource(R.string.live_from_to, hour(on.start), hour(on.stop))}", color = Palette.secondary, style = Type.detail, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    ProgressLine(on.progress(now), Modifier.clip(CircleShape))
                } else Text(stringResource(R.string.live_no_programme), color = Palette.secondary, style = Type.detail)
                Row(Modifier.padding(vertical = if (m.isTv) 2.dp else 4.dp), Arrangement.spacedBy(10.dp)) {
                    ActionButton(stringResource(R.string.watch), { onWatch(channel) }, icon = Icons.play, main = true)
                    ActionButton(stringResource(R.string.record), { recording = channel to on }, icon = Icons.record)
                    ActionButton(stringResource(R.string.favorite), { live.toggleFavorite(channel) }, Modifier.semantics { selected = starred }, if (starred) Icons.star else Icons.starOutline)
                }
                on?.about?.let { Text(it, style = Type.detail, maxLines = if (m.isTv) 2 else 5, overflow = TextOverflow.Ellipsis) }
            }
        }
        if (next.isNotEmpty()) item("next") {
            Text(stringResource(R.string.live_next_on, channel.title), Modifier.padding(top = if (m.isTv) 14.dp else 24.dp, bottom = 10.dp), style = Type.section, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp)) {
                next.forEach { programme ->
                    Column(Modifier.weight(1f)) {
                        Pressable({ ahead = programme }, Modifier.fillMaxWidth().aspectRatio(16f / 9f), label = "${programme.title}, ${hour(programme.start)}") {
                            Box(Modifier.fillMaxSize().background(Palette.surface))
                            if (programme.picture != null) WebPicture(programme.picture, Modifier.fillMaxSize()) else Logo(channel, null, 40.dp, Modifier.align(Alignment.Center))
                        }
                        Text(hour(programme.start), Modifier.padding(top = 6.dp), Palette.secondary, style = Type.note)
                        Text(programme.title, style = Type.card, maxLines = if (m.isTv) 1 else 2, overflow = TextOverflow.Ellipsis)
                    }
                }
                repeat(3 - next.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
    ahead?.let { p -> ProgrammeSheet(app, channel, p, { ahead = null }, { ahead = null; recording = channel to p }, { ahead = null; onReplay(it) }) { ahead = null; onWatch(channel) } }
    recording?.let { (c, p) -> RecordSheet(app, c, p, onClose = { recording = null }) }
}

/** Every folder in one list, and any channel by its name. A subscription can have hundreds of the first and 50,000 of the second. */
@Composable
private fun Folders(app: TribuneApp, state: LiveState, navigator: Navigator, locked: LockedFolders, onHold: (String) -> Unit, onHoldChannel: (Channel) -> Unit, onPick: (String) -> Unit) {
    val m = LocalMetrics.current
    val live = app.live
    var text by rememberSaveable { mutableStateOf("") }
    val names = remember(state.channels) { arrayOfNulls<String>(state.channels.size) }
    val found by produceState<List<Channel>>(emptyList(), text, state.channels) {
        val asked = plain(text.trim())
        if (asked.length < 2) { value = emptyList(); return@produceState }
        delay(200)
        value = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) {
            val words = asked.split(' ')
            // Kept from one letter to the next.
            state.channels.filterIndexed { i, c -> val name = names[i] ?: plain(if (c.isRenamed) "${c.name} ${c.provided}" else c.name).also { names[i] = it }; words.all(name::contains) }.take(200)
        }
    }
    val now by rememberNow()
    Column(Modifier.fillMaxSize().underBar().imePadding(), Arrangement.spacedBy(8.dp)) {
        Field(text, { text = it }, stringResource(R.string.live_find_hint), KeyboardType.Text, modifier = Modifier.padding(horizontal = m.margin).widthIn(max = 620.dp), last = true)
        PageScroll {
            LazyColumn(Modifier.fillMaxSize(), rememberLazyListState(), PaddingValues(horizontal = m.margin - 8.dp, vertical = 8.dp)) {
                if (text.trim().length >= 2) {
                    if (found.isEmpty()) item { Text(stringResource(R.string.nothing_found, text.trim()), Modifier.padding(8.dp), Palette.secondary) }
                    items(found, key = { it.id }) { channel ->
                        ChannelLine(live, state, channel, now, Modifier, onLong = { onHoldChannel(channel) }) { navigator.open(Page.Watch(channel.id, channel.group ?: EVERY_CHANNEL)) }
                    }
                } else {
                    item("recordings") { FolderLine(stringResource(R.string.recordings), null) { navigator.open(Page.Recordings) } }
                    item("every") { FolderLine(stringResource(R.string.live_every), state.channels.size, takesFocus = true) { onPick(EVERY_CHANNEL) } }
                    items(state.choices.lists, key = { "l:${it.id}" }) { list -> FolderLine(list.name, list.channels.size, { onHold(LIST_MARK + list.id) }) { onPick(LIST_MARK + list.id) } }
                    val countries = state.lineup?.countries.orEmpty()
                    if (countries.any { it.code != null }) {
                        item("countries") { Text(stringResource(R.string.live_countries), Modifier.padding(8.dp), style = Type.section) }
                        items(countries, key = { "c:${it.key}" }) { c -> FolderLine(c.label(), c.stations.size) { onPick(COUNTRY_MARK + c.key) } }
                        item("folders") { Text(stringResource(R.string.live_folders), Modifier.padding(horizontal = 8.dp).padding(top = 18.dp, bottom = 8.dp), style = Type.section) }
                    }
                    if (locked.hidden.isNotEmpty() && app.people.state.value.childAge == null) item("locked") { FolderLine(stringResource(R.string.live_locked_folders), null) { navigator.open(Page.FolderCode()) } }
                    items(state.groups, key = { "f:$it" }) { name -> FolderLine(name, null, { onHold(name) }) { onPick(name) } }
                }
            }
        }
    }
}

@Composable
private fun FolderLine(name: String, count: Int?, onLong: (() -> Unit)? = null, takesFocus: Boolean = false, onClick: () -> Unit) {
    val isTv = LocalMetrics.current.isTv
    val spot = remember { FocusRequester() }
    if (takesFocus && isTv) LaunchedEffect(Unit) { runCatching { spot.requestFocus() } }
    Pressable(onClick, Modifier.fillMaxWidth().focusRequester(spot), grows = false, outlined = false, onLongClick = onLong) { focused ->
        val white = focused && isTv
        Row(Modifier.fillMaxWidth().background(if (white) Color.White else Color.Transparent).padding(horizontal = 8.dp, vertical = 13.dp), Arrangement.spacedBy(12.dp)) {
            Text(name, Modifier.weight(1f), if (white) Palette.onWhite else Palette.text, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (count != null) Text("$count", color = if (white) Palette.onWhite else Palette.secondary, style = Type.small)
        }
    }
}

@Composable
internal fun AddSource(app: TribuneApp, live: LiveTv) {
    var isXtream by rememberSaveable { mutableStateOf(true) }
    // Not saved by the system: a list's address often holds the login.
    var address by remember { mutableStateOf("") }
    var name by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var guide by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<Throwable?>(null) }
    val scope = rememberCoroutineScope()
    val pasted = isXtream && "username=" in address && "password=" in address
    val ready = !busy && address.isNotBlank() && (!isXtream || pasted || (name.isNotBlank() && password.isNotBlank()))
    // The servers that receive the TV themselves, which need nothing typed.
    val server by app.server.collectAsStateWithLifecycle()
    val receivers by produceState(emptyList<MediaServer>(), server) { value = server?.parts.orEmpty().filter { part -> try { part.channels?.areThere() == true } catch (_: ServerError) { false } } }
    fun take(source: () -> LiveSource?) {
        busy = true; error = null
        scope.launch {
            try { live.connect(source() ?: throw LiveError.NotAList()) } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e }
            busy = false
        }
    }
    fun submit() { if (ready) take { if (isXtream) LiveSource.xtream(address, name, password) else LiveSource.playlist(address, guide) } }
    Column(
        Modifier.fillMaxSize().underBar().imePadding().verticalScroll(rememberScrollState()).padding(horizontal = LocalMetrics.current.margin, vertical = 12.dp),
        Arrangement.spacedBy(10.dp), if (LocalMetrics.current.form == Form.PHONE) Alignment.Start else Alignment.CenterHorizontally,
    ) {
        Text(stringResource(R.string.live_add), style = Type.page)
        Text(stringResource(R.string.live_add_about), Modifier.widthIn(max = 480.dp), Palette.secondary)
        for (part in receivers) ActionButton(stringResource(R.string.live_from_server, server?.label(part).orEmpty()), { take { LiveSource.ofServer(part.owner) } }, Modifier.widthIn(max = 480.dp).fillMaxWidth().remembersFocus("server:${part.owner}"), Icons.live, enabled = !busy)
        Row(Modifier.padding(vertical = 6.dp), Arrangement.spacedBy(8.dp)) {
            Chip(stringResource(R.string.live_xtream), isXtream, { isXtream = true; error = null }, Modifier.remembersFocus("xtream", first = true))
            Chip(stringResource(R.string.live_m3u), !isXtream, { isXtream = false; error = null })
        }
        Column(Modifier.widthIn(max = 480.dp), Arrangement.spacedBy(10.dp)) {
            Field(address, { address = it }, stringResource(if (isXtream) R.string.live_field_panel else R.string.live_field_list), KeyboardType.Uri, last = pasted, onDone = ::submit)
            if (isXtream && !pasted) {
                Field(name, { name = it }, stringResource(R.string.field_username), KeyboardType.Text)
                Field(password, { password = it }, stringResource(R.string.field_password), KeyboardType.Password, last = true, onDone = ::submit)
            }
            if (!isXtream) Field(guide, { guide = it }, stringResource(R.string.live_field_guide), KeyboardType.Uri, last = true, onDone = ::submit)
            ActionButton(stringResource(if (busy) R.string.live_reading_channels else R.string.live_add_button), ::submit, Modifier.fillMaxWidth(), main = true, enabled = ready)
        }
        error?.let { Text(explain(it), Modifier.widthIn(max = 480.dp), Palette.error) }
    }
}
