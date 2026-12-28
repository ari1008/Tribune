// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.Silo
import com.ari1008.tribune.data.Silo.under
import com.ari1008.tribune.requests.SeerrError.Reason
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.services.ServiceHttp
import com.ari1008.tribune.services.SnakeJson
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.decodeFromJsonElement
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/**
 * Requests on a Silo server, through its own API, on its main address and not the one for Jellyfin apps.
 * One for each sign-in: it holds the short-lived token of a session, and opens the next one with [credential], which the
 * server replaces each time. [renewed] keeps the new one.
 */
class SiloRequests(
    private val address: HttpUrl, private var credential: SeerrCredential, private val http: ServiceHttp,
    private var access: String? = null, private val renewed: (SeerrCredential) -> Unit = {},
) : RequestServer {
    class SignedIn(val userName: String, val credential: SeerrCredential, val access: String)
    private val opening = Mutex()
    private var isOver = false

    // Titles

    /** Silo has no list of upcoming series. */
    override val shelves = SeerrClient.Shelf.entries - SeerrClient.Shelf.UPCOMING_SERIES
    override suspend fun shelf(shelf: SeerrClient.Shelf): List<SeerrTitle> = when (shelf) {
        // Two lists in Silo: one of each in turn.
        SeerrClient.Shelf.TRENDING -> coroutineScope {
            val films = async { section("trending_movies") }
            val series = section("trending_series")
            films.await().let { first -> (0 until maxOf(first.size, series.size)).flatMap { listOfNotNull(first.getOrNull(it), series.getOrNull(it)) } }
        }
        SeerrClient.Shelf.FILMS -> section("popular_movies")
        SeerrClient.Shelf.SERIES -> section("popular_series")
        SeerrClient.Shelf.UPCOMING_FILMS -> section("upcoming_movies")
        SeerrClient.Shelf.UPCOMING_SERIES -> emptyList()
    }
    private suspend fun section(name: String) = titles("requests/discover/$name")
    override suspend fun search(text: String): List<SeerrTitle> = titles("requests/search", "q" to text)
    override suspend fun title(key: TitleKey): SeerrTitle = get<Row>("requests/detail/${key.make}/${key.tmdb}").title ?: throw SeerrError(Reason.SERVER)

    /** An entry that can't be read, or is no film nor series, is left out. */
    private suspend fun titles(path: String, vararg query: Pair<String, String>): List<SeerrTitle> =
        get<Page>(path, *query).results.mapNotNull { row -> runCatching { SnakeJson.decodeFromJsonElement<Row>(row) }.getOrNull()?.title }.distinctBy { it.key }

    // Requests

    /** Whether this person can ask here; throws the reason when not. A new Silo takes none until its owner turns them on. */
    suspend fun check() {
        val status = get<Status>("requests/status")
        if (!status.requestsEnabled) throw SeerrError(Reason.TURNED_OFF)
        if (!status.allowed) throw SeerrError(Reason.NOT_ALLOWED)
    }
    /** Silo answers with the account's own, whoever [user] is. */
    override suspend fun requested(user: Int): List<Requested> = get<Mine>("requests/mine", "limit" to "50").items.mapNotNull { it.requested }

    override suspend fun latest(user: Int) = requested(user).map { it.request }
    override suspend fun request(key: TitleKey, seasons: List<Int>) {
        // Silo wants the title's name along with its number.
        val title = title(key)
        val answer = send("POST", "requests", body = SnakeJson.encodeToString(Wanted(key.make, key.tmdb, title.name, title.year?.toIntOrNull(), seasons.takeIf { !key.isFilm })))
        when (answer.status) { 201 -> return; 429 -> throw SeerrError(Reason.QUOTA); else -> throw failure(answer) }
    }
    override suspend fun cancel(request: Long) { val answer = send("POST", "requests/$request/cancel", body = "{}"); if (answer.status != 200) throw failure(answer) }
    override suspend fun signOut() { send("POST", "auth/logout", body = "{}") }

    // The session

    private suspend inline fun <reified T> get(path: String, vararg query: Pair<String, String>): T {
        val answer = send("GET", path, *query)
        if (answer.status != 200) throw failure(answer)
        return answer.read(SnakeJson)
    }
    /** A refused token is replaced once. */
    private suspend fun send(method: String, path: String, vararg query: Pair<String, String>, body: String? = null): ServiceHttp.Answer {
        val token = token(null)
        val answer = raw(address, http, method, path, *query, body = body, token = token, profile = credential.profile)
        return if (answer.status != 401) answer else raw(address, http, method, path, *query, body = body, token = token(token), profile = credential.profile)
    }
    /** Calls made together share one renewal, and leaving the page does not stop it: the server has already forgotten the old sign-in. */
    private suspend fun token(refused: String?): String = withContext(NonCancellable) {
        opening.withLock {
            // Once refused, the sign-in stays so: the other calls of the page need not ask again.
            if (isOver) throw SeerrError(Reason.SIGNED_OUT)
            access?.takeIf { it != refused } ?: run {
                val answer = raw(address, http, "POST", "auth/refresh", body = SnakeJson.encodeToString(Refresh(credential.value)))
                isOver = answer.status == 401 || answer.status == 403
                if (answer.status != 200) throw SeerrError(if (isOver) Reason.SIGNED_OUT else Reason.SERVER)
                val session = answer.read<Session>(SnakeJson)
                session.refreshToken?.let { if (it != credential.value) { credential = credential.copy(value = it); renewed(credential) } }
                session.accessToken.also { access = it }
            }
        }
    }
    /** Silo names each refusal by an address whose last part says what it is. */
    private fun failure(answer: ServiceHttp.Answer): SeerrError {
        val type = runCatching { answer.read<Problem>(SnakeJson).type }.getOrNull().orEmpty()
        return SeerrError(when (answer.status) {
            401 -> Reason.SIGNED_OUT
            403 -> Reason.NOT_ALLOWED
            409 -> if (type.endsWith("/capability_disabled")) Reason.TURNED_OFF else Reason.ALREADY
            else -> Reason.SERVER
        })
    }

    companion object {
        /** Silo's own address, found from what was typed. */
        suspend fun find(typed: List<HttpUrl>, http: ServiceHttp): HttpUrl =
            typed.flatMap(Silo::own).distinct().firstOrNull { Silo.side(it, http) == Silo.Side.OWN } ?: throw SeerrError(Reason.NOT_SILO)

        /** [name] may tell a profile too, as on the address for Jellyfin apps: "account#Profile". */
        suspend fun signIn(address: HttpUrl, name: String, password: String, http: ServiceHttp): SignedIn {
            suspend fun open(account: String): Session? {
                val answer = raw(address, http, "POST", "auth/login", body = SnakeJson.encodeToString(Login(account, password)))
                return when (answer.status) { 200 -> answer.read<Session>(SnakeJson); 401 -> null; 403 -> throw SeerrError(Reason.SIGN_IN_DISABLED); else -> throw SeerrError(Reason.SERVER) }
            }
            var profile = name.substringAfterLast('#', "").ifEmpty { null }
            val session = open(if (profile == null) name else name.substringBeforeLast('#'))
                // An account whose own name has a "#".
                ?: (if (profile == null) null else open(name).also { profile = null }) ?: throw SeerrError(Reason.WRONG_ACCOUNT)
            val answer = raw(address, http, "GET", "profiles", token = session.accessToken)
            if (answer.status != 200) throw SeerrError(Reason.SERVER)
            val profiles = answer.read<Profiles>(SnakeJson).items
            val chosen = choose(profile, profiles)
            return SignedIn(if (profiles.size > 1) chosen.name else session.user.username.ifEmpty { chosen.name }, SeerrCredential(session.refreshToken ?: throw SeerrError(Reason.SERVER), isKey = false, profile = chosen.id), session.accessToken)
        }

        /** The one named; without a name the account's main one, or the first that asks for no PIN. */
        internal fun choose(name: String?, profiles: List<Profile>): Profile {
            if (name == null) return profiles.filter { !it.hasPin }.let { open -> open.firstOrNull { it.isPrimary } ?: open.firstOrNull() } ?: throw SeerrError(Reason.PROFILE_LOCKED)
            val named = profiles.firstOrNull { it.name.equals(name, ignoreCase = true) } ?: throw SeerrError(Reason.WRONG_ACCOUNT)
            return if (named.hasPin) throw SeerrError(Reason.PROFILE_LOCKED) else named
        }

        private suspend fun raw(address: HttpUrl, http: ServiceHttp, method: String, path: String, vararg query: Pair<String, String>, body: String? = null, token: String? = null, profile: String? = null): ServiceHttp.Answer = http.ask(
            Request.Builder().url(ServiceHttp.url(("${Silo.API}/$path" under address).toString(), *query)).header("Accept", "application/json").apply {
                if (token != null) header("Authorization", "Bearer $token")
                if (profile != null) header("X-Profile-Id", profile)
            }.method(method, body?.toRequestBody("application/json".toMediaType())).build(),
        )
        private val TitleKey.make get() = if (isFilm) "movie" else "series"
        private fun key(make: String, tmdb: Int) = when (make) { "movie" -> TitleKey(true, tmdb); "series" -> TitleKey(false, tmdb); else -> null }
        private fun picture(path: String?, width: String) = path?.ifEmpty { null }?.let { Picture(if ("://" in it) it else "https://image.tmdb.org/t/p/$width$it") }
        /** A request's state in Seerr's numbers: the title's, then the request's own. One this app doesn't know is on its way. */
        private fun numbers(state: String): Pair<Int?, Int> = when (state) {
            "pending" -> 2 to 1; "partially_available" -> 4 to 2; "available" -> 5 to 5; "declined" -> null to 3; "failed" -> null to 4; "cancelled" -> null to 2; else -> 3 to 2
        }
    }

    // What Silo says

    @Serializable private class Login(val username: String, val password: String)
    @Serializable private class Refresh(val refreshToken: String)
    @Serializable private class User(val username: String = "")
    @Serializable private class Session(val accessToken: String, val refreshToken: String? = null, val user: User = User())
    @Serializable internal class Profile(val id: String, val name: String = "", val hasPin: Boolean = false, val isPrimary: Boolean = false)
    @Serializable private class Profiles(val items: List<Profile> = emptyList())
    @Serializable private class Problem(val type: String? = null)
    @Serializable private class Status(val allowed: Boolean = false, val requestsEnabled: Boolean = false)
    @Serializable private class Wanted(val mediaType: String, val tmdbId: Int, val title: String, val year: Int?, val seasons: List<Int>?)
    @Serializable private class Page(val results: List<JsonElement> = emptyList())
    @Serializable private class Mine(val items: List<Asked> = emptyList())
    @Serializable private class Standing(val state: String? = null, val requestable: Boolean = true, val reason: String? = null)
    @Serializable private class Season(val seasonNumber: Int, val name: String? = null, val episodeCount: Int? = null, val availability: String? = null, val requested: Boolean = false)

    @Serializable private class Row(
        val mediaType: String, val tmdbId: Int, @SerialName("title") val name: String? = null, val overview: String? = null,
        val posterPath: String? = null, val backdropPath: String? = null, val releaseDate: String? = null, val year: Int? = null, val runtime: Int? = null,
        val genres: List<String> = emptyList(), val availability: String? = null, val request: Standing? = null, val seasons: List<Season> = emptyList(),
    ) {
        val title: SeerrTitle? get() {
            val status = when (availability) { "available" -> 5; "partial" -> 4; else -> request?.state?.let { numbers(it).first } }
            // An announced season has no episode yet: nothing to ask for.
            val known = seasons.filter { it.episodeCount != 0 }
            // Silo takes a request for a season that lacks episodes.
            val covered = known.mapNotNull { season -> (if (season.availability == "available") 5 else if (season.requested) 3 else null)?.let { SeasonState(season.seasonNumber, it) } }
            return SeerrTitle(
                key(mediaType, tmdbId) ?: return null, name.orEmpty(), releaseDate?.take(4)?.ifEmpty { null } ?: year?.toString(), overview?.ifBlank { null }, picture(posterPath, "w500"), picture(backdropPath, "w1280"),
                runtime?.takeIf { it > 0 }, genres.filter { it.isNotEmpty() }, known.map { SeerrSeason(it.seasonNumber, it.name, it.episodeCount) }, MediaInfo(status, covered),
                // Over the limit the button stays, and the server's refusal says why.
                isTaken = request?.let { it.requestable || it.reason == "quota_exceeded" } ?: true,
            )
        }
    }
    /** One request, which names its title itself. */
    @Serializable private class Asked(
        val id: String, val mediaType: String, val tmdbId: Int, val title: String? = null, val year: Int? = null, val overview: String? = null, val posterPath: String? = null,
        val backdropPath: String? = null, val state: String = "", val seasons: List<Int> = emptyList(),
    ) {
        /** Null for one that was taken back. */
        val requested: Requested? get() {
            val key = key(mediaType, tmdbId)?.takeIf { state != "cancelled" } ?: return null
            val (status, own) = numbers(state)
            return Requested(
                SeerrRequest(id.toLongOrNull() ?: return null, own, if (key.isFilm) "movie" else "tv", SeerrRequest.Media(tmdbId, status), seasons.map { SeasonState(it) }),
                SeerrTitle(key, title.orEmpty(), year?.toString(), overview?.ifBlank { null }, picture(posterPath, "w500"), picture(backdropPath, "w1280"), media = MediaInfo(status)),
            )
        }
    }
}
