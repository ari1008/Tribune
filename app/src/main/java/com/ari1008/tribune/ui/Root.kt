// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableFloatState
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.BuildConfig
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.alerts.AlertsPage
import com.ari1008.tribune.cast.CastAway
import com.ari1008.tribune.cast.CastBar
import com.ari1008.tribune.cast.CastPage
import com.ari1008.tribune.catalog.CollectionKind
import com.ari1008.tribune.catalog.CollectionPage
import com.ari1008.tribune.catalog.CollectionScope
import com.ari1008.tribune.catalog.CollectionsPage
import com.ari1008.tribune.catalog.SagaPage
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.PlexError
import com.ari1008.tribune.discover.DiscoverPage
import com.ari1008.tribune.discover.FilmographyPage
import com.ari1008.tribune.discover.KnownPage
import com.ari1008.tribune.films.PanelId
import com.ari1008.tribune.invite.InvitePage
import com.ari1008.tribune.invite.Invited
import com.ari1008.tribune.invite.InvitedOver
import com.ari1008.tribune.live.CatchUpPage
import com.ari1008.tribune.live.LiveFoldersPage
import com.ari1008.tribune.live.LivePage
import com.ari1008.tribune.live.LiveSettingsPage
import com.ari1008.tribune.live.MultiviewPage
import com.ari1008.tribune.live.ReplayId
import com.ari1008.tribune.live.ReplayPage
import com.ari1008.tribune.live.WatchPage
import com.ari1008.tribune.manage.ManagePage
import com.ari1008.tribune.manage.ManageUserPage
import com.ari1008.tribune.manage.NewUserPage
import com.ari1008.tribune.music.AlbumPage
import com.ari1008.tribune.music.ArtistPage
import com.ari1008.tribune.music.MusicBar
import com.ari1008.tribune.music.MusicGenrePage
import com.ari1008.tribune.music.MusicSearchPage
import com.ari1008.tribune.music.PlayingPage
import com.ari1008.tribune.music.PlaylistPage
import com.ari1008.tribune.people.Access
import com.ari1008.tribune.people.OwnLivePage
import com.ari1008.tribune.people.OwnUserPage
import com.ari1008.tribune.people.PeoplePage
import com.ari1008.tribune.people.PeopleStore
import com.ari1008.tribune.people.PersonPage
import com.ari1008.tribune.people.ViewerBadge
import com.ari1008.tribune.people.WhoPage
import com.ari1008.tribune.people.peopleHere
import com.ari1008.tribune.photos.PhotoList
import com.ari1008.tribune.photos.PhotoMapPage
import com.ari1008.tribune.photos.PhotoViewPage
import com.ari1008.tribune.photos.PhotosPage
import com.ari1008.tribune.player.PlayerPage
import com.ari1008.tribune.player.RecordedId
import com.ari1008.tribune.player.SleepNotice
import com.ari1008.tribune.recording.LineCheck
import com.ari1008.tribune.recording.LineGuard
import com.ari1008.tribune.recording.MatchStartAsk
import com.ari1008.tribune.recording.RecorderPage
import com.ari1008.tribune.recording.RecordingsPage
import com.ari1008.tribune.requests.ReadyNotice
import com.ari1008.tribune.requests.RequestCenter
import com.ari1008.tribune.requests.RequestsPage
import com.ari1008.tribune.requests.SeerrAccountPage
import com.ari1008.tribune.requests.TitleKey
import com.ari1008.tribune.requests.WantedPage
import com.ari1008.tribune.sport.LeaguePage
import com.ari1008.tribune.sport.MatchPage
import com.ari1008.tribune.sport.SportBrowsePage
import com.ari1008.tribune.sport.SportEvent
import com.ari1008.tribune.sport.SportPage
import com.ari1008.tribune.sport.SportTeam
import com.ari1008.tribune.sport.TeamPage
import com.ari1008.tribune.tonight.TonightPage
import com.ari1008.tribune.tracking.RatingSheet
import com.ari1008.tribune.tracking.TrackingPage
import com.ari1008.tribune.transfer.ReceiveForm
import com.ari1008.tribune.transfer.SendPage
import com.ari1008.tribune.update.UpdateSheet
import com.ari1008.tribune.year.YearPage
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

