// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.style.TextOverflow
import kotlinx.serialization.Serializable
import com.ari1008.tribune.services.KeyedService
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.BuildConfig
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.alerts.isTv
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.live.Reading
import com.ari1008.tribune.music.Crossfade
import com.ari1008.tribune.people.Access
import com.ari1008.tribune.people.ViewerBadge
import com.ari1008.tribune.requests.LinkButton
import com.ari1008.tribune.requests.RequestTarget
import com.ari1008.tribune.stutter.StutterSheet
import com.ari1008.tribune.update.UpdateSection
import com.ari1008.tribune.widgets.ArrivalsWidget
import com.ari1008.tribune.widgets.TeamsWidget
import com.ari1008.tribune.widgets.ToWatchWidget
import java.text.DateFormat
import java.util.Date

/** A part of the account that has a page of its own. */
@Serializable
enum class AccountPart(val title: Int) { PLAYBACK(R.string.playback), SERVERS(R.string.servers), LIVE(R.string.tab_live), MUSIC(R.string.music), WIDGETS(R.string.widgets), TRANSFER(R.string.transfer), ABOUT(R.string.account_about), NEWS(R.string.news), DIAGNOSTICS(R.string.diagnostics) }

/** One line to each thing that can be set, under a few headings: who, where from, what with, and this device. */
@Composable
fun AccountPage(app: TribuneApp, server: MediaServer, access: Access, navigator: Navigator) {
    val m = LocalMetrics.current
    val people = access.people
    val seerr by app.requests.account.collectAsStateWithLifecycle()
    val keys by app.keys.keys.collectAsStateWithLifecycle()
    val tracking by app.tracking.state.collectAsStateWithLifecycle()
    val live by app.live.state.collectAsStateWithLifecycle()
    val home by app.manager.state.collectAsStateWithLifecycle()
    val updates by app.updates.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { app.live.open(); if (access.isManager) app.manager.look() }
    var stutters by remember { mutableStateOf(false) }
    fun part(one: AccountPart) = navigator.open(Page.Settings(one))
    Column(Modifier.fillMaxSize().openedPage()) {
        PageHeader(stringResource(R.string.tab_account), navigator::back)
        PageScroll { Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(bottom = 24.dp).navigationBarsPadding().widthIn(max = 720.dp)) {
            val me = people.active
            AccountCard(stringResource(R.string.people), Hue.FAVORITES) {
                if (me != null) Row(Modifier.padding(horizontal = m.inset, vertical = 8.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) { ViewerBadge(me, 44.dp); Text(me.name, style = Type.section) }
                if (me != null) AccountLine("who", stringResource(R.string.people_change), null, Icons.person, Hue.FAVORITES, first = true, onClick = app.people::offer)
                if (access.isManager) AccountLine("people", stringResource(if (people.isShared) R.string.people_manage else R.string.people_add), stringResource(R.string.account_people_about), Icons.plus, Hue.FAVORITES, first = me == null) { navigator.open(Page.People) }
                else if (!access.isChild && me != null) AccountLine("mine", stringResource(R.string.people_mine), null, Icons.lock, Hue.FAVORITES) { navigator.open(Page.PersonSettings(me.id)) }
            }
            if (access.isManager) AccountCard(stringResource(R.string.servers), Hue.FILMS) {
                AccountLine("servers", stringResource(R.string.servers_mine), server.parts.joinToString(", ") { server.label(it) }, Icons.library, Hue.FILMS) { part(AccountPart.SERVERS) }
                AccountLine("addServer", stringResource(R.string.server_add), null, Icons.plus, Hue.FILMS) { navigator.open(Page.AddServer) }
                if (server.parts.size > 1) AccountLine("joined", stringResource(R.string.joined_libraries), null, Icons.folder, Hue.FILMS) { navigator.open(Page.JoinedLibraries) }
                if (home.isOffered) AccountLine("manage", stringResource(R.string.manage), null, Icons.shield, Hue.FILMS) { navigator.open(Page.Manage) }
            }
            if (!access.isChild) AccountCard(stringResource(R.string.services_short), Hue.REQUESTS) {
                // First, and there from the start: nobody looks for it under another name.
                AccountLine("requests", stringResource(R.string.requests), seerr?.let { stringResource(R.string.seerr_connected, it.serverName, it.userName) } ?: stringResource(R.string.seerr_connect), Icons.plus, Hue.REQUESTS) { navigator.open(Page.SeerrAccount) }
                AccountLine("tracking", stringResource(R.string.tracking), tracking.clients.keys.joinToString(", ") { it.title }.ifEmpty { stringResource(R.string.account_tracking_none) }, Icons.eye, Hue.SHOWS) { navigator.open(Page.Tracking) }
                if (access.isManager) AccountLine("services", stringResource(R.string.services), KeyedService.entries.filter { it in keys }.joinToString(", ") { it.title }.ifEmpty { null }, Icons.star, Hue.DOWNLOADS) { navigator.open(Page.Services) }
                AccountLine("live", stringResource(R.string.tab_live), if (live.source != null) stringResource(R.string.live_count, live.channels.size) else stringResource(R.string.live_add), Icons.live, Hue.LIVE) { part(AccountPart.LIVE) }
                if (access.isManager && app.tailnet.isAvailable) AccountLine("tailscale", "Tailscale", null, Icons.shield, Hue.PLAIN) { navigator.open(Page.Tailscale) }
            }
            AccountCard(stringResource(R.string.account_device), Hue.RESUME) {
                AccountLine("home", stringResource(R.string.tab_home), stringResource(R.string.account_home_about), Icons.home, Hue.RESUME, first = access.isChild && me == null) { navigator.open(Page.HomeSettings) }
                AccountLine("subtitles", stringResource(R.string.subtitles), null, Icons.subtitles, Hue.SHOWS) { navigator.open(Page.Subtitles) }
                if (!m.isTv) AccountLine("downloads", stringResource(R.string.downloads), null, Icons.download, Hue.DOWNLOADS) { navigator.open(Page.Downloads) }
                AccountLine("playback", stringResource(R.string.playback), stringResource(R.string.playback_about), Icons.play, Hue.RESUME) { part(AccountPart.PLAYBACK) }
                if (!access.isChild) AccountLine("music", stringResource(R.string.music), null, Icons.note, Hue.COLLECTIONS) { part(AccountPart.MUSIC) }
                if (widgetsHere() != null) AccountLine("widgets", stringResource(R.string.widgets), null, Icons.tiles, Hue.SPORT) { part(AccountPart.WIDGETS) }
                if (access.isManager) AccountLine("transfer", stringResource(R.string.transfer), null, Icons.code, Hue.PLAIN) { part(AccountPart.TRANSFER) }
                AccountLine("stutter", stringResource(R.string.stutter), null, Icons.speed, Hue.LIVE) { stutters = true }
                AccountLine("about", stringResource(R.string.account_about), updates.release?.let { stringResource(R.string.update_versions, "${it.version}", BuildConfig.VERSION_NAME) } ?: stringResource(R.string.version, BuildConfig.VERSION_NAME), Icons.info, Hue.PLAIN) { part(AccountPart.ABOUT) }
            }
        } }
    }
    if (stutters) StutterSheet(app, { null }) { stutters = false }
}

