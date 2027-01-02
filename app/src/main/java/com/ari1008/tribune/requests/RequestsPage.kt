// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import androidx.compose.foundation.background
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Identity
import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.PlexSignIn
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitleSource
import com.ari1008.tribune.data.Wished
import com.ari1008.tribune.discover.TrailerButton
import com.ari1008.tribune.films.PanelReply
import com.ari1008.tribune.home.isWhole
import com.ari1008.tribune.live.SheetFrame
import com.ari1008.tribune.live.SheetLine
import com.ari1008.tribune.people.peopleHere
import com.ari1008.tribune.recording.rememberNotificationAsk
import com.ari1008.tribune.services.Rating
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.tracking.KeepRemote
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.ApprovalCode
import com.ari1008.tribune.ui.Artwork
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.FormPage
import com.ari1008.tribune.ui.GlassCard
import com.ari1008.tribune.ui.Hue
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageFrame
import com.ari1008.tribune.ui.PageHeader
import com.ari1008.tribune.ui.PageScroll
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.PosterCard
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.RatingsRow
import com.ari1008.tribune.ui.RequestedServer
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.SectionTitle
import com.ari1008.tribune.ui.Shelf
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import com.ari1008.tribune.ui.duration
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.meltBottom
import com.ari1008.tribune.ui.openedPage
import com.ari1008.tribune.ui.remembersFocus
import com.ari1008.tribune.ui.shadeStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Null for a title nobody asked for: its card needs no mark. */
private val Standing.look: Pair<String, ImageVector>? @Composable get() = if (state == Availability.DOWNLOADING) stringResource(R.string.request_downloading, percent ?: 0) to Icons.download else state.look?.let { stringResource(it.first) to it.second }
private val Availability.look: Pair<Int, ImageVector>? get() = when (this) {
    Availability.NOT_REQUESTED, Availability.DOWNLOADING -> null
    Availability.WAITING -> R.string.request_waiting to Icons.clock
    Availability.APPROVED -> R.string.request_approved to Icons.hourglass
    Availability.PARTIAL -> R.string.request_partial to Icons.minus
    Availability.AVAILABLE -> R.string.request_available to Icons.check
    Availability.DECLINED -> R.string.request_declined to Icons.close
    Availability.FAILED -> R.string.request_failed to Icons.warning
    Availability.BLOCKED -> R.string.request_blocked to Icons.close
}