@Serializable
sealed interface Page {
    @Serializable data object Home : Page
    @Serializable data object Live : Page
    /** A channel, and the folder whose other channels Up and Down go to. */
    @Serializable data class Watch(val channel: String, val group: String) : Page
    /** The sport of a day. */
    @Serializable data object Sport : Page
    @Serializable data object SportBrowse : Page
    @Serializable data object Alerts : Page
    @Serializable data class Match(val event: SportEvent) : Page
    @Serializable data class League(val id: String) : Page
    @Serializable data class Team(val team: SportTeam) : Page
    /** Several channels at once. */
    @Serializable data class Multiview(val channels: List<String> = emptyList()) : Page
    @Serializable data class Library(val id: String? = null) : Page
    @Serializable data object Search : Page
    @Serializable data object Account : Page
    @Serializable data class Settings(val part: AccountPart) : Page
    /** The code of the lock on pornography, and its folders once it is open. */
    @Serializable data object Adults : Page
    /** The code of the folders shut away. With a folder, the one to shut first. */
    @Serializable data class FolderCode(val folder: String? = null) : Page
    /** What a channel showed and can still be seen. */
    @Serializable data object Replay : Page
    @Serializable data class CatchUp(val channel: String) : Page
    @Serializable data object LiveSettings : Page
    @Serializable data object LiveFolders : Page
    /** What is kept on this device. */
    @Serializable data object Downloads : Page
    /** What records, on this device and on Dispatcharr. */
    @Serializable data object Recordings : Page
    /** The person's Dispatcharr. */
    @Serializable data object Recorder : Page
    /** The accounts with the subtitle services. */
    @Serializable data object Subtitles : Page
    /** What Home shows, and in which order. */
    @Serializable data object HomeSettings : Page
    @Serializable data object JoinedLibraries : Page
    /** [key] is that of one of its libraries. */
    @Serializable data class JoinedLibrary(val key: String) : Page
    /** The remote control of what plays on a Chromecast. */
    @Serializable data object Cast : Page
    /** The titles sorted by service, mood, award, person… */
    @Serializable data object Collections : Page
    @Serializable data class Collection(val kind: CollectionKind, val scope: CollectionScope = CollectionScope.ALL) : Page
    /** A folder of a library's disk, or its top. */
    @Serializable data class Folder(val library: com.ari1008.tribune.data.Library, val folder: String?, val name: String) : Page
    /** Films and episodes someone put one after the other. */
    @Serializable data class VideoList(val id: String, val name: String, val isSmart: Boolean = false) : Page
    /** A collection the server keeps. */
    @Serializable data class Saga(val id: String, val name: String) : Page
    /** What there is to see beyond the servers, and one title or person of it. */
    @Serializable data object Discover : Page
    @Serializable data class Known(val key: TitleKey) : Page
    @Serializable data class Filmography(val person: Int, val name: String) : Page
    /** What someone watched in a year. */
    @Serializable data class Year(val year: Int) : Page
    @Serializable data object Tonight : Page
    /** The accounts with the services that rate titles or know where they stream. */
    @Serializable data object Services : Page
    @Serializable data object Tailscale : Page
    /** What the person asks their Seerr for; [search] opens on a search. */
    @Serializable data class Requests(val search: String? = null) : Page
    @Serializable data class Wanted(val key: TitleKey) : Page
    @Serializable data object SeerrAccount : Page
    /** This device's settings, given to another. */
    @Serializable data object SendSettings : Page
    @Serializable data object ReceiveSettings : Page
    /** Who shares the app. */
    @Serializable data object People : Page
    /** One of them: their code, and what the first person lets them do. */
    @Serializable data class PersonSettings(val id: String) : Page
    /** The server user someone gets of their own. */
    @Serializable data class OwnUser(val who: String, val server: String) : Page
    /** Who watches what, the requests to answer and the servers' users, for whoever runs a server. */
    @Serializable data object Manage : Page
    @Serializable data class ManageUser(val owner: String, val user: String) : Page
    @Serializable data class NewUser(val owner: String) : Page
    /** The subscription someone adds for themselves. */
    @Serializable data object OwnLive : Page
    @Serializable data object AddServer : Page
    @Serializable data object Invite : Page
    /** Trakt, Simkl and Letterboxd. */
    @Serializable data object Tracking : Page
    @Serializable data class Detail(val id: String) : Page
    /** The songs, albums and artists of a server. */
    @Serializable data class Album(val id: String) : Page
    @Serializable data class Artist(val id: String) : Page
    @Serializable data class MusicList(val id: String, val name: String) : Page
    @Serializable data class MusicGenre(val library: String, val id: String, val name: String) : Page
    @Serializable data object MusicSearch : Page
    @Serializable data class Photos(val name: String, val list: PhotoList) : Page
    @Serializable data class PhotoMap(val library: String) : Page
    /** One photo of a list, or all of them in turn. */
    @Serializable data class PhotoView(val list: PhotoList, val id: String? = null, val slides: Boolean = false) : Page
    /** The song that plays. */
    @Serializable data object Playing : Page
    @Serializable data class Person(val id: String, val name: String) : Page
    @Serializable data class Play(val id: String, val version: String? = null, val atMs: Long? = null, /** The match whose score may show once this was seen to its end. */ val reveals: String? = null, /** One of a series' episodes in an order of chance. */ val isMixed: Boolean = false) : Page
}

