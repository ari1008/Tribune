// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import android.content.Context
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items as lines
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.SnapshotStateList
import androidx.compose.runtime.toMutableStateList
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.core.content.edit
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.catalog.PersonCard
import com.ari1008.tribune.catalog.SearchHits
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Slice
import com.ari1008.tribune.data.Sort
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitlePage
import com.ari1008.tribune.data.TitleSource
import com.ari1008.tribune.discover.AbsentRow
import com.ari1008.tribune.live.SheetLine
import com.ari1008.tribune.music.MusicLibrary
import com.ari1008.tribune.people.peopleHere
import com.ari1008.tribune.photos.PhotoLibrary
import com.ari1008.tribune.requests.placesHere
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

/** Room for the bar that floats over a tablet's pages. */
@Composable
fun Modifier.underBar(): Modifier = when (LocalMetrics.current.form) {
    Form.PHONE -> statusBarsPadding().padding(top = 12.dp)
    Form.TABLET -> statusBarsPadding().padding(top = 72.dp)
    Form.TV -> padding(top = 68.dp)
}

/** Room above a page opened from another, which has no bar over it. */
@Composable
fun Modifier.openedPage(): Modifier = statusBarsPadding().padding(top = if (LocalMetrics.current.isTv) 24.dp else 16.dp)

/** The music and the photos are asked for apart: a server without any must not lose its films to an error. */
internal suspend fun everyLibrary(server: MediaServer): List<Library> {
    val photos = runCatching { server.photos.libraries() }.getOrDefault(emptyList())
    // On Emby a library of home videos may hold photos, and then shows both.
    return server.libraries().filter { film -> photos.none { it.id == film.id } } + runCatching { server.music.libraries() }.getOrDefault(emptyList()) + photos
}

internal const val FAVORITES = "favorites"

@Composable
internal fun FavoritesGrid(source: TitleSource, navigator: Navigator) {
    val favorites = rememberLoaded(source, FAVORITES) { source.favorites() }
    val titles = favorites.value
    when {
        titles != null && titles.isEmpty() -> Message(stringResource(R.string.no_favorites))
        titles != null -> TitleGrid(titles, navigator)
        favorites.error != null -> Message(explain(favorites.error!!), action = stringResource(R.string.retry), onAction = favorites::retry)
        else -> Waiting()
    }
}

/** Titles read page after page as the grid scrolls, under what [header] puts above them. */
@Composable
internal fun ListingGrid(source: TitleSource, key: String, navigator: Navigator, header: (@Composable () -> Unit)? = null, place: ((Title) -> String)? = null, load: suspend (start: Int) -> TitlePage) {
    val grid = rememberSaveable(key, saver = LazyGridState.Saver) { LazyGridState() }
    val listing = rememberListing(source, key, { it.id }, { grid.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0 }) { load(it).let { page -> Slice(page.titles, page.total) } }
    ListingFrame(listing) { TitleGrid(listing.items, navigator, grid, header, place = place) }
}

@Composable
fun TitleGrid(titles: List<Title>, navigator: Navigator, state: LazyGridState = rememberLazyGridState(), header: (@Composable () -> Unit)? = null, takesFocus: Boolean = false, /** The server to name on each poster. */ place: ((Title) -> String)? = null) {
    val m = LocalMetrics.current
    PageScroll { LazyVerticalGrid(
        GridCells.Adaptive(m.gridPoster), Modifier.fillMaxSize(), state,
        PaddingValues(m.margin, 6.dp, m.margin, 24.dp), verticalArrangement = Arrangement.spacedBy(m.gridGap), horizontalArrangement = Arrangement.spacedBy(m.gridGap),
    ) {
        if (header != null) item("header", { GridItemSpan(maxLineSpan) }) { Box(Modifier.pastMargins(m.margin)) { header() } }
        posters(titles, navigator, takesFocus, place)
    } }
}

private fun LazyGridScope.posters(titles: List<Title>, navigator: Navigator, takesFocus: Boolean = false, place: ((Title) -> String)? = null) = items(titles, key = { it.id }) { title ->
    PosterCard(title, Modifier.fillMaxWidth(), LocalMetrics.current.gridPoster, Modifier.remembersFocus("grid:${title.id}", first = title === titles[0] && takesFocus), place?.invoke(title)) { navigator.open(Page.Detail(title.id)) }
}

/** Gives a row its own margins back inside a grid that already has some. */
private fun Modifier.pastMargins(margin: Dp) = layout { measurable, constraints ->
    val more = margin.roundToPx() * 2
    val placed = measurable.measure(constraints.copy(minWidth = constraints.maxWidth + more, maxWidth = constraints.maxWidth + more))
    layout(constraints.maxWidth, placed.height) { placed.place(-more / 2, 0) }
}

