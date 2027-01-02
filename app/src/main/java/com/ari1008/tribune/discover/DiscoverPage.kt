// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.discover

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.animation.Crossfade
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as cells
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.people.peopleHere
import com.ari1008.tribune.requests.AskButton
import com.ari1008.tribune.requests.RequestLinks
import com.ari1008.tribune.requests.SeerrTitle
import com.ari1008.tribune.requests.TitleKey
import com.ari1008.tribune.requests.placesHere
import com.ari1008.tribune.services.Rating
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.services.TmdbClient
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Artwork
import com.ari1008.tribune.ui.GlassCard
import com.ari1008.tribune.ui.Hue
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageHeader
import com.ari1008.tribune.ui.PageScroll
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.RatingsRow
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.SectionTitle
import com.ari1008.tribune.ui.Shelf
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import com.ari1008.tribune.ui.WideTabHeader
import com.ari1008.tribune.ui.duration
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.glassOver
import com.ari1008.tribune.ui.meltBottom
import com.ari1008.tribune.ui.openedPage
import com.ari1008.tribune.ui.remembersFocus
import com.ari1008.tribune.ui.shadeStart
import com.ari1008.tribune.ui.underBar
import com.ari1008.tribune.ui.wideTab
import kotlinx.coroutines.delay

/** The person's own copy when a server has it; else where it can be asked for; else what TMDB says of it. */
fun Navigator.openFound(app: TribuneApp, key: TitleKey) {
    val copy = app.copies(key).firstOrNull()
    open(if (copy != null) Page.Detail(copy.id) else if (app.requests.account.value != null) Page.Wanted(key) else Page.Known(key))
}

/** What many people watch, whoever's server has it. */
@Composable
fun DiscoverPage(app: TribuneApp, server: MediaServer, navigator: Navigator) {
    val m = LocalMetrics.current
    val keys by app.keys.keys.collectAsStateWithLifecycle()
    val seerr by app.requests.account.collectAsStateWithLifecycle()
    var found by remember { mutableStateOf<Discover.Found?>(null) }
    var error by remember { mutableStateOf<ServiceError?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(attempt, keys, seerr) { error = null; try { found = app.discover.load(fresh = attempt > 0) } catch (e: ServiceError) { error = e } }
    LaunchedEffect(seerr) { if (seerr != null && !app.requests.feed.value.hasLoaded) app.requests.load() }
    val shown = found
    Column(Modifier.fillMaxSize().then(if (m.isTv) Modifier else Modifier.wideTab()), Arrangement.spacedBy(8.dp)) {
        WideTabHeader(app, navigator, stringResource(R.string.discover))
        when {
            !app.discover.isOffered -> {
                val isManager = peopleHere(app).isManager
                Message(
                    stringResource(if (isManager) R.string.discover_none else R.string.discover_none_here), action = stringResource(if (isManager) R.string.discover_key else R.string.seerr_connect), icon = Icons.plus,
                    onAction = { navigator.open(if (isManager) Page.Services else Page.SeerrAccount) },
                )
            }
            error != null && shown == null -> Message(explain(error!!), action = stringResource(R.string.retry), onAction = { attempt++ })
            shown == null -> Waiting()
            shown.rows.isEmpty() -> Message(stringResource(R.string.requests_empty_lists), action = stringResource(R.string.retry), onAction = { attempt++ })
            else -> PageScroll { LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 32.dp)) {
                if (shown.heroes.isEmpty()) { if (m.isTv) item("top") { Box(Modifier.underBar()) } } else item("heroes") { Heroes(shown.heroes) { navigator.openFound(app, it.key) } }
                if (shown.forYou.isNotEmpty()) item("you") { FoundRow(app, "you", stringResource(R.string.discover_you), shown.forYou, Hue.FAVORITES, navigator) }
                items(shown.rows, key = { it.id }) { row -> FoundRow(app, row.id, stringResource(row.title), row.titles, if (row.titles[0].key.isFilm) Hue.FILMS else Hue.SHOWS, navigator, first = shown.heroes.isEmpty() && row === shown.rows[0]) }
                item("source") { Text(stringResource(if (app.discover.knowsTitles) R.string.discover_tmdb else R.string.discover_seerr), Modifier.padding(horizontal = m.margin, vertical = 16.dp), Palette.secondary, style = Type.small) }
            } }
        }
    }
}