/** The pages opened one over the other. Survives the system closing the app behind another one. */
@Stable
class Navigator(first: List<Page>) {
    val pages = mutableStateListOf<Page>().apply { addAll(first) }
    val top get() = pages.last()
    fun open(page: Page) { if (top != page) pages.add(page) }
    fun replace(page: Page) { pages[pages.lastIndex] = page }
    fun back() { if (pages.size > 1) pages.removeAt(pages.lastIndex) }
    /** A main tab replaces everything, with Home left under the others so that Back ends there. */
    fun tab(page: Page) {
        pages.clear()
        if (page != Page.Home) pages.add(Page.Home)
        pages.add(page)
    }

    companion object {
        val saver = Saver<Navigator, String>({ Json.encodeToString(it.pages.toList()) }, { Navigator(Json.decodeFromString(it)) })
    }
}

/** How far the bar over the pages is gone: a page whose picture goes up behind it takes it away as it scrolls. */
val LocalBarFade = staticCompositionLocalOf<MutableFloatState?> { null }

/** In the order they have on every device. */
enum class Tab(val page: Page, val label: Int, val icon: ImageVector, /** A phone has it at the top of Home instead. */ val isWide: Boolean = false) {
    HOME(Page.Home, R.string.tab_home, Icons.home),
    LIVE(Page.Live, R.string.tab_live, Icons.live),
    SPORT(Page.Sport, R.string.sport, Icons.sport),
    DISCOVER(Page.Discover, R.string.discover, Icons.plus, isWide = true),
    SPACE(Page.Library(), R.string.tab_library, Icons.person),
    TONIGHT(Page.Tonight, R.string.tonight, Icons.moon, isWide = true),
    SEARCH(Page.Search, R.string.tab_search, Icons.search);

    companion object {
        fun of(page: Page): Tab? = entries.firstOrNull { it.page::class == page::class }
    }
}

