// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil3.compose.AsyncImage
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.catalog.PlatformShelf
import com.ari1008.tribune.catalog.rememberCollections
import com.ari1008.tribune.data.AllServers
import com.ari1008.tribune.data.Home
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.MyList
import com.ari1008.tribune.data.Sort
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.home.HeroSource
import com.ari1008.tribune.home.HomeHero
import com.ari1008.tribune.home.HomeRows
import com.ari1008.tribune.home.Trending
import com.ari1008.tribune.home.heroFacts
import com.ari1008.tribune.home.isDaytime
import com.ari1008.tribune.home.isWhole
import com.ari1008.tribune.live.MY_CHANNELS
import com.ari1008.tribune.live.OnAirRow
import com.ari1008.tribune.live.rememberMine
import com.ari1008.tribune.live.rememberNow
import com.ari1008.tribune.people.peopleHere
import com.ari1008.tribune.year.YearCard
import com.ari1008.tribune.year.rememberYear
import java.time.LocalTime
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Those of several servers put together have no name of their own. */
@Composable
fun Library.title(): String = when (id) { AllServers.FILMS -> stringResource(R.string.all_films); AllServers.SERIES -> stringResource(R.string.all_series); else -> name }

@Composable
fun HomePage(app: TribuneApp, server: MediaServer, navigator: Navigator) {
    LaunchedEffect(Unit) { app.live.open(); app.films.read(); app.myList.load() }
    val films by app.films.state.collectAsStateWithLifecycle()
    val panel = if (films.films > 0 && peopleHere(app).childAge == null) rememberLoaded(app.films, "newest") { app.films.titles(Library(PANEL_FILMS, "", Kind.MOVIE), Sort.ADDED, false, 0, 24).titles }.value.orEmpty() else emptyList()
    val home = rememberLoaded(server, "home") { server.home() }
    val value = home.value
    when {
        value != null && value.rows.isEmpty() && value.resume.isEmpty() -> Message(stringResource(R.string.empty_home), action = stringResource(R.string.retry), onAction = home::retry)
        value != null -> HomeContent(app, server, value, panel, navigator)
        home.error != null -> NoAnswer(app, server, home.error!!, home::retry, navigator)
        else -> Waiting()
    }
}