@Composable
private fun AccountCard(title: String, hue: Hue, content: @Composable () -> Unit) = GlassCard { SectionTitle(title, Modifier.padding(bottom = 4.dp), hue = hue); content() }

/** A thing that can be set, how it stands now, and the way to it. */
@Composable
internal fun AccountLine(id: String, name: String, about: String?, icon: ImageVector, hue: Hue, first: Boolean = false, onClick: () -> Unit) {
    val m = LocalMetrics.current
    Pressable(onClick, Modifier.fillMaxWidth().padding(horizontal = 6.dp).remembersFocus(id, first), RoundedCornerShape(14.dp), grows = false, outlined = false) { focused ->
        val lit = focused && m.isTv
        Row(Modifier.fillMaxWidth().background(if (lit) Color.White else Color.Transparent).padding(horizontal = m.inset - 6.dp, vertical = if (m.isTv) 7.dp else 11.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            Icon(icon, null, Modifier.size(if (m.isTv) 18.dp else 22.dp), if (lit) Palette.onWhite else hue.color)
            Column(Modifier.weight(1f)) {
                Text(name, color = if (lit) Palette.onWhite else Palette.text, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (!about.isNullOrEmpty()) Text(about, color = if (lit) Color(0xFF55555B) else Palette.secondary, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Icon(Icons.chevron, null, Modifier.size(18.dp), if (lit) Palette.onWhite else Palette.secondary)
        }
    }
}

/** One of the account's parts on its own page. */
@Composable
fun AccountPartPage(app: TribuneApp, server: MediaServer, access: Access, part: AccountPart, navigator: Navigator) = FormPage(stringResource(part.title), navigator) {
    when (part) {
        AccountPart.SERVERS -> {
            for (one in server.parts) SignedInServer(app, server, one)
            if (server.parts.distinctBy { it.account.serverId }.size > 1) FirstServer(app, server)
            Text(stringResource(R.string.server_add_about), Modifier.padding(top = 16.dp), Palette.secondary)
            ActionButton(stringResource(R.string.server_add), { navigator.open(Page.AddServer) }, Modifier.remembersFocus("addServer"), Icons.plus)
        }
        AccountPart.LIVE -> { LiveSection(app, access, navigator); FilmsSection(app, access, navigator) }
        AccountPart.PLAYBACK -> PlayTasteSection(app)
        AccountPart.MUSIC -> MusicSection(app)
        AccountPart.WIDGETS -> WidgetButtons()
        AccountPart.TRANSFER -> {
            Text(stringResource(R.string.transfer_about), color = Palette.secondary)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                ActionButton(stringResource(R.string.transfer_send_short), { navigator.open(Page.SendSettings) }, Modifier.remembersFocus("send", first = true))
                ActionButton(stringResource(R.string.transfer_receive_short), { navigator.open(Page.ReceiveSettings) }, Modifier.remembersFocus("receive"))
            }
        }
        AccountPart.NEWS -> NewsPart()
        AccountPart.DIAGNOSTICS -> DiagnosticsPart(app, server)
        AccountPart.ABOUT -> {
            if (BuildConfig.UPDATES_ITSELF && !access.isChild) UpdateSection(app)
            Text(stringResource(R.string.version, BuildConfig.VERSION_NAME), Modifier.padding(top = 16.dp), Palette.secondary, style = Type.small)
            ActionButton(stringResource(R.string.news), { navigator.open(Page.Settings(AccountPart.NEWS)) }, Modifier.remembersFocus("news"), Icons.star)
            if (!access.isChild) ActionButton(stringResource(R.string.diagnostics), { navigator.open(Page.Settings(AccountPart.DIAGNOSTICS)) }, Modifier.remembersFocus("diagnostics"), Icons.info)
            Text(stringResource(R.string.about), color = Palette.secondary, style = Type.small)
            Text(stringResource(R.string.open_source), color = Palette.secondary, style = Type.small)
        }
    }
}

@Composable
private fun MusicSection(app: TribuneApp) {
    Switch(stringResource(R.string.music_level), stringResource(R.string.music_level_about), app.music.isLevelled, onChange = app.music::level)
    Text(stringResource(R.string.music_fade), style = Type.label)
    Text(stringResource(R.string.music_fade_about), color = Palette.secondary, style = Type.small)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (seconds in Crossfade.CHOICES) Chip(if (seconds == 0) stringResource(R.string.music_fade_off) else stringResource(R.string.music_fade_seconds, seconds), app.music.fadeSeconds == seconds, { app.music.fade(seconds) }, Modifier.remembersFocus("fade$seconds"))
    }
}

/** One of the servers, and the way out of it. */
@Composable
private fun SignedInServer(app: TribuneApp, all: MediaServer, server: MediaServer) = key(server.owner) {
    var asking by remember { mutableStateOf(false) }
    Text(stringResource(R.string.signed_in_as, server.account.userName, all.label(server)), style = Type.label)
    val spot = Modifier.remembersFocus("signOut:${server.owner}")
    // The question takes the remote from the button it replaces, by its name: with nothing focused, it would leap to the top of the page.
    if (asking) {
        Text(stringResource(R.string.sign_out_question))
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            ActionButton(stringResource(R.string.cancel), { asking = false }, spot)
            ActionButton(stringResource(R.string.sign_out), { app.signOut(server) }, main = true)
        }
    } else ActionButton(stringResource(R.string.sign_out), { asking = true }, spot)
    LinkButton(app, server, all.label(server))
}

/** Which server plays what several have. */
@Composable
private fun FirstServer(app: TribuneApp, all: MediaServer) {
    var first by remember { mutableStateOf(app.firstServer) }
    Text(stringResource(R.string.first_server), Modifier.padding(top = 16.dp), style = Type.section)
    Text(stringResource(R.string.first_server_about), color = Palette.secondary)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        // In an order that stays: the button pressed must not leave from under the remote.
        for (one in all.parts.distinctBy { it.account.serverId }.sortedBy { all.label(it) }) {
            val id = one.account.serverId
            Chip(all.label(one), id == first, { first = id; app.prefer(id) }, Modifier.remembersFocus("first:$id"))
        }
    }
}