@Composable
private fun FoundRow(app: TribuneApp, id: String, name: String, titles: List<SeerrTitle>, hue: Hue, navigator: Navigator, first: Boolean = false) {
    val m = LocalMetrics.current
    GlassCard {
        SectionTitle(name, hue = hue)
        Shelf { items(titles.distinctBy { it.key }, key = { it.key.path }) { FoundCard(app, it, Modifier.width(m.poster), Modifier.remembersFocus("$id:${it.key.path}", first = first && it === titles[0])) { navigator.openFound(app, it.key) } } }
    }
}

/** A poster, with a mark when a server has the title or when it was asked for. */
@Composable
fun FoundCard(app: TribuneApp, title: SeerrTitle, modifier: Modifier, spot: Modifier = Modifier, onOpen: () -> Unit) {
    val m = LocalMetrics.current
    val catalog by app.catalog.state.collectAsStateWithLifecycle()
    val isHere = remember(title.key, catalog.titles) { app.copies(title.key).isNotEmpty() }
    val feed by app.requests.feed.collectAsStateWithLifecycle()
    val isAsked = remember(title.key, feed) { feed.requested.any { it.request.key == title.key && it.request.isWaiting } }
    val mark = if (isHere) Icons.check to stringResource(R.string.request_available) else if (isAsked) Icons.clock to stringResource(R.string.request_waiting) else null
    Column(modifier, Arrangement.spacedBy(4.dp)) {
        Pressable(onOpen, Modifier.fillMaxWidth().aspectRatio(2f / 3f).then(spot), label = listOfNotNull(title.name, title.year, mark?.second).joinToString(", ")) {
            Artwork(title.poster, m.poster, title.name, Modifier.fillMaxSize())
            if (mark != null) Box(Modifier.align(Alignment.TopEnd).padding(6.dp).size(24.dp).background(Color.Black.copy(alpha = 0.7f), CircleShape), Alignment.Center) { Icon(mark.first, null, Modifier.size(15.dp), Color.White) }
        }
        Text(title.name, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** Large pictures: turned by a finger, and by themselves on a TV. */
@Composable
private fun Heroes(titles: List<SeerrTitle>, onOpen: (SeerrTitle) -> Unit) {
    val m = LocalMetrics.current
    val screen = LocalConfiguration.current
    if (!m.isTv) {
        val pages = rememberPagerState { titles.size }
        HorizontalPager(pages, contentPadding = PaddingValues(horizontal = m.margin), pageSpacing = 10.dp, key = { titles[it].key.path }) { i ->
            val title = titles[i]
            Pressable({ onOpen(title) }, Modifier.fillMaxWidth().height(if (m.isPhone) 230.dp else (screen.screenHeightDp * 0.42f).coerceIn(280f, 420f).dp), RoundedCornerShape(20.dp), label = title.name, growth = 1.01f) {
                Artwork(title.backdrop, screen.screenWidthDp.dp, title.name, Modifier.fillMaxSize())
                Column(Modifier.align(Alignment.BottomStart).padding(10.dp).widthIn(max = 560.dp).glassOver(RoundedCornerShape(16.dp)).padding(horizontal = 14.dp, vertical = 10.dp)) { HeroWords(title, if (m.isPhone) 0 else 2) }
            }
        }
        return
    }
    var place by rememberSaveable { mutableIntStateOf(0) }
    val title = titles[place % titles.size]
    LaunchedEffect(place) { delay(7_000); place = (place + 1) % titles.size }
    Box(Modifier.fillMaxWidth().height(370.dp)) {
        Crossfade(title, label = "discover") { Artwork(it.backdrop, screen.screenWidthDp.dp, "", Modifier.fillMaxSize().shadeStart().meltBottom()) }
        Column(Modifier.align(Alignment.BottomStart).padding(horizontal = m.margin, vertical = 18.dp).widthIn(max = 460.dp), Arrangement.spacedBy(8.dp)) {
            HeroWords(title, 3)
            ActionButton(stringResource(R.string.details), { onOpen(title) }, Modifier.remembersFocus("hero", first = true), Icons.info, main = true)
        }
    }
}

@Composable
private fun HeroWords(title: SeerrTitle, lines: Int) {
    Text(title.name, style = Type.heading, maxLines = 1, overflow = TextOverflow.Ellipsis)
    Text(listOfNotNull(stringResource(if (title.key.isFilm) R.string.kind_film else R.string.kind_series), title.year).joinToString(" · "), color = Palette.text.copy(alpha = 0.85f), style = Type.detail)
    if (lines > 0) title.overview?.let { Text(it, color = Palette.text.copy(alpha = 0.85f), style = Type.small, maxLines = lines, overflow = TextOverflow.Ellipsis) }
}

/** A title no server here has, for who has no Seerr to ask: what it is, its trailer, who is in it, and how to ask for it. */
@Composable
fun KnownPage(app: TribuneApp, server: MediaServer, key: TitleKey, navigator: Navigator) {
    val m = LocalMetrics.current
    val screen = LocalConfiguration.current
    var whole by remember { mutableStateOf<TmdbClient.Whole?>(null) }
    var error by remember { mutableStateOf<ServiceError?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(attempt) { error = null; try { whole = app.discover.whole(key) } catch (e: ServiceError) { error = e } }
    val shown = whole ?: return if (error != null) Message(explain(error!!), action = stringResource(R.string.retry), onAction = { attempt++ }) else Waiting()
    val title = shown.title
    val seerr by app.requests.account.collectAsStateWithLifecycle()
    val places = placesHere(app, server)
    val copy = app.copies(key).firstOrNull()
    val ratings by produceState(emptyList<Rating>(), key) { value = app.ratings.of(key.isFilm, Ids(tmdb = key.tmdb)) }
    val words = @Composable {
        Text(title.name, style = Type.heading, maxLines = 3, overflow = TextOverflow.Ellipsis)
        Text(listOfNotNull(title.year, title.minutes?.let { duration(it * 60_000L) }, title.genres.take(2).joinToString(", ").ifEmpty { null }).joinToString(" · "), color = Palette.secondary, style = Type.label)
        if (!m.isPhone) title.overview?.let { Text(it, maxLines = if (m.isTv) 4 else 6, overflow = TextOverflow.Ellipsis) }
        FlowRow(Modifier.padding(top = 6.dp), Arrangement.spacedBy(10.dp), Arrangement.spacedBy(10.dp)) {
            val wide = if (m.isPhone) Modifier.fillMaxWidth() else Modifier
            if (copy != null) ActionButton(stringResource(R.string.request_watch, server.label(server.of(copy.id))), { navigator.open(Page.Detail(copy.id)) }, wide.remembersFocus("watch", first = true), Icons.play, main = true)
            else if (seerr != null) ActionButton(stringResource(R.string.request_film), { navigator.replace(Page.Wanted(key)) }, wide.remembersFocus("request", first = true), Icons.plus, main = true)
            else ActionButton(stringResource(R.string.seerr_connect), { navigator.open(Page.SeerrAccount) }, wide.remembersFocus("request", first = true), Icons.plus, main = true)
            TrailerButton(shown.trailer, wide)
            if (copy == null) for (place in places) AskButton(place, RequestLinks.message(title), wide)
        }
    }
    Box(Modifier.fillMaxSize()) {
        PageScroll { LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 32.dp)) {
            item("top") {
                Box(Modifier.fillMaxWidth().height(if (m.isPhone) 260.dp else if (m.isTv) 420.dp else (screen.screenHeightDp * 0.6f).coerceIn(420f, 640f).dp)) {
                    Artwork(title.backdrop ?: title.poster, screen.screenWidthDp.dp, "", Modifier.fillMaxSize().then(if (m.isPhone) Modifier else Modifier.shadeStart()).meltBottom())
                    if (!m.isPhone) Column(Modifier.align(Alignment.BottomStart).padding(horizontal = m.margin).widthIn(max = 640.dp), Arrangement.spacedBy(8.dp)) { words() }
                }
                if (m.isPhone) Column(Modifier.padding(horizontal = m.margin), Arrangement.spacedBy(10.dp)) { words(); title.overview?.let { Text(it) } }
            }
            if (ratings.isNotEmpty()) item("ratings") { RatingsRow(ratings) }
            if (shown.people.isNotEmpty()) item("people") { Faces(shown.people, navigator) }
            if (shown.similar.any { it.poster != null }) item("similar") { FoundRow(app, "similar", stringResource(R.string.similar), shown.similar.filter { it.poster != null }, Hue.COLLECTIONS, navigator) }
        } }
        if (!m.isTv) RoundButton(Icons.back, stringResource(R.string.back), navigator::back, Modifier.statusBarsPadding().padding(start = m.margin, top = 12.dp), tint = Palette.overPicture)
    }
}

@Composable
private fun Faces(people: List<TmdbClient.Face>, navigator: Navigator) = GlassCard {
    SectionTitle(stringResource(R.string.cast))
    Shelf { items(people.distinctBy { it.id }, key = { it.id }) { one ->
        Column(Modifier.width(92.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Pressable({ navigator.open(Page.Filmography(one.id, one.name)) }, Modifier.size(84.dp).remembersFocus("face:${one.id}"), CircleShape, label = one.name) {
                Artwork(one.picture, 84.dp, one.name.split(" ").mapNotNull { it.firstOrNull()?.toString() }.take(2).joinToString(""), Modifier.fillMaxSize())
            }
            Text(one.name, Modifier.padding(top = 6.dp), style = Type.small, maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
            one.role?.let { Text(it, color = Palette.secondary, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center) }
        }
    } }
}

/** All that someone is in, whether a server has it or not. */
@Composable
fun FilmographyPage(app: TribuneApp, page: Page.Filmography, navigator: Navigator) {
    val m = LocalMetrics.current
    var all by remember { mutableStateOf<List<SeerrTitle>?>(null) }
    var error by remember { mutableStateOf<ServiceError?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(attempt) { error = null; try { all = app.discover.filmography(page.person).filter { it.poster != null } } catch (e: ServiceError) { error = e } }
    Column(Modifier.fillMaxSize().openedPage(), Arrangement.spacedBy(12.dp)) {
        PageHeader(page.name, navigator::back)
        val shown = all
        when {
            error != null -> Message(explain(error!!), action = stringResource(R.string.retry), onAction = { attempt++ })
            shown == null -> Waiting()
            shown.isEmpty() -> Message(stringResource(R.string.empty_library))
            else -> PageScroll { LazyVerticalGrid(GridCells.Adaptive(m.gridPoster), Modifier.fillMaxSize(), contentPadding = PaddingValues(m.margin, 6.dp, m.margin, 24.dp), verticalArrangement = Arrangement.spacedBy(m.gridGap), horizontalArrangement = Arrangement.spacedBy(m.gridGap)) {
                cells(shown, key = { it.key.path }) { FoundCard(app, it, Modifier.fillMaxWidth(), Modifier.remembersFocus("film:${it.key.path}", first = it === shown[0])) { navigator.openFound(app, it.key) } }
            } }
        }
    }
}

/** On the page of someone a server knows: what they are in that no server here has. */
@Composable
fun AbsentRow(app: TribuneApp, name: String, navigator: Navigator) {
    if (!app.discover.knowsTitles || peopleHere(app).childAge != null) return
    val catalog by app.catalog.state.collectAsStateWithLifecycle()
    val all by produceState(emptyList<SeerrTitle>(), name) { value = app.discover.filmography(name) }
    val absent = remember(all, catalog.titles) { all.filter { it.poster != null && app.copies(it.key).isEmpty() }.take(40) }
    if (absent.isNotEmpty()) FoundRow(app, "absent", stringResource(R.string.person_absent), absent, Hue.REQUESTS, navigator)
}

/** The trailer of a title a server has, by the numbers it gives. Null without a TMDB key, or while it is looked for. */
@Composable
fun rememberTrailer(app: TribuneApp, title: Title): String? {
    val isOffered = (title.kind == Kind.MOVIE || title.kind == Kind.SERIES) && peopleHere(app).childAge == null
    val trailer by produceState<String?>(null, title.id) {
        val number = title.ids.tmdb ?: if (isOffered && app.discover.knowsTitles) runCatching { app.source(app.server.value!!, title.id).identity(title) }.getOrNull()?.ids?.tmdb else null
        if (isOffered && number != null) value = app.discover.trailer(TitleKey(title.kind == Kind.MOVIE, number))
    }
    return trailer
}

@Composable
fun TrailerButton(trailer: String?, modifier: Modifier) {
    val context = LocalContext.current
    if (trailer != null) ActionButton(stringResource(R.string.trailer), { playTrailer(context, trailer) }, modifier.remembersFocus("trailer"), Icons.play)
}

/** In YouTube's app, or the browser without it. */
fun playTrailer(context: Context, trailer: String) {
    try { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://www.youtube.com/watch?v=$trailer")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) } catch (_: ActivityNotFoundException) {}
}
