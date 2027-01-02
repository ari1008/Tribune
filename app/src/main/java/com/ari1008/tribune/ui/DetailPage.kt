// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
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
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Person
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitleCopy
import com.ari1008.tribune.data.TitleDetail
import com.ari1008.tribune.data.TitleSource
import com.ari1008.tribune.data.Version
import com.ari1008.tribune.discover.playTrailer
import com.ari1008.tribune.discover.rememberTrailer
import com.ari1008.tribune.downloads.DownloadRules
import com.ari1008.tribune.downloads.ShowCopy
import com.ari1008.tribune.films.PanelId
import com.ari1008.tribune.home.isWhole
import com.ari1008.tribune.live.SheetFrame
import com.ari1008.tribune.live.SheetLine
import com.ari1008.tribune.requests.LackedButton
import com.ari1008.tribune.requests.Problem
import com.ari1008.tribune.requests.ProblemSheet
import com.ari1008.tribune.requests.WantButton
import com.ari1008.tribune.requests.rememberProblemTarget
import com.ari1008.tribune.services.Rating
import com.ari1008.tribune.subtitles.Languages
import com.ari1008.tribune.tracking.RatingSheet
import com.ari1008.tribune.tracking.Tracked
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

@Composable
fun DetailPage(app: TribuneApp, source: TitleSource, id: String, navigator: Navigator) {
    val detail = rememberLoaded(source, "detail:$id") { source.detail(id) }
    val value = detail.value
    when {
        value != null -> DetailContent(app, source, value, navigator)
        detail.error != null -> Message(explain(detail.error!!), action = stringResource(R.string.retry), onAction = detail::retry)
        else -> Waiting()
    }
}

