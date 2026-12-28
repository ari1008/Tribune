// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.live.SheetFrame
import com.ari1008.tribune.live.SheetLine
import com.ari1008.tribune.people.peopleHere
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.explain
import kotlinx.coroutines.launch

/** What a report about [title] would be, once Seerr is known to have it: never for a child. */
@Composable
fun rememberProblemTarget(app: TribuneApp, server: MediaServer?, title: Title): ProblemTarget? {
    val account by app.requests.account.collectAsStateWithLifecycle()
    val isChild = peopleHere(app).childAge != null
    val target by produceState<ProblemTarget?>(null, title.id, account, isChild) {
        value = null
        val signedIn = account
        val client = app.requests.seerr
        if (server != null && signedIn != null && client != null && !isChild) value = ProblemTarget.find(title, server, signedIn, client)
    }
    return target
}

/** What is wrong, then which season and a few words, and the name it goes under, before anything is sent. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun ProblemSheet(app: TribuneApp, target: ProblemTarget, onSent: (Problem) -> Unit, onClose: () -> Unit) {
    var problem by remember { mutableStateOf<Problem?>(null) }
    var isSent by remember { mutableStateOf(false) }
    val place = target.episode?.let { stringResource(R.string.problem_episode, it.season, it.number) }
    val about = listOfNotNull(target.title, place).joinToString(" · ")
    // Each step is a window of its own, or the remote would be left on what is gone.
    key(problem, isSent) {
        val chosen = problem
        when {
            isSent -> SheetFrame(stringResource(R.string.problem_sent), stringResource(R.string.problem_sent_about, target.seerr), onClose) { focus ->
                ActionButton(stringResource(R.string.close), onClose, Modifier.padding(horizontal = 8.dp).focusRequester(focus), main = true)
            }
            chosen == null -> SheetFrame(stringResource(R.string.problem_what), about, onClose) { focus ->
                for (one in Problem.entries) {
                    SheetLine(stringResource(one.text), one.icon, if (one.ordinal == 0) Modifier.focusRequester(focus) else Modifier) { problem = one }
                    if (one in target.reported) Text(stringResource(R.string.problem_known), Modifier.padding(start = 44.dp, bottom = 8.dp), Palette.secondary, style = Type.small)
                }
            }
            else -> SheetFrame(stringResource(chosen.text), about, { problem = null }) { focus ->
                val scope = rememberCoroutineScope()
                val words = stringResource(chosen.text)
                val isTv = LocalMetrics.current.isTv
                var season by remember { mutableStateOf(target.seasons.singleOrNull()) }
                var note by remember { mutableStateOf("") }
                var isBusy by remember { mutableStateOf(false) }
                var error by remember { mutableStateOf<ServiceError?>(null) }
                fun send() {
                    val client = app.requests.seerr ?: return
                    if (isBusy || !chosen.accepts(note)) return
                    isBusy = true; error = null
                    // Seerr takes no report without words.
                    scope.launch { try { target.send(client, chosen, note.trim().ifEmpty { words }, season); onSent(chosen); isSent = true } catch (e: ServiceError) { error = e } finally { isBusy = false } }
                }
                Column(Modifier.fillMaxWidth().padding(horizontal = 8.dp), Arrangement.spacedBy(12.dp)) {
                    if (target.episode == null && target.seasons.size > 1) FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Chip(stringResource(R.string.problem_all_seasons), season == null, { season = null })
                        for (one in target.seasons) Chip(stringResource(R.string.season_number, one), season == one, { season = one })
                    }
                    // Typing with a remote is slow: only what says nothing without words asks for them there.
                    if (!isTv || chosen.needsNote) Field(
                        note, { note = it.take(1000) }, stringResource(if (chosen.needsNote) R.string.problem_what else R.string.problem_details), KeyboardType.Text, last = true,
                        modifier = if (chosen.needsNote) Modifier.focusRequester(focus) else Modifier,
                    )
                    if (chosen in target.reported) Text(stringResource(R.string.problem_known), style = Type.small)
                    Text(stringResource(R.string.problem_about, target.seerr, target.server), color = Palette.secondary, style = Type.small)
                    error?.let { Text(stringResource(R.string.problem_failed) + " " + explain(it), color = Palette.progress, style = Type.small) }
                    ActionButton(
                        stringResource(if (isBusy) R.string.request_sending else R.string.problem_send), ::send,
                        Modifier.fillMaxWidth().then(if (chosen.needsNote) Modifier else Modifier.focusRequester(focus)), main = true, enabled = !isBusy && chosen.accepts(note),
                    )
                }
            }
        }
    }
}
