// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import android.app.Application
import android.content.Context
import android.net.ConnectivityManager
import androidx.core.content.edit
import androidx.media3.common.util.Log
import androidx.media3.common.util.UnstableApi
import coil3.ImageLoader
import coil3.SingletonImageLoader
import coil3.disk.DiskCache
import coil3.memory.MemoryCache
import coil3.network.okhttp.OkHttpNetworkFetcherFactory
import coil3.request.crossfade
import com.ari1008.tribune.alerts.AlertCenter
import com.ari1008.tribune.alerts.LiveScores
import com.ari1008.tribune.alerts.PublicReleaseSource
import com.ari1008.tribune.cast.CastBrowser
import com.ari1008.tribune.cast.CastController
import com.ari1008.tribune.cast.CastService
import com.ari1008.tribune.catalog.CatalogFiles
import com.ari1008.tribune.catalog.ChildCatalog
import com.ari1008.tribune.catalog.FactSource
import com.ari1008.tribune.catalog.FilmAwards
import com.ari1008.tribune.catalog.LibraryCatalog
import com.ari1008.tribune.catalog.PlatformLogos
import com.ari1008.tribune.catalog.StreamingGuide
import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.AccountStore
import com.ari1008.tribune.data.AllServers
import com.ari1008.tribune.data.ChildSafeServer
import com.ari1008.tribune.data.EmbyClient
import com.ari1008.tribune.data.EmbyServer
import com.ari1008.tribune.data.EmbySignIn
import com.ari1008.tribune.data.GroupStore
import com.ari1008.tribune.data.Identity
import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.MyList
import com.ari1008.tribune.data.PlexApproval
import com.ari1008.tribune.data.PlexError
import com.ari1008.tribune.data.PlexPeople
import com.ari1008.tribune.data.PlexRoute
import com.ari1008.tribune.data.PlexServer
import com.ari1008.tribune.data.PlexSignIn
import com.ari1008.tribune.data.PlexWatchlist
import com.ari1008.tribune.data.Refusals
import com.ari1008.tribune.data.ServerKind
import com.ari1008.tribune.data.ServerTag
import com.ari1008.tribune.data.SignedIn
import com.ari1008.tribune.data.TaggedServer
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitleSource
import com.ari1008.tribune.data.Vault
import com.ari1008.tribune.data.owner
import com.ari1008.tribune.data.thisDevice
import com.ari1008.tribune.discover.Discover
import com.ari1008.tribune.downloads.DownloadCenter
import com.ari1008.tribune.films.IptvFilms
import com.ari1008.tribune.films.PanelId
import com.ari1008.tribune.home.HomeStore
import com.ari1008.tribune.home.Trending
import com.ari1008.tribune.invite.Invited
import com.ari1008.tribune.live.LiveTv
import com.ari1008.tribune.live.Subscription
import com.ari1008.tribune.live.SubscriptionLine
import com.ari1008.tribune.locks.AdultLock
import com.ari1008.tribune.locks.FolderLock
import com.ari1008.tribune.locks.LockCode
import com.ari1008.tribune.manage.HomeManager
import com.ari1008.tribune.manage.ServerAdmin
import com.ari1008.tribune.music.MusicPlayer
import com.ari1008.tribune.people.PeopleStore
import com.ari1008.tribune.people.Viewer
import com.ari1008.tribune.player.PlayTastes
import com.ari1008.tribune.player.Shuffle
import com.ari1008.tribune.player.SleepTimer
import com.ari1008.tribune.player.StillWatching
import com.ari1008.tribune.recording.RecordingCenter
import com.ari1008.tribune.recording.ServerRecorder
import com.ari1008.tribune.recording.TeamRecorder
import com.ari1008.tribune.requests.ReadyNews
import com.ari1008.tribune.requests.RequestCenter
import com.ari1008.tribune.requests.RequestLinks
import com.ari1008.tribune.requests.RequestTarget
import com.ari1008.tribune.requests.SeerrClient
import com.ari1008.tribune.requests.TitleKey
import com.ari1008.tribune.services.Ratings
import com.ari1008.tribune.services.ServiceHttp
import com.ari1008.tribune.services.ServiceKeys
import com.ari1008.tribune.sport.BroadcastGuide
import com.ari1008.tribune.sport.SportStore
import com.ari1008.tribune.sport.SportsDirectory
import com.ari1008.tribune.sport.SportsFeed
import com.ari1008.tribune.sport.SportsHttp
import com.ari1008.tribune.sport.SportsHub
import com.ari1008.tribune.subtitles.AddedSubtitles
import com.ari1008.tribune.subtitles.SubtitleAccounts
import com.ari1008.tribune.subtitles.SubtitleHttp
import com.ari1008.tribune.subtitles.SubtitleTastes
import com.ari1008.tribune.tailnet.Tailnet
import com.ari1008.tribune.tracking.Scrobbler
import com.ari1008.tribune.tracking.TokenStore
import com.ari1008.tribune.tracking.Tracked
import com.ari1008.tribune.tracking.TrackingApps
import com.ari1008.tribune.tracking.TrackingHub
import com.ari1008.tribune.tracking.TrackingService
import com.ari1008.tribune.transfer.Belongings
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.update.UpdateCenter
import com.ari1008.tribune.widgets.WidgetFeed
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okio.Path.Companion.toOkioPath

