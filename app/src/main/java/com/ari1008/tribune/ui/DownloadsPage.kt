// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.text.format.Formatter
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.people.peopleHere
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitleSource
import com.ari1008.tribune.data.asSong
import com.ari1008.tribune.downloads.Download
import com.ari1008.tribune.downloads.DownloadRules
import com.ari1008.tribune.downloads.DownloadSettings
import com.ari1008.tribune.downloads.DownloadState
import com.ari1008.tribune.downloads.SmartShow
import com.ari1008.tribune.downloads.show
import com.ari1008.tribune.downloads.Trouble
import kotlinx.coroutines.launch

/** Zero is the file as it is on the server. */
private val QUALITIES = listOf(0, 8000, 4000, 2000, 720)

private class Group(val key: String, val name: String?, val season: Int?, val downloads: List<Download>)

/** Films first, then each season of each series, then each album. */
private fun grouped(all: List<Download>): List<Group> {
    val (songs, titles) = all.partition { it.title.song != null }
    val (episodes, films) = titles.partition { it.title.kind == Kind.EPISODE }
    return listOfNotNull(films.sortedBy { it.title.name.lowercase() }.takeIf { it.isNotEmpty() }?.let { Group("films", null, null, it) }) +
        episodes.groupBy { it.title.seriesId to it.title.seasonNumber }.map { (key, list) ->
            Group("$key", list.first().title.seriesName.orEmpty(), key.second, list.sortedBy { it.title.number ?: 0 })
        }.sortedWith(compareBy({ it.name?.lowercase() }, { it.season ?: 0 })) +
        songs.groupBy { it.title.song?.albumId ?: it.title.song?.album }.map { (key, list) ->
            Group("album:$key", list.first().title.song?.run { listOfNotNull(artist, album).joinToString(" · ") }.orEmpty(), null, list.sortedWith(compareBy({ it.title.song?.disc ?: 0 }, { it.title.song?.number ?: 0 })))
        }.sortedBy { it.name?.lowercase() }
}

@Composable
fun DownloadsPage(app: TribuneApp, server: MediaServer, navigator: Navigator, embedded: Boolean = false) {
    LaunchedEffect(Unit) { app.live.open() }
    val m = LocalMetrics.current
    val context = LocalContext.current
    val every by app.downloads.all.collectAsStateWithLifecycle()
    val settings by app.downloads.settings.collectAsStateWithLifecycle()
    val shield by app.adults.shield.collectAsStateWithLifecycle()
    val shows by app.downloads.shows.collectAsStateWithLifecycle()
    // The subscription may be read from the device after this page opens.
    val live by app.live.state.collectAsStateWithLifecycle()
    val owners = remember(live.source, server) { server.parts.mapTo(hashSetOf(app.films.owner)) { it.owner } }
    val mine = every.filter { it.owner in owners && !it.isHidden(shield) && app.downloads.suits(it) }
    val others = every.filter { it.owner !in owners }
    var removing by remember { mutableStateOf<String?>(null) }
    var removingAll by remember { mutableStateOf(false) }
    fun size(all: List<Download>) = Formatter.formatShortFileSize(context, all.sumOf { it.received })

    PageFrame(stringResource(R.string.downloads), navigator, embedded) {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(m.margin, 8.dp, m.margin, 32.dp)) {
            if (mine.isEmpty()) item("none") { Text(stringResource(R.string.downloads_none), Modifier.padding(vertical = 20.dp), Palette.secondary) }
            for (group in grouped(mine)) {
                item(group.key) {
                    val season = group.season?.let { if (it == 0) stringResource(R.string.specials) else stringResource(R.string.season_number, it) }
                    val copy = group.downloads.first().show
                    val name = group.name ?: stringResource(R.string.downloads_films)
                    Row(Modifier.fillMaxWidth().padding(top = 18.dp, bottom = 6.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                        Text(listOfNotNull(name, season).joinToString(" · "), Modifier.weight(1f), style = Type.section)
                        if (copy != null) Chip(stringResource(R.string.smart_short), shows.any { it.holds(copy) }, { app.downloads.follow(copy, name, shows.none { it.holds(copy) }) })
                    }
                }
                items(group.downloads, key = { it.id }) { download ->
                    Line(app, download, group.downloads, navigator, asking = removing == download.id, onAsk = { removing = if (it) download.id else null })
                }
            }
            item("settings") { Settings(app, settings, shows.filter { s -> s.copies.any { it.owner in owners } && !s.isHidden(shield) }) }
            if (every.isNotEmpty()) item("room") {
                Column(Modifier.padding(top = 22.dp).widthIn(max = 620.dp), Arrangement.spacedBy(10.dp)) {
                    Text(stringResource(R.string.downloads_room, size(if (peopleHere(app).isManager) every else mine)), style = Type.label)
                    if (others.isNotEmpty() && peopleHere(app).isManager) {
                        Text(stringResource(R.string.downloads_others, others.size, size(others)), color = Palette.secondary, style = Type.small)
                        ActionButton(stringResource(R.string.downloads_remove_others), { app.downloads.remove(others.map { it.id }) }, icon = Icons.delete)
                    }
                    if (mine.isNotEmpty()) if (removingAll) {
                        Text(stringResource(R.string.downloads_remove_question))
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            ActionButton(stringResource(R.string.cancel), { removingAll = false })
                            ActionButton(stringResource(R.string.remove), { removingAll = false; app.downloads.removeAll(mine) }, main = true)
                        }
                    } else ActionButton(stringResource(R.string.downloads_remove_all), { removingAll = true }, icon = Icons.delete)
                }
            }
        }
    }
}