/** What the person asked for on their Seerr or Silo, and lists of what they could ask for. */
@Composable
fun RequestsPage(app: TribuneApp, server: MediaServer, first: String?, navigator: Navigator, embedded: Boolean = false) {
    val m = LocalMetrics.current
    val center = app.requests
    val account by center.account.collectAsStateWithLifecycle()
    val feed by center.feed.collectAsStateWithLifecycle()
    val ideas by center.ideas.collectAsStateWithLifecycle()
    var text by rememberSaveable { mutableStateOf(first.orEmpty()) }
    var found by remember { mutableStateOf<List<SeerrTitle>?>(null) }
    var error by remember { mutableStateOf<ServiceError?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    val copies by center.copies.collectAsStateWithLifecycle()
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(account, attempt, owner) { owner.repeatOnLifecycle(Lifecycle.State.STARTED) { center.follow() } }
    LaunchedEffect(text, attempt) {
        error = null
        if (text.isBlank()) { found = null; return@LaunchedEffect }
        delay(300)
        try { found = center.client?.search(text.trim()).orEmpty() } catch (e: ServiceError) { found = null; error = e }
    }
    val open = { title: SeerrTitle -> navigator.open(Page.Wanted(title.key)) }
    PageFrame(stringResource(R.string.requests), navigator, embedded, Modifier.imePadding()) {
        val places = placesHere(app, server)
        if (account == null && places.isNotEmpty()) return@PageFrame Places(places, first?.trim()?.ifEmpty { null }) { navigator.open(Page.SeerrAccount) }
        if (account == null) return@PageFrame Message(stringResource(R.string.requests_none), action = stringResource(R.string.seerr_connect), icon = Icons.plus, onAction = { navigator.open(Page.SeerrAccount) })
        val shown = found
        // The keyboard of a TV must not open by itself: the field comes after the cards took the focus.
        if (!m.isTv || feed.hasLoaded) Field(text, { text = it }, stringResource(R.string.requests_search), KeyboardType.Text, modifier = Modifier.padding(horizontal = m.margin), last = true)
        when {
            text.isNotBlank() -> when {
                error != null -> Message(explain(error!!), action = stringResource(R.string.retry), onAction = { attempt++ })
                shown == null -> Waiting()
                shown.isEmpty() -> Message(stringResource(R.string.nothing_found, text.trim()))
                else -> PageScroll { LazyVerticalGrid(
                    GridCells.Adaptive(m.gridPoster), Modifier.fillMaxSize(), contentPadding = PaddingValues(m.margin, 6.dp, m.margin, 24.dp),
                    verticalArrangement = Arrangement.spacedBy(m.gridGap), horizontalArrangement = Arrangement.spacedBy(m.gridGap),
                ) { cells(shown, key = { it.key.path }) { WantedCard(center, copies, it, m.poster, Modifier.fillMaxWidth(), Modifier.remembersFocus("found:${it.key.path}")) { open(it) } } } }
            }
            feed.error != null -> {
                val isSignedOut = (feed.error as? SeerrError)?.reason == SeerrError.Reason.SIGNED_OUT
                Message(explain(feed.error!!), action = stringResource(if (isSignedOut) R.string.online_connect else R.string.retry), onAction = { if (isSignedOut) navigator.open(Page.SeerrAccount) else attempt++ })
            }
            !feed.hasLoaded -> Waiting()
            else -> PageScroll { LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 32.dp)) {
                val top = if (feed.requested.isNotEmpty()) "mine" else feed.rows.firstOrNull()?.first?.name ?: ideas.firstOrNull()?.first?.path
                if (places.isNotEmpty()) item("places") { FlowRow(Modifier.padding(horizontal = m.margin, vertical = 6.dp), Arrangement.spacedBy(10.dp), Arrangement.spacedBy(10.dp)) { for (place in places) AskButton(place, null) } }
                if (feed.requested.isNotEmpty()) item("mine") { RequestedRow(app, navigator, takesFocus = !embedded) }
                fun row(id: String, title: @Composable () -> String, titles: List<SeerrTitle>) = item(id) {
                    GlassCard {
                        SectionTitle(title(), hue = Hue.REQUESTS)
                        Shelf { items(titles, key = { it.key.path }) { WantedCard(center, copies, it, m.poster, Modifier.width(m.poster), Modifier.remembersFocus("$id:${it.key.path}", first = !embedded && id == top && it === titles[0])) { open(it) } } }
                    }
                }
                for ((shelf, titles) in feed.rows) row(shelf.name, { stringResource(shelf.title) }, titles)
                for ((list, titles) in ideas) row(list.path, { list.text?.let { stringResource(it) } ?: list.name }, titles)
            } }
        }
    }
}

/** What the person asked for and how each stands, in Requests and in My Space. */
@Composable
fun RequestedRow(app: TribuneApp, navigator: Navigator, takesFocus: Boolean = false) {
    val m = LocalMetrics.current
    val center = app.requests
    val feed by center.feed.collectAsStateWithLifecycle()
    val copies by center.copies.collectAsStateWithLifecycle()
    GlassCard(top = 8.dp) {
        SectionTitle(stringResource(R.string.requests_mine), hue = Hue.REQUESTS)
        Shelf { items(feed.requested, key = { it.request.id }) { one ->
            val standing = remember(one, copies) { center.standing(one) }
            Column(Modifier.width(m.poster), Arrangement.spacedBy(6.dp)) {
                WantedCard(center, copies, one.title, m.poster, Modifier.fillMaxWidth(), Modifier.remembersFocus("mine:${one.request.id}", first = takesFocus && one === feed.requested[0]), standing) { navigator.open(Page.Wanted(one.title.key)) }
                standing.look?.let { Text(it.first, color = Palette.secondary, style = Type.small, maxLines = 2, overflow = TextOverflow.Ellipsis) }
            }
        } }
    }
}