/** What lives as long as the app: the network, the sign-in and the work that must outlive a screen. */
@androidx.annotation.OptIn(UnstableApi::class)
class TribuneApp : Application(), SingletonImageLoader.Factory {
    private val plexRoute = PlexRoute()
    /** Straight to the internet or the home network, whatever the person chose for Tailscale: live TV has no other. */
    val direct: OkHttpClient = OkHttpClient.Builder().connectTimeout(15, TimeUnit.SECONDS).readTimeout(30, TimeUnit.SECONDS).build()
    val http: OkHttpClient by lazy { direct.newBuilder().addInterceptor(plexRoute).addInterceptor(tailnet.route).dns(tailnet.names).socketFactory(tailnet.sockets).build() }
    val background = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val device by lazy { thisDevice(this) }
    internal val vault by lazy { Vault(this) }
    private val accounts by lazy { AccountStore(vault) }
    /** The app's own way to the machines the person chose, and to nothing else. */
    val tailnet by lazy { Tailnet(this, vault) }
    val adults by lazy { AdultLock(getSharedPreferences("adult", Context.MODE_PRIVATE), LockCode(vault, "adultCode")) }
    /** The folders the person shut away, behind a code of their own. */
    val folderLock by lazy { FolderLock(getSharedPreferences("folderLock", Context.MODE_PRIVATE), LockCode(vault, "folderCode")) }
    /** Who shares the app. */
    val people: PeopleStore by lazy {
        PeopleStore(getSharedPreferences("people", Context.MODE_PRIVATE), { LockCode(vault, "code_$it") }, ::personChanged) { who ->
            sport.forget(who); homeStore.forget(who); tastes.forget(who); playTastes.forget(who); home.live.forget(who); home.films.forget(who); hub(who).forget(); hubs.remove(who)
            requests(who).signOut(); centers.remove(who); ready.forget(who)
            background.launch { teamRecorder.teams.forget(who) }; recordings.removeAll(who); subscriptions.remove(who)?.discard()
            val theirs = accounts.own(who)
            accounts.keepOwn(who, emptyList()); revokeUnused(theirs)
        }
    }
    private fun personChanged() {
        adults.shut(); folderLock.shut(); music.stop(); ready.leave(); myList.forget()
        _subscription.value = theirs()
        sport.reload(); homeStore.reload(); tastes.reload(); playTastes.reload(); subscriptions.values.forEach { it.live.reload(); it.films.reload() }; tracking.retryPending()
        gather()
    }
    private val viewer get() = people.state.value.suffix

