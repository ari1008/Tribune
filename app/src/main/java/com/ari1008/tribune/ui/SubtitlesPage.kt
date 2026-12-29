// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.annotation.OptIn
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.media3.common.text.Cue
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.SubtitleView
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.people.peopleHere
import com.ari1008.tribune.player.dress
import com.ari1008.tribune.subtitles.Languages
import com.ari1008.tribune.subtitles.SubtitleError
import com.ari1008.tribune.subtitles.SubtitleService
import com.ari1008.tribune.subtitles.SubtitleTaste
import kotlinx.coroutines.launch

/** How the person here likes their subtitles, and for who runs the app, the accounts with the services that have some. */
@Composable
fun SubtitlesPage(app: TribuneApp, navigator: Navigator) {
    val people = peopleHere(app)
    PageScroll {
        Column(Modifier.fillMaxSize().openedPage().imePadding().verticalScroll(rememberScrollState()).padding(vertical = 12.dp), Arrangement.spacedBy(14.dp)) {
            PageHeader(stringResource(R.string.subtitles), navigator::back)
            Column(Modifier.padding(horizontal = LocalMetrics.current.margin).widthIn(max = 620.dp), Arrangement.spacedBy(10.dp)) {
                Tastes(app)
                if (people.isManager) Services(app)
            }
        }
    }
}

@Composable
private fun Tastes(app: TribuneApp) {
    val taste by app.tastes.state.collectAsStateWithLifecycle()
    val change = app.tastes::change
    val wanted = Languages.display(taste.wanted)
    Text(stringResource(R.string.taste_when), style = Type.section)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (mode in SubtitleTaste.Mode.entries) {
            val name = when (mode) {
                SubtitleTaste.Mode.SERVER -> stringResource(R.string.taste_server)
                SubtitleTaste.Mode.FOREIGN -> stringResource(R.string.taste_foreign)
                SubtitleTaste.Mode.ALWAYS -> stringResource(R.string.taste_always)
            }
            Chip(name, taste.mode == mode, { change(taste.copy(mode = mode)) }, Modifier.remembersFocus("mode:$mode", first = mode == SubtitleTaste.Mode.SERVER))
        }
    }
    Text(when (taste.mode) {
        SubtitleTaste.Mode.SERVER -> stringResource(R.string.taste_server_about)
        SubtitleTaste.Mode.FOREIGN -> stringResource(R.string.taste_foreign_about, wanted)
        SubtitleTaste.Mode.ALWAYS -> stringResource(R.string.taste_always_about, wanted)
    }, color = Palette.secondary, style = Type.small)

    Text(stringResource(R.string.online_language), Modifier.padding(top = 16.dp), style = Type.section)
    var all by remember { mutableStateOf(false) }
    val short = remember { (listOf(taste.wanted) + Languages.preferred()).distinct() }
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (code in if (all) (short + Languages.common.sortedBy(Languages::display)).distinct() else (short + taste.wanted).distinct())
            Chip(Languages.display(code), code == taste.wanted, { change(taste.copy(language = code)) }, Modifier.remembersFocus("language:$code"))
        // It stays, so that the remote is not left with nothing under it.
        Chip(stringResource(if (all) R.string.taste_fewer else R.string.taste_more), false, { all = !all }, Modifier.remembersFocus("languages"))
    }
    Switch(stringResource(R.string.taste_online), stringResource(R.string.taste_online_about), taste.looksOnline, Modifier.remembersFocus("online")) { change(taste.copy(looksOnline = it)) }

    Text(stringResource(R.string.subtitle_size), Modifier.padding(top = 16.dp), style = Type.section)
    // Above what changes it: a remote only brings into view what it is on.
    Sample(taste)
    SubtitleSizes(taste, change)
    Switch(stringResource(R.string.taste_boxed), stringResource(R.string.taste_boxed_about), taste.isBoxed, Modifier.remembersFocus("boxed")) { change(taste.copy(isBoxed = it)) }
}