@Composable
private fun WantedCard(center: RequestCenter, copies: Map<TitleKey, ServerCopies>, listed: SeerrTitle, width: Dp, modifier: Modifier, spot: Modifier, state: Standing? = null, onOpen: () -> Unit) {
    // An idea is known by its name alone until its card shows.
    val title by produceState(listed, listed) { if (listed.poster == null) runCatching { center.title(listed.key) }.onSuccess { value = it } }
    val feed by center.feed.collectAsStateWithLifecycle()
    val look = (state ?: remember(title, copies, feed) { center.standing(title) }).look
    Pressable(onOpen, modifier.aspectRatio(2f / 3f).then(spot), label = listOfNotNull(title.name, title.year, look?.first).joinToString(", ")) {
        Artwork(title.poster, width, title.name, Modifier.fillMaxSize())
        if (look != null) Box(Modifier.align(Alignment.TopEnd).padding(6.dp).size(24.dp).background(Color.Black.copy(alpha = 0.7f), CircleShape), Alignment.Center) { Icon(look.second, null, Modifier.size(15.dp), Color.White) }
    }
}

/** Titles put aside that no server has: each can be asked for. */
@Composable
fun WishedRow(all: List<Wished>, navigator: Navigator) {
    val m = LocalMetrics.current
    GlassCard(top = 0.dp) {
        SectionTitle(stringResource(R.string.list_to_ask), hue = Hue.REQUESTS)
        Shelf { items(all, key = { it.key!!.path }) { one -> PosterCard(one.title, Modifier.width(m.poster), m.poster, Modifier.remembersFocus("wished:${one.key!!.path}")) { navigator.open(Page.Wanted(one.key!!)) } } }
    }
}