    // Live TV: the home's subscription, and one each person may add for themselves

    /** On mobile data, or a phone's shared connection. */
    val isMetered: Boolean get() = getSystemService(ConnectivityManager::class.java)?.isActiveNetworkMetered ?: false

    private val subscriptions = HashMap<String?, Subscription>()
    /** [who] added it for themselves; null for the home's. */
    fun subscription(who: String?): Subscription = subscriptions.getOrPut(who) {
        val live = LiveTv(this, vault, direct, background, adults, folderLock, isMetered = { isMetered }, inUse = { recordings.plans.value.filter { it.who == who }.mapTo(HashSet()) { it.channel.id } }, viewer = { viewer }, own = who,
            servers = { owner -> server.value?.parts?.firstOrNull { it.owner == owner }?.channels })
        val broadcasts = BroadcastGuide(live, background)
        Subscription(who, live, IptvFilms(this, live, adults, background, who) { viewer }, broadcasts, SportsHub(sports, broadcasts, sport))
    }
    val home get() = subscription(null)
    /** The home's for who was given it, or else their own, which may have nothing in it. */
    private fun theirs(): Subscription {
        val people = people.state.value
        return if (people.isManager || people.active?.seesLive == true && home.live.hasSource.value) home else subscription(people.suffix)
    }
    private val _subscription by lazy { MutableStateFlow(theirs()) }
    /** What the person here watches. */
    val subscription: StateFlow<Subscription> get() = _subscription
    val live get() = subscription.value.live
    /** The films and series of the subscription, which are never mixed with the server's. */
    val films get() = subscription.value.films
    /** Whose films are kept on this device: they go on downloading whoever is here. */
    fun films(owner: String): IptvFilms? = listOf(home, subscription.value).firstOrNull { it.films.owner == owner }?.films

    /** The one stream a subscription often allows, and who has it. */
    val line = SubscriptionLine()
    val downloads by lazy { DownloadCenter(this, this, background) }

    val recordings by lazy { RecordingCenter(this, this, background) }
    val dispatcharr by lazy { ServerRecorder(vault, http, background) }
    /** The teams whose every match is recorded. */
    val teamRecorder by lazy { TeamRecorder(this) }

    val castDevices by lazy { CastBrowser(this) }
    /** The music, which goes on behind every page and with the screen off. */
    val music by lazy { MusicPlayer(this, background) }

    /** What plays on a Chromecast, for as long as it does. */
    val cast by lazy { CastController(http, background) { if (it) music.pause(); CastService.follow(this, it) }.also { it.stopsAtEnd = { sleep.stopsAtEnd } } }
    val sleep by lazy { SleepTimer(background, testHalfHour(this) ?: (30 * 60_000L)) }
    val stillWatching = StillWatching()

    private val services by lazy {
        // A key rides in some addresses, so nothing is kept, and a redirection must stay encrypted.
        SubtitleHttp(http.newBuilder().callTimeout(15, TimeUnit.SECONDS).followSslRedirects(false).testServices(this).build())
    }
    val subtitles by lazy { SubtitleAccounts(vault, services) }
    /** How the person here likes them. */
    val tastes by lazy { SubtitleTastes(getSharedPreferences("tastes", Context.MODE_PRIVATE)) { viewer } }
    val playTastes by lazy { PlayTastes(getSharedPreferences("tastes", Context.MODE_PRIVATE)) { viewer } }
    val added by lazy { AddedSubtitles(filesDir.resolve("subtitles")) }

