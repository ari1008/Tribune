// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.invite

import com.ari1008.tribune.ui.backdrop
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.ServerKind
import com.ari1008.tribune.data.owner
import com.ari1008.tribune.people.PeopleStore
import com.ari1008.tribune.requests.RequestCenter
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.FormPage
import com.ari1008.tribune.ui.LocalFocusMemory
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.PlexForm
import com.ari1008.tribune.ui.TailnetForm
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.remembersFocus
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/** Where someone is with an invitation. */
sealed interface Invited {
    data object Scanning : Invited
    data class Opened(val invitation: Invitation) : Invited
    data object Newer : Invited
    data object NotOne : Invited

    companion object {
        fun of(link: String): Invited = when (val read = Invitation.read(link)) { is Invitation.Reading.Good -> Opened(read.invitation); Invitation.Reading.Newer -> Newer; Invitation.Reading.NotOne -> NotOne }
    }
}

/** Over every page, signed in or not. Never over the question of who is here: an invitation must not lead past a code. */
@Composable
fun InvitedOver(app: TribuneApp) {
    val invited by app.invited.collectAsStateWithLifecycle()
    val question by app.people.question.collectAsStateWithLifecycle()
    val people by app.people.state.collectAsStateWithLifecycle()
    val shown = invited ?: return
    if (question != PeopleStore.Question.NONE) return
    val close = { app.invited.value = null }
    BackHandler(onBack = close)
    CompositionLocalProvider(LocalFocusMemory provides remember { mutableStateOf(null) }) {
        Box(Modifier.fillMaxSize().backdrop().pointerInput(Unit) {}.safeDrawingPadding()) {
            when {
                !people.isManager -> FormPage(stringResource(R.string.invite_title), close) { Text(stringResource(R.string.invite_not_yours)) }
                shown is Invited.Scanning -> ScanPage(close) { app.invited.value = Invited.of(it) }
                shown is Invited.Opened -> key(shown) { Answer(app, shown.invitation, close) }
                else -> FormPage(stringResource(R.string.invite_title), close) {
                    Text(stringResource(if (shown is Invited.Newer) R.string.invite_newer else R.string.invite_not_one))
                    ActionButton(stringResource(R.string.back), close, Modifier.remembersFocus("back", first = true))
                }
            }
        }
    }
}

/** Each server on its own: its address in full, then a password that goes nowhere else. */
@Composable
private fun Answer(app: TribuneApp, invitation: Invitation, onClose: () -> Unit) {
    val done = remember { mutableStateMapOf<Invitation.Server, Account>() }
    // On a device already in use, a server it has takes one more person instead of losing the one it had.
    val here = remember { app.homeAccounts }
    var name by remember { mutableStateOf(invitation.name.orEmpty()) }
    var person by remember { mutableStateOf<String?>(null) }
    val me = here.firstOrNull()?.userName?.ifBlank { null } ?: stringResource(R.string.people_me)
    val unnamed = stringResource(R.string.invite_guest)
    fun taken(server: Invitation.Server, account: Account): RequestCenter {
        // Someone new comes beside whoever uses the server here; the same user signs in again.
        val joins = here.any { it.serverId == account.serverId } && here.none { it.owner == account.owner }
        val who = if (joins) person ?: app.people.add(name.ifBlank { account.userName.ifBlank { unnamed } }, me)?.also { person = it } else null
        if (who != null) app.giveAccount(who, account) else app.signedIn(account)
        invitation.clients.forEach { (service, id) -> app.trackingApps.offer(service, id) }
        done[server] = account
        return app.requests(who)
    }
    FormPage(stringResource(R.string.invite_title), onClose) {
        Text(invitation.name?.let { stringResource(R.string.invite_hello, it) } ?: stringResource(R.string.invite_hello_all), style = Type.section)
        Text(stringResource(R.string.invite_check), color = Palette.secondary)
        if (invitation.servers.any { server -> here.any { it.serverId == server.id } }) {
            Text(stringResource(R.string.invite_joins), color = Palette.secondary)
            if (person == null) Field(name, { name = it }, stringResource(R.string.people_name), KeyboardType.Text)
        }
        for (server in invitation.servers) key(server) { ServerCard(app, server, done[server]) { taken(server, it) } }
        ActionButton(stringResource(if (done.isEmpty()) R.string.invite_later else R.string.invite_done), onClose, Modifier.padding(top = 16.dp), main = done.size == invitation.servers.size)
    }
}

@Composable
private fun ServerCard(app: TribuneApp, server: Invitation.Server, account: Account?, onAccount: (Account) -> RequestCenter) {
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<Throwable?>(null) }
    val scope = rememberCoroutineScope()
    val network by app.tailnet.status.collectAsStateWithLifecycle()
    val url = server.url
    Column(Modifier.fillMaxWidth().padding(top = 14.dp), Arrangement.spacedBy(10.dp)) {
        Text(server.title, style = Type.section)
        Text(if (url != null) "${server.kind.title} · ${Invitation.written(url)}" else server.kind.title, style = Type.label)
        if (account != null) return Text(stringResource(R.string.tracking_connected_as, account.userName), color = Palette.secondary)
        if (server.tailscale != null && !network.isRunning) {
            Text(stringResource(R.string.invite_needs_tailscale), color = Palette.secondary)
            if (app.tailnet.isAvailable) TailnetForm(app)
        }
        if (url == null) {
            Text(stringResource(R.string.invite_plex_about), color = Palette.secondary)
            return PlexForm(app, { onAccount(it) }, only = server.id) { throughTailscale(app, server) }
        }
        fun submit() {
            if (busy) return
            busy = true; error = null
            scope.launch {
                try {
                    val address = throughTailscale(app, server) ?: Invitation.written(url)
                    val got = app.signIn.withPassword(address, server.user!!, password, only = server.id)
                    // A Silo takes requests too, with the same sign-in.
                    onAccount(got).follow(address, got, server.user, password)
                } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e }
                busy = false
            }
        }
        Text(stringResource(R.string.invite_as, server.user.orEmpty()))
        Field(password, { password = it }, stringResource(R.string.field_password), KeyboardType.Password, last = true, onDone = ::submit)
        error?.let { Text(explain(it), color = Palette.error) }
        ActionButton(stringResource(if (busy) R.string.signing_in else R.string.sign_in), ::submit, Modifier.fillMaxWidth(), main = true, enabled = !busy)
    }
}

/** Sends this app's requests to the machine through its Tailscale. Its address, for a server that has one of its own. */
private fun throughTailscale(app: TribuneApp, server: Invitation.Server): String? {
    val network = app.tailnet.status.value
    if (!network.isRunning) return null
    val url = server.url
    val machine = network.machines.firstOrNull { url != null && it.isNamed(url.host) } ?: server.tailscale?.let { name -> network.machines.firstOrNull { it.name.equals(name, true) } } ?: return null
    app.tailnet.choose(machine, true)
    return url?.takeIf { server.kind != ServerKind.PLEX && !it.isHttps }?.let { Invitation.written(it.newBuilder().host(machine.address).build()) }
}