private val RECENTS_SAVER = listSaver<SnapshotStateList<String>, String>({ it.toList() }, { it.toMutableStateList() })
private enum class SearchScope(val title: Int, val kind: Kind?) { ALL(R.string.search_all, null), FILMS(R.string.search_films, Kind.MOVIE), SERIES(R.string.search_series, Kind.SERIES) }

/** Answers as fast as it is typed from what the device knows of the libraries; the server's answer adds episodes and what is new. */
@Composable
fun SearchPage(app: TribuneApp, server: MediaServer, navigator: Navigator) {
    val catalog by app.catalog.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { app.live.open(); app.films.read(); app.catalog.refresh() }
    val shield by app.adults.shield.collectAsStateWithLifecycle()
    val saved = remember { app.getSharedPreferences("search", Context.MODE_PRIVATE) }
    val recents = rememberSaveable(saver = RECENTS_SAVER) { saved.getString("recents", null).orEmpty().split('\n').filter { it.isNotEmpty() }.toMutableStateList() }
    var panel by remember { mutableStateOf<List<Title>>(emptyList()) }
    var text by rememberSaveable { mutableStateOf("") }
    var scope by rememberSaveable { mutableStateOf(SearchScope.ALL) }
    var hits by remember { mutableStateOf(SearchHits()) }
    val seerr by app.requests.account.collectAsStateWithLifecycle()
    val places = placesHere(app, server)
    val asks = (seerr != null || places.isNotEmpty()) && peopleHere(app).childAge == null
    // What was asked, once the server has answered.
    var answered by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<Throwable?>(null) }
    fun keep(all: List<String>) { recents.clear(); recents.addAll(all); saved.edit { putString("recents", all.joinToString("\n")) } }
    // Opening a result is when a search was worth keeping.
    val leaving by rememberUpdatedState(text.trim().takeIf { it.length > 1 && !hits.isEmpty })
    DisposableEffect(Unit) { onDispose { leaving?.let { term -> saved.edit { putString("recents", (listOf(term) + recents.filter { !it.equals(term, true) }).take(10).joinToString("\n")) } } } }

    LaunchedEffect(text, shield, catalog.search) {
        val asked = text.trim()
        error = null
        if (asked.isEmpty()) { hits = SearchHits(); panel = emptyList(); answered = null; return@LaunchedEffect }
        val instant = app.catalog.search(asked).once(server::once)
        if (!instant.isEmpty || asked != answered) hits = instant
        panel = if (asked.length < 2 || app.people.state.value.childAge != null) emptyList() else runCatching { app.films.search(asked) }.getOrDefault(emptyList())
        if (asked.length < 2) { answered = asked; return@LaunchedEffect }
        // Not one request per letter.
        delay(300)
        try { hits = instant.merging(server.search(asked), server::once) } catch (e: CancellationException) { throw e } catch (e: Exception) {
            // Out of reach of the server, the device's answer stands.
            if (instant.isEmpty) error = e
        }
        answered = asked
    }
    Column(Modifier.fillMaxSize().underBar().imePadding(), Arrangement.spacedBy(12.dp)) {
        if (LocalMetrics.current.isPhone) MainHeader(app, navigator, stringResource(R.string.tab_search))
        Field(text, { text = it }, stringResource(R.string.search_hint), KeyboardType.Text, modifier = Modifier.padding(horizontal = LocalMetrics.current.margin), last = true)
        val kind = scope.kind
        when {
            text.isBlank() -> if (recents.isNotEmpty()) Recents(recents, { text = it }) { keep(emptyList()) }
            hits.isEmpty && panel.isEmpty() -> when {
                error != null -> Message(explain(error!!))
                text.trim().length < 2 -> Unit
                // What the server lacks can be asked for.
                answered == text.trim() -> if (!asks) Message(stringResource(R.string.nothing_found, text.trim())) else Message(stringResource(R.string.nothing_found, text.trim()), action = stringResource(R.string.requests_look), onAction = { navigator.open(Page.Requests(text.trim())) })
                else -> Waiting()
            }
            else -> {
                ChipRow(SearchScope.entries, scope, { stringResource(it.title) }, { it.name }) { scope = it }
                FoundGrid(
                    if (kind == null) hits else SearchHits(hits.titles.filter { it.kind == kind }, genres = hits.genres.map { g -> g.copy(titles = g.titles.filter { it.kind == kind }) }.filter { it.titles.isNotEmpty() }),
                    error, if (server.parts.size > 1) stringResource(R.string.your_servers) else server.account.serverName, if (kind == null) panel else panel.filter { it.kind == kind }, navigator,
                    // Whatever was found, it may be another title of that name, or one of the subscription.
                    if (asks && answered == text.trim()) ({ navigator.open(Page.Requests(text.trim())) }) else null,
                )
            }
        }
    }
}