    private val serviceHttp by lazy { ServiceHttp(http.newBuilder().callTimeout(25, TimeUnit.SECONDS).testServices(this).build()) }
    /** The person's keys for the services that ask for nothing else. */
    val keys by lazy { ServiceKeys(vault, serviceHttp) }
    /** The person's Seerr or Silo, at the address they typed. */
    val requests: RequestCenter get() = requests(viewer)
    /** Where the owners of the servers take requests otherwise. */
    val requestLinks by lazy { RequestLinks(vault) }
    /** The server whose gaps can be asked for. Kept with the libraries, so it goes along to another device. */
    val requestTarget by lazy {
        val saved = getSharedPreferences("libraries", Context.MODE_PRIVATE)
        RequestTarget(saved.getString(Belongings.REQUEST_TARGET, null)) { saved.edit { putString(Belongings.REQUEST_TARGET, it) } }
    }
    fun requestFor(server: String?) { requestTarget.choose(server); centers.values.forEach { it.targetChanged() } }
    /** One account for each person: the server then knows who asked. */
    private val centers = HashMap<String?, RequestCenter>()
    private val requestHttp by lazy { ServiceHttp(http.newBuilder().callTimeout(30, TimeUnit.SECONDS).build()) }
    val plexApproval by lazy { PlexApproval(ServiceHttp(http.newBuilder().callTimeout(20, TimeUnit.SECONDS).followRedirects(false).testServices(this).build()), device) }
    /** The Plex account of whoever is here, before the one they share with the first person. */
    private val plexHere: Account? get() {
        val own = accounts.own(viewer).mapTo(HashSet()) { it.owner }
        return _server.value?.parts.orEmpty().map { it.account }.filter { it.plexToken != null }.sortedBy { it.owner !in own }.firstOrNull()
    }
    /** The one that may ask for films in their name: the first person's is no one else's. */
    val myPlex: Account? get() = plexHere?.takeIf { one -> viewer == null || accounts.own(viewer).any { it.owner == one.owner } }
    fun requests(who: String?) = centers.getOrPut(who) { RequestCenter(vault, requestHttp, background, { keys.mdbList }, { Belongings.isShared(this) }, { server.value }, ::copies, { requestTarget.id.value }, who) }
    /** The copies the device already heard of, on any server. */
    fun copies(key: TitleKey): List<Title> = catalog.copies(Title("", if (key.isFilm) Kind.MOVIE else Kind.SERIES, "", ids = Ids(tmdb = key.tmdb)))
    /** The Seerr beside the servers of whoever is here, if one answers: most homes run both on the same machine. */
    suspend fun nearbySeerr(): com.ari1008.tribune.requests.SeerrClient.Server? {
        val hosts = com.ari1008.tribune.requests.SeerrFinder.hosts(signedIn.accounts.map { it.serverUrl }, tailnet.chosen.value.map { it.address })
        return com.ari1008.tribune.requests.SeerrFinder.find(hosts, ServiceHttp(http.newBuilder().callTimeout(5, TimeUnit.SECONDS).build()))
    }
    /** A server's channels come by the same way as its films. */
    fun liveHttp(source: com.ari1008.tribune.live.LiveSource?) = if (source?.server != null) http else direct
    val years by lazy { com.ari1008.tribune.year.Years(this) { viewer } }
    val introDb by lazy { com.ari1008.tribune.player.IntroDb(com.ari1008.tribune.services.ServiceHttp(http.newBuilder().callTimeout(15, TimeUnit.SECONDS).testServices(this).build())) }
    val discover by lazy { Discover({ keys.tmdb }, { requests.client }, { catalog.entries }) }
    val ratings by lazy { Ratings { listOfNotNull(keys.mdbList, requests.seerr) } }

