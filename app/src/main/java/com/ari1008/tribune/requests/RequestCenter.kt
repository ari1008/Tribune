// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import java.text.Normalizer
import com.ari1008.tribune.people.Viewer
import com.ari1008.tribune.catalog.CatalogEntry
import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.Identity
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.PlexApproval
import com.ari1008.tribune.data.ServerKind
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.Vault
import com.ari1008.tribune.services.IdeaList
import com.ari1008.tribune.services.MdbList
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.services.ServiceHttp
import com.ari1008.tribune.services.ServiceJson
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import okhttp3.HttpUrl.Companion.toHttpUrl

/** The signed-in Seerr or Silo, kept encrypted. The password never is. */
@Serializable
data class SeerrAccount(val address: String, val serverName: String, val userId: Int, val userName: String, val credential: SeerrCredential, /** Whether the others at home sign in to it with Plex. Null in one kept before 2.4. */ val isForPlex: Boolean? = null)

/** A title to ask for: by its number, or by its name for Seerr to search when the subscription gives no number. */
data class Want(val key: TitleKey?, val name: String)

/** The person's Seerr or Silo, and what the Requests page last showed, so that it opens on it. */
class RequestCenter(private val vault: Vault, private val http: ServiceHttp, private val scope: CoroutineScope, private val mdbList: () -> MdbList?, /** Another device uses the same sign-in. */ private val isShared: () -> Boolean = { false }, /** The person's servers for films and series. */ private val library: () -> MediaServer? = { null }, /** The copies the device already heard of. */ private val known: (TitleKey) -> List<Title> = { emptyList() }, /** The server requests are made for, by its id. */ private val target: () -> String? = { null }, /** Whose account; null for the first person. */ who: String? = null, private val now: () -> Long = System::currentTimeMillis) {
    enum class Method { PLEX, MEDIA_SERVER, SEERR, KEY, SILO }
    data class Feed(
        val requested: List<Requested> = emptyList(), val rows: List<Pair<SeerrClient.Shelf, List<SeerrTitle>>> = emptyList(), val hasLoaded: Boolean = false,
        /** Why nothing could be shown; null once any part of the page loaded. */
        val error: ServiceError? = null,
    )

    private val saved = Viewer.key(SAVED, who)
    private val _account = MutableStateFlow(vault.read(saved)?.let { runCatching { ServiceJson.decodeFromString<SeerrAccount>(it) }.getOrNull() })
    val account = _account.asStateFlow()
    private val _feed = MutableStateFlow(Feed())
    val feed = _feed.asStateFlow()
    private val _ideas = MutableStateFlow<List<Pair<IdeaList, List<SeerrTitle>>>>(emptyList())
    /** MDBList's lists, as shelves of titles to ask for. */
    val ideas = _ideas.asStateFlow()
    private var ideasOf: Pair<MdbList, Long>? = null
    private val _revision = MutableStateFlow(0)
    /** Moves when a request is made or taken back, so that pages showing its state ask again. */
    val revision = _revision.asStateFlow()
    private val read = HashMap<TitleKey, SeerrTitle>()

    private val _copies = MutableStateFlow<Map<TitleKey, ServerCopies>>(emptyMap())
    /** What the servers have of the titles asked about here. */
    val copies = _copies.asStateFlow()

    private var open: Pair<SeerrAccount, RequestServer>? = null
    /** The signed-in server. A Silo's stays the same one, since it holds its session. */
    val client: RequestServer? get() = account.value?.let { account -> open?.takeIf { it.first === account }?.second ?: server(account).also { open = account to it } }
    /** For what only a Seerr does: ratings, and answering requests. */
    val seerr: SeerrClient? get() = client as? SeerrClient
    private fun server(account: SeerrAccount, access: String? = null): RequestServer =
        if (!account.credential.isSilo) SeerrClient(account.address, account.credential, http)
        else SiloRequests(account.address.toHttpUrl(), account.credential, http, access) { new ->
            // The account shown does not change, so no page loads again. Nothing is kept once signed out.
            if (_account.value === account) vault.write(saved, ServiceJson.encodeToString(account.copy(credential = new)))
        }
    private fun signedIn() = client ?: throw SeerrError(SeerrError.Reason.SIGNED_OUT)

