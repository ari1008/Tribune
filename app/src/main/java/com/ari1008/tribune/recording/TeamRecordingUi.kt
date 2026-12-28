// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.recording

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.sport.SportEvent
import com.ari1008.tribune.sport.SportTeam
import com.ari1008.tribune.sport.shortDay
import com.ari1008.tribune.sport.shownName
import com.ari1008.tribune.live.hour
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.SectionTitle
import com.ari1008.tribune.ui.Switch
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.remembersFocus
import kotlinx.coroutines.launch

@Composable
private fun joined(names: List<String>): String {
    if (android.os.Build.VERSION.SDK_INT < 26) return names.joinToString(", ")
    return android.icu.text.ListFormatter.getInstance(LocalConfiguration.current.locales[0]).format(names)
}

@Composable
fun MatchState.text(): String = when (this) {
    is MatchState.Booked -> stringResource(when (booking.maker) { MatchBooking.Maker.DISPATCHARR -> R.string.team_on_server; MatchBooking.Maker.ARCHIVE -> R.string.team_from_archive; MatchBooking.Maker.DEVICE -> R.string.team_here }, booking.channel.name)
    MatchState.Unlisted -> stringResource(R.string.team_unlisted)
    is MatchState.Overlaps -> stringResource(R.string.team_overlaps, joined(with))
    MatchState.Declined -> stringResource(R.string.team_declined)
    is MatchState.Failed -> explain(error)
}

/** What becomes of one match, and what can be changed about it. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun MatchStateLine(app: TribuneApp, event: SportEvent, state: MatchState, showsMatch: Boolean, modifier: Modifier = Modifier) {
    val teams = app.teamRecorder.teams
    val needsLook = state is MatchState.Overlaps || state is MatchState.Failed
    Column(modifier.fillMaxWidth().background(Palette.surface, RoundedCornerShape(12.dp)).padding(12.dp), Arrangement.spacedBy(8.dp)) {
        if (showsMatch) Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp)) {
            Text(event.shownName(), Modifier.weight(1f), style = Type.label)
            Text("${shortDay(event.start)} ${hour(event.start)}", color = Palette.secondary, style = Type.small)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(when (state) { is MatchState.Booked -> Icons.record; MatchState.Declined -> Icons.close; else -> Icons.info }, null, Modifier.size(18.dp), if (state is MatchState.Booked) Palette.live else if (needsLook) Palette.progress else Palette.secondary)
            Text(state.text(), Modifier.weight(1f), if (needsLook) Palette.progress else Palette.secondary, style = Type.small)
        }
        val canTake = state == MatchState.Declined || state is MatchState.Overlaps && state.canReplace
        val canLeave = state is MatchState.Booked || state is MatchState.Overlaps
        if (canTake || canLeave) FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (canTake) ActionButton(stringResource(if (state == MatchState.Declined) R.string.team_record else R.string.team_instead), { app.background.launch { teams.prefer(event) } }, Modifier.remembersFocus("take:${event.id}"))
            if (canLeave) ActionButton(stringResource(R.string.team_decline), { app.background.launch { teams.decline(event.id, event.start) } }, Modifier.remembersFocus("leave:${event.id}"))
        }
    }
}

/** On a team's page: the switch, then what becomes of each match. */
fun LazyListScope.teamRecording(app: TribuneApp, team: SportTeam, who: String?, state: TeamRecordingState, limit: Int, ask: () -> Unit) {
    val isOn = state.file.records(team, who)
    item("records") {
        Column(Modifier.padding(horizontal = LocalMetrics.current.margin).padding(top = 14.dp), Arrangement.spacedBy(4.dp)) {
            Switch(stringResource(R.string.team_switch), stringResource(R.string.team_about), isOn, Modifier.remembersFocus("records")) { on -> if (on) ask(); app.background.launch { app.teamRecorder.teams.set(team, who, on) } }
            if (isOn && limit == 1) Text(stringResource(R.string.team_one_stream), Modifier.widthIn(max = 620.dp), Palette.secondary, style = Type.small)
        }
    }
    if (!isOn) return
    val matches = state.matches.filter { it.involves(team.id) && it.id in state.states }
    item("recordsTitle") { SectionTitle(stringResource(R.string.team_matches), Modifier.padding(top = 18.dp, bottom = 6.dp)) }
    if (matches.isEmpty()) item("recordsNone") { Text(stringResource(if (state.isLooking) R.string.team_looking else R.string.team_none), Modifier.padding(horizontal = LocalMetrics.current.margin, vertical = 6.dp), Palette.secondary) }
    items(matches, key = { "record:${it.id}" }) { MatchStateLine(app, it, state.states.getValue(it.id), showsMatch = true, Modifier.padding(horizontal = LocalMetrics.current.margin, vertical = 4.dp).widthIn(max = 720.dp)) }
}

/** Asks before a match takes the stream in use. Over every page, the player included. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun MatchStartAsk(app: TribuneApp, stopPlaying: () -> Unit) {
    val watch = app.teamRecorder.watch
    val owner = LocalLifecycleOwner.current
    val stop by androidx.compose.runtime.rememberUpdatedState(stopPlaying)
    LaunchedEffect(owner) { owner.repeatOnLifecycle(Lifecycle.State.STARTED) { watch.follow { stop() } } }
    val question by watch.question.collectAsStateWithLifecycle()
    val asked = question ?: return
    // Left without an answer, the match is still recorded on time.
    var isLeft by remember(asked) { mutableStateOf(false) }
    if (isLeft) return
    val first = remember { FocusRequester() }
    LaunchedEffect(asked) { runCatching { first.requestFocus() } }
    val isHere = asked.use == MatchStartWatch.Use.HERE
    Dialog({ isLeft = true }, DialogProperties(dismissOnClickOutside = false, usePlatformDefaultWidth = false)) {
        Column(Modifier.padding(16.dp).widthIn(max = 520.dp).background(Palette.surface, RoundedCornerShape(18.dp)).padding(20.dp), Arrangement.spacedBy(14.dp)) {
            Text(stringResource(R.string.team_starts, asked.booking.name), style = Type.page)
            Text(stringResource(if (isHere) R.string.team_starts_here else R.string.team_starts_elsewhere), color = Palette.secondary)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                ActionButton(stringResource(R.string.team_record_match), { asked.answer(true) }, Modifier.focusRequester(first), Icons.record, main = true)
                ActionButton(stringResource(if (isHere) R.string.team_keep_watching else R.string.team_do_not), { asked.answer(false) })
            }
        }
    }
}