    /** The person's Trakt and Simkl accounts, and what they said of what they watched. */
    val tracking: TrackingHub get() = hub(viewer)
    /** One for each person: what is still on its way must not reach the next one's accounts. */
    private val hubs = HashMap<String?, TrackingHub>()
    private fun hub(who: String?) = hubs.getOrPut(who) {
        val tokens = object : TokenStore {
            override fun read(service: TrackingService) = vault.read(Viewer.key("tracking.${service.name}", who))
            override fun write(service: TrackingService, text: String?) = vault.write(Viewer.key("tracking.${service.name}", who), text)
        }
        TrackingHub(filesDir.resolve(Viewer.key("tracking", who) + ".json"), tokens, serviceHttp, background)
    }
    /** What everyone here signs in to Trakt and Simkl with. */
    val trackingApps by lazy { TrackingApps(vault::read, vault::write) { service -> (listOf<String?>(null) + people.state.value.viewers.mapNotNull { it.suffix }).firstNotNullOfOrNull { hub(it).state.value.clients[service] } } }
    fun scrobbler() = Scrobbler<Title>(tracking, background, ::tracked) { title -> runCatching { source(server.value!!, title.id).after(title) != null }.getOrDefault(true) }
    /** A title as the services outside know it. Null for what they must not hear of. */
    suspend fun tracked(title: Title): Tracked? {
        val source = source(server.value ?: return null, title.id)
        val films = this.films
        if (source === films) {
            val (folders, isMarked) = films.place(title)
            if (adults.shield.value.copy(isOpen = false).hides(folders, isMarked)) return null
        }
        val known = runCatching { source.identity(title) }.getOrNull() ?: Identity.of(title) ?: return null
        // A panel's names are too loose to be matched without a number.
        return if (source === films && known.ids.isEmpty) null else Tracked.of(known, title.kind == Kind.MOVIE)
    }

    /** The server's films and series, on the device: the instant search and the collections. */
    val catalog by lazy {
        val region = resources.configuration.locales[0].country.ifEmpty { "FR" }
        val guide = StreamingGuide(cacheDir.resolve("streaming-$region.json"), background) { keys.tmdb?.let { tmdb -> FactSource { isFilm, id -> tmdb.facts(isFilm, id, region) } } }
        val awards by lazy { runCatching { FilmAwards.read(assets.open("film_awards.json").bufferedReader().use { it.readText() }) }.getOrDefault(FilmAwards()) }
        LibraryCatalog(CatalogFiles(cacheDir.resolve("catalog")), guide, { awards }, background)
    }

    /** The person's Plex list. A child has none. */
    val myList by lazy { MyList(PlexWatchlist(http.newBuilder().callTimeout(20, TimeUnit.SECONDS).testServices(this).build(), device)) { if (people.state.value.childAge != null) null else plexHere?.plexToken } }
    val shuffle = Shuffle()
    /** How the person here arranged their Home. */
    /** The same for the whole home. */
    val groups by lazy { GroupStore(getSharedPreferences("libraries", Context.MODE_PRIVATE)) }
    val homeStore by lazy { HomeStore(getSharedPreferences("home", Context.MODE_PRIVATE)) { viewer } }
    val platformLogos by lazy { PlatformLogos { keys.tmdb?.let { tmdb -> suspend { tmdb.providers() } } } }
    /** Told by TMDB with the person's key, or by their Seerr. */
    val trending by lazy {
        Trending {
            val tmdb = keys.tmdb
            val requests = requests.client?.takeIf { SeerrClient.Shelf.TRENDING in it.shelves }
            when {
                tmdb != null -> ({ coroutineScope { val films = async { tmdb.trending(true) }; val series = tmdb.trending(false); Trending.interleaved(films.await().map { TitleKey(true, it) }, series.map { TitleKey(false, it) }) } })
                requests != null -> ({ requests.shelf(SeerrClient.Shelf.TRENDING).map { it.key } })
                else -> null
            }
        }
    }

    // Sport

