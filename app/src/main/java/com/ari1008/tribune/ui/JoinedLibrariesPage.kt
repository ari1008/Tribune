// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.GroupChoices
import com.ari1008.tribune.data.LibraryGroup
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.PlacedLibrary
import com.ari1008.tribune.live.NameSheet
import com.ari1008.tribune.live.SheetFrame
import kotlinx.coroutines.delay

private const val GROUPS = "library groups"

/** Which libraries of several servers are shown as one. Nothing is changed on the servers. */
@Composable
fun JoinedLibrariesPage(app: TribuneApp, server: MediaServer, navigator: Navigator) {
    val choices by app.groups.choices.collectAsStateWithLifecycle()
    var resets by remember { mutableStateOf(false) }
    GroupsFrame(server, { null }, navigator) { groups ->
        val (joined, alone) = groups.partition { it.isJoined }
        if (joined.isNotEmpty()) {
            Heading(stringResource(R.string.joined), stringResource(R.string.joined_about))
            joined.forEachIndexed { i, it -> GroupLine(server, it, i == 0) { navigator.open(Page.JoinedLibrary(it.members[0].key)) } }
        }
        if (alone.isNotEmpty()) {
            Heading(stringResource(R.string.joined_apart), stringResource(R.string.joined_apart_about))
            alone.forEachIndexed { i, it -> GroupLine(server, it, i == 0 && joined.isEmpty()) { navigator.open(Page.JoinedLibrary(it.members[0].key)) } }
        }
        if (!choices.isEmpty) ActionButton(stringResource(R.string.joined_reset), { resets = true }, Modifier.padding(top = 16.dp).remembersFocus("reset"), Icons.replay)
    }
    if (resets) SheetFrame(stringResource(R.string.joined_reset), stringResource(R.string.joined_reset_about), { resets = false }) { focus ->
        Row(Modifier.padding(horizontal = 8.dp), Arrangement.spacedBy(10.dp)) {
            ActionButton(stringResource(R.string.joined_reset), { resets = false; app.groups.change(GroupChoices()) }, main = true)
            ActionButton(stringResource(R.string.cancel), { resets = false }, Modifier.focusRequester(focus))
        }
    }
}