/** Which server's gaps can be asked for, once there are several and somewhere to ask. */
@Composable
internal fun RequestedServer(app: TribuneApp, all: MediaServer) {
    val account by app.requests.account.collectAsStateWithLifecycle()
    val chosen by app.requestTarget.id.collectAsStateWithLifecycle()
    val servers = all.parts.distinctBy { it.account.serverId }.sortedBy { all.label(it) }
    if (account == null || servers.size < 2) return
    val current = RequestTarget.among(all, chosen)
    Text(stringResource(R.string.request_target), Modifier.padding(top = 16.dp), style = Type.section)
    Text(stringResource(R.string.request_target_about), color = Palette.secondary)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Chip(stringResource(R.string.request_target_all), current == null, { app.requestFor(null) }, Modifier.remembersFocus("target:"))
        for (one in servers) { val id = one.account.serverId; Chip(all.label(one), id == current, { app.requestFor(id) }, Modifier.remembersFocus("target:$id")) }
    }
}

/** The subscription's films and series, and the lock on its pornography. */
@Composable
private fun FilmsSection(app: TribuneApp, access: Access, navigator: Navigator) {
    val live by app.live.state.collectAsStateWithLifecycle()
    val films by app.films.state.collectAsStateWithLifecycle()
    val locks by app.adults.locksSomething.collectAsStateWithLifecycle()
    if (live.source == null) return
    LaunchedEffect(Unit) { app.films.read() }
    if (live.source?.isXtream == true && access.ownsLive) {
        Text(stringResource(R.string.iptv_section), Modifier.padding(top = 16.dp), style = Type.section)
        Text(
            when {
                !films.isOn -> stringResource(R.string.iptv_hidden)
                films.isEmpty && films.isReading -> stringResource(R.string.iptv_reading)
                films.isEmpty && films.error != null -> stringResource(R.string.iptv_failed)
                films.isEmpty -> stringResource(R.string.iptv_none)
                else -> stringResource(R.string.iptv_count, films.films, films.series)
            }, style = Type.label,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            ActionButton(stringResource(if (films.isOn) R.string.iptv_hide else R.string.iptv_show), { app.films.show(!films.isOn) })
            if (films.isOn) ActionButton(stringResource(if (films.isReading) R.string.live_refreshing else R.string.iptv_refresh), { app.films.read(force = true) }, enabled = !films.isReading)
        }
    }
    if (locks) {
        Text(stringResource(R.string.adult), Modifier.padding(top = 16.dp), style = Type.section)
        Text(stringResource(R.string.adult_about), color = Palette.secondary)
        ActionButton(stringResource(R.string.adult_manage), { navigator.open(Page.Adults) }, Modifier.remembersFocus("adults"), Icons.lock)
    }
}