@Composable
private fun Line(app: TribuneApp, download: Download, group: List<Download>, navigator: Navigator, asking: Boolean, onAsk: (Boolean) -> Unit) {
    val title = download.title
    val isEpisode = title.kind == Kind.EPISODE
    val isDone = download.state == DownloadState.DONE
    fun press() = when (download.state) {
        DownloadState.DONE -> if (title.song == null) navigator.open(Page.Play(title.id)) else {
            // The rest of the album follows.
            val songs = group.filter { it.state == DownloadState.DONE }
            app.music.play(songs.mapNotNull { it.title.asSong() }, songs.indexOf(download))
        }
        DownloadState.PAUSED, DownloadState.FAILED -> app.downloads.resume(download.id)
        else -> app.downloads.pause(download.id)
    }
    val action = stringResource(when (download.state) { DownloadState.DONE -> R.string.play; DownloadState.PAUSED -> R.string.resume; DownloadState.FAILED -> R.string.retry; else -> R.string.pause })
    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Pressable(::press, Modifier.weight(1f), grows = false) {
            Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                val shape = if (isEpisode) 16f / 9f else if (title.song != null) 1f else 2f / 3f
                val width = if (isEpisode) 112.dp else 56.dp
                Box(Modifier.width(width).aspectRatio(shape).clip(RoundedCornerShape(8.dp))) {
                    Artwork(if (isEpisode) title.still else title.poster, width, "", Modifier.fillMaxSize())
                    if (isDone && title.progress > 0) ProgressLine(title.progress, Modifier.align(Alignment.BottomStart).padding(6.dp).clip(CircleShape))
                }
                Column(Modifier.weight(1f), Arrangement.spacedBy(3.dp)) {
                    Text(if (isEpisode) listOfNotNull(title.number?.toString(), title.name.ifEmpty { null } ?: episodeName(title)).joinToString(". ") else title.name, style = Type.label, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(status(download), color = if (download.state == DownloadState.FAILED) Palette.progress else Palette.secondary, style = Type.small)
                    if (!isDone && download.overall > 0) ProgressLine(download.overall, Modifier.fillMaxWidth().padding(top = 3.dp).clip(CircleShape))
                }
            }
        }
        if (asking) {
            ActionButton(stringResource(R.string.remove), { app.downloads.remove(listOf(download.id)); onAsk(false) }, main = true)
        } else {
            RoundButton(when (download.state) { DownloadState.DONE, DownloadState.PAUSED -> Icons.play; DownloadState.FAILED -> Icons.replay; else -> Icons.pause }, action, ::press, size = 40.dp)
            RoundButton(Icons.delete, stringResource(R.string.remove), { onAsk(true) }, size = 40.dp)
        }
    }
}