@Composable
private fun HomeContent(app: TribuneApp, server: MediaServer, home: Home, panel: List<Title>, navigator: Navigator) {
    val m = LocalMetrics.current
    val layout by app.homeStore.layout.collectAsStateWithLifecycle()
    val collections by rememberCollections(app)
    val live by app.live.state.collectAsStateWithLifecycle()
    val now by rememberNow()
    val mine by rememberMine(app.live, live, now)
    val favorites = rememberLoaded(server, FAVORITES) { server.favorites() }.value.orEmpty()
    val silent by server.silent.collectAsStateWithLifecycle()
    val heroes = rememberHeroes(app, server, home, layout.hero, favorites)
    val open = { title: Title -> navigator.open(Page.Detail(title.id)) }
    val year = rememberYear(app, server)
    val list = rememberLazyListState()
    // On a wide screen the picture goes up behind the bar, which leaves with it.
    val bar = LocalBarFade.current
    LaunchedEffect(list) { snapshotFlow { if (list.firstVisibleItemIndex > 0) 1f else (list.firstVisibleItemScrollOffset / 300f).coerceIn(0f, 1f) }.collect { bar?.floatValue = it } }
    // Back shows the bar again from any row: the page goes up with it.
    LaunchedEffect(list) { if (m.isTv && bar != null) snapshotFlow { bar.floatValue }.collect { if (it == 0f && list.canScrollBackward) list.animateScrollToItem(0) } }
    DisposableEffect(Unit) { onDispose { bar?.floatValue = 0f } }

    val rows = remember(home.rows, layout) { layout.shown(HomeRows.of(home.rows.map { it.library.id })) }
    PageScroll { LazyColumn(Modifier.fillMaxSize().shadeClock(), list, contentPadding = PaddingValues(bottom = 28.dp)) {
        if (m.isPhone) item("greeting") { MainHeader(app, navigator, greeting(app, server), Modifier.statusBarsPadding().padding(top = 12.dp, bottom = 14.dp)) }
        if (heroes.isNotEmpty()) item("featured") { Carousel(app, server, heroes, navigator) } else if (!m.isPhone) item("top") { Box(Modifier.underBar().height(12.dp)) }
        // Without a word, its films would seem to be gone.
        if (silent.isNotEmpty()) item("silent") { Text(stringResource(R.string.server_silent, silent.joinToString(", ")), Modifier.padding(horizontal = m.margin).padding(top = 12.dp), Palette.secondary, style = Type.small) }
        if (m.isPhone) item("shortcuts") { Shortcuts(app, home.libraries, navigator) }
        year?.let { review -> item("year") { YearCard(review) { navigator.open(Page.Year(review.year)) } } }
        for (id in rows) when (id) {
            // Straight to the picture: this row is for carrying on.
            HomeRows.RESUME -> if (home.resume.isNotEmpty()) item(id) { ResumeRow(id, home.resume) { navigator.open(Page.Play(it.id)) } }
            HomeRows.PLATFORMS -> collections?.platforms?.takeIf { it.isNotEmpty() }?.let { platforms -> item(id) { PlatformShelf(app, platforms, navigator) } }
            HomeRows.LIVE -> mine?.takeIf { it.isNotEmpty() }?.let { all -> item(id) { OnAirRow(id, stringResource(R.string.home_live), all, now, onAll = { navigator.tab(Page.Live) }) { navigator.open(Page.Watch(it.channel.id, MY_CHANNELS)) } } }
            HomeRows.FAVORITES -> if (favorites.isNotEmpty()) item(id) { TitleRow(id, stringResource(R.string.favorites), favorites.take(ROW), wide = false, Hue.FAVORITES, { navigator.open(Page.Library(Space.FAVORITES.id)) }, open) }
            // Apart from the server's rows, and named for what it is.
            HomeRows.PANEL -> if (panel.isNotEmpty()) item(id) { TitleRow(id, stringResource(R.string.iptv_newest), panel, wide = false, Hue.LIVE, { navigator.open(Page.Library(PANEL_FILMS)) }, open) }
            else -> home.rows.firstOrNull { HomeRows.library(it.library.id) == id }?.let { row -> item(id) { TitleRow(id, rowName(row.library), row.titles, wide = false, if (row.library.kind == Kind.SERIES) Hue.SHOWS else Hue.FILMS, { navigator.open(Page.Library(when (row.library.id) { AllServers.FILMS -> Space.FILMS.id; AllServers.SERIES -> Space.SERIES.id; else -> row.library.id })) }, open) } }
        }
    } }
}
private const val ROW = 24

@Composable
fun rowName(library: Library): String = when (library.id) { AllServers.FILMS -> stringResource(R.string.new_films); AllServers.SERIES -> stringResource(R.string.new_series); else -> stringResource(R.string.recently_added, library.name) }

@Composable
private fun greeting(app: TribuneApp, server: MediaServer): String {
    val name = peopleHere(app).active?.name ?: server.account.userName
    val hello = stringResource(if (isDaytime(LocalTime.now().hour)) R.string.good_day else R.string.good_evening)
    return if (name.isBlank()) hello else "$hello ${name.trim().substringBefore(' ')}"
}

/** The titles at the top, each as its own page knows it: with its lettering, and how far it was watched. */
@Composable
private fun rememberHeroes(app: TribuneApp, server: MediaServer, home: Home, sources: Set<HeroSource>, favorites: List<Title>): List<Title> {
    val catalog by app.catalog.state.collectAsStateWithLifecycle()
    // While nothing is known of what is popular, the rows' own titles stand there.
    val trending = rememberLoaded(server, "trending:${catalog.titles}") {
        val titles = Trending.owned(app.trending.keys(), app.catalog.entries).take(2 * HomeHero.CAP)
        coroutineScope { titles.map { async { runCatching { server.detail(it.id).title }.getOrDefault(it) } }.awaitAll() }
    }.value.orEmpty()
    val wished by app.myList.titles.collectAsStateWithLifecycle()
    val list = remember(wished, catalog.titles) { MyList.sorted(wished.orEmpty(), app.catalog.entries).first }
    return remember(home, sources, trending, favorites, list) {
        HomeHero.titles(sources, mapOf(HeroSource.TRENDING to trending, HeroSource.RESUME to home.resume, HeroSource.ADDED to HomeHero.added(home), HeroSource.WATCHLIST to list, HeroSource.FAVORITES to favorites), home)
    }
}

