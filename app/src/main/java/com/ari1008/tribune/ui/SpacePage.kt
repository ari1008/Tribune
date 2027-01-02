// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import com.ari1008.tribune.requests.RequestedRow
import java.text.NumberFormat
import com.ari1008.tribune.requests.WishedRow
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.catalog.CollectionsPage
import com.ari1008.tribune.catalog.rememberCollections
import com.ari1008.tribune.data.JoinedListing
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.LibraryGroups
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.MyList
import com.ari1008.tribune.data.Sort
import com.ari1008.tribune.data.TitlePage
import com.ari1008.tribune.data.TitleSource
import com.ari1008.tribune.music.MusicLibrary
import com.ari1008.tribune.people.peopleHere
import com.ari1008.tribune.people.subscriptionHere
import com.ari1008.tribune.photos.PhotoLibrary
import com.ari1008.tribune.recording.RecordingsPage
import com.ari1008.tribune.requests.RequestsPage

/** What My Space is made of, in the order of its chips. [id] is what leads to one. */
enum class Space(val id: String, val label: Int, val icon: ImageVector, val hue: Hue) {
    FILMS("space:films", R.string.search_films, Icons.play, Hue.RESUME), SERIES("space:series", R.string.search_series, Icons.tiles, Hue.SHOWS), LIST("space:list", R.string.my_list, Icons.check, Hue.FILMS), FAVORITES("space:favorites", R.string.favorites, Icons.heart, Hue.FAVORITES),
    RECORDINGS("space:recordings", R.string.recordings, Icons.record, Hue.LIVE), COLLECTIONS("space:collections", R.string.collections, Icons.library, Hue.COLLECTIONS), DOWNLOADS("space:downloads", R.string.downloads, Icons.download, Hue.DOWNLOADS),
    REQUESTS("space:requests", R.string.requests, Icons.plus, Hue.REQUESTS), LISTS("space:lists", R.string.video_lists, Icons.list, Hue.SHOWS), LIBRARIES("space:libraries", R.string.libraries, Icons.folder, Hue.PLAIN);

    companion object {
        /** A library's own id leads to the libraries. */
        fun of(id: String): Space = entries.firstOrNull { it.id == id } ?: LIBRARIES
    }
}

/** What there is to show, so that no chip leads to an empty page. */
data class SpaceContent(
    val films: Boolean, val series: Boolean, val list: Boolean, val favorites: Boolean, val recordings: Boolean,
    val collections: Boolean, val downloads: Boolean, val requests: Boolean, val libraries: Boolean, val lists: Boolean = false,
) {
    val chips: List<Space> get() = Space.entries.filter {
        when (it) {
            Space.FILMS -> films; Space.SERIES -> series; Space.LIST -> list; Space.FAVORITES -> favorites; Space.RECORDINGS -> recordings
            Space.COLLECTIONS -> collections; Space.DOWNLOADS -> downloads; Space.REQUESTS -> requests; Space.LIBRARIES -> libraries; Space.LISTS -> lists
        }
    }
}

const val PANEL_FILMS = "iptv:films"
const val PANEL_SERIES = "iptv:series"

@Composable
fun LibraryPage(app: TribuneApp, server: MediaServer, firstId: String?, navigator: Navigator) {
    LaunchedEffect(Unit) { app.live.open(); app.films.read(); app.myList.load() }
    val libraries = rememberLoaded(server, "every library") { everyLibrary(server) }
    val list = libraries.value
    when {
        list != null -> SpaceChips(app, server, list, firstId, navigator)
        libraries.error != null -> NoAnswer(app, server, libraries.error!!, libraries::retry, navigator)
        else -> Waiting()
    }
}