@Composable
private fun DetailContent(app: TribuneApp, source: TitleSource, detail: TitleDetail, navigator: Navigator) {
    val m = LocalMetrics.current
    val title = detail.title
    val seriesId = if (title.kind == Kind.SERIES) title.id else null
    val seasons = if (seriesId != null) rememberLoaded(source, "seasons:$seriesId") { source.seasons(seriesId) }.value.orEmpty() else emptyList()
    // A list, as a series with nothing left to watch has none.
    val nextUp = if (seriesId != null) rememberLoaded(source, "next:$seriesId") { listOfNotNull(source.nextUp(seriesId)) }.value?.firstOrNull() else null
    var season by rememberSaveable(title.id) { mutableStateOf<String?>(null) }
    LaunchedEffect(seasons, nextUp) {
        if (season == null) season = (seasons.firstOrNull { it.id == nextUp?.seasonId } ?: seasons.firstOrNull { nextUp != null && it.seasonNumber == nextUp.seasonNumber } ?: seasons.firstOrNull { !it.played })?.id ?: seasons.firstOrNull()?.id
    }
    val seasonId = season
    val loaded = if (seriesId != null && seasonId != null) rememberLoaded(source, "episodes:$seasonId") { source.episodes(seriesId, seasonId) } else null
    val episodes = loaded?.value.orEmpty()
    val begun = (episodes + listOfNotNull(nextUp)).any { it.played || it.positionMs > 0 } || seasons.any { it.played }
    LaunchedEffect(title, begun) { app.catalog.replace(title, isStarted = begun) }
    LaunchedEffect(Unit) { app.myList.load() }
    val keys by app.keys.keys.collectAsStateWithLifecycle()
    val seerr by app.requests.account.collectAsStateWithLifecycle()
    val ratings by produceState(emptyList<Rating>(), title.id, keys, seerr) {
        if (title.isWhole) value = runCatching { source.identity(title) }.getOrNull()?.let { app.ratings.of(title.kind == Kind.MOVIE, it.ids) }.orEmpty()
    }
    val similar = rememberLoaded(source, "similar:${title.id}") { if (title.kind == Kind.EPISODE) emptyList() else source.similar(title.id) }.value.orEmpty()
    val extras = rememberLoaded(source, "extras:${title.id}") { if (title.isWhole) source.extras(title.id) else emptyList() }.value.orEmpty()
    val server = source as? MediaServer
    // Every server that has it, this one among them, in the order they are preferred.
    val places = rememberLoaded(source, "copies:${title.id}") {
        if (server == null || server.parts.size < 2) emptyList() else (server.copies(title) + TitleCopy(server.label(server.of(title.id)), title)).sortedBy { server.parts.indexOf(server.of(it.title.id)) }
    }.value.orEmpty()
    var version by rememberSaveable(title.id) { mutableStateOf<String?>(null) }
    val list = rememberLazyListState()
    // An episode this page's server lacks says which one plays it.
    val elsewhere = { episode: Title -> server?.takeIf { it.parts.size > 1 }?.let { all -> all.of(episode.id).takeIf { it !== all.of(title.id) }?.let(all::label) } }
    val target = if (title.kind == Kind.SERIES) nextUp ?: episodes.firstOrNull() else title
    val isEmpty = seriesId != null && target == null && loaded?.value != null
    val main = @Composable { MainButtons(app, source, title, target, isEmpty, episodes, version, navigator) }

    Box(Modifier.fillMaxSize()) {
        PageScroll { LazyColumn(Modifier.fillMaxSize().shadeClock(), list, PaddingValues(bottom = 32.dp)) {
            item("top") { Top(detail, version, main) }
            title.overview?.let { text -> item("overview") { GlassCard(top = 16.dp) { Overview(text) } } }
            item("actions") { GlassCard(top = 12.dp) { QuickActions(app, source, title, target, navigator) } }
            if (detail.versions.isNotEmpty() || places.isNotEmpty()) item("source") {
                SourceLine(places, title, detail.versions, version, { version = it }) { navigator.replace(Page.Detail(it)) }
            }
            if (seasons.isNotEmpty()) {
                item("seasons") { Box(Modifier.padding(top = m.rowGap).glassPart(isFirst = true, isLast = episodes.isEmpty() && loaded?.value == null)) { SeasonsHeading(seasons, season) { season = it } } }
                if (episodes.isEmpty() && loaded?.value != null) item("none") { Text(stringResource(R.string.no_episodes), Modifier.glassPart(isLast = true).fillMaxWidth().padding(horizontal = m.inset, vertical = 12.dp), Palette.secondary) }
            }
            // One line of the list each: a season can have hundreds, and only those in sight are drawn.
            if (m.isPhone) items(episodes, key = { "episode:${it.id}" }) { Box(Modifier.glassPart(isFirst = seasons.isEmpty() && it === episodes.first(), isLast = it === episodes.last())) { EpisodeLine(app, it, elsewhere(it), it.id == nextUp?.id, navigator) { navigator.open(Page.Play(it.id)) } } }
            else if (episodes.isNotEmpty()) item("episodes") { Box(Modifier.glassPart(isFirst = seasons.isEmpty(), isLast = true)) { CompositionLocalProvider(LocalInset provides m.inset) { EpisodeRow(app, episodes, nextUp, elsewhere, navigator) } } }
            if (extras.isNotEmpty()) item("extras") { ExtrasRow(extras) { navigator.open(Page.Play(it.id, atMs = 0)) } }
            if (similar.isNotEmpty()) item("similar") { TitleRow("similar", stringResource(R.string.similar), similar, wide = false, Hue.COLLECTIONS) { navigator.open(Page.Detail(it.id)) } }
            if (detail.people.isNotEmpty()) item("people") { People(detail.people) { navigator.open(Page.Person(it.id, it.name)) } }
            else if (detail.cast.isNotEmpty() || detail.directors.isNotEmpty()) item("names") {
                GlassCard {
                    SectionTitle(stringResource(R.string.cast))
                    Column(Modifier.padding(horizontal = inset, vertical = 8.dp).widthIn(max = 720.dp), Arrangement.spacedBy(6.dp)) {
                        if (detail.directors.isNotEmpty()) Text(stringResource(R.string.directed_by, detail.directors.joinToString(", ")), color = Palette.secondary, style = Type.detail)
                        if (detail.cast.isNotEmpty()) Text(stringResource(R.string.played_by, detail.cast.take(12).joinToString(", ")), color = Palette.secondary, style = Type.detail)
                    }
                }
            }
            if (detail.reviews.isNotEmpty()) item("critics") { Critics(detail.reviews) }
            item("facts") { Facts(detail, detail.versions.firstOrNull { it.id == version } ?: detail.versions.firstOrNull(), ratings) }
        } }
        if (!m.isTv) RoundButton(Icons.back, stringResource(R.string.back), navigator::back, Modifier.statusBarsPadding().padding(start = m.margin, top = 12.dp), tint = Palette.overPicture)
    }
}

