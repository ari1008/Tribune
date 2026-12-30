// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import com.ari1008.tribune.catalog.CatalogEntry
import com.ari1008.tribune.requests.TitleKey
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException

/** A film or a series the person put aside on plex.tv, on their servers or not. */
data class Wished(val kind: Kind, val name: String, val year: Int?, val poster: Picture?, val ids: Ids) {
    val key: TitleKey? get() = ids.tmdb?.let { TitleKey(kind == Kind.MOVIE, it) }
    /** Enough of a title to compare with others. */
    val title get() = Title("", kind, name, year = year, poster = poster, ids = ids)
}

/** The list of a Plex account, kept by plex.tv. The account's token goes in a header, so that no address holds it. */
class PlexWatchlist(
    private val http: OkHttpClient, private val device: Device,
    private val lists: HttpUrl = "https://discover.provider.plex.tv/".toHttpUrl(), private val names: HttpUrl = "https://metadata.provider.plex.tv/".toHttpUrl(),
) {
    @Serializable private class Answer(@SerialName("MediaContainer") val box: Box = Box())
    @Serializable private class Box(val totalSize: Int? = null, @SerialName("Metadata") val items: List<Item> = emptyList())
    @Serializable private class Item(val ratingKey: String? = null, val title: String? = null, val year: Int? = null, val type: String? = null, val thumb: String? = null, @SerialName("Guid") val guids: List<Guid> = emptyList())
    @Serializable private class Guid(val id: String = "")

    suspend fun all(token: String): List<Wished> {
        val found = ArrayList<Wished>()
        var start = 0
        while (true) {
            val url = lists.newBuilder().addPathSegments("library/sections/watchlist/all").addQueryParameter("includeGuids", "1")
                .addQueryParameter("X-Plex-Container-Start", "$start").addQueryParameter("X-Plex-Container-Size", "$PAGE").addQueryParameter("excludeElements", "Image,Role,Genre,Country,Director,Writer").build()
            val box = read(text("GET", url, token))
            box.items.mapNotNullTo(found, ::wished)
            start += PAGE
            if (box.items.isEmpty() || start >= (box.totalSize ?: 0)) return found
        }
    }

    /** plex.tv knows a title by a number of its own, asked for with the kind: a film and a series can share one on TMDB. */
    suspend fun set(title: Title, isOn: Boolean, token: String) {
        val ids = title.ids
        val number = listOfNotNull(ids.tmdb?.let { "tmdb://$it" }, ids.imdb?.let { "imdb://$it" }, ids.tvdb?.let { "tvdb://$it" }).firstNotNullOfOrNull { guid ->
            val url = names.newBuilder().addPathSegments("library/metadata/matches").addQueryParameter("type", if (title.kind == Kind.MOVIE) "1" else "2").addQueryParameter("guid", guid).build()
            read(text("GET", url, token)).items.firstOrNull()?.ratingKey
        } ?: throw ServerError.NotFound()
        text("PUT", lists.newBuilder().addPathSegments("actions/${if (isOn) "addToWatchlist" else "removeFromWatchlist"}").addQueryParameter("ratingKey", number).build(), token)
    }

    private fun wished(item: Item): Wished? {
        val kind = when (item.type) { "movie" -> Kind.MOVIE; "show" -> Kind.SERIES; else -> return null }
        // A picture of plex.tv itself would need the token in its address.
        return Wished(kind, item.title ?: return null, item.year, item.thumb?.takeIf { it.startsWith("https://") }?.let { Picture(it) }, Ids.of(item.guids.associate { it.id.substringBefore("://") to it.id.substringAfter("://") }))
    }
    private fun read(text: String): Box = try { PlexJson.decodeFromString<Answer>(text).box } catch (_: SerializationException) { throw PlexError.Unavailable() }

    private suspend fun text(method: String, url: HttpUrl, token: String): String = withContext(Dispatchers.IO) {
        val request = Request.Builder().url(url).method(method, if (method == "PUT") ByteArray(0).toRequestBody() else null).header("Accept", "application/json").header("X-Plex-Token", token)
        PlexRoute.names(device).forEach { (n, v) -> request.header(n, v) }
        try {
            http.newCall(request.build()).await().use { if (it.isSuccessful) it.body.string() else throw if (it.code == 401 || it.code == 403) ServerError.SignedOut() else PlexError.Unavailable() }
        } catch (_: IOException) { throw PlexError.Unavailable() } catch (_: ServerError.Unreachable) { throw PlexError.Unavailable() }
    }

    private companion object { const val PAGE = 100 }
}

/** "My list" of the person here: null while they have none, for want of a Plex account. */
class MyList(private val plex: PlexWatchlist, private val token: () -> String?) {
    private val _titles = MutableStateFlow<List<Wished>?>(null)
    val titles = _titles.asStateFlow()
    private var of: String? = null

    /** Reads it again. What is known stays when plex.tv does not answer. */
    suspend fun load() {
        val token = token()
        if (token != of) { of = token; _titles.value = null }
        if (token == null) return
        try { val all = plex.all(token); if (of == token) _titles.value = all } catch (e: CancellationException) { throw e } catch (_: Exception) {}
    }
    /** Someone else is here: neither the list nor an answer on its way is theirs. */
    fun forget() { of = null; _titles.value = null }
    fun has(title: Title): Boolean = _titles.value.orEmpty().any { TitleCopies.isSame(it.title, title) }

    /** Shown at once, and put back when plex.tv refuses. */
    suspend fun set(title: Title, isOn: Boolean) {
        val token = token() ?: return
        val before = _titles.value ?: return
        val others = before.filterNot { TitleCopies.isSame(it.title, title) }
        _titles.value = if (isOn) listOf(Wished(title.kind, title.name, title.year, title.poster, title.ids)) + others else others
        try { plex.set(title, isOn, token) } catch (e: Exception) { if (of == token) _titles.value = before; throw e }
    }

    companion object {
        /** Those the servers have, as the servers know them, and the others. */
        fun sorted(all: List<Wished>, entries: List<CatalogEntry>): Pair<List<Title>, List<Wished>> {
            val byKey = HashMap<String, Title>()
            for (entry in entries) for (key in TitleCopies.keys(entry.title.copy(ids = entry.ids))) byKey.putIfAbsent(key, entry.title)
            val owned = ArrayList<Title>(); val others = ArrayList<Wished>()
            for (one in all) TitleCopies.keys(one.title).firstNotNullOfOrNull(byKey::get)?.let { owned += it } ?: others.add(one)
            return owned to others
        }
    }
}
