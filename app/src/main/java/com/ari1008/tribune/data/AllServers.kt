// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import android.util.LruCache
import com.ari1008.tribune.catalog.CatalogPage
import com.ari1008.tribune.downloads.Conversion
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.selects.select
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The servers someone signed in to, as one library, the preferred one first. A title several have shows once, a series has
 * the seasons of all, and when a server does not answer the copy another one has takes over. Every title keeps the id of
 * the server it is on, so what plays, its resume point and its watched mark stay between the app and that server: nothing
 * is copied from one to another. [servers] must carry tags, but for one at most.
 */
class AllServers(
    servers: List<MediaServer>, private val scope: CoroutineScope, private val patience: Long = 8_000, private val shortPatience: Long = 1_500,
    /** How much later than a page's own server the others may say what they have of it. */ private val grace: Long = 2_000,
    private val known: KnownTitles? = null, /** What the servers refuse a child. */ private val refusals: Refusals? = null, private val now: () -> Long = System::currentTimeMillis,
    /** Which libraries the person put together or apart. */ private val choices: StateFlow<GroupChoices> = MutableStateFlow(GroupChoices()),
) : MediaServer {
    @Volatile private var servers = servers
    override val parts: List<MediaServer> get() = servers
    /** Puts first the server whose copies are shown and played when another has them too. */
    fun prefer(server: String) {
        servers = servers.sortedBy { it.account.serverId != server }
        rearranged()
    }
    private fun rearranged() { synchronized(listings) { listings.clear() }; remembered.evictAll(); changed() }
    override fun of(id: String): MediaServer =
        servers.firstOrNull { it is TaggedServer && it.tag.isOn(id) } ?: servers.firstOrNull { it !is TaggedServer } ?: servers.first()

    override val account get() = servers.first().account
    override val owner = servers.joinToString("+") { it.owner }
    override val remembered = LruCache<String, Any>(60 * servers.size)

    private val _changes = MutableStateFlow(0)
    override val changes: StateFlow<Int> = _changes.asStateFlow()
    override fun changed() { synchronized(found) { found.clear() }; _changes.update { it + 1 } }
    init {
        for (server in servers) scope.launch { var last = server.changes.value; server.changes.collect { if (it != last) { last = it; changed() } } }
        scope.launch { var last = choices.value; choices.collect { if (it != last) { last = it; rearranged() } } }
    }

    // Asking all of them

    private val _silent = MutableStateFlow<List<String>>(emptyList())
    override val silent: StateFlow<List<String>> = _silent.asStateFlow()
    private val quiet = HashSet<MediaServer>()
    private val told = HashMap<MediaServer, Long>()

    @Synchronized private fun isQuiet(server: MediaServer) = server in quiet
    @Synchronized private fun heard(server: MediaServer, isThere: Boolean) {
        if (if (isThere) quiet.remove(server) else quiet.add(server)) _silent.value = servers.filter { it in quiet }.map(::label)
    }
    /** It answered after the others were shown: the pages ask again, but not in circles for one that is always late. */
    private fun cameLate(server: MediaServer) {
        heard(server, true)
        val isNew = synchronized(this) { val at = now(); if (at - (told[server] ?: -LATE_EVERY_MS) < LATE_EVERY_MS) false else { told[server] = at; true } }
        if (isNew) _changes.update { it + 1 }
    }
    /** Refusing one question is not being switched off; what stands before a server that is says it with these numbers. */
    private fun isOff(error: Throwable?) = error is ServerError.Unreachable || error is ServerError.Http && (error.status in 502..504 || error.status in 520..530)

    /** What each says, in order, without those that failed or take too long. An error only when none answered. */
    private suspend fun <T> each(ask: suspend (MediaServer) -> T): List<Pair<MediaServer, T>> {
        val started = now()
        val asked: List<Pair<MediaServer, Deferred<Result<T>>>> = servers.map { it to scope.async { runCatching { ask(it) } } }
        try {
            val (slow, usual) = asked.partition { isQuiet(it.first) }
            withTimeoutOrNull(patience) { usual.map { it.second }.awaitAll() }
            // One that was off a moment ago most likely still is.
            withTimeoutOrNull((shortPatience - (now() - started)).coerceAtLeast(1)) { slow.map { it.second }.awaitAll() }
            while (true) {
                val waited = asked.map { it.second }.filter { !it.isCompleted }
                if (waited.isEmpty() || asked.any { (_, answer) -> answer.isCompleted && answer.await().isSuccess }) break
                select { waited.forEach { answer -> answer.onAwait { } } }
            }
        } catch (e: CancellationException) { asked.forEach { it.second.cancel() }; throw e }

        val answers = asked.mapNotNull { (server, answer) ->
            if (!answer.isCompleted) {
                heard(server, false)
                scope.launch { if (answer.await().isSuccess) cameLate(server) }
                null
            } else server to answer.await()
        }
        for ((server, answer) in answers) heard(server, !isOff(answer.exceptionOrNull()))
        if (answers.none { it.second.isSuccess }) throw answers.firstNotNullOfOrNull { it.second.exceptionOrNull() } ?: ServerError.Unreachable()
        return answers.mapNotNull { (server, answer) -> answer.getOrNull()?.let { server to it } }
    }
    private suspend fun <T> all(ask: suspend (MediaServer) -> List<T>): List<T> = each(ask).flatMap { it.second }

    /** What some servers add to another's page: null for one that is not back in time. It counts once it is. One that was off a moment ago is asked, but not waited for. */
    private suspend fun <T> soon(asks: List<Pair<MediaServer, suspend () -> T>>): List<Result<T>?> {
        val asked = asks.map { (server, ask) -> server to scope.async { runCatching { ask() } } }
        try { withTimeoutOrNull(grace) { asked.filterNot { isQuiet(it.first) }.map { it.second }.awaitAll() } } catch (e: CancellationException) { asked.forEach { it.second.cancel() }; throw e }
        return asked.map { (server, answer) ->
            if (answer.isCompleted) answer.await().also { heard(server, !isOff(it.exceptionOrNull())) }
            else { scope.launch { if (answer.await().isSuccess) cameLate(server) }; null }
        }
    }

    /** What the server of [id] says, or what another says of its own copy when that one is off. */
    private suspend fun <T> answer(id: String, own: suspend (MediaServer) -> T, elsewhere: suspend (MediaServer, Title) -> T): T {
        val server = of(id)
        val asked = scope.async { runCatching { own(server) } }
        try {
            val answer = withTimeoutOrNull(if (isQuiet(server)) shortPatience else patience) { asked.await() }
            if (answer != null && !isOff(answer.exceptionOrNull())) { heard(server, true); return answer.getOrThrow() }
            heard(server, false)
            for (copy in titleOf(id)?.let { elsewhere(it) }.orEmpty()) try { return elsewhere(of(copy.id), copy).also { scope.launch { if (asked.await().isSuccess) cameLate(server) } } } catch (e: CancellationException) { throw e } catch (_: ServerError) {}
            return asked.await().getOrThrow().also { heard(server, true) }
        } catch (e: CancellationException) { asked.cancel(); throw e }
    }

    // The same title elsewhere

    /** What the lists said of each title: enough to find it on another server once its own stops answering. */
    private val seen = object : LinkedHashMap<String, Title>() { override fun removeEldestEntry(eldest: Map.Entry<String, Title>) = size > 5_000 }
    private fun note(title: Title) { if (!title.ids.isEmpty || title.seriesId != null) synchronized(seen) { seen[title.id] = Title(title.id, title.kind, title.name, title.seriesId, title.seriesName, title.seasonId, title.seasonNumber, title.number, year = title.year, ids = title.ids) } }
    private fun titleOf(id: String): Title? = synchronized(seen) { seen[id] } ?: known?.find(id)
    private suspend fun series(id: String): Title? = titleOf(id)?.takeIf { !it.ids.isEmpty } ?: try { of(id).detail(id).title.also(::note) } catch (e: CancellationException) { throw e } catch (_: ServerError) { null }

    /** A film or a series, with what the servers last said of it on each. Forgotten as soon as something changes. */
    private class Found(val at: Long, val titles: List<Title>)
    private val found = object : LinkedHashMap<String, Found>() { override fun removeEldestEntry(eldest: Map.Entry<String, Found>) = size > 200 }

    /** A film, a series or an episode as the other servers have it, the preferred one first. */
    private suspend fun elsewhere(title: Title): List<Title> {
        if (title.kind == Kind.EPISODE) {
            val series = series(title.seriesId ?: return emptyList()) ?: return emptyList()
            if (title.seasonNumber == null || title.number == null) return emptyList()
            return soon(elsewhere(series).map { copy -> of(copy.id) to suspend { of(copy.id).episodes(copy.id).firstOrNull { it.seasonNumber == title.seasonNumber && it.number == title.number } } })
                .mapNotNull { it?.getOrNull() }.onEach(::note)
        }
        val keys = TitleCopies.keys(title)
        if (keys.isEmpty()) return emptyList()
        val own = of(title.id)
        val key = own.owner + keys
        synchronized(found) { found[key] }?.takeIf { now() - it.at < FOUND_LASTS_MS }?.let { return it.titles }
        val there = known?.copies(title).orEmpty()
        val answers = soon(servers.filter { it !== own }.map { server -> server to suspend { find(title, server, there.firstOrNull { of(it.id) === server }) } })
        val titles = answers.mapNotNull { it?.getOrNull() }.onEach(::note)
        if (answers.all { it?.isSuccess == true }) synchronized(found) { found[key] = Found(now(), titles) }
        return titles
    }
    /** [known] is what the device kept of it, which finds it whatever language that server names it in. */
    private suspend fun find(title: Title, server: MediaServer, known: Title?): Title? {
        if (known != null) try { return server.detail(known.id).title } catch (_: ServerError.NotFound) {}
        return server.matching(title).firstOrNull()
    }

    private fun rank(id: String) = servers.indexOf(of(id))
    override fun once(titles: List<Title>): List<Title> {
        titles.forEach(::note)
        return TitleCopies.once(titles.filterNot(::isRefused), ::rank) { titleOf(it)?.ids ?: Ids.NONE }
    }
    /** For a child: too old on one server is too old on all. */
    private fun isRefused(title: Title): Boolean {
        if (refusals == null) return false
        val series = title.seriesId?.let(::titleOf)
        return listOfNotNull(title, series).any { refusals.has(it) || known?.refuses(it) == true }
    }

    // Names

    override fun label(of: MediaServer): String {
        val name = of.account.serverName
        val twins = servers.filter { it.account.serverName == name }
        return when {
            twins.size < 2 -> name
            twins.count { it.account.kind == of.account.kind } < 2 -> "$name (${of.account.kind.title})"
            else -> "$name (${of.account.userName})"
        }
    }
    private fun Library.from(server: MediaServer) = copy(name = "$name · ${label(server)}")

    // Put together

    /** Those of films, or of series, as one; only when more than one server has some. */
    private fun joined(all: List<Pair<MediaServer, List<Library>>>): List<Library> =
        JOINED.filter { (kind) -> all.count { (_, list) -> list.any { it.kind == kind } } > 1 }.map { (kind, id) -> Library(id, "", kind) }
    private fun together(all: List<Pair<MediaServer, List<Library>>>) = joined(all) + all.flatMap { (server, list) -> list.map { it.from(server) } }
    override suspend fun libraries(): List<Library> = each { it.libraries() }.let { all ->
        val groups = arranged(all).filter { it.isJoined }
        val taken = groups.flatMapTo(HashSet()) { group -> group.members.map { it.library.id } }
        joined(all) + groups.map { Library(it.id, it.title, it.kind) } + all.flatMap { (server, list) -> list.filter { it.id !in taken }.map { it.from(server) } }
    }
    private fun placed(all: List<Pair<MediaServer, List<Library>>>) = all.flatMap { (server, list) ->
        list.map { PlacedLibrary(server.account.serverId, if (server is TaggedServer) server.tag.off(it.id) else it.id, it) }
    }
    private fun arranged(all: List<Pair<MediaServer, List<Library>>>) =
        LibraryGroups.arranged(placed(all), choices.value, synchronized(this) { quiet.map { it.account.serverId } }.toSet(), isChild = refusals != null)

    /** Each library of films or series in its group, to look at and change. */
    override suspend fun groups(): List<LibraryGroup> = arranged(each { it.libraries() }).filter { LibraryGroups.canJoin(it.members[0].library) }

    override suspend fun home(): Home {
        val homes = each { it.home() }
        val featured = once(homes.mapNotNull { it.second.featured })
        val rows = homes.flatMap { (server, home) -> home.rows.map { server to it } }
        val libraries = homes.map { (server, home) -> server to home.libraries }
        val alike = joined(libraries).associateWith { library -> rows.filter { it.second.library.kind == library.kind } }.filterValues { mine -> mine.distinctBy { it.first }.size > 1 }
        // One row of films and one of series stand where the first of each stood.
        val shown = rows.mapNotNull { (server, row) ->
            val (library, mine) = alike.entries.firstOrNull { it.key.kind == row.library.kind } ?: return@mapNotNull Row(row.library.from(server), once(row.titles))
            if (mine.first().second === row) Row(library, once(TitleCopies.mixed(mine.map { it.second.titles }) { it.stamps.added }).take(ROW)) else null
        }
        return Home(
            featured.getOrNull(((now() / 86_400_000) % featured.size.coerceAtLeast(1)).toInt()), once(TitleCopies.mixed(homes.map { it.second.resume }) { it.stamps.seen }),
            shown.filter { it.titles.isNotEmpty() }, together(libraries),
        )
    }
    override suspend fun sagas(kind: Kind?) = all { it.sagas(kind) }
    override suspend fun liked() = all { it.liked() }.distinctBy { it.imdb }
    override suspend fun search(text: String) = once(all { it.search(text) })
    override suspend fun favorites() = once(all { it.favorites() })
    override suspend fun matching(title: Title) = all { it.matching(title) }

    override suspend fun copies(title: Title): List<TitleCopy> = elsewhere(title).map { TitleCopy(label(of(it.id)), it) }.sortedBy { rank(it.title.id) }

    private val listings = object : LinkedHashMap<String, JoinedListing>() { override fun removeEldestEntry(eldest: Map.Entry<String, JoinedListing>) = size > 4 }
    override suspend fun titles(library: Library, sort: Sort, unwatchedOnly: Boolean, start: Int, limit: Int): TitlePage {
        val kind = JOINED.firstOrNull { it.second == library.id }?.first
        if (kind == null && !LibraryGroups.isGroup(library.id))
            return of(library.id).titles(library, sort, unwatchedOnly, start, limit).let { page -> page.titles.forEach(::note); TitlePage(page.titles.filterNot(::isRefused), page.total) }
        val key = "${library.id}|$sort|$unwatchedOnly"
        // Started again from the top, it is read again.
        val listing = synchronized(listings) { listings[key] }?.takeIf { start > 0 } ?: each { it.libraries() }.let { all ->
            val members = if (kind != null) all.flatMap { it.second }.filter { it.kind == kind } else LibraryGroups.gathered(placed(all), choices.value)[library.id].orEmpty().map { it.library }
            if (members.isEmpty()) throw ServerError.NotFound()
            JoinedListing(members.map { one -> of(one.id).let { server -> { from -> timely(server) { server.titles(one, sort, unwatchedOnly, from, limit) } } } }, sort, ::rank) { note(it); !isRefused(it) }
        }.also { synchronized(listings) { listings[key] = it } }
        return listing.page(start, limit)
    }
    /** For a list shown beside another server's, which must not wait for ever. */
    private suspend fun <T : Any> timely(server: MediaServer, ask: suspend () -> T): T = try { withTimeoutOrNull(patience) { ask() } ?: throw ServerError.Unreachable() } catch (e: ServerError) { if (isOff(e)) heard(server, false); throw e }

    // One title

    override suspend fun detail(id: String): TitleDetail {
        val detail = answer(id, { it.detail(id) }) { server, copy -> server.detail(copy.id) }
        val title = detail.title
        note(title)
        val copies = elsewhere(title)
        // The others were asked just now, and may have said that it is not for this child.
        if (isRefused(title)) throw ServerError.NotFound()
        if (copies.isEmpty()) return detail
        val sum = copies.fold(title, TitleCopies::sum)
        // Two servers may share the seasons between them: then one being watched does not make it all watched.
        val isWatched = if (title.kind != Kind.SERIES || copies.all { it.played == title.played }) sum.played else episodes(title.id).filter { it.seasonNumber != 0 }.let { all -> all.isNotEmpty() && all.all { it.played } }
        return detail.copy(title = sum.copy(played = isWatched))
    }

    /** The number of each season shown, whose id says it to its own server alone. */
    private val seasonNumbers = java.util.concurrent.ConcurrentHashMap<String, Int>()
    override suspend fun seasons(seriesId: String): List<Title> = coroutineScope {
        val theirs = async { others(seriesId) { server, copy -> server.seasons(copy.id) } }
        val own = answer(seriesId, { it.seasons(seriesId) }) { server, copy -> server.seasons(copy.id) }
        TitleCopies.byNumber(own, theirs.await()).onEach { season -> season.seasonNumber?.let { seasonNumbers[season.id] = it } }
    }
    override suspend fun episodes(seriesId: String, seasonId: String?): List<Title> = coroutineScope {
        val number = seasonId?.let { seasonNumbers[it] ?: seasons(seriesId).firstOrNull { one -> one.id == it }?.seasonNumber }
        fun List<Title>.asked() = if (seasonId == null) this else filter { it.seasonNumber == number }
        val theirs = async { if (seasonId != null && number == null) emptyList() else others(seriesId) { server, copy -> server.episodes(copy.id).asked() } }
        val own = if (seasonId != null && of(seasonId) !== of(seriesId)) emptyList() else answer(seriesId, { it.episodes(seriesId, seasonId) }) { server, copy -> server.episodes(copy.id).asked() }
        TitleCopies.byNumber(own, theirs.await()).onEach(::note)
    }
    private suspend fun others(series: String, ask: suspend (MediaServer, Title) -> List<Title>): List<Title> =
        soon(elsewhere(series(series) ?: return emptyList()).map { copy -> of(copy.id).let { it to suspend { ask(it, copy) } } }).flatMap { it?.getOrNull().orEmpty() }

    override suspend fun nextUp(seriesId: String): Title? {
        if (series(seriesId)?.let { elsewhere(it) }.isNullOrEmpty()) return answer(seriesId, { it.nextUp(seriesId) }) { server, copy -> server.nextUp(copy.id) }
        return TitleCopies.next(episodes(seriesId))
    }
    /** The one after may be on another server. */
    override suspend fun after(episode: Title): Title? {
        val own = try { of(episode.id).after(episode) } catch (e: ServerError) { if (isOff(e)) null else throw e }
        if (own != null && own.seasonNumber == episode.seasonNumber && own.number == episode.number?.plus(1)) return own
        val all = episodes(episode.seriesId ?: return own).filter { (it.seasonNumber == 0) == (episode.seasonNumber == 0) }
        val at = all.indexOfFirst { it.id == episode.id || it.seasonNumber == episode.seasonNumber && it.number == episode.number && it.number != null }
        return if (at < 0) own else all.getOrNull(at + 1)
    }

    /** Watched goes to the server that plays it alone. Unwatched also goes where it is watched, or the mark would come back from there; a series is marked wherever it has seasons. */
    override suspend fun setPlayed(id: String, played: Boolean) {
        val title = titleOf(id)
        val copies = if (title != null && (!played || title.kind == Kind.SERIES)) elsewhere(title).filter { title.kind == Kind.SERIES || it.played || it.positionMs > 0 } else emptyList()
        of(id).setPlayed(id, played)
        soon(copies.map { copy -> of(copy.id) to suspend { of(copy.id).setPlayed(copy.id, played) } })
    }
    override suspend fun setFavorite(id: String, favorite: Boolean) {
        val copies = if (favorite) emptyList() else titleOf(id)?.let { elsewhere(it) }.orEmpty().filter { it.favorite }
        of(id).setFavorite(id, favorite)
        soon(copies.map { copy -> of(copy.id) to suspend { of(copy.id).setFavorite(copy.id, false) } })
    }

    override suspend fun similar(id: String) = once(answer(id, { it.similar(id) }) { server, copy -> server.similar(copy.id) })
    override suspend fun extras(id: String) = of(id).extras(id)
    override suspend fun saga(id: String) = once(of(id).saga(id))
    override suspend fun withPerson(id: String) = once(of(id).withPerson(id))

    // For the one that has it

    override suspend fun entries(library: Library, start: Int, limit: Int): CatalogPage = of(library.id).entries(library, start, limit)
    override suspend fun startedShows(library: Library, recent: Boolean) = of(library.id).startedShows(library, recent)
    override suspend fun identity(title: Title, version: String?) = of(title.id).identity(title, version)
    override suspend fun skips(id: String) = of(id).skips(id)
    override suspend fun chapters(id: String) = of(id).chapters(id)
    override suspend fun playback(id: String, ask: (userId: String) -> PlaybackInfoRequest) = of(id).playback(id, ask)
    override fun fileUrl(titleId: String, source: EmbySource, session: String?) = of(titleId).fileUrl(titleId, source, session)
    override fun subtitleUrl(titleId: String, source: EmbySource, index: Int) = of(titleId).subtitleUrl(titleId, source, index)
    override fun file(titleId: String, version: String?) = of(titleId).file(titleId, version)
    override suspend fun report(event: PlaybackEvent, report: PlaybackReport) = of(report.itemId).report(event, report)

    /** These name no title, so nothing says whose they are. */
    private fun ofOne(): Nothing = error("Ask the title's own server: of(id)")
    override fun resolve(serverRelative: String): String = ofOne()
    override suspend fun stopConversion(session: String): Unit = ofOne()
    override suspend fun signOut(): Unit = ofOne()

    override val downloads: ServerDownloads = object : ServerDownloads {
        override suspend fun isAllowed(): Boolean = ofOne()
        override suspend fun plan(id: String) = of(id).downloads.plan(id)
        override suspend fun ready(titleId: String, sourceId: String?) = of(titleId).downloads.ready(titleId, sourceId)
        override fun original(titleId: String, sourceId: String?) = of(titleId).downloads.original(titleId, sourceId)
        override fun subtitle(titleId: String, source: EmbySource, index: Int) = of(titleId).downloads.subtitle(titleId, source, index)
        override suspend fun convert(titleId: String, sourceId: String?, kbps: Int) = of(titleId).downloads.convert(titleId, sourceId, kbps)
        override suspend fun pieces(titleId: String, sourceId: String?, kbps: Int) = of(titleId).downloads.pieces(titleId, sourceId, kbps)
        override suspend fun progress(conversion: Conversion): Int? = ofOne()
        override suspend fun lastSeen(id: String) = of(id).downloads.lastSeen(id)
        override suspend fun tell(id: String, positionMs: Long, isPlayed: Boolean) = of(id).downloads.tell(id, positionMs, isPlayed)
    }

    /** Each server keeps its own lists. */
    override val arranged: ArrangedSource = object : ArrangedSource {
        override fun hasFolders(library: Library) = JOINED.none { it.second == library.id } && !LibraryGroups.isGroup(library.id) && of(library.id).arranged.hasFolders(library)
        override suspend fun folder(library: Library, folder: String?, start: Int, limit: Int) = of(library.id).arranged.folder(library, folder, start, limit)
        override val canMakeLists get() = servers.any { it.arranged.canMakeLists }
        override suspend fun lists() = each { it.arranged.lists() }.flatMap { (server, lists) -> lists.map { it.copy(name = "${it.name} · ${label(server)}") } }
        override suspend fun inList(id: String) = of(id).arranged.inList(id)
        override suspend fun addTo(list: String, title: String) = of(list).arranged.addTo(list, title)
        override suspend fun create(name: String, title: String) = of(title).arranged.create(name, title)
        override suspend fun remove(list: String, entry: String) = of(list).arranged.remove(list, entry)
        override suspend fun move(list: String, entry: String, after: String?, at: Int) = of(list).arranged.move(list, entry, after, at)
        override suspend fun rename(list: String, name: String) = of(list).arranged.rename(list, name)
        override suspend fun delete(list: String) = of(list).arranged.delete(list)
    }

    override val music: MusicSource = object : MusicSource {
        override suspend fun libraries() = each { it.music.libraries() }.flatMap { (server, list) -> list.map { it.from(server) } }
        override suspend fun artists(library: Library, filter: MusicFilter, start: Int, limit: Int) = of(library.id).music.artists(library, filter, start, limit)
        override suspend fun albums(library: Library, filter: MusicFilter, start: Int, limit: Int) = of(library.id).music.albums(library, filter, start, limit)
        override suspend fun songs(library: Library, filter: MusicFilter, start: Int, limit: Int) = of(library.id).music.songs(library, filter, start, limit)
        override suspend fun genres(library: Library) = of(library.id).music.genres(library)
        override suspend fun search(text: String) = each { it.music.search(text) }.map { it.second }.let { all -> MusicHits(all.flatMap { it.artists }, all.flatMap { it.albums }, all.flatMap { it.songs }) }
        override suspend fun artist(id: String) = of(id).music.artist(id)
        override suspend fun album(id: String) = of(id).music.album(id)
        override suspend fun songsOf(artistId: String) = of(artistId).music.songsOf(artistId)
        override suspend fun playlists(library: Library) = of(library.id).music.playlists(library)
        override suspend fun inPlaylist(id: String, start: Int, limit: Int) = of(id).music.inPlaylist(id, start, limit)
        override suspend fun addTo(playlist: String, songs: List<String>) = of(playlist).music.addTo(playlist, songs)
        override suspend fun create(name: String, songs: List<String>) = of(songs.first()).music.create(name, songs)
        override suspend fun lyrics(songId: String) = of(songId).music.lyrics(songId)
        override suspend fun stream(songId: String, formats: SoundFormats, convert: Boolean) = of(songId).music.stream(songId, formats, convert)
    }

    override val photos: PhotoSource = object : PhotoSource {
        /** What all can do; a page about one library asks its own server. */
        override val sorts get() = PhotoSort.entries.filter { sort -> servers.all { sort in it.photos.sorts } }
        override suspend fun libraries() = each { it.photos.libraries() }.flatMap { (server, list) -> list.map { it.from(server) } }
        override suspend fun folders(library: String, folder: String?) = of(library).photos.folders(library, folder)
        override suspend fun photos(library: String, folder: String?, query: PhotoQuery, start: Int, limit: Int) = of(library).photos.photos(library, folder, query, start, limit)
        override suspend fun years(library: String) = of(library).photos.years(library)
        override suspend fun details(photo: Photo) = of(photo.id).photos.details(photo)
    }

    companion object {
        private const val LATE_EVERY_MS = 60_000L
        private const val FOUND_LASTS_MS = 300_000L
        private const val ROW = 40
        const val FILMS = "joined:films"
        const val SERIES = "joined:series"
        private val JOINED = listOf(Kind.MOVIE to FILMS, Kind.SERIES to SERIES)
    }
}