    private val sportHttp by lazy { http.newBuilder().callTimeout(25, TimeUnit.SECONDS).testServices(this).build() }
    private val sportsHttp by lazy { SportsHttp(sportHttp) }
    val sport by lazy { SportStore(getSharedPreferences("sport", Context.MODE_PRIVATE)) { viewer } }
    val sports: SportsFeed by lazy { SportsDirectory(sportsHttp) }
    val broadcasts get() = subscription.value.broadcasts
    val sportsHub get() = subscription.value.hub
    val releases by lazy { PublicReleaseSource(sportsHttp) { resources.configuration.locales[0].language } }
    val alerts by lazy { AlertCenter(this) }
    /** What the person here asked for, once it can be watched. */
    val ready by lazy { ReadyNews(this) }
    /** A score in a notification must be of now, or say that it is not. */
    val scores by lazy { LiveScores(this, SportsDirectory(SportsHttp(sportHttp, reusesOldAnswers = false))) }

    val widgets by lazy { WidgetFeed(this) }
    /** The next versions of the app. */
    val updates by lazy { UpdateCenter(this, direct.newBuilder().testServices(this).build()) }

    /** Who a title belongs to, from its id alone. */
    fun source(server: MediaServer, id: String): TitleSource = if (id.startsWith(PanelId.SOURCE)) films else server
    val signIn by lazy { EmbySignIn(http, device, asking = requestHttp) }
    val plexSignIn by lazy { PlexSignIn(http.newBuilder().callTimeout(20, TimeUnit.SECONDS).testServices(this).build(), http, device) { tailnet.chosen.value.map { it.address } } }

    val plexPeople by lazy { PlexPeople(plexSignIn) }

    /** A page asked for from outside the app, by a notification. */
    val asked = MutableStateFlow<Page?>(null)
    /** An invitation being scanned or answered, over whatever is on screen. */
    val invited = MutableStateFlow<Invited?>(null)

    private val _server = MutableStateFlow<MediaServer?>(null)
    /** Every server signed in to, as one; null when there is none. */
    val server = _server.asStateFlow()
    private var signedIn = SignedIn()
    /** What keeps several servers together, for as long as they are the same ones. */
    private var together: CoroutineScope? = null

    override fun onCreate() {
        super.onCreate()
        // The player writes stream addresses in its errors, and those hold the token.
        Log.setLogLevel(Log.LOG_LEVEL_OFF)
        // Before any server is asked.
        tailnet.startIfOn()
        signedIn = accounts.load()
        // Those linked before the people remembered it.
        for (one in people.state.value.viewers) accounts.own(one.suffix).filter { it.kind == ServerKind.PLEX && it.serverId !in one.plexUsers }.forEach { people.linkPlex(one.id, it.serverId, it.userId) }
        people.state.value.active?.let { if (unlinked(it) != null) people.ask() }
        gather()
        tracking.retryPending()
        downloads.start()
        recordings.start()
        teamRecorder.start()
        alerts.start()
        widgets.start()
    }

    private var openedFor: Int? = null
    /** What the servers refuse the child here. */
    private var refusals = Refusals()

    private fun open(account: Account, tag: ServerTag?, age: Int?): MediaServer {
        val whole = when (account.kind) {
            ServerKind.PLEX -> PlexServer(account, device, http, plexRoute, tag) { known -> plexSignIn.again(known)?.also { withContext(Dispatchers.Main) { moved(it) } } }.also { background.launch { it.settle() } }
            else -> EmbyServer(account, device, http)
        }
        val server = age?.let { ChildSafeServer(whole, it, refusals) } ?: whole
        return if (tag == null) server else TaggedServer(server, tag)
    }
    private fun moved(account: Account) {
        keep(signedIn.updated(account))
        for (person in people.state.value.viewers) person.suffix?.let { who ->
            val own = accounts.own(who)
            if (own.any { it.owner == account.owner }) accounts.keepOwn(who, own.map { if (it.owner == account.owner) account else it })
        }
    }

    private fun keep(accounts: SignedIn) { signedIn = accounts; this.accounts.save(accounts) }