/** Every review score of the title, side by side. */
@Composable
fun RatingsRow(ratings: List<Rating>) {
    val locale = LocalConfiguration.current.locales[0]
    FlowRow(Modifier.padding(horizontal = inset, vertical = 10.dp), Arrangement.spacedBy(24.dp), Arrangement.spacedBy(10.dp)) {
        for (rating in ratings) Column(Modifier.semantics(mergeDescendants = true) {}) {
            Text(rating.text(locale), style = Type.section)
            Text(rating.source.about?.let { stringResource(it) } ?: rating.source.title, color = Palette.secondary, style = Type.small)
        }
    }
}

@Composable
private fun seasonName(season: Title): String = when (val number = season.seasonNumber) {
    null -> season.name
    0 -> stringResource(R.string.specials)
    else -> stringResource(R.string.season_number, number)
}

@Composable
private fun Top(detail: TitleDetail, version: String?, buttons: @Composable () -> Unit) {
    val m = LocalMetrics.current
    val title = detail.title
    val screen = LocalConfiguration.current
    val height = when (m.form) { Form.PHONE -> (screen.screenHeightDp * 0.46f).coerceIn(300f, 440f).dp; Form.TABLET -> (screen.screenHeightDp * 0.5f).coerceIn(380f, 620f).dp; Form.TV -> 340.dp }
    Column {
        Box(Modifier.fillMaxWidth().height(height)) {
            Artwork(title.backdrop ?: title.poster, screen.screenWidthDp.dp, "", Modifier.fillMaxSize().then(if (m.isPhone) Modifier else Modifier.shadeStart()).meltBottom())
            Column(Modifier.align(Alignment.BottomStart).padding(horizontal = m.margin).widthIn(max = if (m.isTv) 620.dp else 560.dp), Arrangement.spacedBy(if (m.isTv) 6.dp else 8.dp)) {
                if (title.kind == Kind.EPISODE) {
                    Text(title.seriesName.orEmpty(), color = Palette.secondary, style = Type.label)
                    Text(episodeName(title), style = Type.hero, maxLines = 2, overflow = TextOverflow.Ellipsis)
                } else if (m.isPhone) Text(title.name, style = Type.hero, maxLines = 2, overflow = TextOverflow.Ellipsis) else TitleName(title)
                val quality = detail.versions.firstOrNull { it.id == version }?.quality ?: detail.versions.firstOrNull()?.quality
                val locale = screen.locales[0]
                Text(
                    listOfNotNull(if (title.kind == Kind.EPISODE) episodeCode(title) else null, facts(title, quality).ifEmpty { null }, title.score?.takeIf { it > 0 }?.let { "★ " + String.format(locale, "%.1f", it) }).joinToString(" · "),
                    color = Palette.secondary, style = Type.detail,
                )
            }
        }
        Row(Modifier.padding(horizontal = m.margin).padding(top = 14.dp)) { buttons() }
    }
}

/** What the page is for, in white, then keeping it. Asking for it finds its place here too. */
@Composable
private fun MainButtons(app: TribuneApp, source: TitleSource, title: Title, target: Title?, isEmpty: Boolean, episodes: List<Title>, version: String?, navigator: Navigator) {
    val m = LocalMetrics.current
    val code = target?.takeIf { title.kind == Kind.SERIES }?.let { episodeCode(it) }
    val started = (target?.positionMs ?: 0) > 0
    val label = when {
        isEmpty -> stringResource(R.string.no_episodes)
        started && code != null -> stringResource(R.string.resume_episode, code)
        started -> stringResource(R.string.resume) + " · " + stringResource(R.string.time_left, duration(target!!.remainingMs))
        code != null -> stringResource(R.string.play_episode, code)
        else -> stringResource(R.string.watch)
    }
    val play = @Composable { size: Modifier -> ActionButton(label, { target?.let { navigator.open(Page.Play(it.id, version)) } }, size.remembersFocus("play", first = true), Icons.play, main = true, enabled = target != null) }
    val keep = @Composable { size: Modifier ->
        if (!m.isTv) {
            if (title.kind != Kind.SERIES) DownloadButton(app, title, version, navigator, size)
            else if (episodes.isNotEmpty()) DownloadSeason(app, episodes, navigator, size)
        }
        if (title.id.startsWith(PanelId.SOURCE)) WantButton(app, source, title, navigator, size)
        else if (source is MediaServer) LackedButton(app, source, title, navigator, size)
    }
    if (m.isPhone) Column(verticalArrangement = Arrangement.spacedBy(12.dp)) { play(Modifier.fillMaxWidth()); keep(Modifier.fillMaxWidth()) }
    else FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) { play(Modifier); keep(Modifier) }
}

