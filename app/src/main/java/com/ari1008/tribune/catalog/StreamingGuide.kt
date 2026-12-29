// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.catalog

import com.ari1008.tribune.services.ServiceJson
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable

/** What TMDB says of a title. [show] is null for a film. */
class TitleFacts(val platforms: Set<StreamingPlatform>, val show: ShowFacts? = null)
/** Asks what TMDB says of one title. */
fun interface FactSource { suspend fun facts(isFilm: Boolean, tmdb: Int): TitleFacts }

/**
 * Where the libraries' titles stream in one country, and whether a series is over. The source answers for one title at a time, so the answers are kept
 * on the device and only the missing and old ones are asked. [source] is null while the person gave no key.
 */
class StreamingGuide(private val file: File, private val scope: CoroutineScope, private val now: () -> Long = System::currentTimeMillis, private val source: () -> FactSource?) {
    @Serializable private class Answer(val platforms: Set<StreamingPlatform>, val at: Long, /** Came later: a series kept without it is asked again. */ val show: ShowFacts? = null)

    private var answers: Map<String, Answer>? = null
    private var updating: Job? = null
    val isAvailable get() = source() != null

    /** By [key]; an empty set streams nowhere. */
    suspend fun platforms(): Map<String, Set<StreamingPlatform>> = if (isAvailable) load().mapValues { it.value.platforms } else emptyMap()

    /** What TMDB says of each series, by [key]. */
    suspend fun shows(): Map<String, ShowFacts> = if (isAvailable) buildMap { for ((key, answer) in load()) answer.show?.let { put(key, it) } } else emptyMap()

    /** Asks for the titles not known yet, then the old ones, in the order given. One update runs at a time. */
    fun update(entries: List<CatalogEntry>, onChange: () -> Unit) {
        val source = source() ?: return
        if (updating?.isActive == true) return
        updating = scope.launch { fetch(entries, source, onChange) }
    }
    suspend fun waitForUpdate() { updating?.join() }

    private suspend fun fetch(entries: List<CatalogEntry>, source: FactSource, onChange: () -> Unit) {
        val known = HashMap(load())
        val unique = withContext(Dispatchers.Default) { entries.filter { key(it) != null }.distinctBy { key(it) } }
        val (new, answered) = unique.partition { e -> known[key(e)].let { it == null || !e.isFilm && it.show == null } }
        val wanted = new + answered.filter { now() - known.getValue(key(it)!!).at > MAX_AGE }
        var savedAt = 0L
        var isUnsaved = false
        suspend fun save() {
            if (!isUnsaved) return
            val copy = HashMap(known)
            answers = copy
            withContext(Dispatchers.IO) { runCatching { writeWhole(file) { it.write(ServiceJson.encodeToString<Map<String, Answer>>(copy).toByteArray()) } } }
            onChange()
            savedAt = now(); isUnsaved = false
        }
        for (batch in wanted.chunked(BATCH)) {
            val gate = Semaphore(AT_ONCE)
            val found = coroutineScope {
                batch.map { entry -> async { gate.withPermit { try { source.facts(entry.isFilm, entry.ids.tmdb!!).let { key(entry)!! to Answer(it.platforms, now(), it.show) } } catch (e: CancellationException) { throw e } catch (_: Exception) { null } } } }.awaitAll().filterNotNull()
            }
            known += found
            isUnsaved = isUnsaved || found.isNotEmpty()
            // Each save sorts the collections again.
            if (now() - savedAt >= SAVE_EVERY) save()
            // Offline, a refused key or too many questions: the rest waits for the next time.
            if (found.size * 2 < batch.size) break
        }
        save()
    }

    private suspend fun load(): Map<String, Answer> = answers ?: withContext(Dispatchers.IO) {
        runCatching { ServiceJson.decodeFromString<Map<String, Answer>>(file.readText()) }.getOrDefault(emptyMap())
    }.also { if (answers == null) answers = it }

    companion object {
        /** Services drop and add titles every month: a week late is close enough. */
        private const val MAX_AGE = 7 * 24 * 3_600_000L
        private const val AT_ONCE = 4
        private const val BATCH = 100
        private const val SAVE_EVERY = 10_000L
        /** Null without a number the source knows the title by. */
        fun key(entry: CatalogEntry): String? = entry.ids.tmdb?.let { "${if (entry.isFilm) "movie" else "tv"}/$it" }
    }
}