    /** Makes one server of all those signed in to. Those already open stay as they are, but for [fresh]. */
    private fun gather(fresh: String? = null) {
        // The same servers seen by a child are others.
        val age = people.state.value.childAge
        val open = if (age != openedFor) emptyMap() else _server.value?.parts.orEmpty().filter { it.owner != fresh }.associateBy { it.owner }
        if (age != openedFor) refusals = Refusals()
        openedFor = age
        val servers = signedIn.seenBy(accounts.own(viewer), people.state.value.active?.takeIf { it.isChild }?.servers, people.state.value.active?.plexUsers?.keys.orEmpty()).map { open[it.owner] ?: open(it, signedIn.tag(it.owner), age) }
        together?.cancel()
        together = null
        _server.value = if (servers.size < 2) servers.firstOrNull() else AllServers(servers, CoroutineScope(SupervisorJob(background.coroutineContext[Job]) + Dispatchers.Main.immediate).also { together = it }, known = catalog, refusals = refusals.takeIf { age != null }, choices = groups.choices)
        catalog.follow(_server.value?.let { if (age == null) it else ChildCatalog(it, age) })
        others.clear()
    }

    /** The server whose copy plays when several have a title. */
    val firstServer: String? get() = signedIn.accounts.firstOrNull { it.serverId == signedIn.first }?.serverId ?: signedIn.accounts.firstOrNull()?.serverId
    fun prefer(server: String) {
        keep(signedIn.copy(first = server))
        // In place: the page this was chosen on stays.
        (_server.value as? AllServers)?.prefer(server)
        catalog.reorder()
    }

    private val others = HashMap<String, MediaServer?>()
    /** A server by the account that signed in to it, whoever is here: what someone began to download goes on. */
    fun server(owner: String): MediaServer? = _server.value?.parts?.firstOrNull { it.owner == owner } ?: others.getOrPut(owner) {
        (signedIn.accounts + people.state.value.viewers.flatMap { accounts.own(it.suffix) }).firstOrNull { it.owner == owner }?.let { open(it, signedIn.tag(owner), null) }
    }

    /** What the first person runs for everyone. */
    val manager by lazy { HomeManager({ signedIn.accounts }, { ServerAdmin(it, EmbyClient(it.serverUrl.toHttpUrl(), it.token, device, http, it.kind)) }) { requests(null) } }

    /** The servers of the home, which the first person signed in to. */
    val homeAccounts: List<Account> get() = signedIn.accounts
    /** The server users someone has of their own; the first person's serve for the rest. */
    fun ownAccounts(who: String): List<Account> = accounts.own(who)
    fun giveAccount(who: String, account: Account) {
        val before = accounts.own(who)
        accounts.keepOwn(who, before.filter { it.serverId != account.serverId } + account)
        people.linkPlex(who, account.serverId, account.userId.takeIf { account.kind == ServerKind.PLEX })
        revokeUnused(before)
    }
    fun takeAccount(who: String, server: String) {
        val before = accounts.own(who)
        accounts.keepOwn(who, before.filter { it.serverId != server })
        people.linkPlex(who, server, null)
        revokeUnused(before)
    }

    // The Plex accounts of the others