/** Three lines, and the rest for who asks. */
@Composable
private fun Overview(text: String) {
    val m = LocalMetrics.current
    var whole by rememberSaveable { mutableStateOf(false) }
    var isCut by remember { mutableStateOf(false) }
    Column(Modifier.padding(horizontal = inset).padding(bottom = 8.dp).widthIn(max = if (m.isTv) 620.dp else 720.dp)) {
        Text(text, style = Type.body, maxLines = if (whole) Int.MAX_VALUE else 3, overflow = TextOverflow.Ellipsis, onTextLayout = { if (!whole) isCut = it.hasVisualOverflow })
        if (isCut) Pressable({ whole = !whole }, Modifier.remembersFocus("overview"), grows = false) { Text(stringResource(if (whole) R.string.less_short else R.string.more_short), Modifier.padding(vertical = 6.dp, horizontal = 2.dp), Palette.secondary, style = Type.label) }
    }
}

/** An icon above its word, as many as fit side by side. */
@Composable
private fun QuickAction(text: String, icon: ImageVector, spot: Modifier, isOn: Boolean = false, onClick: () -> Unit) {
    val m = LocalMetrics.current
    Pressable(onClick, spot.semantics { selected = isOn }, RoundedCornerShape(12.dp), outlined = false) { focused ->
        val white = focused && m.isTv
        val ink = if (white) Palette.onWhite else Palette.text
        Column(Modifier.background(if (white) Color.White else if (isOn) Palette.chosen else Palette.surface).widthIn(min = if (m.isTv) 58.dp else 72.dp).padding(horizontal = 8.dp, vertical = 8.dp), Arrangement.spacedBy(6.dp), Alignment.CenterHorizontally) {
            Icon(icon, null, Modifier.size(if (m.isTv) 18.dp else 24.dp), ink)
            Text(text, color = ink, style = Type.note, maxLines = 1)
        }
    }
}

@Composable
private fun QuickActions(app: TribuneApp, source: TitleSource, title: Title, target: Title?, navigator: Navigator) {
    val m = LocalMetrics.current
    val scope = rememberCoroutineScope()
    // Shown at once, put back if the server refuses.
    var played by remember(title.id, title.played) { mutableStateOf(title.played) }
    var favorite by remember(title.id, title.favorite) { mutableStateOf(title.favorite) }
    val wished by app.myList.titles.collectAsStateWithLifecycle()
    val isWished = remember(wished, title) { app.myList.has(title) }
    var isOpen by remember { mutableStateOf(false) }
    val trailer = rememberTrailer(app, title)
    val context = LocalContext.current
    val problem = rememberProblemTarget(app, source as? MediaServer, title)
    var isReporting by remember { mutableStateOf(false) }
    var told by remember(title.id) { mutableStateOf(emptySet<Problem>()) }
    FlowRow(Modifier.padding(horizontal = inset - 4.dp).padding(bottom = 6.dp), Arrangement.spacedBy(8.dp), Arrangement.spacedBy(8.dp)) {
        if (wished != null && title.isWhole && !title.ids.isEmpty) QuickAction(stringResource(R.string.my_list), if (isWished) Icons.check else Icons.plus, Modifier.remembersFocus("list"), isWished) { scope.launch { runCatching { app.myList.set(title, !isWished) } } }
        QuickAction(stringResource(R.string.mark_watched), if (played) Icons.checkFilled else Icons.checkCircle, Modifier.remembersFocus("played"), played) {
            played = !played
            scope.launch { runCatching { source.setPlayed(title.id, played) }.onFailure { played = title.played } }
        }
        QuickAction(stringResource(R.string.favorite), if (favorite) Icons.heart else Icons.heartOutline, Modifier.remembersFocus("favorite"), favorite) {
            favorite = !favorite
            scope.launch { runCatching { source.setFavorite(title.id, favorite) }.onFailure { favorite = title.favorite } }
        }
        if (title.isWhole) RateAction(app, title)
        if (title.kind == Kind.SERIES) QuickAction(stringResource(R.string.shuffle), Icons.shuffle, Modifier.remembersFocus("shuffle")) {
            scope.launch { runCatching { source.episodes(title.id, null) }.onSuccess { all -> app.shuffle.start(all)?.let { navigator.open(Page.Play(it.id, atMs = 0, isMixed = true)) } } }
        }
        if (trailer != null) QuickAction(stringResource(R.string.trailer), Icons.play, Modifier.remembersFocus("trailer")) { playTrailer(context, trailer) }
        if (problem != null) QuickAction(stringResource(R.string.problem_button), Icons.warning, Modifier.remembersFocus("problem")) { isReporting = true }
        if (hasMore(app, m, title, target)) QuickAction(stringResource(R.string.more), Icons.more, Modifier.remembersFocus("more")) { isOpen = true }
    }
    if (isReporting) problem?.let { ProblemSheet(app, it.copy(reported = it.reported + told), { sent -> if (it.seasons.isEmpty() && it.episode == null) told = told + sent }) { isReporting = false } }
    if (isOpen) MoreSheet(app, source, title, target, navigator) { isOpen = false }
}