@Composable
private fun Settings(app: TribuneApp, settings: DownloadSettings, shows: List<SmartShow>) {
    Column(Modifier.padding(top = 30.dp), Arrangement.spacedBy(10.dp)) {
        Text(stringResource(R.string.downloads_quality), style = Type.section)
        Row(Modifier.fillMaxWidth()) {
            androidx.compose.foundation.lazy.LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(QUALITIES, key = { it }) { kbps -> Chip(qualityName(kbps), settings.quality == kbps, { app.downloads.change(settings.copy(quality = kbps)) }) }
            }
        }
        Text(stringResource(R.string.downloads_quality_about), Modifier.widthIn(max = 620.dp), Palette.secondary, style = Type.small)
        Switch(stringResource(R.string.downloads_mobile), stringResource(R.string.downloads_mobile_about), settings.overMobile) { app.downloads.change(settings.copy(overMobile = it)) }
        Switch(stringResource(R.string.downloads_watched), stringResource(R.string.downloads_watched_about), settings.removesWatched) { app.downloads.change(settings.copy(removesWatched = it)) }
        Text(stringResource(R.string.smart_downloads), Modifier.padding(top = 14.dp), style = Type.section)
        Text(stringResource(R.string.smart_downloads_about), Modifier.widthIn(max = 620.dp), Palette.secondary, style = Type.small)
        for (show in shows.sortedBy { it.name.lowercase() }) Switch(show.name, stringResource(R.string.smart_downloads_show), true) { app.downloads.follow(show.copies.first(), show.name, false) }
    }
}

@Composable
private fun qualityName(kbps: Int) = when {
    kbps == 0 -> stringResource(R.string.quality_original)
    kbps < 1000 -> "$kbps kbit/s"
    else -> "${kbps / 1000} Mbit/s"
}