/** A title Seerr knows, to ask for or to watch when the server has it. */
@Composable
fun WantedPage(app: TribuneApp, server: MediaServer, key: TitleKey, navigator: Navigator) {
    val center = app.requests
    val revision by center.revision.collectAsStateWithLifecycle()
    var title by remember { mutableStateOf<SeerrTitle?>(null) }
    var error by remember { mutableStateOf<ServiceError?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(revision, attempt, owner) {
        owner.repeatOnLifecycle(Lifecycle.State.STARTED) {
            error = null
            try { center.follow(key) { title = it } } catch (e: ServiceError) { error = e }
        }
    }
    val shown = title
    when {
        shown != null -> WantedContent(app, server, shown, navigator)
        error != null -> Message(explain(error!!), action = stringResource(R.string.retry), onAction = { attempt++ })
        else -> Waiting()
    }
}

@Composable
private fun WantedContent(app: TribuneApp, server: MediaServer, title: SeerrTitle, navigator: Navigator) {
    val m = LocalMetrics.current
    val screen = LocalConfiguration.current
    val scope = rememberCoroutineScope()
    val center = app.requests
    val feed by center.feed.collectAsStateWithLifecycle()
    val catalog by app.catalog.state.collectAsStateWithLifecycle()
    val copies by center.copies.collectAsStateWithLifecycle()
    val here = copies[title.key]
    val target = RequestTarget.among(server, app.requestTarget.id.collectAsStateWithLifecycle().value)
    val listed = remember(title, catalog.titles) { RequestCenter.copy(title, app.catalog.entries) }
    val listedHere = remember(title, catalog.titles, target) { if (target == null) listed else app.copies(title.key).firstOrNull { server.of(it.id).account.serverId == target } }
    // What the device kept can have left the server since.
    val copy = here?.titles?.firstOrNull() ?: listed.takeIf { here == null || here.isUnsure }
    // The server requests are for is heard before anything is asked of it.
    val has = here ?: ServerCopies(listOfNotNull(listed), isUnsure = target != null, target = target, here = listOfNotNull(listedHere))
    val hasArrived = if (target == null) copy != null else has.here.isNotEmpty() || has.isUnsure && listedHere != null
    val standing = remember(title, copies, feed, listed, hasArrived) { center.standing(title).let { if (title.key.isFilm && hasArrived) Standing(Availability.AVAILABLE) else it } }
    val canRequest = has.canRequest(title)
    // A series may lack seasons there, which nothing here can tell.
    val places = placesHere(app, server).filter { place -> !title.key.isFilm || app.copies(title.key).none { server.of(it.id).account.serverId == place.server } }
    val ratings by produceState(emptyList<Rating>(), title.key) { value = app.ratings.of(title.key.isFilm, Ids(tmdb = title.key.tmdb)) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<ServiceError?>(null) }
    var choosing by remember { mutableStateOf(false) }
    val trailer by produceState<String?>(null, title.key) { value = app.discover.trailer(title.key) }
    fun ask(work: suspend () -> Unit) {
        if (busy) return
        busy = true; error = null
        scope.launch { try { work() } catch (e: ServiceError) { error = e } finally { busy = false } }
    }
    val mayNotify = rememberNotificationAsk()
    val waiting = feed.requested.filter { it.request.key == title.key && it.request.canCancel }
    // The button just pressed gives way to another one, which has to take the remote.
    val actions = remember { FocusRequester() }
    var holds by remember { mutableStateOf(false) }
    var asked by remember { mutableStateOf(false) }
    if (m.isTv) LaunchedEffect(busy, canRequest, waiting.size) {
        if (busy) asked = true else if (asked) { withFrameNanos {}; if (!holds) runCatching { actions.requestFocus() } }
    }
    val facts = listOfNotNull(title.year, title.minutes?.let { duration(it * 60_000L) }, title.genres.take(2).joinToString(", ").ifEmpty { null }).joinToString(" · ")

    val words = @Composable {
        Text(title.name, style = Type.heading, maxLines = 3, overflow = TextOverflow.Ellipsis)
        Text(facts, color = Palette.secondary, style = Type.label)
        standing.look?.let { (text, icon) ->
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) { Icon(icon, null, Modifier.size(18.dp), Palette.text); Text(text, style = Type.label) }
        }
        if (here?.holdsBack == true && !hasArrived) server.parts.firstOrNull { it.account.serverId == target }?.let { Text(stringResource(R.string.request_unanswered, server.label(it)), color = Palette.secondary, style = Type.detail) }
        if (!m.isPhone) title.overview?.let { Text(it, maxLines = if (m.isTv) 4 else 6, overflow = TextOverflow.Ellipsis) }
        FlowRow(
            Modifier.padding(top = 6.dp).focusRequester(actions).onFocusChanged { holds = it.hasFocus }.focusGroup(),
            Arrangement.spacedBy(10.dp), Arrangement.spacedBy(10.dp),
        ) {
            val wide = if (m.isPhone) Modifier.fillMaxWidth() else Modifier
            if (copy != null) ActionButton(stringResource(R.string.request_watch, server.label(server.of(copy.id))), { navigator.open(Page.Detail(copy.id)) }, wide.remembersFocus("watch", first = true), Icons.play, main = true)
            if (canRequest) ActionButton(stringResource(if (busy) R.string.request_sending else if (title.key.isFilm) R.string.request_film else R.string.request_seasons), {
                if (title.key.isFilm) ask { center.request(title.key); if (!m.isTv) mayNotify(); app.background.launch { app.ready.refresh() } } else choosing = true
            }, wide.remembersFocus("request", first = copy == null), Icons.plus, main = copy == null, enabled = !busy)
            TrailerButton(trailer, wide)
            for (place in places) AskButton(place, RequestLinks.message(title), wide, first = copy == null && !canRequest && waiting.isEmpty() && place === places[0])
            for (one in waiting) ActionButton(
                if (title.key.isFilm || one.request.seasonNumbers.isEmpty()) stringResource(R.string.request_cancel) else stringResource(R.string.request_cancel_seasons, one.request.seasonNumbers.joinToString(", ")),
                { ask { center.cancel(one.request) } }, wide.remembersFocus("cancel:${one.request.id}", first = copy == null && !canRequest), Icons.close, enabled = !busy,
            )
        }
        error?.let { Text(explain(it), color = Palette.error) }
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
        } }
        if (!m.isTv) RoundButton(Icons.back, stringResource(R.string.back), navigator::back, Modifier.statusBarsPadding().padding(start = m.margin, top = 12.dp), tint = Palette.overPicture)
    }
    if (choosing) SeasonSheet(title, has.missing(title), onClose = { choosing = false }) { seasons -> choosing = false; ask { center.request(title.key, seasons); if (!m.isTv) mayNotify(); app.background.launch { app.ready.refresh() } } }
}

