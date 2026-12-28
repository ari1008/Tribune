// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.catalog

import com.ari1008.tribune.data.Picture
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

/** A service as TMDB lists it, with the place of its logo. */
class ListedProvider(val name: String, val logo: String, val rank: Int)

/**
 * The logos of the streaming services, asked of TMDB once while the app runs. The app holds none of them: they belong
 * to the services. [source] is null while the person gave no key, and the names stand in.
 */
class PlatformLogos(private val source: () -> (suspend () -> List<ListedProvider>)?) {
    private val _logos = MutableStateFlow<Map<StreamingPlatform, Picture>>(emptyMap())
    val logos = _logos.asStateFlow()

    suspend fun load() {
        val ask = source() ?: run { _logos.value = emptyMap(); return }
        if (_logos.value.isNotEmpty()) return
        try { _logos.value = pick(ask()) } catch (e: CancellationException) { throw e } catch (_: Exception) {}
    }

    companion object {
        /** The service itself before its plans and its resellers: the shortest name, then the one TMDB puts first. */
        fun pick(listed: List<ListedProvider>): Map<StreamingPlatform, Picture> = StreamingPlatform.entries.mapNotNull { platform ->
            listed.filter { platform.isProvider(it.name) && it.logo.startsWith("/") }.minWithOrNull(compareBy({ it.name.length }, { it.rank }))
                ?.let { platform to Picture("https://image.tmdb.org/t/p/w185${it.logo}") }
        }.toMap()
    }
}
