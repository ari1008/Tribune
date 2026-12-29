// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.invite

import android.content.Intent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.ServerKind
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.FormPage
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.QrCode
import com.ari1008.tribune.ui.Switch
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.remembersFocus

/** Makes a code for someone of the family: they scan it, and only have their password to type. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun InvitePage(app: TribuneApp, navigator: Navigator) {
    val people by app.people.state.collectAsStateWithLifecycle()
    val ids by app.trackingApps.ids.collectAsStateWithLifecycle()
    val machines by app.tailnet.chosen.collectAsStateWithLifecycle()
    val homes = remember { app.homeAccounts.distinctBy { it.serverId } }
    var name by remember { mutableStateOf("") }
    val left = remember { mutableStateMapOf<String, Boolean>() }
    val addresses = remember { mutableStateMapOf<String, String>().apply { homes.forEach { put(it.serverId, Invitation.address(it.serverUrl)?.let(Invitation::written).orEmpty()) } } }
    val users = remember { mutableStateMapOf<String, String>() }
    fun machine(home: Account) = Invitation.address(if (home.kind == ServerKind.PLEX) home.serverUrl else addresses[home.serverId].orEmpty())?.let { url -> machines.firstOrNull { it.isNamed(url.host) }?.name }
    /** Null while something is missing. */
    fun server(home: Account): Invitation.Server? =
        if (home.kind == ServerKind.PLEX) Invitation.Server(home.kind, home.serverId, home.serverName, tailscale = machine(home))
        else Invitation.address(addresses[home.serverId].orEmpty())?.let { url -> users[home.serverId]?.trim()?.ifEmpty { null }?.let { Invitation.Server(home.kind, home.serverId, home.serverName, url, it, machine(home)) } }
    val given = homes.filter { left[it.serverId] != true }
    val servers = given.map(::server)

    FormPage(stringResource(R.string.invite), navigator) {
        Text(stringResource(R.string.invite_about), color = Palette.secondary)
        val others = people.viewers.filter { !it.isFirst }
        if (others.isNotEmpty()) FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            for ((at, one) in others.withIndex()) Chip(one.name, name == one.name, {
                name = one.name
                users.clear(); app.ownAccounts(one.id).forEach { users[it.serverId] = it.userName }
            }, Modifier.remembersFocus("who:${one.id}", first = at == 0))
        }
        Field(name, { name = it }, stringResource(R.string.people_name), KeyboardType.Text, modifier = Modifier.remembersFocus("name"))
        // Not on the name, where a TV would open its keyboard at once.
        for ((at, home) in homes.withIndex()) {
            val id = home.serverId
            val isGiven = left[id] != true
            Switch(home.serverName, home.kind.title, isGiven, Modifier.padding(top = 10.dp).remembersFocus("server:$id", first = at == 0 && others.isEmpty())) { left[id] = !it }
            if (!isGiven) continue
            if (home.kind == ServerKind.PLEX) { Text(stringResource(R.string.invite_plex_share), color = Palette.secondary); continue }
            Field(users[id].orEmpty(), { users[id] = it }, stringResource(R.string.invite_user, home.kind.title), KeyboardType.Text)
            Field(addresses[id].orEmpty(), { addresses[id] = it }, stringResource(R.string.invite_address), KeyboardType.Uri)
            val url = Invitation.address(addresses[id].orEmpty())
            val through = machine(home)
            when {
                url == null -> Text(stringResource(R.string.invite_address_wrong), color = Palette.progress)
                through != null -> Text(stringResource(R.string.invite_tailscale, through), color = Palette.secondary, style = Type.small)
                Invitation.isAtHome(url) -> Text(stringResource(R.string.invite_at_home), color = Palette.secondary, style = Type.small)
            }
        }
        val ready = servers.filterNotNull().takeIf { it.isNotEmpty() && it.size == servers.size }
        Text(stringResource(R.string.invite_code), Modifier.padding(top = 16.dp), style = Type.section)
        if (ready == null) Text(stringResource(R.string.invite_missing), color = Palette.secondary)
        else {
            val link = Invitation(name.trim().ifEmpty { null }, ready.take(10), ids).link
            Text(stringResource(R.string.invite_how), color = Palette.secondary)
            Text(stringResource(R.string.invite_holds), color = Palette.secondary, style = Type.small)
            QrCode(link, stringResource(R.string.invite_code), 260.dp)
            if (!LocalMetrics.current.isTv) {
                val context = LocalContext.current
                val title = stringResource(R.string.invite_share)
                ActionButton(title, { runCatching { context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, link), title)) } }, icon = Icons.next)
            } else ActionButton(stringResource(R.string.invite_done), navigator::back, Modifier.remembersFocus("done")) // The remote needs somewhere to go for the code to come up.
        }
    }
}