@Composable
internal fun SubtitleSizes(taste: SubtitleTaste, change: (SubtitleTaste) -> Unit) =
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (size in SubtitleTaste.Size.entries) {
            val name = when (size) { SubtitleTaste.Size.SMALL -> R.string.size_small; SubtitleTaste.Size.NORMAL -> R.string.size_normal; SubtitleTaste.Size.LARGE -> R.string.size_large; SubtitleTaste.Size.HUGE -> R.string.size_huge }
            Chip(stringResource(name), taste.size == size, { change(taste.copy(size = size)) }, Modifier.remembersFocus("size:$size"))
        }
    }

/** A picture's worth of sky, with a line drawn as the player will. */
@OptIn(UnstableApi::class)
@Composable
private fun Sample(taste: SubtitleTaste) {
    val line = stringResource(R.string.taste_sample)
    Box(Modifier.widthIn(max = if (LocalMetrics.current.isTv) 380.dp else 460.dp).fillMaxWidth().aspectRatio(16f / 9).clip(RoundedCornerShape(LocalMetrics.current.corner)).background(Brush.verticalGradient(listOf(Color(0xFF6B93B8), Color(0xFFD9C7A5), Color(0xFF4F5B4A))))) {
        AndroidView({ SubtitleView(it) }, Modifier.fillMaxSize()) { it.dress(taste); it.setCues(listOf(Cue.Builder().setText(line).build())) }
    }
}

/** What they type is checked by the service, then kept encrypted. */
@Composable
private fun Services(app: TribuneApp) {
    val logins by app.subtitles.logins.collectAsStateWithLifecycle()
    var typing by remember { mutableStateOf<SubtitleService?>(null) }
    Text(stringResource(R.string.online_services), Modifier.padding(top = 24.dp), style = Type.page)
    Text(stringResource(R.string.online_about), color = Palette.secondary)
    for (service in SubtitleService.entries) {
        Text(service.title, Modifier.padding(top = 16.dp), style = Type.section)
        when {
            service.keyPage == null -> Text(stringResource(R.string.online_no_account), color = Palette.secondary)
            service in logins -> {
                Text(stringResource(R.string.online_connected), style = Type.label)
                ActionButton(stringResource(R.string.online_disconnect), { app.subtitles.disconnect(service) }, Modifier.remembersFocus(service.name))
            }
            typing == service -> Form(app, service) { typing = null }
            else -> ActionButton(stringResource(R.string.online_connect), { typing = service }, Modifier.remembersFocus(service.name))
        }
    }
}

@Composable
private fun Form(app: TribuneApp, service: SubtitleService, onDone: () -> Unit) {
    var key by remember { mutableStateOf("") }
    var name by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<SubtitleError?>(null) }
    val scope = rememberCoroutineScope()
    val browser = LocalUriHandler.current
    val signsIn = service == SubtitleService.OPENSUBTITLES
    val ready = !busy && key.isNotBlank() && (!signsIn || name.isNotBlank() && password.isNotEmpty())
    fun connect() {
        if (!ready) return
        busy = true; error = null
        scope.launch {
            try { app.subtitles.connect(service, key, name, password); onDone() } catch (e: SubtitleError) { error = e } finally { busy = false }
        }
    }
    val page = service.keyPage.orEmpty()
    Text(stringResource(R.string.online_key_page, page.removePrefix("https://")), color = Palette.secondary)
    if (!LocalMetrics.current.isTv) ActionButton(stringResource(R.string.online_key_open), { runCatching { browser.openUri(page) } })
    Field(key, { key = it }, stringResource(R.string.online_key), KeyboardType.Password, last = !signsIn, onDone = ::connect)
    if (signsIn) {
        Field(name, { name = it }, stringResource(R.string.field_username), KeyboardType.Text)
        Field(password, { password = it }, stringResource(R.string.field_password), KeyboardType.Password, last = true, onDone = ::connect)
    }
    error?.let { Text(explain(it), color = Palette.progress) }
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        ActionButton(stringResource(R.string.cancel), onDone)
        ActionButton(stringResource(if (busy) R.string.online_connecting else R.string.online_connect), ::connect, main = true, enabled = ready)
    }
}