@Composable
fun TribuneRoot(app: TribuneApp) = TribuneTheme {
    val server by app.server.collectAsStateWithLifecycle()
    Box(Modifier.fillMaxSize().backdrop()) {
        val current = server
        val here by app.people.state.collectAsStateWithLifecycle()
        // Neither a child whose servers were all taken back nor someone whose account is not linked here is offered to sign in.
        if (current == null && !here.isManager && app.homeAccounts.isNotEmpty()) {
            val question by app.people.question.collectAsStateWithLifecycle()
            if (question != PeopleStore.Question.NONE) WhoPage(app) else Message(if (here.childAge != null) stringResource(R.string.child_no_server) else explain(PlexError.NotLinked(here.active?.name.orEmpty())), action = stringResource(R.string.people_change), onAction = app.people::offer)
        } else if (current == null) SignInPage(app)
        else {
            val people by app.people.state.collectAsStateWithLifecycle()
            val question by app.people.question.collectAsStateWithLifecycle()
            val subscription by app.subscription.collectAsStateWithLifecycle()
            // Every page starts afresh for whoever takes the app; the same person finds theirs where they left them.
            val pages = rememberSaveableStateHolder()
            var here by rememberSaveable { mutableStateOf(people.activeId) }
            if (here != people.activeId) { pages.removeState(here); here = people.activeId }
            if (question != PeopleStore.Question.NONE) WhoPage(app)
            else pages.SaveableStateProvider(here) {
                key(here) {
                    val hasLive by subscription.live.hasSource.collectAsStateWithLifecycle()
                    SignedIn(app, current, Access(people, people.isManager || hasLive, people.isManager || !subscription.isHome, hasLive))
                }
            }
        }
        InvitedOver(app)
    }
}