private fun hasMore(app: TribuneApp, m: Metrics, title: Title, target: Title?) = (target?.positionMs ?: 0) > 0 || title.kind == Kind.EPISODE && title.seriesId != null || title.kind == Kind.SERIES && !m.isTv || app.server.value?.let { server -> title.kind != Kind.VIDEO && server.of(title.id).arranged.canMakeLists } == true

@Composable
private fun MoreSheet(app: TribuneApp, source: TitleSource, title: Title, target: Title?, navigator: Navigator, onClose: () -> Unit) {
    val keep = rememberDownload(app)
    val scope = rememberCoroutineScope()
    var isListing by remember { mutableStateOf(false) }
    val server = (source as? MediaServer)?.of(title.id)
    if (isListing && server != null) return ToListSheet(server, title.id, onClose)
    SheetFrame(title.headline, null, onClose) { first ->
        var isFirst = true
        @Composable fun line(text: String, icon: ImageVector, act: () -> Unit) { val spot = if (isFirst) Modifier.focusRequester(first) else Modifier; isFirst = false; SheetLine(text, icon, spot) { onClose(); act() } }
        if (target != null && target.positionMs > 0) line(stringResource(R.string.from_start), Icons.replay) { navigator.open(Page.Play(target.id, atMs = 0)) }
        if (title.kind == Kind.EPISODE) title.seriesId?.let { series -> line(stringResource(R.string.see_series), Icons.info) { navigator.open(Page.Detail(series)) } }
        if (server?.arranged?.canMakeLists == true) { val spot = if (isFirst) Modifier.focusRequester(first) else Modifier; isFirst = false; SheetLine(stringResource(R.string.music_to_playlist), Icons.list, spot) { isListing = true } }
        if (title.kind == Kind.SERIES && !LocalMetrics.current.isTv) for (count in listOf(3, 5, 10)) line(stringResource(R.string.download_next, count), Icons.download) {
            // Not this window's: it closes at once.
            app.background.launch(Dispatchers.Main) { runCatching { source.episodes(title.id, null) }.onSuccess { keep(DownloadRules.next(it, count), null) } }
        }
        if (title.kind == Kind.SERIES && !LocalMetrics.current.isTv) app.downloads.owner(app.server.collectAsStateWithLifecycle().value, title.id)?.let { ShowCopy(it, title.id) }?.let { copy ->
            val shows by app.downloads.shows.collectAsStateWithLifecycle()
            val isOn = shows.any { it.holds(copy) }
            SheetLine(stringResource(R.string.smart_downloads), Icons.replay, isOn = isOn) { app.downloads.follow(copy, title.name, !isOn) }
            Text(stringResource(R.string.smart_downloads_show), Modifier.padding(start = 44.dp, bottom = 8.dp), Palette.secondary, style = Type.small)
        }
    }
}

