// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.tracking

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.live.SheetFrame
import com.ari1008.tribune.live.SheetLine
import com.ari1008.tribune.people.peopleHere
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.FormPage
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.QrCode
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.remembersFocus
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** The services what is watched goes to, the question at the end, and the file for Letterboxd. */
@Composable
fun TrackingPage(app: TribuneApp, navigator: Navigator) {
    val hub = app.tracking
    val state by hub.state.collectAsStateWithLifecycle()
    val people = peopleHere(app)
    val isTv = LocalMetrics.current.isTv
    LaunchedEffect(hub) { hub.learnNames() }
    FormPage(stringResource(R.string.tracking), navigator) {
        Text(stringResource(R.string.tracking_about), color = Palette.secondary)
        for (service in TrackingService.entries) {
            Text(service.title, Modifier.padding(top = 16.dp), style = Type.section)
            val isConnected = service in state.clients && service !in state.expired
            val lead = remember { FocusRequester() }
            val first = Modifier.remembersFocus(service.name, first = service == TrackingService.TRAKT).focusRequester(lead)
            KeepRemote(isConnected, lead)
            if (isConnected) {
                Text(state.names[service]?.let { stringResource(R.string.tracking_connected_as, it) } ?: stringResource(R.string.online_connected), style = Type.label)
                if (!service.hasLikes) Text(stringResource(R.string.tracking_no_likes, service.title), color = Palette.secondary)
                ActionButton(stringResource(R.string.online_disconnect), { hub.disconnect(service) }, first)
            } else {
                if (service in state.expired) Text(stringResource(R.string.tracking_signed_out), color = Palette.progress)
                Connect(app, service, people.isManager, lead, first)
            }
        }
        // Trakt's terms ask for this sentence.
        Text(stringResource(R.string.tracking_trakt_notice), Modifier.padding(top = 8.dp), Palette.secondary, style = Type.small)
        SheetLine(stringResource(R.string.tracking_ask), Icons.star, Modifier.padding(top = 8.dp), isOn = state.asksForRating) { hub.ask(!state.asksForRating) }
        Text(stringResource(R.string.tracking_ask_about), color = Palette.secondary, style = Type.small)
        if (!isTv) Letterboxd(state)
    }
}

@Composable
private fun Letterboxd(state: TrackingHub.State) {
    val context = LocalContext.current
    val browser = LocalUriHandler.current
    val scope = rememberCoroutineScope()
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/csv")) { place ->
        if (place != null) scope.launch(Dispatchers.IO) { runCatching { context.contentResolver.openOutputStream(place)?.use { it.write(TrackingHub.letterboxd(state).toByteArray()) } } }
    }
    Text("Letterboxd", Modifier.padding(top = 16.dp), style = Type.section)
    Text(stringResource(R.string.letterboxd_about), color = Palette.secondary)
    if (state.watched.isEmpty()) Text(stringResource(R.string.letterboxd_none), color = Palette.secondary)
    else ActionButton(stringResource(R.string.letterboxd_export), { runCatching { save.launch("Letterboxd.csv") } }, icon = Icons.download)
    ActionButton(stringResource(R.string.letterboxd_open), { runCatching { browser.openUri("https://letterboxd.com/import/") } })
}

/** Each step takes the button before it away: without this, the remote would leap to the next service. */
@Composable
private fun KeepRemote(step: Any, lead: FocusRequester) {
    if (!LocalMetrics.current.isTv) return
    val shown = remember { arrayOf(step) }
    LaunchedEffect(step) {
        if (shown[0] == step) return@LaunchedEffect
        shown[0] = step
        withFrameNanos {}
        runCatching { lead.requestFocus() }
    }
}

/**
 * A code the person approves with their own account. The home's client ID comes first, and once: only who runs the app is
 * ever asked for it.
 */
