// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.stutter

import android.net.ConnectivityManager
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.live.SheetFrame
import com.ari1008.tribune.live.SheetLine
import com.ari1008.tribune.stutter.StutterFacts.Network
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Type
import kotlin.math.roundToInt

/** One sentence on where the trouble comes from, one on what to do, then what was looked at. Nothing is paused. */
@Composable
fun StutterSheet(app: TribuneApp, subject: () -> StutterSubject?, onClose: () -> Unit) {
    var tries by remember { mutableIntStateOf(0) }
    var facts by remember { mutableStateOf<StutterFacts?>(null) }
    LaunchedEffect(tries) {
        facts = null
        val manager = app.getSystemService(ConnectivityManager::class.java)
        facts = StutterCheck({ StutterCheck.network(manager) }, { app.server.value?.parts.orEmpty().mapNotNull { it.tested } }).run(subject())
    }
    SheetFrame(stringResource(R.string.stutter), null, onClose) { first ->
        val found = facts
        if (found == null) Row(Modifier.padding(horizontal = 8.dp, vertical = 14.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            CircularProgressIndicator(Modifier.size(22.dp), Palette.progress, strokeWidth = 2.dp)
            Text(stringResource(R.string.stutter_testing), color = Palette.secondary)
        } else Report(found)
        // The remote stays on it while the rest changes.
        SheetLine(stringResource(R.string.stutter_done), Icons.check, Modifier.focusRequester(first), onClick = onClose)
        if (found != null) SheetLine(stringResource(R.string.stutter_again), Icons.replay) { runCatching { first.requestFocus() }; tries++ }
    }
}

@Composable
private fun Report(facts: StutterFacts) {
    val cause = StutterDiagnosis.cause(facts)
    val isTrouble = cause !is StutterCause.NothingWrong && cause != StutterCause.NothingToTest
    Row(Modifier.padding(horizontal = 8.dp, vertical = 8.dp), Arrangement.spacedBy(14.dp)) {
        Icon(if (isTrouble) Icons.info else Icons.check, null, Modifier.padding(top = 2.dp).size(22.dp), if (isTrouble) Palette.progress else Palette.text)
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(headline(cause), style = Type.label)
            Text(advice(cause), color = Palette.secondary)
        }
    }
    val network = when (facts.network) { Network.WIFI -> R.string.stutter_wifi; Network.ETHERNET -> R.string.stutter_cable; Network.CELLULAR -> R.string.stutter_mobile; Network.OTHER -> R.string.stutter_connected; Network.OFFLINE -> R.string.stutter_none }
    Fact(stringResource(R.string.stutter_network), stringResource(network), facts.network == Network.OFFLINE)
    for (server in facts.servers) {
        val isBlamed = when (cause) { is StutterCause.LinkTooSlow -> cause.server == server.name; is StutterCause.SlowHomeNetwork -> cause.server == server.name; is StutterCause.Relay -> cause.server == server.name; else -> false }
        if (server.answerMs == null) Fact(server.name, stringResource(R.string.stutter_no_answer), true)
        else Fact(server.name, listOfNotNull(server.kbps?.let { speed(it) }, stringResource(R.string.stutter_answers, server.answerMs.coerceAtLeast(1).toInt())).joinToString(" · "), isBlamed)
    }
    facts.conversion?.let { Fact(stringResource(R.string.stutter_conversion), if (it.isAhead) stringResource(R.string.stutter_ahead) else it.speed?.let { s -> times(s) } ?: stringResource(R.string.stutter_working), StutterDiagnosis.isBehind(it)) }
    val playback = facts.playback ?: return
    playback.neededKbps?.takeIf { it > 0 }?.let { Fact(stringResource(R.string.stutter_bitrate), speed(it)) }
    if (playback.origin == StutterFacts.Origin.SUBSCRIPTION && playback.arrivingKbps != null) Fact(stringResource(R.string.stutter_arriving), speed(playback.arrivingKbps))
    Fact(stringResource(R.string.stutter_pauses), "${playback.pauses}", playback.pauses > 0)
    playback.droppedPerSecond?.let { Fact(stringResource(R.string.stutter_dropped), decimal(it), it >= StutterDiagnosis.VISIBLE_DROPS) }
    if (playback.origin == StutterFacts.Origin.SUBSCRIPTION && playback.isLive) Text(stringResource(R.string.stutter_channel), Modifier.padding(horizontal = 8.dp, vertical = 8.dp), Palette.secondary, style = Type.small)
}