    /** [name] is a user name, an email or nothing, and [secret] a password or the key, as [method] says. */
    suspend fun signIn(typed: String, method: Method, name: String, secret: String) {
        if (method == Method.SILO) return signInToSilo(listOf(typed), name, secret)
        val server = SeerrClient(SeerrClient.address(typed) ?: throw SeerrError(SeerrError.Reason.NOT_SEERR), null, http).info()
        val address = server.address
        val client = SeerrClient(address, null, http)
        val (user, credential) = when (method) {
            Method.MEDIA_SERVER -> client.signIn(name.trim(), secret)
            Method.SEERR -> client.signInWithEmail(name.trim(), secret)
            Method.KEY -> SeerrCredential(secret.trim(), isKey = true).let { key ->
                val user = try { SeerrClient(address, key, http).me() } catch (e: SeerrError) { throw if (e.reason == SeerrError.Reason.SIGNED_OUT) SeerrError(SeerrError.Reason.WRONG_ACCOUNT) else e }
                user to key
            }
            Method.PLEX, Method.SILO -> return
        }
        keep(SeerrAccount(address, server.name, user.id, user.displayName ?: name.trim(), credential, server.isForPlex))
    }
    /** As Seerr's own page does. [account] is the token of one signed in here; without it, [ask] shows the code to approve on plex.tv. */
    suspend fun signInWithPlex(typed: String, approval: PlexApproval, account: String?, ask: (code: String) -> Unit) {
        val (server, user, credential) = SeerrClient.signInWithPlex(typed, http) { id -> approval.grant(PlexApproval.Asker(id ?: UUID.randomUUID().toString(), "Seerr"), account, ask) }
        keep(SeerrAccount(server.address, server.name, user.id, user.displayName.orEmpty(), credential, isForPlex = true))
    }
    private suspend fun signInToSilo(typed: List<String>, name: String, password: String, stays: () -> Boolean = { true }) {
        val address = SiloRequests.find(typed.mapNotNull { SeerrClient.address(it)?.toHttpUrl() }, http)
        val signedIn = SiloRequests.signIn(address, name.trim(), password, http)
        val account = SeerrAccount(address.toString(), "Silo", 0, signedIn.userName, signedIn.credential)
        val server = server(account, signedIn.access)
        try { (server as SiloRequests).check() } catch (e: ServiceError) { runCatching { server.signOut() }; throw e }
        if (stays()) { open = account to server; keep(account) } else runCatching { server.signOut() }
    }
    /**
     * After signing in to a Silo for its films: the same account asks for more, so nobody signs in twice. Says nothing when it
     * can't, as the page of the requests account is there for that, and never takes the place of a server already chosen.
     */
    fun follow(typed: String, server: Account, name: String, password: String) {
        if (server.kind != ServerKind.SILO || account.value != null) return
        scope.launch { try { signInToSilo(listOf(typed, server.serverUrl), name, password) { account.value == null } } catch (_: ServiceError) {} }
    }

    fun signOut() {
        val leaving = client
        val isKey = account.value?.credential?.isKey == true
        keep(null)
        // A key is the server's own: it stays valid. A Silo's sign-in is never shared.
        if (!isKey && (leaving is SiloRequests || !isShared())) scope.launch { runCatching { leaving?.signOut() } }
    }
    private fun keep(account: SeerrAccount?) {
        vault.write(saved, account?.let { ServiceJson.encodeToString(it) })
        read.clear(); _copies.value = emptyMap(); _feed.value = Feed(); _account.value = account; _revision.update { it + 1 }
    }

