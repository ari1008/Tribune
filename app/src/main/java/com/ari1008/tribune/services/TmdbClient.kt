// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.services

import com.ari1008.tribune.R
import com.ari1008.tribune.catalog.ListedProvider
import com.ari1008.tribune.catalog.ShowFacts
import com.ari1008.tribune.catalog.StreamingPlatform
import com.ari1008.tribune.catalog.TitleFacts
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.requests.SeerrTitle
import com.ari1008.tribune.requests.TitleKey
import java.util.Locale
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

    // What there is to discover. TMDB names a title in the person's language when it can.

    enum class Shelf(val path: String, val isFilm: Boolean, val title: Int) {
        FILMS("movie/popular", true, R.string.seerr_films), CINEMAS("movie/now_playing", true, R.string.tmdb_cinemas), UPCOMING("movie/upcoming", true, R.string.seerr_upcoming_films), BEST_FILMS("movie/top_rated", true, R.string.tmdb_best_films),
        SERIES("tv/popular", false, R.string.seerr_series), ON_AIR("tv/on_the_air", false, R.string.tmdb_on_air), BEST_SERIES("tv/top_rated", false, R.string.tmdb_best_series),
    }
    private val language get() = "language" to Locale.getDefault().toLanguageTag()

    suspend fun shelf(shelf: Shelf): List<SeerrTitle> = ask(shelf.path, language, "region" to Locale.getDefault().country.ifEmpty { "FR" }).read<Listed>(SnakeJson).results.map { it.title(shelf.isFilm) }
    /** The best known in any of [genres], by their numbers. */
    suspend fun inGenres(isFilm: Boolean, genres: List<Int>): List<SeerrTitle> =
        ask("discover/${if (isFilm) "movie" else "tv"}", language, "with_genres" to genres.joinToString("|"), "sort_by" to "popularity.desc", "vote_count.gte" to "200").read<Listed>(SnakeJson).results.map { it.title(isFilm) }
    /** The number of each genre, by its name in the person's language and in English: a server may have either. */
    suspend fun genres(isFilm: Boolean): Map<String, Int> = listOf(language, "language" to "en-US").distinct().flatMap { ask("genre/${if (isFilm) "movie" else "tv"}/list", it).read<Genres>(SnakeJson).genres }.associate { it.name.lowercase() to it.id }

    /** Who is in a title. [id] is TMDB's. */
    class Face(val id: Int, val name: String, val role: String?, val picture: Picture?)
    /** A title's page. [trailer] is its number on YouTube. */
    class Whole(val title: SeerrTitle, val score: Double?, val people: List<Face>, val trailer: String?, val similar: List<SeerrTitle>)
    suspend fun whole(key: TitleKey): Whole {
        val own = Locale.getDefault().language
        val one = ask(key.path, language, "append_to_response" to "credits,videos,recommendations", "include_video_language" to "$own,en,null").read<One>(SnakeJson)
        val videos = one.videos.results.filter { it.site == "YouTube" && it.type in setOf("Trailer", "Teaser") }
        return Whole(
            one.title(key.isFilm), one.voteAverage?.takeIf { it > 0 }, one.credits.cast.take(20).map { Face(it.id, it.name.orEmpty(), it.character?.ifBlank { null }, it.profilePath?.let(::face)) },
            videos.minByOrNull { (if (it.language == own) 0 else 2) + (if (it.type == "Trailer") 0 else 1) }?.key, one.recommendations.results.map { it.title(key.isFilm) },
        )
    }

    /** What someone played in or directed, the best known first; each title once. Talk shows and news are not their work. */
    suspend fun filmography(person: Int): List<SeerrTitle> {
        val all = ask("person/$person/combined_credits", language).read<Work>(SnakeJson)
        return (all.cast.filter { it.mediaType == "movie" || it.genreIds.none { g -> g in NOT_WORK } } + all.crew.filter { it.job == "Director" || it.job == "Creator" })
            .filter { it.mediaType == "movie" || it.mediaType == "tv" }.sortedByDescending { it.voteCount }.map { it.title(it.mediaType == "movie") }.distinctBy { it.key }
    }
    /** TMDB's number of someone a server only names. */
    suspend fun person(name: String): Int? = ask("search/person", "query" to name).read<Listed>(SnakeJson).results.firstOrNull { it.name.equals(name, ignoreCase = true) }?.id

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
    @Serializable private class Listed(val results: List<One> = emptyList())
    @Serializable private class Genres(val genres: List<Genre> = emptyList())
    @Serializable private class Genre(val id: Int, val name: String = "")
    @Serializable private class Work(val cast: List<One> = emptyList(), val crew: List<One> = emptyList())
    @Serializable private class Credits(val cast: List<Actor> = emptyList())
    @Serializable private class Actor(val id: Int, val name: String? = null, val character: String? = null, val profilePath: String? = null)
    @Serializable private class Videos(val results: List<Video> = emptyList())
    @Serializable private class Video(val key: String? = null, val site: String? = null, val type: String? = null, @SerialName("iso_639_1") val language: String? = null)
    @Serializable private class One(
        val id: Int, val mediaType: String? = null, val title: String? = null, val name: String? = null, val overview: String? = null, val posterPath: String? = null, val backdropPath: String? = null,
        val releaseDate: String? = null, val firstAirDate: String? = null, val runtime: Int? = null, val genres: List<Genre> = emptyList(), val genreIds: List<Int> = emptyList(), val job: String? = null,
        val voteAverage: Double? = null, val voteCount: Int = 0, val credits: Credits = Credits(), val videos: Videos = Videos(), val recommendations: Listed = Listed(),
    ) {
        fun title(isFilm: Boolean) = SeerrTitle(
            TitleKey(isFilm, id), (if (isFilm) title else name) ?: title ?: name.orEmpty(), (if (isFilm) releaseDate else firstAirDate)?.take(4)?.ifEmpty { null }, overview?.ifBlank { null },
            posterPath?.let { Picture("https://image.tmdb.org/t/p/w500$it") }, backdropPath?.let { Picture("https://image.tmdb.org/t/p/w1280$it") }, runtime?.takeIf { it > 0 }, genres.map { it.name },
        )
    }
    private fun face(path: String) = Picture("https://image.tmdb.org/t/p/w185$path")
    private companion object { /** Talk and news. */ val NOT_WORK = setOf(10767, 10763) }

    @Serializable private class Trends(val results: List<Trend> = emptyList())
    @Serializable private class Trend(val id: Int)
    @Serializable private class Offers(val flatrate: List<Provider> = emptyList(), val ads: List<Provider> = emptyList())
    @Serializable private class Providers(val results: List<Provider> = emptyList())
    @Serializable private class Provider(val providerName: String = "", val logoPath: String? = null, val displayPriority: Int = Int.MAX_VALUE)
}