@Composable
private fun Fact(name: String, value: String, isBad: Boolean = false) = Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp), Arrangement.spacedBy(16.dp)) {
    Text(name, Modifier.weight(1f), style = Type.small)
    Text(value, color = if (isBad) Palette.progress else Palette.secondary, style = Type.small, textAlign = TextAlign.End)
}

@Composable
private fun decimal(value: Double): String = if (value * 10 % 10 < 0.5 || value >= 10) "${value.roundToInt()}" else String.format(LocalConfiguration.current.locales[0], "%.1f", value)
@Composable
private fun speed(kbps: Int): String = stringResource(R.string.stutter_mbps, decimal(kbps / 1000.0))
@Composable
private fun times(speed: Double): String = String.format(LocalConfiguration.current.locales[0], "%.1f×", speed)

@Composable
private fun headline(cause: StutterCause): String = when (cause) {
    StutterCause.Offline -> stringResource(R.string.stutter_offline)
    is StutterCause.ServerSilent -> stringResource(R.string.stutter_silent, cause.server)
    is StutterCause.Relay -> stringResource(R.string.stutter_relay, cause.server)
    is StutterCause.ConversionBehind -> if (cause.speed != null) stringResource(R.string.stutter_converts_at, cause.server, times(cause.speed)) else stringResource(R.string.stutter_converts, cause.server)
    is StutterCause.LinkTooSlow -> when {
        cause.needed == null -> stringResource(R.string.stutter_slow_hd, cause.server, speed(cause.kbps))
        cause.network == Network.CELLULAR -> stringResource(R.string.stutter_slow_mobile, speed(cause.kbps), speed(cause.needed))
        cause.network == Network.WIFI && cause.atHome -> stringResource(R.string.stutter_slow_wifi, speed(cause.kbps), speed(cause.needed))
        else -> stringResource(R.string.stutter_slow, cause.server, speed(cause.kbps), speed(cause.needed))
    }
    is StutterCause.SlowHomeNetwork -> if (cause.network == Network.WIFI) stringResource(R.string.stutter_wifi_weak) else stringResource(R.string.stutter_long, cause.server)
    is StutterCause.DeviceBehind -> stringResource(R.string.stutter_device)
    StutterCause.ChannelStopped -> stringResource(R.string.stutter_stopped)
    is StutterCause.ChannelWithGaps -> if (cause.pauses > 1) stringResource(R.string.stutter_gaps_count, cause.pauses) else stringResource(R.string.stutter_gaps)
    is StutterCause.ServerBusy -> stringResource(R.string.stutter_bursts, cause.server)
    is StutterCause.NothingWrong -> stringResource(if (cause.isPlaying) R.string.stutter_fine else R.string.stutter_fine_idle)
    StutterCause.NothingToTest -> stringResource(R.string.stutter_nothing)
}

@Composable
private fun advice(cause: StutterCause): String = stringResource(when (cause) {
    StutterCause.Offline -> R.string.stutter_do_network
    is StutterCause.ServerSilent -> if (cause.atHome) R.string.stutter_do_home else R.string.stutter_do_away
    is StutterCause.Relay -> R.string.stutter_do_relay
    is StutterCause.ConversionBehind -> if (cause.isHardware) R.string.stutter_do_original else R.string.stutter_do_hardware
    is StutterCause.LinkTooSlow -> when {
        cause.network == Network.CELLULAR -> R.string.stutter_do_wifi
        cause.atHome && cause.network == Network.WIFI -> R.string.stutter_do_closer
        cause.atHome -> R.string.stutter_do_cables
        else -> R.string.stutter_do_lower
    }
    is StutterCause.SlowHomeNetwork -> if (cause.network == Network.WIFI) R.string.stutter_do_closer else R.string.stutter_do_busy
    is StutterCause.ServerBusy -> R.string.stutter_do_busy
    is StutterCause.DeviceBehind -> if (cause.isLive) R.string.stutter_do_copy else R.string.stutter_do_device
    StutterCause.ChannelStopped -> R.string.stutter_do_provider
    is StutterCause.ChannelWithGaps -> if (cause.network == Network.CELLULAR) R.string.stutter_do_try_wifi else R.string.stutter_do_other
    is StutterCause.NothingWrong -> if (cause.isPlaying) R.string.stutter_do_while else R.string.stutter_do_play
    StutterCause.NothingToTest -> R.string.stutter_do_play
})