/** On a phone, what a wider screen has in My Space. */
@Composable
private fun Shortcuts(app: TribuneApp, libraries: List<Library>, navigator: Navigator) {
    val films by app.films.state.collectAsStateWithLifecycle()
    val isChild = peopleHere(app).childAge != null
    Shelf(Modifier.padding(top = 16.dp), gap = 8.dp, vertical = 0.dp) {
        if (libraries.any { it.kind == Kind.SERIES }) item("series") { Chip(stringResource(R.string.search_series), false, { navigator.open(Page.Library(Space.SERIES.id)) }) }
        if (libraries.any { it.kind == Kind.MOVIE }) item("films") { Chip(stringResource(R.string.search_films), false, { navigator.open(Page.Library(Space.FILMS.id)) }) }
        if (!films.isEmpty && !isChild) item("panel") { Chip(stringResource(R.string.iptv_section), false, { navigator.open(Page.Library(if (films.films > 0) PANEL_FILMS else PANEL_SERIES)) }) }
        if (!isChild) item("discover") { Chip(stringResource(R.string.discover), false, { navigator.open(Page.Discover) }) }
        item("collections") { Chip(stringResource(R.string.collections), false, { navigator.open(Page.Collections) }) }
        item("tonight") { Chip(stringResource(R.string.tonight), false, { navigator.open(Page.Tonight) }) }
    }
}

/** A large picture that gives way to the next every seven seconds; on a phone, cards that a finger turns. */
@Composable
private fun Carousel(app: TribuneApp, server: MediaServer, titles: List<Title>, navigator: Navigator) {
    val m = LocalMetrics.current
    val screen = LocalConfiguration.current
    val width = screen.screenWidthDp
    val tall = screen.screenHeightDp
    if (m.isPhone) {
        val card = width - 2 * m.margin.value
        val pages = rememberPagerState { titles.size }
        HorizontalPager(pages, contentPadding = PaddingValues(horizontal = m.margin), pageSpacing = 10.dp, key = { titles[it].id }) { i ->
            val title = titles[i]
            Pressable({ navigator.open(Page.Detail(title.id)) }, Modifier.fillMaxWidth().height(minOf(card * 1.25f, tall * 0.56f).coerceAtLeast(320f).dp), RoundedCornerShape(20.dp), label = title.headline) { Slide(app, server, title, navigator) }
        }
        return
    }
    val height = when {
        m.isTv -> tall * 0.74f
        width > tall -> minOf(width * 9 / 16f, tall * 0.6f)
        else -> minOf(width * 0.92f, tall * 0.46f)
    }.dp
    var place by rememberSaveable { mutableIntStateOf(0) }
    val shown = place % titles.size
    if (m.isTv) {
        LaunchedEffect(place, titles.size) { if (titles.size > 1) { delay(TURN_MS); place = (place + 1) % titles.size } }
        Box(Modifier.fillMaxWidth().height(height)) {
            Crossfade(titles[shown], animationSpec = tween(if (m.isStill) 0 else 700), label = "featured") { HeroPicture(it) }
            // The buttons stay the same ones, so that the remote is never left without.
            Slide(app, server, titles[shown], navigator) { by -> place = (place + by + titles.size) % titles.size }
            Dots(titles.size, shown, Modifier.align(Alignment.BottomCenter))
        }
    } else {
        // Goes round without an end.
        val pages = rememberPagerState(if (titles.size > 1) titles.size * 500 + shown else 0) { if (titles.size > 1) titles.size * 1000 else 1 }
        val isHeld by pages.interactionSource.collectIsDraggedAsState()
        LaunchedEffect(pages.settledPage, isHeld) { place = pages.settledPage % titles.size; if (!isHeld && titles.size > 1) { delay(TURN_MS); if (m.isStill) pages.scrollToPage(pages.settledPage + 1) else pages.animateScrollToPage(pages.settledPage + 1) } }
        Box(Modifier.fillMaxWidth().height(height)) {
            HorizontalPager(pages) { i -> val title = titles[i % titles.size]; Box(Modifier.fillMaxSize()) { HeroPicture(title); Slide(app, server, title, navigator) } }
            Dots(titles.size, pages.currentPage % titles.size, Modifier.align(Alignment.BottomCenter))
        }
    }
}
private const val TURN_MS = 7_000L

/** Fades into the page below, and under the bar above. */
@Composable
private fun HeroPicture(title: Title) {
    Artwork(title.backdrop ?: title.poster, LocalConfiguration.current.screenWidthDp.dp, "", Modifier.fillMaxSize().shadeTop().meltBottom())
}

@Composable
private fun Dots(count: Int, chosen: Int, modifier: Modifier) {
    if (count < 2) return
    Row(modifier.padding(bottom = 12.dp), Arrangement.spacedBy(6.dp)) { repeat(count) { Box(Modifier.size(if (LocalMetrics.current.isTv) 5.dp else 7.dp).background(Color.White.copy(alpha = if (it == chosen) 1f else 0.35f), CircleShape)) } }
}