    /** What is on screen stays until the new answers arrive. */
    suspend fun load() = coroutineScope {
        val account = account.value ?: return@coroutineScope
        val client = signedIn()
        launch { loadIdeas() }
        val lists = client.shelves.map { shelf -> async { shelf to try { client.shelf(shelf) } catch (_: ServiceError) { emptyList() } } }
        val mine = async { try { Result.success(client.requested(account.userId)) } catch (e: ServiceError) { Result.failure(e) } }
        val rows = lists.awaitAll().filter { it.second.isNotEmpty() }
        rows.forEach { (_, titles) -> titles.forEach { read[it.key] = it } }
        val error = mine.await().exceptionOrNull() as? ServiceError
        if (this@RequestCenter.account.value != account) return@coroutineScope
        _feed.update { old ->
            Feed(mine.getCompleted().getOrDefault(old.requested), rows.ifEmpty { old.rows }, hasLoaded = true, error = error.takeIf { rows.isEmpty() || (it as? SeerrError)?.reason == SeerrError.Reason.SIGNED_OUT })
        }
    }

    // Where things stand

    /** One request: the servers' word comes before that of the server for requests, which hears of an arrival later. */
    fun standing(one: Requested): Standing = (copies.value[one.request.key] ?: NONE).standing(one.title, one.request)

    /** One title, the same on every page: as in the person's request while there is one to wait for. */
    fun standing(title: SeerrTitle): Standing {
        val own = feed.value.requested.firstOrNull { it.request.key == title.key && it.request.is4k != true && !it.request.isGone }?.let(::standing)
        val here = (copies.value[title.key] ?: NONE).standing(title)
        return if (own != null && here.state != Availability.AVAILABLE && (title.key.isFilm || own.isExpected)) own else here
    }

    /** Loads the page, then reads the requests again every [pause] while one is on its way, for as long as the page shows. */
    suspend fun follow(pause: Long = PAUSE) {
        load()
        while (true) {
            lookForAll()
            if (feed.value.requested.none { standing(it).isExpected }) return
            delay(pause)
            try { readRequests() } catch (_: ServiceError) {}
        }
    }

    /** The same for one title: a page left open goes from the request to the server's copy by itself. [show] gets each reading. */
    suspend fun follow(key: TitleKey, pause: Long = PAUSE, show: (SeerrTitle) -> Unit) {
        var last: SeerrTitle? = null
        while (true) {
            val title = try { title(key, fresh = true) } catch (e: ServiceError) { last ?: throw e }
            last = title
            show(title)
            try { readRequests(title) } catch (_: ServiceError) {}
            look(title)
            if (!standing(title).isExpected && copies.value[key]?.holdsBack != true) return
            delay(pause)
        }
    }

    /** Asks the servers for what is on its way, four titles at a time. */
    private suspend fun lookForAll() {
        val expected = feed.value.requested.filter { standing(it).isExpected && it.request.is4k != true }.distinctBy { it.request.key }
        for (some in expected.chunked(4)) {
            val found = coroutineScope { some.map { async { look(it.title) } }.awaitAll() }
            // A server that is off would hold up every other title as long.
            if (found.any { it?.isUnsure == true }) return
        }
    }
    private suspend fun look(title: SeerrTitle): ServerCopies? {
        val account = account.value
        val server = library() ?: return null
        val target = target()
        val found = ServerCopies.find(title, server, known(title.key), RequestTarget.among(server, target))
        // What was found stays when a server stops answering. That it was missing does not: it may have come since.
        fun ServerCopies.stays() = found.here.isEmpty() && found.isUnsure && (found.target == null || here.isNotEmpty())
        if (this.account.value === account && library() === server && target() == target) _copies.update { old -> if (old[title.key]?.stays() == true) old else old + (title.key to found) }
        return found
    }
    /** The person's requests as they now stand; only those for [title] when there is one. Titles already read are not asked again. */
    private suspend fun readRequests(title: SeerrTitle? = null) {
        val account = account.value ?: return
        val client = signedIn()
        val now = client.latest(account.userId).take(MOST)
        val titles = feed.value.requested.associateTo(HashMap()) { it.request.key to it.title }
        if (title != null) titles[title.key] = title
        else for (key in now.map { it.key }.distinct()) if (key !in titles) try { titles[key] = client.title(key) } catch (_: ServiceError) {}
        if (this.account.value === account) _feed.update { it.copy(requested = now.mapNotNull { one -> titles[one.key]?.let { Requested(one, it) } }) }
    }