/** On the page of a title of the IPTV subscription: asks for it on the server, or says where that request is. */
@Composable
fun WantButton(app: TribuneApp, source: TitleSource, title: Title, navigator: Navigator, modifier: Modifier) {
    val center = app.requests
    val account by center.account.collectAsStateWithLifecycle()
    val revision by center.revision.collectAsStateWithLifecycle()
    val catalog by app.catalog.state.collectAsStateWithLifecycle()
    val server by app.server.collectAsStateWithLifecycle()
    val places = server?.let { placesHere(app, it) }.orEmpty()
    if (!title.isWhole || peopleHere(app).childAge != null || account == null && places.isEmpty()) return
    val known by produceState<Identity?>(null, title.id, account) { 
        val said = runCatching { source.identity(title) }.getOrNull() ?: Identity.of(title)?.let { it.copy(name = PanelReply.plainName(it.name)) } ?: return@produceState
        // Many subscriptions give no number: Seerr may know it.
        val key = if (said.ids.tmdb == null) runCatching { center.client?.search(said.name) }.getOrNull()?.let { RequestCenter.match(it, title.kind, said) } else null
        value = if (key != null) said.copy(ids = Ids(tmdb = key.tmdb)) else said
    }
    val target = server?.let { RequestTarget.among(it, app.requestTarget.id.collectAsStateWithLifecycle().value) }
    val want = remember(known, catalog.titles, target) {
        val found = known ?: return@remember null
        // Once a server is chosen for requests, only its own films are not asked for.
        val isThere = target != null && title.kind == Kind.MOVIE && found.ids.tmdb?.let { app.copies(TitleKey(true, it)) }.orEmpty().any { server?.of(it.id)?.account?.serverId == target }
        if (isThere) null else RequestCenter.want(title.kind, found, if (target == null) app.catalog.entries else emptyList())
    } ?: return
    val key = want.key?.takeIf { account != null }
    val listed = followed(center, key, revision)
    val copies by center.copies.collectAsStateWithLifecycle()
    val feed by center.feed.collectAsStateWithLifecycle()
    val status = remember(listed, copies, feed) { listed?.takeUnless { (copies[it.key] ?: ServerCopies()).canRequest(it) }?.let(center::standing) }?.look
    ActionButton(
        status?.first ?: stringResource(if (title.kind == Kind.SERIES && key != null) R.string.request_seasons else R.string.request_film),
        { navigator.open(if (key != null) Page.Wanted(key) else Page.Requests(want.name)) }, modifier.remembersFocus("want"), status?.second ?: Icons.plus,
    )
}

/** A title as the server for requests knows it, read again for as long as something is expected of it. */
@Composable
private fun followed(center: RequestCenter, key: TitleKey?, revision: Int): SeerrTitle? {
    val owner = LocalLifecycleOwner.current
    val title by produceState<SeerrTitle?>(null, center, key, revision, owner) {
        if (key != null) owner.repeatOnLifecycle(Lifecycle.State.STARTED) { try { center.follow(key) { value = it } } catch (_: ServiceError) {} }
    }
    return title
}

/**
 * On the page of a server's title, once a server is chosen for requests: asks for the film or the seasons that one lacks,
 * or says where that request is. The title is watched from where it is meanwhile.
 */
@Composable
fun LackedButton(app: TribuneApp, server: MediaServer, title: Title, navigator: Navigator, modifier: Modifier) {
    val center = app.requests
    val account by center.account.collectAsStateWithLifecycle()
    val target = RequestTarget.among(server, app.requestTarget.id.collectAsStateWithLifecycle().value)
    if (target == null || account == null || !title.isWhole || peopleHere(app).childAge != null) return
    // This very copy is the one that would be asked for.
    if (title.kind == Kind.MOVIE && server.of(title.id).account.serverId == target) return
    val key by produceState<TitleKey?>(null, title.id) { value = (title.ids.tmdb ?: runCatching { server.identity(title) }.getOrNull()?.ids?.tmdb)?.let { TitleKey(title.kind == Kind.MOVIE, it) } }
    val revision by center.revision.collectAsStateWithLifecycle()
    val listed = followed(center, key, revision) ?: return
    val copies by center.copies.collectAsStateWithLifecycle()
    val feed by center.feed.collectAsStateWithLifecycle()
    val has = copies[listed.key]?.takeIf { it.target == target } ?: return
    val standing = remember(listed, copies, feed) { center.standing(listed) }
    val canRequest = has.canRequest(listed)
    if (!canRequest && !standing.isExpected) return
    val status = standing.look.takeUnless { canRequest }
    ActionButton(
        status?.first ?: stringResource(if (title.kind == Kind.SERIES) R.string.request_seasons else R.string.request_film),
        { navigator.open(Page.Wanted(listed.key)) }, modifier.remembersFocus("lacked"), status?.second ?: Icons.plus,
    )
}