@Composable
private fun SignedIn(app: TribuneApp, server: MediaServer, access: Access) {
    val navigator = rememberSaveable(server, saver = Navigator.saver) { Navigator(listOf(Page.Home)) }
    val saved = rememberSaveableStateHolder()
    BackHandler(navigator.pages.size > 1) { navigator.back() }

    // A notification was pressed.
    val asked by app.asked.collectAsStateWithLifecycle()
    LaunchedEffect(asked) {
        val page = asked ?: return@LaunchedEffect
        // What someone asked for opens where it can be watched, once the server is known to have it.
        val copy = if (page is Page.Wanted) withTimeoutOrNull(1_500) { app.catalog.state.map { RequestCenter.copy(page.key, app.catalog.entries) }.filterNotNull().first() } else null
        navigator.open(if (copy != null) Page.Detail(copy.id) else page)
        app.asked.value = null
    }

    val page = navigator.top.takeIf { access.allows(it) && !(it is Page.Play && app.downloads.isNotForChild(it.id)) } ?: Page.Home
    // A replay may lie over its channel.
    val closePlayers = { while (navigator.pages.size > 1 && navigator.top.let { it is Page.Play || it is Page.Watch || it is Page.Multiview }) navigator.back() }
    MatchStartAsk(app, closePlayers)
    DisposableEffect(navigator) {
        val close = { app.cast.stop(); closePlayers() }
        app.sleep.onStop = close
        onDispose { if (app.sleep.onStop === close) app.sleep.onStop = { app.cast.stop() } }
    }
    val plays = page is Page.Play || page is Page.Watch || page is Page.Multiview || page is Page.Cast || app.cast.isActive
    LaunchedEffect(plays) { if (!plays) app.sleep.cancel() }
    SleepNotice(app.sleep)
    // The remote control takes the place of the player.
    val remote = { navigator.back(); navigator.open(Page.Cast) }
    if (page is Page.Play) {
        key(page) {
            // Decided as the page opens: sending what plays here to a TV must not send it twice.
            val away = remember { app.cast.isActive && !page.id.startsWith(PanelId.SOURCE) && !RecordedId.isOne(page.id) && !ReplayId.isOne(page.id) }
            if (away) CastAway(app, server, page, onDone = remote, onClose = navigator::back)
            else {
                val player = @Composable { PlayerPage(app, server, page, onClose = navigator::back, onCast = remote, onOther = { navigator.back(); navigator.open(it) }) }
                // A downloaded film takes no stream.
                val takesLine = remember { ReplayId.isOne(page.id) || page.id.startsWith(PanelId.SOURCE) && app.downloads.ready(app.films.owner, page.id) == null }
                if (takesLine) LineCheck(app, null, { ReplayId.read(page.id)?.title ?: runCatching { app.films.detail(page.id).title.name }.getOrNull() }, navigator::back) { LineGuard(app, navigator::back, player) } else player()
            }
        }
        return
    }
    if (page is Page.Watch) {
        key(page) {
            val away = remember { app.cast.isActive }
            LineCheck(app, page.channel, { app.live.state.value.channels.firstOrNull { it.id == page.channel }?.title }, navigator::back) { if (away) LineGuard(app, navigator::back) { CastAway(app, server, page, onDone = remote, onClose = navigator::back) } else WatchPage(app, page, onCast = remote, onOpen = { if (it is Page.Multiview) navigator.replace(it) else navigator.open(it) }, onClose = navigator::back) }
        }
        return
    }
    if (page is Page.Multiview) {
        LineCheck(app, null, { null }, navigator::back) { LineGuard(app, navigator::back) { MultiviewPage(app, page.channels, navigator) } }
        return
    }
    if (page is Page.Cast) {
        CastPage(app, onClose = navigator::back, onHere = { navigator.back(); navigator.open(it) })
        return
    }
    if (page is Page.PhotoView) {
        key(page) { PhotoViewPage(server.of(page.list.library), page, navigator) }
        return
    }
    // Never over the player: only once it has closed.
    val toRate by app.tracking.toRate.collectAsStateWithLifecycle()
    val rated = toRate
    if (rated != null) RatingSheet(app.tracking, rated) { app.tracking.toRate.value = null }
    else if (BuildConfig.UPDATES_ITSELF && !access.isChild) UpdateSheet(app)
    val metrics = LocalMetrics.current
    val tab = Tab.of(page)?.takeIf { access.shows(it) && !(metrics.isPhone && it.isWide) }
    // With a remote, Back goes up one step at a time: from the page to its tab, then to Home, then out of the app.
    val bar = remember { FocusRequester() }
    val under = remember { FocusRequester() }
    var isInBar by remember { mutableStateOf(false) }
    val activity = LocalActivity.current
    var isInPage by remember { mutableStateOf(false) }
    val inside = Modifier.focusRequester(under).onFocusChanged { isInPage = it.hasFocus }.focusGroup()
    // A page that names no first item, or not at once, gives the remote the first one it has.
    if (metrics.isTv) LaunchedEffect(page) {
        // The bar stays over a part of My Space, and would keep the remote that the tile just let go.
        if (page is Page.Library && page.id != null && isInPage.not()) isInBar = false
        repeat(10) {
            delay(300)
            if (isInPage || isInBar || runCatching { under.requestFocus() }.getOrDefault(false)) return@LaunchedEffect
        }
    }
    val fade = remember { mutableFloatStateOf(0f) }
    var held by remember(page) { mutableStateOf<com.ari1008.tribune.data.Title?>(null) }
    held?.let { TitleMenu(app, server, it, navigator) { held = null } }
    BackHandler(metrics.isTv && tab != null && !isInBar) {
        // Faded out, it would refuse the remote.
        fade.floatValue = 0f
        // A finger or a mouse leaves nothing to focus.
        if (!runCatching { bar.requestFocus() }.getOrDefault(false)) if (navigator.pages.size > 1) navigator.back() else activity?.moveTaskToBack(true)
    }
    val content = @Composable {
        saved.SaveableStateProvider("${navigator.pages.size}:$page") {
            // Null until something was focused here: the page then says what comes first.
            val memory = rememberSaveable { mutableStateOf<String?>(null) }
            CompositionLocalProvider(LocalFocusMemory provides memory, LocalBarFade provides fade, LocalTitleMenu provides { held = it }) {
                when (page) {
                    Page.Home -> HomePage(app, server, navigator)
                    Page.Live -> LivePage(app, navigator)
                    Page.Sport -> SportPage(app, navigator)
                    Page.SportBrowse -> SportBrowsePage(app, navigator)
                    Page.Alerts -> AlertsPage(app, navigator)
                    is Page.Match -> MatchPage(app, page.event, navigator)
                    is Page.League -> LeaguePage(app, page.id, navigator)
                    is Page.Team -> TeamPage(app, page.team, navigator)
                    is Page.Library -> LibraryPage(app, server, page.id, navigator)
                    Page.Search -> SearchPage(app, server, navigator)
                    Page.Account -> AccountPage(app, server, access, navigator)
                    is Page.Settings -> AccountPartPage(app, server, access, page.part, navigator)
                    Page.Downloads -> DownloadsPage(app, server, navigator)
                    Page.Recordings -> RecordingsPage(app, navigator)
                    Page.Recorder -> RecorderPage(app, navigator)
                    Page.Subtitles -> SubtitlesPage(app, navigator)
                    Page.HomeSettings -> HomeSettingsPage(app, server, navigator)
                    Page.JoinedLibraries -> JoinedLibrariesPage(app, server, navigator)
                    is Page.JoinedLibrary -> JoinedLibraryPage(app, server, page.key, navigator)
                    Page.Adults -> AdultPage(app, navigator)
                    is Page.FolderCode -> FolderCodePage(app, page.folder, navigator)
                    Page.Replay -> ReplayPage(app, navigator)
                    is Page.CatchUp -> CatchUpPage(app, page.channel, navigator)
                    Page.LiveSettings -> LiveSettingsPage(app, navigator)
                    Page.LiveFolders -> LiveFoldersPage(app, navigator)
                    Page.Collections -> CollectionsPage(app, server, navigator)
                    is Page.Collection -> CollectionPage(app, page.kind, page.scope, navigator)
                    is Page.Folder -> FolderPage(server, page, navigator)
                    is Page.VideoList -> VideoListPage(app, server, page, navigator)
                    is Page.Saga -> SagaPage(server, page, navigator)
                    is Page.Year -> YearPage(app, server, page.year, navigator)
                    Page.Discover -> DiscoverPage(app, server, navigator)
                    is Page.Known -> KnownPage(app, server, page.key, navigator)
                    is Page.Filmography -> FilmographyPage(app, page, navigator)
                    Page.Tonight -> TonightPage(app, server, navigator)
                    Page.Services -> ServicesPage(app, navigator)
                    Page.Tailscale -> TailnetPage(app, navigator)
                    is Page.Requests -> RequestsPage(app, server, page.search, navigator)
                    is Page.Wanted -> WantedPage(app, server, page.key, navigator)
                    Page.SeerrAccount -> SeerrAccountPage(app, server, navigator)
                    Page.SendSettings -> SendPage(app, navigator)
                    Page.ReceiveSettings -> FormPage(stringResource(R.string.transfer_receive), navigator) { ReceiveForm(app) }
                    Page.AddServer -> FormPage(stringResource(R.string.server_add), navigator) {
                        if (!LocalMetrics.current.isTv) ActionButton(stringResource(R.string.invite_scan), { app.invited.value = Invited.Scanning }, icon = Icons.code)
                        SignInForms(app, takesFocus = true)
                    }
                    Page.Invite -> InvitePage(app, navigator)
                    Page.People -> PeoplePage(app, navigator)
                    is Page.PersonSettings -> PersonPage(app, page.id, access, navigator)
                    is Page.OwnUser -> OwnUserPage(app, page.who, page.server, navigator)
                    Page.OwnLive -> OwnLivePage(app, navigator)
                    Page.Manage -> ManagePage(app, navigator)
                    is Page.ManageUser -> ManageUserPage(app, page.owner, page.user, navigator)
                    is Page.NewUser -> NewUserPage(app, page.owner, navigator)
                    Page.Tracking -> TrackingPage(app, navigator)
                    is Page.Detail -> DetailPage(app, app.source(server, page.id), page.id, navigator)
                    is Page.Person -> PersonPage(app, server, page, navigator)
                    is Page.Album -> AlbumPage(app, server, page.id, navigator)
                    is Page.Artist -> ArtistPage(app, server, page.id, navigator)
                    is Page.MusicList -> PlaylistPage(app, server, page, navigator)
                    is Page.MusicGenre -> MusicGenrePage(server, page, navigator)
                    Page.MusicSearch -> MusicSearchPage(app, server, navigator)
                    Page.Playing -> PlayingPage(app, navigator)
                    is Page.PhotoMap -> PhotoMapPage(server.of(page.library), page.library, navigator)
                    is Page.Photos -> PhotosPage(server.of(page.list.library), page, navigator)
                    is Page.Play, is Page.Watch, is Page.Multiview, is Page.PhotoView, Page.Cast -> Unit
                }
            }
        }
    }
    val bars = @Composable {
        // On a phone the tabs are below, and keep clear of the system's bar themselves.
        if (app.music.song != null || app.cast.item != null) Column(if (metrics.isPhone) Modifier else Modifier.background(Palette.raisedPanel).navigationBarsPadding()) {
            CastBar(app) { navigator.open(Page.Cast) }
            MusicBar(app) { navigator.open(Page.Playing) }
        }
    }
    when {
        // A song has the whole screen, as a film does.
        page == Page.Playing -> content()
        metrics.isPhone -> Column {
            Box(Modifier.weight(1f).fadesDown(20.dp)) { content() }
            bars()
            BottomBar(tab, access, navigator)
        }
        // A page opened from another has the whole screen, and Back to leave it.
        tab == null -> Column { Box(Modifier.weight(1f).then(inside)) { content() }; bars() }
        else -> Box {
            Column { Box(Modifier.weight(1f).then(inside)) { content() }; bars() }
            if (metrics.isTv) ReadyNotice(app, Modifier.align(Alignment.TopEnd))
            TopBar(app, tab, access, navigator, under, Modifier.statusBarsPadding().padding(top = if (metrics.isTv) 20.dp else 12.dp).graphicsLayer { alpha = 1 - fade.floatValue }.onFocusChanged { isInBar = it.hasFocus }, bar) { fade.floatValue >= 1f }
        }
    }
}