@Composable
private fun SpaceChips(app: TribuneApp, server: MediaServer, libraries: List<Library>, firstId: String?, navigator: Navigator) {
    val m = LocalMetrics.current
    val isChild = peopleHere(app).childAge != null
    val panel = panelLibraries(app)
    val wished by app.myList.titles.collectAsStateWithLifecycle()
    val favorites = rememberLoaded(server, FAVORITES) { server.favorites() }.value
    val who = subscriptionHere(app).who
    val plans by app.recordings.plans.collectAsStateWithLifecycle()
    val recorded by app.recordings.all.collectAsStateWithLifecycle()
    val dispatcharr by app.dispatcharr.state.collectAsStateWithLifecycle()
    val hasLive by app.live.hasSource.collectAsStateWithLifecycle()
    val collections by rememberCollections(app)
    val downloads by app.downloads.all.collectAsStateWithLifecycle()
    val seerr by app.requests.account.collectAsStateWithLifecycle()
    val lists = rememberLoaded(server, VIDEO_LISTS) { server.arranged.lists() }.value.orEmpty()
    val content = SpaceContent(
        films = libraries.any { it.kind == Kind.MOVIE }, series = libraries.any { it.kind == Kind.SERIES }, list = !wished.isNullOrEmpty(), favorites = !favorites.isNullOrEmpty(),
        recordings = hasLive && (plans.any { it.who == who } || recorded.any { it.who == who } || dispatcharr.recordings.isNotEmpty()), collections = collections?.isEmpty == false,
        downloads = !m.isTv && downloads.isNotEmpty(), requests = !isChild, libraries = libraries.isNotEmpty() || panel.isNotEmpty(), lists = lists.isNotEmpty(),
    )
    val feed by app.requests.feed.collectAsStateWithLifecycle()
    val catalog by app.catalog.state.collectAsStateWithLifecycle()
    val chosen = firstId?.let(Space::of)
    if (chosen == null) {
        val counts = remember(catalog.titles) { app.catalog.entries.distinctBy { it.key }.groupingBy { it.title.kind }.eachCount() }
        // Nothing is said of what is not known yet.
        val count = { space: Space -> when (space) {
            Space.FILMS -> counts[Kind.MOVIE]; Space.SERIES -> counts[Kind.SERIES]; Space.LIST -> wished?.size; Space.FAVORITES -> favorites?.size
            Space.RECORDINGS -> recorded.count { it.who == who } + dispatcharr.recordings.size; Space.DOWNLOADS -> downloads.size
            Space.REQUESTS -> if (seerr == null) null else feed.requested.size; Space.LIBRARIES -> libraries.count { it.name.isNotEmpty() } + panel.size; Space.COLLECTIONS -> null; Space.LISTS -> lists.size
        }?.takeIf { it > 0 } }
        LaunchedEffect(seerr) { if (seerr != null && !isChild && !feed.hasLoaded) app.requests.load() }
        return Column(Modifier.fillMaxSize().underBar()) {
            if (m.isPhone) MainHeader(app, navigator, stringResource(R.string.tab_library), Modifier.padding(bottom = 4.dp))
            if (content.chips.isEmpty()) return@Column Message(stringResource(R.string.empty_library))
            PageScroll { LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(top = 8.dp, bottom = 24.dp)) {
                val across = when (m.form) { Form.PHONE -> 2; Form.TABLET -> 3; Form.TV -> 4 }
                val rows = content.chips.chunked(across)
                items(rows.size, key = { rows[it][0].id }) { i ->
                    Row(Modifier.padding(horizontal = m.cardMargin, vertical = 5.dp), Arrangement.spacedBy(10.dp)) {
                        for (space in rows[i]) SpaceTile(space, count(space), if (space == Space.REQUESTS && seerr == null) stringResource(R.string.seerr_connect) else null, Modifier.weight(1f).remembersFocus(space.id, first = space == content.chips[0])) { navigator.open(Page.Library(space.id)) }
                        repeat(across - rows[i].size) { Spacer(Modifier.weight(1f)) }
                    }
                }
                if (seerr != null && !isChild && feed.requested.isNotEmpty()) item("asked") { RequestedRow(app, navigator) }
            } }
        }
    }
    Column(Modifier.fillMaxSize().underBar(), Arrangement.spacedBy(if (m.isTv) 12.dp else 10.dp)) {
        PageHeader(stringResource(chosen.label), navigator::back)
        when (chosen) {
            Space.FILMS -> Whole(app, server, libraries, Kind.MOVIE, navigator)
            Space.SERIES -> Whole(app, server, libraries, Kind.SERIES, navigator)
            Space.LIST -> WishedGrid(app, server, navigator)
            Space.FAVORITES -> FavoritesGrid(server, navigator)
            Space.RECORDINGS -> RecordingsPage(app, navigator, embedded = true)
            Space.COLLECTIONS -> CollectionsPage(app, server, navigator, embedded = true)
            Space.DOWNLOADS -> DownloadsPage(app, server, navigator, embedded = true)
            Space.REQUESTS -> RequestsPage(app, server, null, navigator, embedded = true)
            Space.LISTS -> VideoLists(server, navigator)
            Space.LIBRARIES -> Libraries(app, server, libraries, panel, firstId.takeIf { it != Space.LIBRARIES.id }, navigator)
        }
    }
}