/** "Lire depuis Plex, 4K" and what else there is: the other servers and the other files. */
@Composable
private fun SourceLine(places: List<TitleCopy>, title: Title, versions: List<Version>, version: String?, onVersion: (String) -> Unit, onPlace: (String) -> Unit) {
    val m = LocalMetrics.current
    val chosen = versions.firstOrNull { it.id == version } ?: versions.firstOrNull()
    val here = places.firstOrNull { it.title.id == title.id }?.server
    val quality = listOfNotNull(chosen?.quality, "HDR".takeIf { chosen?.hdr == true }).joinToString(" ").ifEmpty { null }
    val choices = (places.size - 1).coerceAtLeast(0) + (versions.size - 1).coerceAtLeast(0)
    val what = listOfNotNull(here, quality).joinToString(", ")
    if (what.isEmpty() && choices == 0) return
    var isOpen by remember { mutableStateOf(false) }
    val line = @Composable { focused: Boolean ->
        val white = focused && m.isTv
        Row(Modifier.fillMaxWidth().background(if (white) Color.White else Palette.surface).padding(horizontal = 16.dp, vertical = if (m.isTv) 9.dp else 14.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            val ink = if (white) Palette.onWhite else Palette.text
            val soft = if (white) Palette.onWhite.copy(alpha = 0.7f) else Palette.secondary
            Text(buildAnnotatedString { withStyle(SpanStyle(soft)) { append(stringResource(R.string.play_from)); append(" ") }; withStyle(SpanStyle(ink, fontWeight = FontWeight.SemiBold)) { append(what) } }, Modifier.weight(1f), style = Type.detail, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (choices > 0) {
                Text(pluralStringResource(R.plurals.versions_count, choices + 1, choices + 1), color = soft, style = Type.detail, maxLines = 1)
                Icon(Icons.down, null, Modifier.size(20.dp), soft)
            }
        }
    }
    val room = Modifier.padding(horizontal = m.margin).padding(top = 14.dp).widthIn(max = 620.dp)
    if (choices == 0) Box(room.clip(RoundedCornerShape(12.dp))) { line(false) }
    else Pressable({ isOpen = true }, room.fillMaxWidth().remembersFocus("source"), RoundedCornerShape(12.dp), grows = false, outlined = false) { line(it) }
    if (isOpen) SheetFrame(stringResource(R.string.play_from), null, { isOpen = false }) { first ->
        var spot: Modifier = Modifier.focusRequester(first)
        if (versions.size > 1) for (one in versions) {
            SheetLine(listOfNotNull(here, one.quality, "HDR".takeIf { one.hdr }, one.name.ifEmpty { null }).joinToString(" · "), null, spot, one == chosen) { isOpen = false; onVersion(one.id) }
            spot = Modifier
        }
        // It takes the place of this page: Back must not go through each server's.
        for (place in places) if (versions.size < 2 || place.title.id != title.id) {
            SheetLine(place.server, null, spot, place.title.id == title.id) { isOpen = false; if (place.title.id != title.id) onPlace(place.title.id) }
            spot = Modifier
        }
    }
}

@Composable
private fun SeasonsHeading(seasons: List<Title>, chosen: String?, onPick: (String) -> Unit) {
    val m = LocalMetrics.current
    var isOpen by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().padding(horizontal = m.inset).padding(top = m.inset, bottom = 6.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        HueMark(Hue.SHOWS)
        Text(stringResource(R.string.episodes), Modifier.weight(1f), style = Type.section)
        val season = seasons.firstOrNull { it.id == chosen } ?: return@Row
        if (seasons.size > 1) Chip(seasonName(season), false, { isOpen = true }, Modifier.remembersFocus("season"), Icons.down)
        else Text(seasonName(season), color = Palette.secondary, style = Type.label)
    }
    if (isOpen) SheetFrame(stringResource(R.string.season), null, { isOpen = false }) { first ->
        val at = seasons.indexOfFirst { it.id == chosen }.coerceAtLeast(0)
        seasons.forEachIndexed { i, one -> SheetLine(seasonName(one), null, if (i == at) Modifier.focusRequester(first) else Modifier, i == at) { isOpen = false; onPick(one.id) } }
    }
}

@Composable
private fun ExtrasRow(extras: List<Title>, onPlay: (Title) -> Unit) {
    val m = LocalMetrics.current
    GlassCard {
        SectionTitle(stringResource(R.string.extras), hue = Hue.LIVE)
        Shelf { items(extras, key = { it.id }) { one ->
            Column(Modifier.width(m.wideCard)) {
                Pressable({ onPlay(one) }, Modifier.fillMaxWidth().aspectRatio(16f / 9f).remembersFocus("extra:${one.id}"), label = one.name) {
                    Artwork(one.still ?: one.poster, m.wideCard, "", Modifier.fillMaxSize())
                    Icon(Icons.play, null, Modifier.align(Alignment.Center).background(Color.Black.copy(alpha = 0.5f), CircleShape).padding(8.dp).size(if (m.isTv) 18.dp else 24.dp), Color.White)
                }
                Spacer(Modifier.height(8.dp))
                Text(one.name, style = Type.card, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (one.runtimeMs > 0) Text(duration(one.runtimeMs), color = Palette.secondary, style = Type.note)
            }
        } }
    }
}

/** What else is known of it, and what others think of it. */
@Composable
private fun Facts(detail: TitleDetail, version: Version?, ratings: List<Rating>) {
    val m = LocalMetrics.current
    val title = detail.title
    val released = title.stamps.released?.let { day -> runCatching { java.time.LocalDate.parse(day).format(java.time.format.DateTimeFormatter.ofLocalizedDate(java.time.format.FormatStyle.LONG)) }.getOrNull() }
    fun languages(codes: List<String>) = codes.map { Languages.display(it) }.distinct().let { all -> (all.take(6) + listOfNotNull("+${all.size - 6}".takeIf { all.size > 6 })).joinToString(", ") }.ifEmpty { null }
    val lines = listOfNotNull(
        detail.studios.take(3).joinToString(", ").ifEmpty { null }?.let { R.string.fact_studio to it },
        title.genres.joinToString(", ").ifEmpty { null }?.let { R.string.fact_genre to it },
        title.ageRating?.let { R.string.fact_age to it },
        released?.let { R.string.fact_released to it },
        title.runtimeMs.takeIf { it > 0 && title.kind != Kind.SERIES }?.let { R.string.fact_length to duration(it) },
        version?.shape?.let { R.string.fact_shape to it },
        version?.let { languages(it.sounds) }?.let { R.string.fact_sound to it },
        version?.let { languages(it.texts) }?.let { R.string.fact_texts to it },
    )
    if (lines.isEmpty() && ratings.isEmpty()) return
    GlassCard {
        SectionTitle(stringResource(R.string.information))
        if (ratings.isNotEmpty()) RatingsRow(ratings)
        for (row in lines.chunked(if (m.isPhone) 2 else 3)) Row(Modifier.padding(horizontal = inset, vertical = 6.dp), Arrangement.spacedBy(16.dp)) {
            for ((name, value) in row) Column(Modifier.weight(1f).semantics(mergeDescendants = true) {}, Arrangement.spacedBy(2.dp)) {
                Text(stringResource(name), color = Palette.secondary, style = Type.note)
                Text(value, style = Type.detail)
            }
            repeat((if (m.isPhone) 2 else 3) - row.size) { Spacer(Modifier.weight(1f)) }
        }
        // The remote stops here, or the last lines would stay out of sight.
        if (m.isTv) Box(Modifier.size(1.dp).focusable())
    }
}

/** The person's own stars, for the accounts they connected. */
@Composable
private fun RateAction(app: TribuneApp, title: Title) {
    val hub = app.tracking
    val state by hub.state.collectAsStateWithLifecycle()
    var isOpen by remember { mutableStateOf(false) }
    val tracked by produceState<Tracked?>(null, title.id) { value = app.tracked(title) }
    val known = tracked ?: return
    val opinion = state.opinion(known)
    if (opinion.isEmpty && state.clients.isEmpty()) return
    QuickAction(stringResource(R.string.rate), if (opinion.isEmpty) Icons.starOutline else Icons.star, Modifier.remembersFocus("rate"), !opinion.isEmpty) { isOpen = true }
    if (isOpen) RatingSheet(hub, known) { isOpen = false }
}

@Composable
private fun EpisodeLine(app: TribuneApp, episode: Title, server: String?, isNext: Boolean, navigator: Navigator, onPlay: () -> Unit) {
    Pressable(onPlay, Modifier.fillMaxWidth().padding(horizontal = LocalMetrics.current.inset, vertical = 7.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.width(132.dp).aspectRatio(16f / 9f).clip(androidx.compose.foundation.shape.RoundedCornerShape(8.dp))) {
                    Artwork(episode.still, 132.dp, "", Modifier.fillMaxSize())
                    if (episode.progress > 0) ProgressLine(episode.progress, Modifier.align(Alignment.BottomStart).padding(8.dp).clip(CircleShape))
                }
                Column(Modifier.weight(1f)) {
                    if (isNext) Text(stringResource(R.string.up_next), color = Palette.secondary, style = Type.note)
                    Text(numbered(episode), style = Type.programme, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(episodeState(episode, server), color = Palette.secondary, style = Type.small)
                }
                DownloadIcon(app, episode, navigator)
            }
            episode.overview?.let { Text(it, color = Palette.secondary, style = Type.small, maxLines = 2, overflow = TextOverflow.Ellipsis) }
        }
    }
}

/** "3. Lies", or "Episode 3" when nobody gave it a name. */
@Composable
private fun numbered(episode: Title): String = if (episode.name.isEmpty()) episodeName(episode) else listOfNotNull(episode.number?.toString(), episode.name).joinToString(". ")

@Composable
private fun episodeState(episode: Title, server: String?): String = listOfNotNull(
    duration(episode.runtimeMs).takeIf { episode.runtimeMs > 0 },
    if (episode.positionMs > 0) stringResource(R.string.time_left, duration(episode.remainingMs)) else if (episode.played) stringResource(R.string.watched) else null,
    server,
).joinToString(", ")

@Composable
private fun EpisodeRow(app: TribuneApp, episodes: List<Title>, nextUp: Title?, server: (Title) -> String?, navigator: Navigator) {
    val m = LocalMetrics.current
    val state = rememberLazyListState()
    LaunchedEffect(episodes.firstOrNull()?.id) {
        val place = episodes.indexOfFirst { it.id == nextUp?.id }
        if (place > 0 && state.firstVisibleItemIndex == 0) state.scrollToItem(place)
    }
    Shelf(state = state) {
        items(episodes, key = { it.id }) { episode ->
            Column(Modifier.width(m.wideCard)) {
                Pressable({ navigator.open(Page.Play(episode.id)) }, Modifier.fillMaxWidth().aspectRatio(16f / 9f).remembersFocus("episode:${episode.id}"), label = numbered(episode)) {
                    Artwork(episode.still, m.wideCard, "", Modifier.fillMaxSize())
                    if (episode.progress > 0) ProgressLine(episode.progress, Modifier.align(Alignment.BottomStart).padding(8.dp).clip(CircleShape))
                }
                Spacer(Modifier.height(8.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        // The others keep the line empty, so that names stay level.
                        Text(if (episode.id == nextUp?.id) stringResource(R.string.up_next) else "", color = Palette.secondary, style = Type.note, maxLines = 1)
                        Text(numbered(episode), style = Type.programme, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(episodeState(episode, server(episode)), color = Palette.secondary, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    if (!m.isTv) DownloadIcon(app, episode, navigator)
                }
                episode.overview?.let { Text(it, Modifier.padding(top = 4.dp), Palette.secondary, style = Type.note, maxLines = 3, overflow = TextOverflow.Ellipsis) }
            }
        }
    }
}

@Composable
private fun People(people: List<Person>, onOpen: (Person) -> Unit) {
    val m = LocalMetrics.current
    GlassCard {
        SectionTitle(stringResource(R.string.cast))
        Shelf {
            items(people, key = { it.id }) { person ->
                Column(Modifier.width(92.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Pressable({ onOpen(person) }, Modifier.size(84.dp).remembersFocus("person:${person.id}"), CircleShape, label = person.name) {
                        Artwork(person.picture, 84.dp, person.name.split(" ").mapNotNull { it.firstOrNull()?.toString() }.take(2).joinToString(""), Modifier.fillMaxSize())
                    }
                    Text(person.name, Modifier.padding(top = 6.dp), style = Type.small, maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
                    person.role?.let { Text(it, color = Palette.secondary, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center) }
                }
            }
        }
    }
}