/** A capsule of glass with the tabs, and the search in its own round one, within reach of the thumb. */
@Composable
private fun BottomBar(tab: Tab?, access: Access, navigator: Navigator) {
    val tabs = Tab.entries.filter { access.shows(it) && !it.isWide }
    Row(Modifier.fillMaxWidth().navigationBarsPadding().padding(start = 12.dp, end = 12.dp, top = 4.dp, bottom = 8.dp).height(IntrinsicSize.Min), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        Row(Modifier.weight(1f).glass(CircleShape).padding(4.dp)) {
            tabs.filter { it != Tab.SEARCH }.forEach { item ->
                val here = item == tab
                Pressable({ navigator.tab(item.page) }, Modifier.weight(1f).semantics { selected = here }, CircleShape, grows = false) {
                    Column(Modifier.fillMaxWidth().background(if (here) Palette.chosen else Color.Transparent).padding(vertical = 7.dp), Arrangement.spacedBy(2.dp), Alignment.CenterHorizontally) {
                        val ink = if (here) Color.White else Palette.secondary
                        Icon(item.icon, null, Modifier.size(22.dp), ink)
                        Text(stringResource(item.label), Modifier.padding(horizontal = 4.dp), ink, style = Type.small.copy(fontSize = 11.sp), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
        if (Tab.SEARCH in tabs) Pressable({ navigator.tab(Page.Search) }, Modifier.fillMaxHeight().aspectRatio(1f, matchHeightConstraintsFirst = true).semantics { selected = tab == Tab.SEARCH }, CircleShape, grows = false, label = stringResource(R.string.tab_search)) {
            Box(Modifier.fillMaxSize().glass(CircleShape, if (tab == Tab.SEARCH) Palette.chosen else Palette.surface), Alignment.Center) { Icon(Icons.search, null, Modifier.size(24.dp), Palette.text) }
        }
    }
}

/** The tabs in the middle on a television and at the start on a tablet, the account at the end. */
@Composable
private fun TopBar(app: TribuneApp, tab: Tab?, access: Access, navigator: Navigator, page: FocusRequester, modifier: Modifier, current: FocusRequester = remember { FocusRequester() }, isGone: () -> Boolean = { false }) {
    val m = LocalMetrics.current
    // Coming up from a page, the remote lands on that page's tab and not on the nearest one.
    val enter = if (tab == null) Modifier else Modifier.focusProperties { onEnter = { if (isGone()) cancelFocusChange() else current.requestFocus() } }.focusGroup()
    // The page goes up behind the bar, and is not below it for the remote.
    val leaves = Modifier.focusProperties { down = page }
    Box(modifier.fillMaxWidth().then(enter).padding(horizontal = m.margin)) {
        // A narrow window keeps the account clear of the tabs.
        Row(Modifier.align(if (m.isTv) Alignment.Center else Alignment.CenterStart).then(if (m.isTv) Modifier else Modifier.padding(end = m.chip + 12.dp)).glassOver(CircleShape).then(if (m.isTv) Modifier else Modifier.horizontalScroll(rememberScrollState())).padding(3.dp), verticalAlignment = Alignment.CenterVertically) {
            Tab.entries.filter(access::shows).forEach { item ->
                val here = item == tab
                Pressable({ if (!here || navigator.top != item.page) navigator.tab(item.page) }, (if (here) Modifier.focusRequester(current) else Modifier).then(leaves).semantics { selected = here }, CircleShape, grows = false, outlined = false, label = stringResource(item.label)) { focused ->
                    // On a TV white is where the remote is, as for the chips.
                    val white = m.isTv && focused
                    val ink = if (white) Palette.onWhite else Palette.text
                    Box(Modifier.background(if (white) Color.White else if (here) Palette.chosen else Color.Transparent).height(m.chip - 4.dp).padding(horizontal = 16.dp), Alignment.Center) {
                        if (item == Tab.SEARCH || item == Tab.TONIGHT) Icon(item.icon, null, Modifier.size(20.dp), ink)
                        else Text(stringResource(item.label), color = ink, style = Type.label)
                    }
                }
            }
        }
        AccountButton(app, navigator, Modifier.align(Alignment.CenterEnd).then(leaves), m.chip + 2.dp)
    }
}

/** The person's own badge when several share the app. */
@Composable
fun AccountButton(app: TribuneApp, navigator: Navigator, modifier: Modifier = Modifier, size: Dp = LocalMetrics.current.chip) {
    val me = peopleHere(app).active
    val label = stringResource(R.string.tab_account)
    if (me == null) RoundButton(Icons.person, label, { navigator.open(Page.Account) }, modifier, size)
    else Pressable({ navigator.open(Page.Account) }, modifier, CircleShape, label = label) { ViewerBadge(me, size) }
}

/** Above a page a phone opens from Home and a wider screen from its bar. */
@Composable
fun WideTabHeader(app: TribuneApp, navigator: Navigator, name: String) = when (LocalMetrics.current.form) {
    Form.PHONE -> PageHeader(name, navigator::back)
    Form.TABLET -> MainHeader(app, navigator, name)
    Form.TV -> Unit
}
@Composable
fun Modifier.wideTab(): Modifier = if (LocalMetrics.current.isPhone) openedPage() else underBar()

/** The name of a main page on a phone, with its buttons and the account at the end. A wider screen has them in its bar. */
@Composable
fun MainHeader(app: TribuneApp, navigator: Navigator, name: String, modifier: Modifier = Modifier, buttons: @Composable RowScope.() -> Unit = {}) {
    val m = LocalMetrics.current
    Row(modifier.fillMaxWidth().padding(horizontal = m.margin), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
        Text(name, Modifier.weight(1f), style = Type.page, maxLines = 1, overflow = TextOverflow.Ellipsis)
        buttons()
        if (m.isPhone) AccountButton(app, navigator)
    }
}