/** The live TV subscription. Its address is never shown: it can hold the login. */
@Composable
private fun LiveSection(app: TribuneApp, access: Access, navigator: Navigator) {
    if (!access.hasLive) {
        Text(stringResource(R.string.live_own_about), color = Palette.secondary)
        return ActionButton(stringResource(R.string.live_own_add), { navigator.open(Page.OwnLive) }, Modifier.remembersFocus("ownLive"), Icons.plus)
    }
    val live = app.live
    val state by live.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { live.open() }
    var asking by remember { mutableStateOf(false) }
    val recordings by app.recordings.all.collectAsStateWithLifecycle()
    val recorder by app.dispatcharr.state.collectAsStateWithLifecycle()
    if (state.opened && state.source == null) {
        Text(stringResource(R.string.live_add_about), color = Palette.secondary)
        ActionButton(stringResource(R.string.live_add), { navigator.open(Page.Live) }, Modifier.remembersFocus("addLive"), Icons.plus)
        if (recordings.isEmpty() && recorder.link == null) return
    }
    ActionButton(stringResource(R.string.recordings), { navigator.open(Page.Recordings) }, Modifier.remembersFocus("recordings"), Icons.record)
    val source = state.source ?: return
    val locked by app.folderLock.state.collectAsStateWithLifecycle()
    if (access.ownsLive) ActionButton(stringResource(R.string.live_settings), { navigator.open(Page.LiveSettings) }, Modifier.remembersFocus("liveSettings"), Icons.live)
    if (locked.folders.isNotEmpty()) ActionButton(stringResource(R.string.live_locked_folders), { navigator.open(Page.FolderCode()) }, Modifier.remembersFocus("lockedFolders"), Icons.lock)
    val until = source.expiresAt?.let { stringResource(R.string.live_expires, DateFormat.getDateInstance(DateFormat.LONG).format(Date(it))) }
    Text(listOfNotNull(stringResource(R.string.live_count, state.channels.size), until).joinToString(" · "), style = Type.label)
    if (!access.ownsLive) return
    if (asking) {
        Text(stringResource(R.string.live_remove_question))
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            ActionButton(stringResource(R.string.cancel), { asking = false }, Modifier.remembersFocus("removeLive"))
            ActionButton(stringResource(R.string.live_remove), { asking = false; if (access.isManager) { app.downloads.removeAdults(); app.recordings.removeAdults() }; live.disconnect() }, main = true)
        }
    } else Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        ActionButton(stringResource(if (state.reading == Reading.NOTHING) R.string.live_refresh else R.string.live_refreshing), live::refresh, enabled = state.reading == Reading.NOTHING)
        ActionButton(stringResource(R.string.live_remove), { asking = true }, Modifier.remembersFocus("removeLive"))
    }
}

/** Null where no widget can be placed from here. */
@Composable
private fun widgetsHere(): AppWidgetManager? {
    val context = LocalContext.current
    return remember { if (Build.VERSION.SDK_INT >= 26 && !isTv(context)) AppWidgetManager.getInstance(context)?.takeIf { it.isRequestPinAppWidgetSupported } else null }
}

/** Asks the device's home page to take a widget, for those who never look in its list. */
@Composable
private fun WidgetButtons() {
    val context = LocalContext.current
    val manager = widgetsHere() ?: return
    Text(stringResource(R.string.widgets_about), color = Palette.secondary)
    for ((name, widget) in listOf(R.string.widget_to_watch to ToWatchWidget::class.java, R.string.widget_arrivals to ArrivalsWidget::class.java, R.string.widget_teams to TeamsWidget::class.java))
        ActionButton(stringResource(name), { if (Build.VERSION.SDK_INT >= 26) manager.requestPinAppWidget(ComponentName(context, widget), null, null) }, icon = Icons.plus)
}