@Composable
internal fun Switch(name: String, about: String, isOn: Boolean, modifier: Modifier = Modifier, onChange: (Boolean) -> Unit) {
    Pressable({ onChange(!isOn) }, modifier.fillMaxWidth().widthIn(max = 620.dp).semantics { selected = isOn }, grows = false) {
        Row(Modifier.fillMaxWidth().padding(horizontal = if (LocalMetrics.current.isTv) 10.dp else 0.dp, vertical = 8.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            Column(Modifier.weight(1f), Arrangement.spacedBy(3.dp)) {
                Text(name, style = Type.label)
                Text(about, color = Palette.secondary, style = Type.small)
            }
            androidx.compose.material3.Switch(isOn, null)
        }
    }
}

@Composable
internal fun status(download: Download): String {
    val context = LocalContext.current
    fun size(bytes: Long) = Formatter.formatShortFileSize(context, bytes)
    return when (download.state) {
        DownloadState.DONE -> listOfNotNull(size(download.received), stringResource(R.string.watched).takeIf { download.title.played }, stringResource(R.string.download_silent).takeIf { download.isSilent }).joinToString(" · ")
        DownloadState.RUNNING -> stringResource(R.string.download_running, size(download.received), download.total?.let(::size) ?: "?")
        DownloadState.PREPARING -> stringResource(R.string.download_preparing, download.prepared)
        DownloadState.WAITING -> stringResource(R.string.download_waiting)
        DownloadState.NO_WIFI -> stringResource(R.string.download_no_wifi)
        DownloadState.NO_ANSWER -> stringResource(R.string.download_no_answer)
        DownloadState.LINE_BUSY -> stringResource(R.string.download_line_busy)
        DownloadState.PAUSED -> stringResource(R.string.download_paused)
        DownloadState.FAILED -> stringResource(when (download.trouble) {
            Trouble.NO_SPACE -> R.string.download_no_space
            Trouble.NOT_ALLOWED -> R.string.download_not_allowed
            Trouble.SIGNED_OUT -> R.string.error_signed_out
            Trouble.GONE -> R.string.error_not_found
            Trouble.NOT_CONVERTED -> R.string.download_not_converted
            Trouble.REFUSED -> R.string.download_refused
            else -> R.string.error_other
        })
    }
}

/** Adds to the downloads, after asking once for the notification that shows how far they are. They work without it. */
@Composable
internal fun rememberDownload(app: TribuneApp): (titles: List<Title>, version: String?) -> Unit {
    val context = LocalContext.current
    val asked = remember { context.getSharedPreferences("asked", Context.MODE_PRIVATE) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { }
    return { titles, version ->
        app.downloads.add(titles, version)
        if (Build.VERSION.SDK_INT >= 33 && context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED && !asked.contains("notifications")) {
            // Once: downloads go on without them, and a refusal is an answer.
            asked.edit().putBoolean("notifications", true).apply()
            ask.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }
}

/** Only what is said of this title: a transfer elsewhere must not draw the whole page again. */
@Composable
private fun rememberDownloadOf(app: TribuneApp, title: Title): Download? {
    val all = app.downloads.all.collectAsStateWithLifecycle()
    val server by app.server.collectAsStateWithLifecycle()
    val found by remember(title.id, server) { derivedStateOf { val owner = app.downloads.owner(server, title.id); all.value.firstOrNull { it.title.id == title.id && it.owner == owner } } }
    return found
}

@Composable
fun DownloadButton(app: TribuneApp, title: Title, version: String?, navigator: Navigator, modifier: Modifier = Modifier) {
    val add = rememberDownload(app)
    val download = rememberDownloadOf(app, title)
    val text = when {
        download == null -> stringResource(R.string.download)
        download.state == DownloadState.DONE -> stringResource(R.string.downloaded)
        download.state == DownloadState.RUNNING || download.state == DownloadState.PREPARING -> "${(download.overall * 100).toInt()} %"
        // Why is said where the button leads.
        download.state == DownloadState.FAILED -> stringResource(R.string.download_failed)
        else -> status(download)
    }
    ActionButton(text, { if (download == null) add(listOf(title), version) else navigator.open(Page.Downloads) }, modifier.remembersFocus("download"), if (download?.state == DownloadState.DONE) Icons.downloaded else Icons.download)
}

@Composable
fun DownloadIcon(app: TribuneApp, title: Title, navigator: Navigator) {
    val add = rememberDownload(app)
    val download = rememberDownloadOf(app, title)
    val label = download?.let { status(it) } ?: stringResource(R.string.download)
    Pressable({ if (download == null) add(listOf(title), null) else navigator.open(Page.Downloads) }, shape = CircleShape, grows = false, label = label) {
        Box(Modifier.size(44.dp), Alignment.Center) {
            when (download?.state) {
                null -> Icon(Icons.download, null, Modifier.size(22.dp), Palette.secondary)
                DownloadState.DONE -> Icon(Icons.downloaded, null, Modifier.size(22.dp), Palette.text)
                DownloadState.FAILED -> Icon(Icons.warning, null, Modifier.size(22.dp), Palette.progress)
                else -> CircularProgressIndicator({ download.overall }, Modifier.size(22.dp), Palette.text, 2.5.dp, Palette.track, gapSize = 0.dp)
            }
        }
    }
}

/** The season on the page: what of it is kept already is not asked for again. */
@Composable
fun DownloadSeason(app: TribuneApp, season: List<Title>, navigator: Navigator, modifier: Modifier = Modifier) {
    val add = rememberDownload(app)
    val all by app.downloads.all.collectAsStateWithLifecycle()
    val server by app.server.collectAsStateWithLifecycle()
    val kept = remember(all, season, server) { season.filter { one -> val owner = app.downloads.owner(server, one.id); all.any { it.title.id == one.id && it.owner == owner } } }
    val isWhole = kept.size == season.size
    ActionButton(
        when { kept.isEmpty() -> stringResource(R.string.download_season); isWhole -> stringResource(R.string.downloaded_season); else -> stringResource(R.string.download_rest, season.size - kept.size) },
        { if (isWhole) navigator.open(Page.Downloads) else add(season - kept.toSet(), null) }, modifier.remembersFocus("download"), if (isWhole) Icons.downloaded else Icons.download,
    )
}

/** The server does not answer: what is kept on the device can still be watched. */
@Composable
fun NoAnswer(app: TribuneApp, server: MediaServer, error: Throwable, onRetry: () -> Unit, navigator: Navigator) {
    val all by app.downloads.all.collectAsStateWithLifecycle()
    val shield by app.adults.shield.collectAsStateWithLifecycle()
    Box(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize().padding(32.dp), Arrangement.spacedBy(14.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
            Text(explain(error), color = Palette.secondary, textAlign = TextAlign.Center)
            ActionButton(stringResource(R.string.retry), onRetry, icon = Icons.replay, main = true)
            if (!LocalMetrics.current.isTv && all.any { it.state == DownloadState.DONE && (it.isPanel || server.parts.any { s -> s.owner == it.owner }) && !it.isHidden(shield) && app.downloads.suits(it) })
                ActionButton(stringResource(R.string.downloads_open), { navigator.open(Page.Downloads) }, icon = Icons.download)
        }
        // Its way in may be what is missing, such as Tailscale: a phone has no bar that leads to the settings.
        val m = LocalMetrics.current
        if (m.isPhone) AccountButton(app, navigator, Modifier.align(Alignment.TopEnd).statusBarsPadding().padding(top = 12.dp, end = m.margin))
    }
}