/** Without a Seerr, there is still where the servers' owners take requests. [wanted] is what was looked for. */
@Composable
private fun Places(places: List<RequestLinks.Place>, wanted: String?, onConnect: () -> Unit) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = LocalMetrics.current.margin, vertical = 12.dp).widthIn(max = 620.dp), Arrangement.spacedBy(14.dp)) {
        // Seerr first: a link to a Discord says nothing of there being more than that.
        Text(stringResource(R.string.requests_none), color = Palette.secondary)
        ActionButton(stringResource(R.string.seerr_connect), onConnect, Modifier.remembersFocus("connect", first = true), Icons.plus, main = true)
        Text(stringResource(R.string.ask_places), Modifier.padding(top = 16.dp), Palette.secondary)
        for (place in places) AskButton(place, wanted)
    }
}

/** Which seasons to ask for: all of those left, to begin with. */
@Composable
private fun SeasonSheet(title: SeerrTitle, left: List<SeerrSeason>, onClose: () -> Unit, onAsk: (List<Int>) -> Unit) {
    var chosen by remember { mutableStateOf(left.mapTo(HashSet<Int>()) { it.seasonNumber }.toSet()) }
    SheetFrame(title.name, stringResource(R.string.request_which), onClose) { focus ->
        ActionButton(stringResource(R.string.request_send), { onAsk(chosen.sorted()) }, Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp).focusRequester(focus), main = true, enabled = chosen.isNotEmpty())
        for (season in left) {
            val number = season.seasonNumber
            SheetLine(stringResource(R.string.season_number, number), null, isOn = number in chosen) { chosen = if (number in chosen) chosen - number else chosen + number }
        }
    }
}

