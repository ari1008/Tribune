// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.recording

import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull
import com.ari1008.tribune.live.LinesInUse
import com.ari1008.tribune.live.LiveError
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import com.ari1008.tribune.people.subscriptionHere
import com.ari1008.tribune.ui.Waiting
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Type
import androidx.compose.ui.text.style.TextAlign
import com.ari1008.tribune.live.LiveState
import com.ari1008.tribune.live.hour
import com.ari1008.tribune.live.rememberNow

/** A recording that would lose the subscription's stream if something else were opened now. */
class LineRisk(val title: String?, val until: Long, val here: Recording?, val server: ServerRecording?) {
    val key: Any? get() = here?.id ?: server?.id
}

/** [channel] is what is about to play: the one this device records is watched from its file, and takes nothing. */
fun lineRisk(live: LiveState, own: List<Recording>, server: List<ServerRecording>, accepted: Set<Int>, channel: String?, now: Long): LineRisk? {
    val allowed = live.source?.connections ?: return null
    val here = own.filter { it.takesLine }
    val there = server.filter { it.isOn(now) && it.id !in accepted }
    if (here.any { it.isRunning && it.channel.id == channel } || here.size + there.size < allowed) return null
    here.firstOrNull()?.let { return LineRisk(it.title, it.until, it, null) }
    return there.firstOrNull()?.let { LineRisk(it.title.ifEmpty { it.channelName }, it.end, null, it) }
}

@Composable
fun rememberLineRisk(app: TribuneApp, channel: String?): LineRisk? {
    val live by app.live.state.collectAsStateWithLifecycle()
    val every by app.recordings.all.collectAsStateWithLifecycle()
    val subscription = subscriptionHere(app)
    val own = every.filter { it.who == subscription.who }
    val server by app.dispatcharr.state.collectAsStateWithLifecycle()
    val shield by app.adults.shield.collectAsStateWithLifecycle()
    val now by rememberNow()
    LaunchedEffect(Unit) { app.dispatcharr.refresh(force = false) }
    val risk = lineRisk(live, own, if (subscription.isHome) server.recordings else emptyList(), app.dispatcharr.accepted, channel, now)
    return if (risk?.here?.channel?.isHidden(shield) == true) LineRisk(null, risk.until, risk.here, null) else risk
}