    /** Kept for hours: a free MDBList key has a daily allowance. */
    private suspend fun loadIdeas() = coroutineScope {
        val source = mdbList() ?: run { _ideas.value = emptyList(); ideasOf = null; return@coroutineScope }
        ideasOf?.let { (of, at) -> if (of == source && now() - at < IDEAS_LAST) return@coroutineScope }
        try {
            // A list that fails is left out; the others still show.
            val rows = (source.lists().take(OWN_LISTS) + IdeaList.official).map { list -> async { list to try { source.ideas(list) } catch (_: ServiceError) { emptyList() } } }.awaitAll()
                .map { (list, ideas) -> list to ideas.map { SeerrTitle(TitleKey(it.isFilm, it.tmdb), it.name, it.year?.toString()) } }.filter { it.second.isNotEmpty() }
            _ideas.value = rows
            if (rows.isNotEmpty()) ideasOf = source to now()
        } catch (_: ServiceError) {}
    }

    /** The whole title. A card known by its name alone gets its picture from here, once. */
    suspend fun title(key: TitleKey, fresh: Boolean = false): SeerrTitle = read[key]?.takeIf { !fresh } ?: signedIn().title(key).also { read[key] = it }
    suspend fun request(key: TitleKey, seasons: List<Int> = emptyList()) { signedIn().request(key, seasons); changed(key) }
    suspend fun cancel(request: SeerrRequest) { signedIn().cancel(request.id); changed(request.key) }
    /** Requests are for another server: what was found speaks of the one before. */
    fun targetChanged() { _copies.value = emptyMap(); _revision.update { it + 1 } }
    /** These can be watched now. */
    fun arrived(keys: List<TitleKey>) { read -= keys.toSet(); _revision.update { it + 1 } }
    private suspend fun changed(key: TitleKey) {
        read.remove(key); _revision.update { it + 1 }
        val account = account.value ?: return
        try { val mine = signedIn().requested(account.userId); _feed.update { it.copy(requested = mine) } } catch (_: ServiceError) {}
    }

    companion object {
        private const val SAVED = "seerr"
        private const val IDEAS_LAST = 6 * 3_600_000L
        private const val OWN_LISTS = 10
        private const val PAUSE = 60_000L
        private const val MOST = 40
        private val NONE = ServerCopies()

        /** A Silo replaces its sign-in at each use, so two devices with the same one would put each other out. */
        fun isOneDevice(name: String, saved: String) = name.startsWith(SAVED) && runCatching { ServiceJson.decodeFromString<SeerrAccount>(saved) }.getOrNull()?.credential?.isSilo == true

        /** The copy the person's servers already have, by its number and never by its name. Asked of the server's own titles: Seerr can say Available for another server. */
        fun copy(title: SeerrTitle, entries: List<CatalogEntry>): Title? = copy(title.key, entries)
        fun copy(key: TitleKey, entries: List<CatalogEntry>): Title? {
            val kind = if (key.isFilm) Kind.MOVIE else Kind.SERIES
            return entries.firstOrNull { it.title.kind == kind && it.ids.tmdb == key.tmdb }?.title
        }

        /** The only one [found] with that kind, name and year. Null when there are several, or no year to tell: the person picks. */
        fun match(found: List<SeerrTitle>, kind: Kind, known: Identity): TitleKey? {
            val year = known.year?.toString() ?: return null
            return found.filter { it.key.isFilm == (kind == Kind.MOVIE) && it.year == year && bare(it.name) == bare(known.name) }.singleOrNull()?.key
        }
        private fun bare(name: String) = Normalizer.normalize(name.lowercase(), Normalizer.Form.NFD).filter(Char::isLetterOrDigit)

        /**
         * What to ask for from a title of the IPTV subscription, which is no library: a film there can still be wanted on the
         * server. Null once a server has that very film; one that only shares its name, as so many do, changes nothing.
         * A series stays, as the server may lack seasons of it.
         */
        fun want(kind: Kind, known: Identity, entries: List<CatalogEntry>): Want? {
            val key = known.ids.tmdb?.let { TitleKey(kind == Kind.MOVIE, it) }
            return if (key != null && key.isFilm && copy(key, entries) != null) null else Want(key, known.name)
        }
    }
}