/** The way to a part of My Space: its icon, its name, and how much is in it. */
@Composable
private fun SpaceTile(space: Space, count: Int?, about: String?, modifier: Modifier, onOpen: () -> Unit) {
    val m = LocalMetrics.current
    val shape = RoundedCornerShape(if (m.isTv) 14.dp else 20.dp)
    Pressable(onOpen, modifier, shape, outlined = false) { focused ->
        val lit = focused && m.isTv
        Column(Modifier.fillMaxWidth().then(if (lit) Modifier.background(Color.White, shape) else Modifier.glass(shape)).padding(if (m.isTv) 12.dp else 16.dp), Arrangement.spacedBy(if (m.isTv) 5.dp else 8.dp)) {
            Icon(space.icon, null, Modifier.size(if (m.isTv) 20.dp else 26.dp), if (lit) Palette.onWhite else space.hue.color)
            Text(stringResource(space.label), color = if (lit) Palette.onWhite else Palette.text, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
            // A line even when there is nothing to say, so that tiles stay level.
            Text(about ?: count?.let { NumberFormat.getIntegerInstance().format(it) } ?: " ", color = if (lit) Color(0xFF55555B) else Palette.secondary, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** The subscription's films and series stay apart from the servers'. */
@Composable
private fun panelLibraries(app: TribuneApp): List<String> {
    val films by app.films.state.collectAsStateWithLifecycle()
    return if (peopleHere(app).childAge != null) emptyList() else listOfNotNull(PANEL_FILMS.takeIf { films.films > 0 }, PANEL_SERIES.takeIf { films.series > 0 })
}

/** The frame of a page that is also a part of My Space, where the chips already say what it is. */
@Composable
fun PageFrame(name: String, navigator: Navigator, embedded: Boolean, modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column((if (embedded) Modifier.fillMaxSize() else Modifier.fillMaxSize().openedPage()).then(modifier), Arrangement.spacedBy(8.dp)) {
        if (!embedded) PageHeader(name, navigator::back)
        content()
    }
}

private val SORTS = listOf(Sort.ADDED to R.string.sort_added, Sort.TITLE to R.string.sort_title, Sort.RELEASED to R.string.sort_released)

/** Every film, or every series, of all the servers and their libraries in one grid, each title once. */
@Composable
private fun Whole(app: TribuneApp, server: MediaServer, libraries: List<Library>, kind: Kind, navigator: Navigator) {
    val all = remember(libraries, kind) { wholeOf(libraries, kind) }
    SortedGrid(app, server, all, all.joinToString("+") { it.id }, navigator, showsServer = server.parts.size > 1, isShared = all.singleOrNull()?.name?.isEmpty() == true) { sort, unwatched ->
        if (all.size == 1) return@SortedGrid { server.titles(all[0], sort, unwatched, it) }
        var listing: JoinedListing? = null
        return@SortedGrid { start ->
            // From the top, it is read again.
            val joined = listing?.takeIf { start > 0 } ?: JoinedListing(all.map { library -> { from -> server.titles(library, sort, unwatched, from) } }, sort, { 0 }).also { listing = it }
            joined.page(start, PAGE)
        }
    }
}
private const val PAGE = 60

/** The one that already stands for several servers, else every library of that kind. */
fun wholeOf(libraries: List<Library>, kind: Kind): List<Library> = libraries.filter { it.kind == kind }.let { all -> all.firstOrNull { it.name.isEmpty() }?.let(::listOf) ?: all }

@Composable
private fun SortedGrid(app: TribuneApp, server: MediaServer, libraries: List<Library>, id: String, navigator: Navigator, showsServer: Boolean, isShared: Boolean, load: (Sort, Boolean) -> suspend (start: Int) -> TitlePage) {
    var sort by rememberSaveable { mutableStateOf(Sort.ADDED) }
    var unwatched by rememberSaveable { mutableStateOf(false) }
    var narrowed by rememberSaveable(stateSaver = TitleFilter.Saver) { mutableStateOf(TitleFilter()) }
    var isChoosing by remember { mutableStateOf(false) }
    val known = rememberWithin(app, libraries)
    val every by server.silent.collectAsStateWithLifecycle()
    // A list of several servers is read again once one of them is back.
    val silent = if (isShared) every else emptyList()
    Shelf(gap = 8.dp, vertical = 0.dp) {
        items(SORTS.size) { i -> Chip(stringResource(SORTS[i].second), SORTS[i].first == sort, { sort = SORTS[i].first }, Modifier.remembersFocus("sort:$i")) }
        item { Chip(stringResource(R.string.unwatched_only), unwatched, { unwatched = !unwatched }, Modifier.remembersFocus("unwatched")) }
        if (known.size > 1) item { Chip(narrowed.words() ?: stringResource(R.string.filter), !narrowed.isEmpty, { isChoosing = true }, Modifier.remembersFocus("filter")) }
        libraries.singleOrNull()?.takeIf { server.arranged.hasFolders(it) }?.let { library -> item { Chip(stringResource(R.string.folders), false, { navigator.open(Page.Folder(library, null, library.name)) }, Modifier.remembersFocus("folders"), icon = Icons.folder) } }
    }
    if (silent.isNotEmpty()) Text(stringResource(R.string.server_silent, silent.joinToString(", ")), Modifier.padding(horizontal = LocalMetrics.current.margin), Palette.secondary, style = Type.small)
    if (isChoosing) FilterSheet(known, narrowed, { narrowed = it }) { isChoosing = false }
    if (!narrowed.isEmpty) {
        // From what the device knows of the libraries: the servers do not all sort by these.
        val shown = remember(known, narrowed, sort, unwatched) { narrowed.of(known, sort, unwatched) }
        return if (shown.isEmpty()) Message(stringResource(R.string.filter_none)) else TitleGrid(shown, navigator, place = if (showsServer) ({ server.label(server.of(it.id)) }) else null)
    }
    val ask = remember(id, sort, unwatched, silent) { load(sort, unwatched) }
    ListingGrid(server, "library:$id:$sort:$unwatched" + silent.joinToString("") { ":$it" }, navigator, place = if (showsServer) ({ server.label(server.of(it.id)) }) else null, load = ask)
}

/** One library at a time, as each server arranged them, then the subscription's films and series. */
@Composable
private fun Libraries(app: TribuneApp, server: MediaServer, all: List<Library>, panel: List<String>, first: String?, navigator: Navigator) {
    // Those that stand for several servers have their own chips above.
    val libraries = all.filter { it.name.isNotEmpty() }
    val ids = libraries.map { it.id } + panel
    var chosen by rememberSaveable { mutableStateOf(first) }
    val shown = chosen?.takeIf { it in ids } ?: ids.firstOrNull() ?: return Message(stringResource(R.string.empty_library))
    val names = mapOf(PANEL_FILMS to stringResource(R.string.iptv_films), PANEL_SERIES to stringResource(R.string.iptv_series))
    ChipRow(ids, shown, { id -> libraries.firstOrNull { it.id == id }?.name ?: names[id].orEmpty() }, { it }) { chosen = it }
    val library = libraries.firstOrNull { it.id == shown }
    // Its own state, so that one does not open on the other's folder.
    key(shown) {
        when {
            library == null -> PanelLibrary(app, shown == PANEL_SERIES, navigator)
            LibraryGroups.isGroup(library.id) -> Joined(app, server, library, navigator)
            library.kind == Kind.MUSIC -> MusicLibrary(app, server, library, navigator)
            library.kind == Kind.PHOTOS -> PhotoLibrary(server.of(library.id), library, navigator)
            else -> SortedGrid(app, server, listOf(library), library.id, navigator, showsServer = false, isShared = false) { sort, unwatched -> { server.titles(library, sort, unwatched, it) } }
        }
    }
}

/** Several libraries shown as one, or the one of them that is picked. */
@Composable
private fun Joined(app: TribuneApp, server: MediaServer, library: Library, navigator: Navigator) {
    val group = rememberLoaded(server, "library groups") { server.groups() }.value?.firstOrNull { it.id == library.id }
    val members = group?.members.orEmpty().map { it.library }
    var picked by rememberSaveable { mutableStateOf<String?>(null) }
    val one = members.firstOrNull { it.id == picked }
    if (members.size > 1) ChipRow(listOf(null) + members, one, { it?.let { part -> "${part.name} · ${server.label(server.of(part.id))}" } ?: stringResource(R.string.search_all) }, { "part:${it?.id}" }) { picked = it?.id }
    key(one?.id) {
        SortedGrid(app, server, one?.let(::listOf) ?: members, (one ?: library).id + "|" + members.joinToString("+") { it.id }, navigator, showsServer = one == null, isShared = one == null) { sort, unwatched -> { server.titles(one ?: library, sort, unwatched, it) } }
    }
}

/** The person's Plex list: what their servers have, then what can be asked for. */
@Composable
private fun WishedGrid(app: TribuneApp, server: MediaServer, navigator: Navigator) {
    val wished by app.myList.titles.collectAsStateWithLifecycle()
    val catalog by app.catalog.state.collectAsStateWithLifecycle()
    val seerr by app.requests.account.collectAsStateWithLifecycle()
    val (owned, others) = remember(wished, catalog.titles) { MyList.sorted(wished.orEmpty(), app.catalog.entries) }
    val header: (@Composable () -> Unit)? = if (others.isEmpty()) null else ({
        if (seerr != null) WishedRow(others.filter { it.key != null }, navigator)
        else Text(stringResource(R.string.list_elsewhere, others.size), Modifier.padding(horizontal = LocalMetrics.current.margin, vertical = 6.dp), Palette.secondary, style = Type.small)
    })
    if (owned.isEmpty() && others.isEmpty()) Message(stringResource(R.string.empty_library)) else TitleGrid(owned, navigator, header = header)
}