/** What stands on a picture at the top: the name, a line of facts and the buttons. */
@Composable
private fun BoxScope.Slide(app: TribuneApp, server: MediaServer, title: Title, navigator: Navigator, onTurn: (Int) -> Unit = {}) {
    val m = LocalMetrics.current
    // Beyond the last button is the next title, before the first the one before.
    fun turns(key: Key, by: Int) = Modifier.onKeyEvent { event -> (m.isTv && event.key == key).also { if (it && event.type == KeyEventType.KeyDown) onTurn(by) } }
    if (m.isPhone) Artwork(title.backdrop ?: title.poster, 480.dp, "", Modifier.fillMaxSize())
    val kind = when (title.kind) { Kind.MOVIE -> stringResource(R.string.kind_film); Kind.SERIES, Kind.EPISODE -> stringResource(R.string.kind_series); else -> null }
    Column(
        // On a phone the words stand on dark glass: they read on any picture, and the picture stays whole above.
        (if (m.isPhone) Modifier.align(Alignment.BottomCenter).padding(10.dp).fillMaxWidth().glassOver(RoundedCornerShape(18.dp)).padding(14.dp) else Modifier.align(Alignment.BottomStart).padding(start = m.margin, end = m.margin, bottom = 34.dp)).widthIn(max = if (m.isPhone) Dp.Unspecified else 620.dp),
        Arrangement.spacedBy(if (m.isTv) 9.dp else if (m.isPhone) 8.dp else 12.dp), Alignment.Start,
    ) {
        TitleName(title)
        Text(heroFacts(title, kind), style = Type.detail, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Row(if (m.isPhone) Modifier.fillMaxWidth() else Modifier, Arrangement.spacedBy(10.dp)) {
            val size = if (m.isPhone) Modifier.weight(1f) else Modifier
            ActionButton(stringResource(if (title.positionMs > 0) R.string.resume else R.string.watch), { navigator.open(Page.Play(title.id)) }, size.then(turns(Key.DirectionLeft, -1)).remembersFocus("featured:play", first = true), Icons.play, main = true)
            ListButton(app, server, title, size.remembersFocus("featured:favorite"))
            // On a phone the whole card opens the page.
            if (!m.isPhone) ActionButton(stringResource(R.string.details), { navigator.open(Page.Detail(title.id)) }, size.then(turns(Key.DirectionRight, 1)).remembersFocus("featured:details"), Icons.info)
        }
    }
}

/** My list for who has one, on Plex; the server's favourites for the others. */
@Composable
private fun ListButton(app: TribuneApp, server: MediaServer, title: Title, modifier: Modifier) {
    val scope = rememberCoroutineScope()
    val wished by app.myList.titles.collectAsStateWithLifecycle()
    if (wished != null && title.isWhole && !title.ids.isEmpty) {
        val isOn = remember(wished, title) { app.myList.has(title) }
        return ActionButton(stringResource(R.string.my_list), { scope.launch { runCatching { app.myList.set(title, !isOn) } } }, modifier.semantics { selected = isOn }, if (isOn) Icons.check else Icons.plus)
    }
    // The mark is the whole title's: an episode begun stands for its series.
    val id = title.seriesId ?: title.id
    var isOn by remember(id, title.favorite) { mutableStateOf(title.favorite) }
    ActionButton(stringResource(R.string.favorite), { isOn = !isOn; val now = isOn; scope.launch { runCatching { server.setFavorite(id, now) }.onFailure { isOn = !now } } }, modifier.semantics { selected = isOn }, if (isOn) Icons.heart else Icons.heartOutline)
}

/** The film's own lettering when the server has it. */
@Composable
fun TitleName(title: Title) {
    val m = LocalMetrics.current
    if (title.logo != null) AsyncImage(title.logo.sized(640), title.headline, Modifier.height(when (m.form) { Form.PHONE -> 56.dp; Form.TABLET -> 120.dp; Form.TV -> 84.dp }).widthIn(max = if (m.form == Form.TABLET) 420.dp else 300.dp), contentScale = ContentScale.Fit, alignment = Alignment.BottomStart)
    else Text(title.headline, style = if (m.isPhone) Type.heading else Type.hero, maxLines = if (m.isPhone) 1 else 2, overflow = TextOverflow.Ellipsis)
}
