// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as cells
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.ListedTitle
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.live.NameSheet
import com.ari1008.tribune.live.SheetFrame
import com.ari1008.tribune.live.SheetLine
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

internal const val VIDEO_LISTS = "video lists"
private const val STEP = 100

// Folders

/** A library as it is on the disk: its folders first, then what is beside them. */
@Composable
fun FolderPage(server: MediaServer, page: Page.Folder, navigator: Navigator) {
    val m = LocalMetrics.current
    val key = "folder:${page.library.id}:${page.folder}"
    val state = rememberLazyListState()
    val listing = rememberListing(server, key, { it.id }, { state.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0 }) { start -> server.arranged.folder(page.library, page.folder, start, STEP) }
    Column(Modifier.fillMaxSize().openedPage(), Arrangement.spacedBy(12.dp)) {
        PageHeader(page.name, navigator::back)
        ListingFrame(listing) {
            PageScroll { LazyColumn(Modifier.fillMaxSize(), state, PaddingValues(m.margin, 4.dp, m.margin, 24.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                items(listing.items, key = { it.id }) { one ->
                    val spot = Modifier.remembersFocus("in:${one.id}", first = one === listing.items[0])
                    val title = one.title
                    if (title == null) SheetLine(one.name, Icons.folder, spot) { navigator.open(Page.Folder(page.library, one.id, one.name)) }
                    else Pressable({ navigator.open(if (title.kind == Kind.VIDEO || title.kind == Kind.EPISODE) Page.Play(title.id) else Page.Detail(title.id)) }, spot.fillMaxWidth(), RoundedCornerShape(12.dp), grows = false, onLongClick = held(title)) { ListedLine(title) }
                }
            } }
        }
    }
}

/** A title in a list of lines: its picture, its name and how far it is. */
@Composable
private fun ListedLine(title: Title) {
    val m = LocalMetrics.current
    Row(Modifier.fillMaxWidth().padding(6.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Artwork(title.still ?: title.backdrop ?: title.poster, 120.dp, title.name, Modifier.width(if (m.isPhone) 104.dp else 120.dp).aspectRatio(16f / 9f))
        Column(Modifier.weight(1f)) {
            Text(if (title.kind == Kind.EPISODE) title.headline else title.name, style = Type.label, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(
                listOfNotNull(if (title.kind == Kind.EPISODE) listOfNotNull(episodeCode(title), title.name).joinToString(" · ") else title.year?.toString(), if (title.positionMs > 0) stringResource(R.string.time_left, duration(title.remainingMs)) else title.runtimeMs.takeIf { it > 0 }?.let { duration(it) }).joinToString(" · "),
                color = Palette.secondary, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
        }
        if (title.played) Icon(Icons.check, stringResource(R.string.mark_watched), Modifier.size(20.dp), Palette.secondary)
    }
}

// Lists

@Composable
internal fun VideoLists(server: MediaServer, navigator: Navigator) {
    val m = LocalMetrics.current
    val lists = rememberLoaded(server, VIDEO_LISTS) { server.arranged.lists() }
    val all = lists.value
    when {
        all == null -> if (lists.error != null) Message(explain(lists.error!!), action = stringResource(R.string.retry), onAction = lists::retry) else Waiting()
        all.isEmpty() -> Message(stringResource(R.string.empty_library))
        else -> PageScroll { LazyVerticalGrid(GridCells.Adaptive(m.gridPoster * 1.3f), Modifier.fillMaxSize(), contentPadding = PaddingValues(m.margin, 6.dp, m.margin, 24.dp), verticalArrangement = Arrangement.spacedBy(m.gridGap), horizontalArrangement = Arrangement.spacedBy(m.gridGap)) {
            cells(all, key = { it.id }) { list ->
                Column {
                    Pressable({ navigator.open(Page.VideoList(list.id, list.name, list.isSmart)) }, Modifier.fillMaxWidth().aspectRatio(1f).remembersFocus("list:${list.id}", first = list === all[0]), label = list.name) { Artwork(list.picture, m.gridPoster * 1.3f, list.name, Modifier.fillMaxSize()) }
                    Text(list.name, Modifier.padding(top = 6.dp), style = Type.card, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(pluralStringResource(R.plurals.titles, list.count, list.count), color = Palette.secondary, style = Type.note, maxLines = 1)
                }
            }
        } }
    }
}

@Composable
fun VideoListPage(app: TribuneApp, server: MediaServer, page: Page.VideoList, navigator: Navigator) {
    val m = LocalMetrics.current
    val scope = rememberCoroutineScope()
    val loaded = rememberLoaded(server, "video list:${page.id}") { server.arranged.inList(page.id) }
    var name by rememberSaveable { mutableStateOf(page.name) }
    var held by remember { mutableStateOf<ListedTitle?>(null) }
    var naming by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<Throwable?>(null) }
    fun act(what: suspend () -> Unit) { scope.launch { try { error = null; what() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e } } }
    val all = loaded.value
    fun play(first: Title?) { if (first != null) navigator.open(Page.Play(first.id, isMixed = true)) }
    if (naming) NameSheet(stringResource(R.string.list_rename), null, page.name.substringBeforeLast(" · "), stringResource(R.string.music_playlist_name), onClose = { naming = false }) { new -> naming = false; act { server.arranged.rename(page.id, new); name = new } }
    if (deleting) SheetFrame(stringResource(R.string.list_delete_ask, name), stringResource(R.string.list_delete_about), { deleting = false }) { first ->
        SheetLine(stringResource(R.string.cancel), Icons.back, Modifier.focusRequester(first)) { deleting = false }
        SheetLine(stringResource(R.string.list_delete), Icons.delete) { deleting = false; act { server.arranged.delete(page.id); navigator.back() } }
    }
    held?.let { one ->
        val at = all.orEmpty().indexOfFirst { it.entry == one.entry }
        SheetFrame(one.title.headline, null, { held = null }) { first ->
            SheetLine(stringResource(R.string.details), Icons.info, Modifier.focusRequester(first)) { held = null; navigator.open(Page.Detail(one.title.id)) }
            if (!page.isSmart && at >= 0) {
                if (at > 0) SheetLine(stringResource(R.string.move_up), Icons.up) { held = null; act { server.arranged.move(page.id, one.entry, all.orEmpty().getOrNull(at - 2)?.entry, at - 1) } }
                if (at < all.orEmpty().lastIndex) SheetLine(stringResource(R.string.move_down), Icons.down) { held = null; act { server.arranged.move(page.id, one.entry, all.orEmpty()[at + 1].entry, at + 1) } }
                SheetLine(stringResource(R.string.list_remove), Icons.delete) { held = null; act { server.arranged.remove(page.id, one.entry) } }
            }
        }
    }
    Column(Modifier.fillMaxSize().openedPage(), Arrangement.spacedBy(12.dp)) {
        PageHeader(name, navigator::back)
        error?.let { Text(explain(it), Modifier.padding(horizontal = m.margin), Palette.secondary, style = Type.small) }
        when {
            all == null -> if (loaded.error != null) Message(explain(loaded.error!!), action = stringResource(R.string.retry), onAction = loaded::retry) else Waiting()
            else -> {
                val titles = all.map { it.title }
                Shelf(gap = 8.dp, vertical = 0.dp) {
                    if (titles.isNotEmpty()) {
                        item { ActionButton(stringResource(R.string.list_play), { play(app.shuffle.follow(titles, titles.firstOrNull { !it.played }?.id)) }, Modifier.remembersFocus("play", first = true), Icons.play, main = true) }
                        item { ActionButton(stringResource(R.string.shuffle), { play(app.shuffle.mix(titles)) }, Modifier.remembersFocus("mix"), Icons.shuffle) }
                    }
                    if (!page.isSmart) item { ActionButton(stringResource(R.string.list_rename), { naming = true }, Modifier.remembersFocus("rename"), Icons.edit) }
                    item { ActionButton(stringResource(R.string.list_delete), { deleting = true }, Modifier.remembersFocus("delete"), Icons.delete) }
                }
                if (titles.isEmpty()) Message(stringResource(R.string.empty_library))
                else PageScroll { LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(m.margin, 4.dp, m.margin, 24.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    items(all, key = { it.entry }) { one ->
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Pressable({ play(app.shuffle.follow(titles, one.title.id)) }, Modifier.weight(1f).remembersFocus("entry:${one.entry}"), RoundedCornerShape(12.dp), grows = false, onLongClick = { held = one }) { ListedLine(one.title) }
                            RoundButton(Icons.more, stringResource(R.string.more), { held = one }, Modifier.remembersFocus("more:${one.entry}"), tint = androidx.compose.ui.graphics.Color.Transparent)
                        }
                    }
                } }
            }
        }
    }
}

/** Puts a title in one of its server's lists, or in a new one. */
@Composable
fun ToListSheet(server: MediaServer, title: String, onClose: () -> Unit) {
    val scope = rememberCoroutineScope()
    var naming by remember { mutableStateOf(false) }
    var isBusy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<Throwable?>(null) }
    fun put(how: suspend () -> Unit) {
        if (isBusy) return
        isBusy = true
        scope.launch { try { how(); onClose() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e; naming = false }; isBusy = false }
    }
    if (naming) return NameSheet(stringResource(R.string.music_new_playlist), null, "", stringResource(R.string.music_playlist_name), onClose = onClose) { name -> put { server.arranged.create(name, title) } }
    val lists = rememberLoaded(server, VIDEO_LISTS) { server.arranged.lists() }
    SheetFrame(stringResource(R.string.music_to_playlist), (error ?: lists.error)?.let { explain(it) }, onClose) { first ->
        SheetLine(stringResource(R.string.music_new_playlist), Icons.plus, Modifier.focusRequester(first)) { naming = true }
        for (list in lists.value.orEmpty().filter { !it.isSmart }) SheetLine(list.name, Icons.list) { put { server.arranged.addTo(list.id, title) } }
    }
}

// A long press

/** Opens what can be done with a title, over any page. */
val LocalTitleMenu = staticCompositionLocalOf<((Title) -> Unit)?> { null }

/** What a long press on a title does, where it is known. A song kept on the device is no title. */
@Composable
internal fun held(title: Title): (() -> Unit)? = LocalTitleMenu.current?.takeIf { title.song == null && title.kind in MENUED }?.let { menu -> { menu(title) } }
private val MENUED = setOf(Kind.MOVIE, Kind.SERIES, Kind.EPISODE, Kind.VIDEO)

@Composable
fun TitleMenu(app: TribuneApp, server: MediaServer, title: Title, navigator: Navigator, onClose: () -> Unit) {
    val source = app.source(server, title.id)
    val own = (source as? MediaServer)?.of(title.id)
    val scope = app.background
    val wished by app.myList.titles.collectAsStateWithLifecycle()
    var isListing by remember { mutableStateOf(false) }
    if (isListing && own != null) return ToListSheet(own, title.id, onClose)
    // This window closes at once: what it asks for goes on without it.
    fun act(what: suspend () -> Unit) { onClose(); scope.launch { runCatching { what() } } }
    SheetFrame(title.headline, if (title.kind == Kind.EPISODE) listOfNotNull(episodeCode(title), title.name).joinToString(" · ") else title.year?.toString(), onClose) { first ->
        SheetLine(stringResource(if (title.positionMs > 0) R.string.resume else R.string.watch), Icons.play, Modifier.focusRequester(first)) { onClose(); navigator.open(Page.Play(title.id)) }
        if (title.positionMs > 0) SheetLine(stringResource(R.string.from_start), Icons.replay) { onClose(); navigator.open(Page.Play(title.id, atMs = 0)) }
        SheetLine(stringResource(R.string.details), Icons.info) { onClose(); navigator.open(Page.Detail(title.id)) }
        title.seriesId?.takeIf { title.kind == Kind.EPISODE }?.let { series -> SheetLine(stringResource(R.string.see_series), Icons.tiles) { onClose(); navigator.open(Page.Detail(series)) } }
        SheetLine(stringResource(if (title.played) R.string.mark_unwatched else R.string.mark_watched), if (title.played) Icons.checkFilled else Icons.checkCircle) { act { source.setPlayed(title.id, !title.played) } }
        SheetLine(stringResource(R.string.favorite), if (title.favorite) Icons.heart else Icons.heartOutline, isOn = title.favorite) { act { source.setFavorite(title.id, !title.favorite) } }
        if (wished != null && (title.kind == Kind.MOVIE || title.kind == Kind.SERIES) && !title.ids.isEmpty) { val isWished = app.myList.has(title); SheetLine(stringResource(R.string.my_list), if (isWished) Icons.check else Icons.plus, isOn = isWished) { act { app.myList.set(title, !isWished) } } }
        if (own?.arranged?.canMakeLists == true) SheetLine(stringResource(R.string.music_to_playlist), Icons.list) { isListing = true }
    }
}