@Composable
fun SeerrAccountPage(app: TribuneApp, server: MediaServer, navigator: Navigator) {
    val center = app.requests
    val account by center.account.collectAsStateWithLifecycle()
    val feed by center.feed.collectAsStateWithLifecycle()
    val home = remember { app.requests(null).account.value }
    val plex = remember { app.myPlex }
    var method by rememberSaveable { mutableStateOf(when {
        home?.credential?.isSilo == true -> RequestCenter.Method.SILO
        home?.isForPlex ?: (plex != null) -> RequestCenter.Method.PLEX
        else -> RequestCenter.Method.MEDIA_SERVER
    }) }
    // Everyone at home asks the same server, each under their own name. A Silo's address is no use to a Seerr, nor the other way round.
    fun known(by: RequestCenter.Method) = home?.takeIf { it.credential.isSilo == (by == RequestCenter.Method.SILO) }?.address?.toString().orEmpty()
    var address by rememberSaveable { mutableStateOf(known(method)) }
    var name by rememberSaveable { mutableStateOf("") }
    var secret by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<ServiceError?>(null) }
    /** What is left to write, said once a button is pressed. */
    var missing by remember { mutableStateOf<Int?>(null) }
    var found by rememberSaveable { mutableStateOf<String?>(null) }
    val addressField = remember { FocusRequester() }
    LaunchedEffect(Unit) {
        if (address.isNotBlank() || account != null) return@LaunchedEffect
        val near = app.nearbySeerr() ?: return@LaunchedEffect
        // Nothing the person wrote or chose meanwhile is touched.
        if (address.isNotBlank() || method == RequestCenter.Method.SILO) return@LaunchedEffect
        address = near.address; found = near.address; missing = null
        if (method == RequestCenter.Method.PLEX && !near.isForPlex) method = RequestCenter.Method.MEDIA_SERVER
    }
    val scope = rememberCoroutineScope()
    val isKey = method == RequestCenter.Method.KEY
    val isPlex = method == RequestCenter.Method.PLEX
    /** To approve on plex.tv. */
    var code by remember { mutableStateOf<String?>(null) }
    var work by remember { mutableStateOf<Job?>(null) }
    val lead = remember { FocusRequester() }
    fun lacks(): Boolean {
        missing = when {
            address.isBlank() -> if (method == RequestCenter.Method.SILO) R.string.silo_address_first else R.string.seerr_address_first
            isPlex -> null
            !isKey && name.isBlank() -> R.string.seerr_name_first
            secret.isBlank() -> if (isKey) R.string.seerr_key_first else R.string.seerr_password_first
            else -> null
        }
        if (address.isBlank()) runCatching { addressField.requestFocus() }
        return missing != null
    }
    fun connect() {
        if (busy || lacks()) return
        busy = true; error = null
        scope.launch {
            try { center.signIn(address, method, name, secret); app.background.launch { app.ready.refresh() }; navigator.replace(Page.Requests()) } catch (e: ServiceError) { error = e } finally { busy = false }
        }
    }
    /** [with] is the account signed in here; without it, a code is shown. */
    fun connectPlex(with: String?) {
        if (busy || lacks()) return
        busy = true; error = null
        work = scope.launch {
            try { center.signInWithPlex(address, app.plexApproval, with) { code = it }; app.background.launch { app.ready.refresh() }; navigator.replace(Page.Requests()) }
            catch (e: ServiceError) { error = e } finally { busy = false; code = null; work = null }
        }
    }
    FormPage(stringResource(R.string.requests), navigator) {
        KeepRemote(code != null, lead)
        code?.let { return@FormPage ApprovalCode("Plex", PlexSignIn.page(it), "plex.tv/link", it.uppercase(), { work?.cancel() }, Modifier.focusRequester(lead)) }
        Text(stringResource(R.string.seerr_about), color = Palette.secondary)
        account?.let { signedIn ->
            Text(stringResource(R.string.seerr_connected, signedIn.serverName, signedIn.userName), style = Type.label)
            ActionButton(stringResource(R.string.requests_open), { navigator.open(Page.Requests()) }, Modifier.remembersFocus("open", first = true), Icons.plus, main = true)
            ReadySwitch(app)
            RequestedServer(app, server)
            ActionButton(stringResource(R.string.online_disconnect), center::signOut, Modifier.padding(top = 16.dp).remembersFocus("disconnect"))
            // The form comes back for who has to sign in again.
            if ((feed.error as? SeerrError)?.reason != SeerrError.Reason.SIGNED_OUT) return@FormPage
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            for (one in RequestCenter.Method.entries) Chip(
                stringResource(when (one) { RequestCenter.Method.PLEX -> R.string.seerr_by_plex; RequestCenter.Method.MEDIA_SERVER -> R.string.seerr_by_server; RequestCenter.Method.SEERR -> R.string.seerr_by_account; RequestCenter.Method.KEY -> R.string.online_key; RequestCenter.Method.SILO -> R.string.silo_account }),
                one == method, { if (address == known(method)) address = known(one); method = one; error = null; missing = null }, Modifier.remembersFocus(one.name, first = one == method),
            )
        }
        error?.let { Text(explain(it), color = Palette.error) }
        Field(address, { address = it; missing = null }, stringResource(if (method == RequestCenter.Method.SILO) R.string.silo_address else R.string.seerr_address), KeyboardType.Uri, modifier = Modifier.focusRequester(addressField), last = isPlex, onDone = { if (isPlex) connectPlex(plex?.plexToken) })
        if (found != null && found == address) Text(stringResource(R.string.seerr_found), color = Palette.secondary, style = Type.small)
        missing?.let { Text(stringResource(it), Modifier.semantics { liveRegion = LiveRegionMode.Polite }, color = Palette.error) }
        if (isPlex) {
            Text(stringResource(R.string.seerr_plex_about), color = Palette.secondary, style = Type.small)
            val main = Modifier.fillMaxWidth().focusRequester(lead)
            if (plex != null) {
                ActionButton(if (busy) stringResource(R.string.online_connecting) else stringResource(R.string.seerr_plex_continue, plex.userName), { connectPlex(plex.plexToken) }, main, main = true, enabled = !busy)
                ActionButton(stringResource(R.string.seerr_plex_other), { connectPlex(null) }, Modifier.fillMaxWidth(), enabled = !busy)
            } else ActionButton(stringResource(if (busy) R.string.online_connecting else R.string.plex_start), { connectPlex(null) }, main, main = true, enabled = !busy)
            return@FormPage
        }
        if (!isKey) Field(name, { name = it }, stringResource(if (method == RequestCenter.Method.SEERR) R.string.seerr_email else R.string.field_username), if (method == RequestCenter.Method.SEERR) KeyboardType.Email else KeyboardType.Text)
        Field(secret, { secret = it }, stringResource(if (isKey) R.string.online_key else R.string.field_password), KeyboardType.Password, last = true, onDone = ::connect)
        if (method == RequestCenter.Method.SILO) Text(stringResource(R.string.silo_about), color = Palette.secondary, style = Type.small)
        if (!isKey) Text(stringResource(R.string.seerr_password_about), color = Palette.secondary, style = Type.small)
        ActionButton(stringResource(if (busy) R.string.online_connecting else R.string.online_connect), ::connect, Modifier.fillMaxWidth(), main = true, enabled = !busy)
    }
}