/** Asked before anything takes the stream of a recording, and shown in place of what was playing when one starts. */
@Composable
fun LineQuestion(app: TribuneApp, risk: LineRisk, onBack: () -> Unit) {
    val back = remember { FocusRequester() }
    LaunchedEffect(risk.key) { runCatching { back.requestFocus() } }
    Column(Modifier.fillMaxSize().background(Palette.background).padding(32.dp), Arrangement.spacedBy(16.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        Text(stringResource(R.string.recording_now), style = Type.page)
        Text(stringResource(R.string.recording_risk, risk.title ?: stringResource(R.string.recording), hour(risk.until)), Modifier.widthIn(max = 520.dp), Palette.secondary, textAlign = TextAlign.Center)
        ActionButton(stringResource(R.string.recording_leave), onBack, Modifier.focusRequester(back), main = true)
        ActionButton(stringResource(if (risk.here != null) R.string.recording_stop_watch else R.string.recording_watch_anyway), {
            risk.here?.let { app.recordings.stop(it.id) }
            risk.server?.let { app.dispatcharr.accept(it.id) }
        })
    }
}

/** For what plays from the subscription and is not a channel of the live page. */
@Composable
fun LineGuard(app: TribuneApp, onBack: () -> Unit, content: @Composable () -> Unit) {
    val risk = rememberLineRisk(app, null)
    if (risk != null) LineQuestion(app, risk, onBack) else content()
}

/** Why a stream was refused, when that is every one the subscription allows being in use. */
suspend fun TribuneApp.lineFull(): LiveError.LineFull? {
    val limit = LinesInUse.full { live.linesInUse() } ?: return null
    val subscription = subscription.value
    val now = System.currentTimeMillis()
    if (recordings.all.value.any { it.takesLine && it.who == subscription.who }) return LiveError.LineFull(limit, LiveError.Holder.RecordingHere)
    val there = if (subscription.isHome) dispatcharr.state.value.recordings.firstOrNull { it.isOn(now) } else null
    return LiveError.LineFull(limit, there?.let { LiveError.Holder.Dispatcharr(it.title.ifEmpty { it.channelName.orEmpty() }, it.end) } ?: LiveError.Holder.Elsewhere)
}

@Composable
fun lineFullText(why: LiveError.LineFull): String = when (val holder = why.holder) {
    LiveError.Holder.RecordingHere -> stringResource(R.string.line_full_here)
    is LiveError.Holder.Dispatcharr -> stringResource(R.string.line_full_server, holder.title.ifEmpty { stringResource(R.string.recording) }, hour(holder.until))
    LiveError.Holder.Elsewhere -> if (why.limit == 1) stringResource(R.string.line_full_one) else stringResource(R.string.line_full_many, why.limit)
}

/** The subscription refused a stream: said in words, and never as a title that cannot be played. */
@Composable
fun LineFullPage(why: LiveError.LineFull, onRetry: () -> Unit, onClose: () -> Unit) = LineNotice(lineFullText(why)) { first ->
    ActionButton(stringResource(R.string.retry), onRetry, Modifier.focusRequester(first), Icons.replay, main = true)
    ActionButton(stringResource(R.string.close), onClose)
}

@Composable
private fun LineNotice(text: String, buttons: @Composable (FocusRequester) -> Unit) {
    val first = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { first.requestFocus() } }
    Column(Modifier.fillMaxSize().background(Palette.background).padding(32.dp), Arrangement.spacedBy(16.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        Icon(Icons.person, null, Modifier.size(40.dp), Palette.secondary)
        Text(stringResource(R.string.line_taken), style = Type.page, textAlign = TextAlign.Center)
        Text(text, Modifier.widthIn(max = 520.dp), Palette.secondary, textAlign = TextAlign.Center)
        FlowRow(Modifier.padding(top = 6.dp), Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally), Arrangement.spacedBy(12.dp)) { buttons(first) }
    }
}

/**
 * Before the first picture, asks the panel whether someone else at home has the stream: starting here would cut theirs. A
 * panel that does not say costs nothing. [name] is what is about to start.
 */
@Composable
fun LineCheck(app: TribuneApp, channel: String?, name: suspend () -> String?, onBack: () -> Unit, content: @Composable () -> Unit) {
    var isFull by remember { mutableStateOf(if (app.line.isOurs() || app.downloads.takesLine) false else null) }
    var title by remember { mutableStateOf<String?>(null) }
    val risk = rememberLineRisk(app, channel)
    LaunchedEffect(Unit) {
        if (isFull != null) return@LaunchedEffect
        val live = app.live
        live.open()
        live.state.first { it.opened }
        val now = System.currentTimeMillis()
        // What Dispatcharr records has a question of its own.
        val isRecorded = app.subscription.value.isHome && app.dispatcharr.state.value.recordings.any { it.isOn(now) }
        val full = !isRecorded && live.linesInUse()?.isFull == true
        if (full) title = withTimeoutOrNull(2_000) { name() }
        isFull = full
    }
    if (risk != null || isFull == false) return content()
    if (isFull == null) return Box(Modifier.fillMaxSize().background(Palette.background)) { Waiting() }
    BackHandler(onBack = onBack)
    LineNotice(title?.let { stringResource(R.string.line_taken_before, it) } ?: stringResource(R.string.line_taken_before_this)) { first ->
        ActionButton(stringResource(R.string.recording_watch_anyway), { isFull = false })
        // The remote starts on what cuts nobody.
        ActionButton(stringResource(if (channel != null && LocalMetrics.current.isTv) R.string.cancel else R.string.close), onBack, Modifier.focusRequester(first), main = true)
    }
}