@Composable
private fun Recents(recents: List<String>, onPick: (String) -> Unit, onClear: () -> Unit) {
    val m = LocalMetrics.current
    PageScroll { LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(m.margin, 6.dp, m.margin, 24.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        item("title") {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.search_recent), Modifier.weight(1f), style = Type.section)
                Chip(stringResource(R.string.search_clear), false, onClear)
            }
        }
        lines(recents, key = { it }) { SheetLine(it, Icons.replay) { onPick(it) } }
    } }
}

/** Films, series, episodes, people and genres of the server, then the subscription's titles, each under its name. */
@Composable
private fun FoundGrid(hits: SearchHits, error: Throwable?, server: String, panel: List<Title>, navigator: Navigator, onAsk: (() -> Unit)?) {
    val m = LocalMetrics.current
    val heading = @Composable { text: String -> Text(text, Modifier.padding(top = 6.dp), style = Type.section, maxLines = 1) }
    val (episodes, titles) = remember(hits) { hits.titles.partition { it.kind == Kind.EPISODE } }
    PageScroll { LazyVerticalGrid(
        GridCells.Adaptive(m.gridPoster), Modifier.fillMaxSize(), rememberLazyGridState(),
        PaddingValues(m.margin, 6.dp, m.margin, 24.dp), verticalArrangement = Arrangement.spacedBy(m.gridGap), horizontalArrangement = Arrangement.spacedBy(m.gridGap),
    ) {
        fun whole(key: String, content: @Composable () -> Unit) = item(key, { GridItemSpan(maxLineSpan) }) { content() }
        fun row(key: String, title: @Composable () -> String, of: List<Title>, wide: Boolean, onOpen: (Title) -> Unit) = whole(key) { Box(Modifier.pastMargins(m.margin)) { TitleRow(key, title(), of, wide, Hue.FILMS, onOpen = onOpen) } }
        if (error != null) whole("error") { Text(explain(error), color = Palette.secondary) }
        if (titles.isNotEmpty()) {
            if (panel.isNotEmpty()) whole("server") { heading(server) }
            posters(titles, navigator)
        }
        if (onAsk != null) whole("ask") { Row { ActionButton(stringResource(R.string.requests_look), onAsk, Modifier.remembersFocus("ask"), Icons.plus) } }
        if (hits.people.isNotEmpty()) whole("people") {
            Box(Modifier.pastMargins(m.margin)) {
                GlassCard {
                    SectionTitle(stringResource(R.string.search_people))
                    Shelf { lines(hits.people, key = { it.id }) { PersonCard(it, null, Modifier.remembersFocus("person:${it.id}"), navigator) } }
                }
            }
        }
        if (episodes.isNotEmpty()) row("episodes", { stringResource(R.string.episodes) }, episodes, wide = true) { navigator.open(Page.Detail(it.id)) }
        for (genre in hits.genres) row("genre:${genre.name}", { genre.name }, genre.titles, wide = false) { navigator.open(Page.Detail(it.id)) }
        if (panel.isNotEmpty()) {
            whole("panel") { heading(stringResource(R.string.iptv)) }
            posters(panel, navigator)
        }
    } }
}

@Composable
fun PersonPage(app: TribuneApp, server: MediaServer, page: Page.Person, navigator: Navigator) {
    val titles = rememberLoaded(server, "person:${page.id}") {
        // The other servers know them by another number.
        val others = if (server.parts.size > 1) app.catalog.withPerson(page.name).filter { server.of(it.id) !== server.of(page.id) } else emptyList()
        server.once(server.withPerson(page.id) + others).let { all -> if (others.isEmpty()) all else all.sortedByDescending { it.year ?: 0 } }
    }
    Column(Modifier.fillMaxSize().openedPage(), Arrangement.spacedBy(12.dp)) {
        PageHeader(page.name, navigator::back)
        val list = titles.value
        when {
            list != null && list.isEmpty() && !app.discover.knowsTitles -> Message(stringResource(R.string.empty_library))
            list != null -> TitleGrid(list, navigator, header = { AbsentRow(app, page.name, navigator) }, takesFocus = true)
            titles.error != null -> Message(explain(titles.error!!), action = stringResource(R.string.retry), onAction = titles::retry)
            else -> Waiting()
        }
    }
}

@Composable
fun PageHeader(name: String, onBack: () -> Unit) {
    val m = LocalMetrics.current
    Row(Modifier.padding(horizontal = m.margin), Arrangement.spacedBy(14.dp), androidx.compose.ui.Alignment.CenterVertically) {
        if (!m.isTv) RoundButton(Icons.back, stringResource(R.string.back), onBack)
        Text(name, style = Type.page, maxLines = 1)
    }
}