    /** Everyone's, the first person's included. */
    private val allPlex get() = (signedIn.accounts + people.state.value.viewers.flatMap { accounts.own(it.suffix) }).filter { it.kind == ServerKind.PLEX }
    /** Links the account that approved a code to [who], on [server] and wherever else at home they were still on the first person's. */
    suspend fun linkPlex(who: String, server: String, token: String) {
        val found = plexPeople.link(token, server, homeAccounts, allPlex.mapTo(HashSet()) { it.userId })
        val own = accounts.own(who).mapTo(HashSet()) { it.serverId }
        for (one in found) if (one.serverId == server || one.serverId !in own) giveAccount(who, one)
    }
    /** A Plex server of the home where [viewer] has an account this device has no sign-in for. */
    fun unlinked(viewer: Viewer): String? {
        val own = accounts.own(viewer.suffix).mapTo(HashSet()) { it.serverId }
        return homeAccounts.map { it.serverId }.firstOrNull { it in viewer.plexUsers && it !in own && (!viewer.isChild || viewer.servers?.contains(it) != false) }
    }
    /** Before [who] comes in: throws when Plex would not have them. Whoever is here already stays on what is known. */
    suspend fun letIn(who: String) {
        val viewer = people.state.value.viewers.firstOrNull { it.id == who } ?: return
        if (unlinked(viewer) != null) throw PlexError.NotLinked(viewer.name)
        if (who == people.state.value.activeId) return
        for (theirs in accounts.own(viewer.suffix)) {
            if (theirs.kind != ServerKind.PLEX || homeAccounts.none { it.serverId == theirs.serverId }) continue
            if (viewer.isChild && viewer.servers?.contains(theirs.serverId) == false) continue
            val now = plexPeople.renewed(theirs) ?: throw PlexError.NotLinked(viewer.name)
            if (now != theirs) accounts.keepOwn(who, accounts.own(who).map { if (it.owner == now.owner) now else it })
        }
    }
    /** Closes on plex.tv the accounts among [gone] that nobody here uses any more. */
    private fun revokeUnused(gone: List<Account>) {
        if (Belongings.isShared(this)) return
        val used = allPlex.mapTo(HashSet()) { it.userId }
        for (one in gone.filter { it.kind == ServerKind.PLEX && it.userId !in used }.distinctBy { it.userId }) one.plexToken?.let { background.launch { plexSignIn.signOut(it) } }
    }

    /** Signs in again to one of the home's servers, which proves it is the first person. False for any other account. */
    fun provedFirst(account: Account): Boolean {
        if (signedIn.accounts.none { it.owner == account.owner }) return false
        // The server may have replaced the old sign-in with this one.
        keep(signedIn.with(account)); gather(fresh = account.owner)
        people.forgetFirstCode()
        return true
    }

    /** Beside the servers already there, or in the place of the old sign-in to the same one. */
    fun signedIn(account: Account) {
        val there = signedIn.accounts.mapTo(HashSet()) { it.serverId }
        if (there.isNotEmpty() && account.serverId !in there) people.beforeNewServer(there)
        keep(signedIn.with(account))
        gather(fresh = account.owner)
    }

    /** [leaving] is one of the server's parts. */
    fun signOut(leaving: MediaServer) {
        music.stop()
        keep(signedIn.without(leaving.owner))
        if (signedIn.accounts.none { it.serverId == leaving.account.serverId }) for (person in people.state.value.viewers) person.suffix?.let { takeAccount(it, leaving.account.serverId) }
        if (signedIn.accounts.none { it.serverId == leaving.account.serverId }) requestLinks.set(leaving.account.serverId, "")
        gather()
        background.launch(Dispatchers.IO) { CatalogFiles(cacheDir.resolve("catalog")).remove(leaving.owner) }
        // The server may be off: the device is signed out either way.
        if (!Belongings.isShared(this)) background.launch { runCatching { 
            // Two Plex servers may share the one sign-in to plex.tv.
            if (leaving.account.kind != ServerKind.PLEX) leaving.signOut() else if (signedIn.accounts.none { it.kind == ServerKind.PLEX }) leaving.account.plexToken?.let { plexSignIn.signOut(it) }
         } }
    }

    private val pictureHttp by lazy { http.newBuilder().testServices(this).build() }
    override fun newImageLoader(context: Context): ImageLoader = ImageLoader.Builder(context)
        .components { add(OkHttpNetworkFetcherFactory(callFactory = { pictureHttp })) }
        .memoryCache { MemoryCache.Builder().maxSizePercent(context, 0.20).build() }
        .diskCache { DiskCache.Builder().directory(cacheDir.resolve("pictures").toOkioPath()).maxSizeBytes(200L * 1024 * 1024).build() }
        .crossfade(true).build()
}