/** One group, or one library by itself: what it holds, its name, and what it can be joined with. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun JoinedLibraryPage(app: TribuneApp, server: MediaServer, first: String, navigator: Navigator) {
    val choices by app.groups.choices.collectAsStateWithLifecycle()
    // The page follows this library from one group to the next.
    var followed by rememberSaveable { mutableStateOf(first) }
    var names by remember { mutableStateOf<LibraryGroup?>(null) }
    fun List<LibraryGroup>.here() = firstOrNull { one -> one.members.any { it.key == followed } }
    GroupsFrame(server, { it.here()?.title }, navigator) { groups ->
        val group = groups.here() ?: return@GroupsFrame Text(stringResource(R.string.empty_library), color = Palette.secondary)
        Heading(stringResource(if (group.isJoined) R.string.joined_libraries else R.string.joined_library), null)
        for (member in group.members) key(member.key) {
            val name = member.library.name
            if (group.isJoined) LibraryLine(name, server.nameOf(member), Icons.minus, stringResource(R.string.joined_separate), Modifier.remembersFocus("off:${member.key}")) {
                if (member.key == followed) group.members.firstOrNull { it.key != followed }?.let { followed = it.key }
                app.groups.change(choices.separating(member))
            } else Column(Modifier.padding(horizontal = 12.dp, vertical = 6.dp)) { Names(name, server.nameOf(member), Palette.text, Palette.secondary) }
        }
        for (away in group.absent) Text(stringResource(R.string.joined_absent, server.nameOf(away)), Modifier.padding(horizontal = 12.dp), Palette.secondary, style = Type.small)
        val others = groups.filter { it.id != group.id && it.kind == group.kind }.flatMap { it.members }
        if (others.isNotEmpty()) {
            Heading(stringResource(R.string.joined_with), null)
            for (other in others) key(other.key) {
                LibraryLine(other.library.name, server.nameOf(other), Icons.plus, stringResource(R.string.joined_join), Modifier.remembersFocus("on:${other.key}")) { app.groups.change(choices.joining(other, group)) }
            }
        }
        FlowRow(Modifier.padding(top = 16.dp), Arrangement.spacedBy(10.dp), Arrangement.spacedBy(10.dp)) {
            if (group.isJoined) ActionButton(stringResource(R.string.joined_rename), { names = group }, Modifier.remembersFocus("name"), Icons.edit)
            if (group.isChosen || group.isNamed) ActionButton(stringResource(R.string.joined_automatic), { app.groups.change(choices.automatic(group)) }, Modifier.remembersFocus("automatic"), Icons.replay)
        }
    }
    names?.let { group ->
        NameSheet(stringResource(R.string.joined_rename), stringResource(R.string.joined_rename_about), group.title, group.members[0].library.name, allowsEmpty = true, onClose = { names = null }) {
            names = null
            app.groups.change(choices.renaming(group, it))
        }
    }
}

private fun MediaServer.nameOf(library: PlacedLibrary) = label(of(library.library.id))
private fun MediaServer.nameOf(server: String) = parts.firstOrNull { it.account.serverId == server }?.let(::label).orEmpty()

/** The groups as they are now. When what the remote was on goes, it is put back on the first line. */
@Composable
private fun GroupsFrame(server: MediaServer, name: (List<LibraryGroup>) -> String?, navigator: Navigator, content: @Composable ColumnScope.(List<LibraryGroup>) -> Unit) {
    val loaded = rememberLoaded(server, GROUPS) { server.groups() }
    val groups = loaded.value
    val lines = remember { FocusRequester() }
    var hasFocus by remember { mutableStateOf(false) }
    if (LocalMetrics.current.isTv) LaunchedEffect(groups) { delay(300); if (groups != null && !hasFocus) runCatching { lines.requestFocus() } }
    Column(Modifier.fillMaxSize().openedPage()) {
        PageHeader(groups?.let(name) ?: stringResource(R.string.joined_libraries), navigator::back)
        when {
            groups != null -> PageScroll { Column(
                Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = LocalMetrics.current.margin, vertical = 12.dp).navigationBarsPadding().widthIn(max = 620.dp)
                    .focusRequester(lines).onFocusChanged { hasFocus = it.hasFocus }.focusGroup(),
                Arrangement.spacedBy(8.dp),
            ) { content(groups) } }
            loaded.error != null -> Message(explain(loaded.error!!), action = stringResource(R.string.retry), onAction = loaded::retry)
            else -> Waiting()
        }
    }
}

@Composable
private fun Heading(title: String, about: String?) {
    Text(title, Modifier.padding(top = 14.dp), style = Type.section)
    if (about != null) Text(about, color = Palette.secondary)
}

@Composable
private fun GroupLine(server: MediaServer, group: LibraryGroup, first: Boolean, onOpen: () -> Unit) = key(group.id) {
    val servers = (group.members.map { server.nameOf(it) } + group.absent.map { server.nameOf(it) }).distinct().joinToString(", ")
    LibraryLine(group.title, servers, Icons.chevron, null, Modifier.remembersFocus("group:${group.id}", first), onOpen)
}

@Composable
private fun LibraryLine(name: String, server: String, icon: ImageVector, action: String?, modifier: Modifier, onClick: () -> Unit) {
    Pressable(onClick, modifier.fillMaxWidth(), RoundedCornerShape(12.dp), grows = false, outlined = false, label = listOfNotNull(action, name, server).joinToString(", ")) { focused ->
        val lit = focused && LocalMetrics.current.isTv
        val ink = if (lit) Palette.onWhite else Palette.text
        Row(Modifier.fillMaxWidth().background(if (lit) Color.White else Palette.surface).padding(horizontal = 12.dp, vertical = 10.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) { Names(name, server, ink, if (lit) Palette.onWhite else Palette.secondary) }
            if (action != null) Text(action, color = ink, style = Type.small)
            Icon(icon, null, Modifier.size(20.dp), ink)
        }
    }
}

@Composable
private fun Names(name: String, server: String, ink: Color, quiet: Color) {
    Text(name, color = ink, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
    Text(server, color = quiet, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
}