@Composable
private fun Connect(app: TribuneApp, service: TrackingService, isManager: Boolean, lead: FocusRequester, spot: Modifier) {
    val hub = app.tracking
    val ids by app.trackingApps.ids.collectAsStateWithLifecycle()
    val id = ids[service]
    var isTyping by remember { mutableStateOf(false) }
    var typed by remember { mutableStateOf("") }
    var code by remember { mutableStateOf<DeviceCode?>(null) }
    var error by remember { mutableStateOf<ServiceError?>(null) }
    var work by remember { mutableStateOf<Job?>(null) }
    val scope = rememberCoroutineScope()
    val browser = LocalUriHandler.current
    val isTv = LocalMetrics.current.isTv
    fun connect(with: String) {
        if (work != null || TrackingClient.cleaned(with).isEmpty()) return
        error = null
        work = scope.launch {
            try {
                val client = hub.client(service, with)
                val given = client.deviceCode()
                code = given
                hub.connect(service, client.clientId, client.tokens(given))
                app.trackingApps.keep(service, client.clientId)
            } catch (e: CancellationException) { throw e } catch (e: ServiceError) {
                error = e
                // The home's own no longer works: a code would never come.
                if (isManager && (e as? TrackingError)?.reason in WRONG && !isTyping) { typed = with; isTyping = true }
            } finally { code = null; work = null }
        }
    }
    val given = code
    KeepRemote(isTyping to (given != null), lead)
    if (given != null) {
        Text(stringResource(R.string.tracking_scan), color = Palette.secondary)
        QrCode(given.page, stringResource(R.string.tracking_scan))
        Text(stringResource(R.string.tracking_type_code, given.address), color = Palette.secondary)
        Text(given.typed, style = Type.heading)
        Text(stringResource(R.string.tracking_waiting, service.title), color = Palette.secondary)
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            if (!isTv) ActionButton(stringResource(R.string.tracking_open, service.title), { runCatching { browser.openUri(given.page) } }, main = true)
            ActionButton(stringResource(R.string.cancel), { work?.cancel() }, spot)
        }
        return
    }
    if (!isTyping) {
        error?.let { Text(explain(it), color = Palette.progress) }
        when {
            id != null -> Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                ActionButton(stringResource(if (work != null) R.string.online_connecting else R.string.online_connect), { connect(id) }, spot, main = true)
                if (isManager) ActionButton(stringResource(R.string.tracking_change_id), { typed = id; isTyping = true })
            }
            isManager -> { Text(stringResource(R.string.tracking_once), color = Palette.secondary); ActionButton(stringResource(R.string.tracking_set_up, service.title), { isTyping = true }, spot) }
            else -> { Text(stringResource(R.string.tracking_not_set_up), style = Type.label); Text(stringResource(R.string.tracking_not_set_up_about, service.title), color = Palette.secondary) }
        }
        return
    }
    for (step in if (service == TrackingService.TRAKT) TRAKT_STEPS else SIMKL_STEPS) Text(stringResource(step), color = Palette.secondary)
    if (isTv) { Text(service.register.removePrefix("https://"), style = Type.label); QrCode(service.register, service.register, 150.dp) }
    else ActionButton(stringResource(R.string.tracking_create, service.title), { runCatching { browser.openUri(service.register) } })
    error?.let { Text(explain(it), color = Palette.progress) }
    Field(typed, { typed = it }, stringResource(R.string.tracking_client_id), KeyboardType.Ascii, last = true, onDone = { connect(typed) })
    Text(stringResource(R.string.tracking_client_about), color = Palette.secondary, style = Type.small)
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        ActionButton(stringResource(R.string.cancel), { work?.cancel(); error = null; isTyping = false }, spot)
        ActionButton(stringResource(if (work != null) R.string.online_connecting else R.string.online_connect), { connect(typed) }, main = true, enabled = typed.isNotBlank())
    }
}
private val WRONG = setOf(TrackingError.Reason.WRONG_ID, TrackingError.Reason.OLD_ID, TrackingError.Reason.NEEDS_SECRET)
private val TRAKT_STEPS = listOf(R.string.tracking_trakt_1, R.string.tracking_trakt_2, R.string.tracking_step_3)
private val SIMKL_STEPS = listOf(R.string.tracking_simkl_1, R.string.tracking_simkl_2, R.string.tracking_step_3)

/** Five stars and a like, sent to every connected service on Done. */
@Composable
fun RatingSheet(hub: TrackingHub, title: Tracked, onClose: () -> Unit) {
    var opinion by remember { mutableStateOf(hub.state.value.opinion(title)) }
    // Kept as half stars, so a score given elsewhere rounds up to the star it is in.
    val stars = ((opinion.score ?: 0) + 1) / 2
    SheetFrame(title.name, stringResource(R.string.rating_question), onClose) { focus ->
        Row(Modifier.fillMaxWidth().padding(vertical = 14.dp), Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally)) {
            for (star in 1..5) RoundButton(
                if (star <= stars) Icons.star else Icons.starOutline, stringResource(R.string.rating_stars, star),
                // The star already set clears it.
                { opinion = opinion.copy(score = if (stars == star) null else star * 2) }, if (star == 3) Modifier.focusRequester(focus) else Modifier, size = 52.dp,
            )
        }
        SheetLine(stringResource(R.string.rating_like), Icons.heart, isOn = opinion.liked) { opinion = opinion.copy(liked = !opinion.liked) }
        Row(Modifier.padding(top = 12.dp), Arrangement.spacedBy(10.dp)) {
            ActionButton(stringResource(R.string.rating_later), onClose)
            ActionButton(stringResource(R.string.rating_done), { hub.setOpinion(opinion, title); onClose() }, main = true)
        }
    }
}
