// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.services

import com.ari1008.tribune.catalog.ListedProvider
import com.ari1008.tribune.catalog.ShowFacts
import com.ari1008.tribune.catalog.StreamingPlatform
import com.ari1008.tribune.catalog.TitleFacts
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import okhttp3.Request

/** themoviedb.org with the person's own key: where titles stream, from JustWatch's data. */
class TmdbClient(private val key: String, private val http: ServiceHttp, private val api: String = "https://api.themoviedb.org/3") {
    /** Throws `WrongAccount` for a key TMDB does not know. */
    suspend fun check() { ask("authentication") }

    /**
     * The services that include the title in [region], with a subscription or with ads: renting and buying do not count.
     * One question says that of a series and whether it is over.
     */
    suspend fun facts(isFilm: Boolean, id: Int, region: String): TitleFacts = try {
        if (isFilm) TitleFacts(ask("movie/$id/watch/providers").read<Reply>(SnakeJson).platforms(region))
        else ask("tv/$id", "append_to_response" to "watch/providers").read<Show>(SnakeJson).let { show ->
            TitleFacts(show.providers.platforms(region), ShowFacts(ShowFacts.isEnded(show.status), show.type?.let { it == "Miniseries" }))
        }
    } catch (e: ServiceError.Http) {
        // TMDB took the title out: it streams nowhere.
        if (e.status == 404) TitleFacts(emptySet(), if (isFilm) null else ShowFacts()) else throw e
    }
    private fun Reply.platforms(region: String): Set<StreamingPlatform> {
        val names = results[region]?.let { it.flatrate + it.ads }.orEmpty().map { it.providerName }
        return StreamingPlatform.entries.filterTo(HashSet()) { platform -> names.any(platform::isProvider) }
    }

    /** The numbers of what is watched most this week. */
    suspend fun trending(isFilm: Boolean): List<Int> = ask("trending/${if (isFilm) "movie" else "tv"}/week").read<Trends>(SnakeJson).results.map { it.id }

    /** Every service TMDB knows, films' and series', in any country: a library can hold what is not sold here. */
    suspend fun providers(): List<ListedProvider> = listOf("movie", "tv").flatMap { kind -> ask("watch/providers/$kind").read<Providers>(SnakeJson).results }
        .mapNotNull { one -> one.logoPath?.let { ListedProvider(one.providerName, it, one.displayPriority) } }

    /** TMDB gives a short key and a long token; people paste either. */
    private suspend fun ask(path: String, vararg query: Pair<String, String>): ServiceHttp.Answer {
        val isToken = key.length > 40
        val url = ServiceHttp.url("$api/$path", "api_key" to key.takeIf { !isToken }, *query)
        return http.ask(Request.Builder().url(url).apply { if (isToken) header("Authorization", "Bearer $key") }.build()).checked()
    }

    @Serializable private class Reply(val results: Map<String, Offers> = emptyMap())
    @Serializable private class Show(val status: String? = null, val type: String? = null, @SerialName("watch/providers") val providers: Reply = Reply())
    @Serializable private class Trends(val results: List<Trend> = emptyList())
    @Serializable private class Trend(val id: Int)
    @Serializable private class Offers(val flatrate: List<Provider> = emptyList(), val ads: List<Provider> = emptyList())
    @Serializable private class Providers(val results: List<Provider> = emptyList())
    @Serializable private class Provider(val providerName: String = "", val logoPath: String? = null, val displayPriority: Int = Int.MAX_VALUE)
}
