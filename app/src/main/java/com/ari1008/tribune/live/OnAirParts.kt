// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import com.ari1008.tribune.ui.Hue
import com.ari1008.tribune.ui.GlassCard
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.ari1008.tribune.R
import com.ari1008.tribune.sport.BroadcastGuide
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.ProgressLine
import com.ari1008.tribune.ui.SectionTitle
import com.ari1008.tribune.ui.Shelf
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.remembersFocus
import com.ari1008.tribune.ui.shadeBottom

/** What live TV has to put forward now. */
class OnAirNow(val featured: OnAir?, val mine: List<OnAir>, val sport: List<OnAir>, val tonight: List<OnAir>)

/** The programmes of the person's own channels, asked again as they end. Reads the guide only: no channel is opened. */
@Composable
fun rememberMine(live: LiveTv, state: LiveState, now: Long): State<List<OnAir>?> {
    val channels = remember(state.channels, state.favorites) { state.inGroup(MY_CHANNELS).filter(live::isPresentable).take(30) }
    return produceState(null, channels, state.guide, now / 60_000) { value = channels.map { c -> OnAir(c, live.programmes(c).firstOrNull { it.isOn(System.currentTimeMillis()) }) } }
}

@Composable
fun rememberOnAir(live: LiveTv, state: LiveState, now: Long): State<OnAirNow?> {
    LaunchedEffect(state.channels) { live.readCountries() }
    return produceState(null, state.channels, state.favorites, state.lately, state.choices.lists, state.guide, now / 60_000) {
        val at = System.currentTimeMillis()
        suspend fun on(channel: Channel) = OnAir(channel, live.programmes(channel).firstOrNull { it.isOn(at) })
        val own = state.inGroup(MY_CHANNELS).filter(live::isPresentable)
        val mine = own.take(30).map { on(it) }
        val byId = state.channels.filter { it.id in state.lately }.associateBy { it.id }
        val lately = state.lately.mapNotNull(byId::get).filter(live::isPresentable).map { on(it) }
        val listed = state.choices.lists.flatMap { state.inGroup(LIST_MARK + it.id) }.filter(live::isPresentable)
        val evening = (own + listed).distinctBy { it.id }.take(60)
        val tonight = OnAirRules.tonight(evening.map { it to live.programmes(it) }, at)
        val featured = OnAirRules.featured(null, lately, mine)
        value = OnAirNow(featured, mine, value?.sport.orEmpty(), tonight)
        // Every station of the subscription: a moment longer, so it comes after.
        val countries = live.countries()
        val stations = BroadcastGuide.stations(state.channels.filter(live::isPresentable), countries)
        value = OnAirNow(featured, mine, OnAirRules.sport(live.airings(stations, at, at + 1) { it.isOn(at) }, state.favorites, countries, at), tonight)
    }
}

/** A programme on its picture, with its channel's logo in a corner. */
@Composable
fun OnAirCard(one: OnAir, now: Long, modifier: Modifier, spot: Modifier = Modifier, onLong: (() -> Unit)? = null, onClick: () -> Unit) {
    val m = LocalMetrics.current
    val on = one.programme
    val name = on?.title ?: one.channel.title
    val isNow = on?.isOn(now) == true
    Column(modifier) {
        Pressable(onClick, Modifier.fillMaxWidth().aspectRatio(16f / 9f).then(spot), label = "$name, ${one.channel.title}", onLongClick = onLong) {
            Box(Modifier.fillMaxSize().background(Palette.surface))
            if (on?.picture != null) WebPicture(on.picture, Modifier.fillMaxSize().shadeBottom(from = 0.6f))
            Logo(one.channel, if (isNow) on.progress(now) else null, if (m.isTv) 34.dp else 40.dp, if (on?.picture != null) Modifier.align(Alignment.BottomStart).padding(8.dp) else Modifier.align(Alignment.Center))
            if (isNow) ProgressLine(on.progress(now), Modifier.align(Alignment.BottomStart))
        }
        Spacer(Modifier.height(if (m.isTv) 10.dp else 8.dp))
        Text(name, style = Type.card, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(if (on == null || isNow) one.channel.title else "${one.channel.title} · ${hour(on.start)}", color = Palette.secondary, style = Type.note, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
fun OnAirRow(id: String, heading: String, all: List<OnAir>, now: Long, onAll: (() -> Unit)? = null, onHold: ((Channel) -> Unit)? = null, onOpen: (OnAir) -> Unit) {
    val m = LocalMetrics.current
    GlassCard {
        SectionTitle(heading, hue = Hue.LIVE, onAll = onAll)
        Shelf { items(all, key = { it.channel.id }) { one -> OnAirCard(one, now, Modifier.width(m.wideCard), Modifier.remembersFocus("$id:${one.channel.id}"), onHold?.let { { it(one.channel) } }) { onOpen(one) } } }
    }
}

/** The person's channels as rings, one press away. */
@Composable
fun RingRow(id: String, heading: String, all: List<OnAir>, now: Long, onAll: (() -> Unit)? = null, onHold: (Channel) -> Unit, onOpen: (OnAir) -> Unit) {
    val size: Dp = 72.dp
    GlassCard {
        SectionTitle(heading, hue = Hue.LIVE, onAll = onAll)
        Shelf(gap = 12.dp) {
            items(all, key = { it.channel.id }) { one ->
                Column(Modifier.width(size + 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Pressable({ onOpen(one) }, Modifier.remembersFocus("$id:${one.channel.id}"), CircleShape, label = listOfNotNull(one.channel.title, one.programme?.title).joinToString(", "), onLongClick = { onHold(one.channel) }) { Logo(one.channel, one.programme?.progress(now), size) }
                    Text(one.channel.title, Modifier.padding(top = 6.dp), style = Type.note, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
                }
            }
        }
    }
}
