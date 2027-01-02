// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.services.ServiceHttp
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** Looks for a Seerr on the machines already known, at its usual port. Only asks what Seerr tells anyone, and never outside the home. */
object SeerrFinder {
    private const val PORT = 5055
    private val PLEX = Regex("""(\d{1,3})-(\d{1,3})-(\d{1,3})-(\d{1,3})\.[0-9a-f]+\.plex\.direct""")

    fun hosts(servers: List<String>, machines: List<String>): List<String> =
        (servers.mapNotNull { it.toHttpUrlOrNull()?.host?.let { host -> PLEX.matchEntire(host)?.destructured?.toList()?.joinToString(".") ?: host } } + machines).distinct().filter(::isPrivate).take(6)

    /** At home, on Tailscale, or a name only the home network knows. */
    internal fun isPrivate(host: String): Boolean {
        if (host.endsWith(".ts.net") || host.endsWith(".local") || host.endsWith(".lan") || host.endsWith(".home")) return true
        val parts = host.split('.').map { it.toIntOrNull() ?: return '.' !in host && ':' !in host && host != "localhost" }
        if (parts.size != 4) return false
        val (a, b) = parts
        return a == 10 || a == 192 && b == 168 || a == 172 && b in 16..31 || a == 100 && b in 64..127
    }

    /** The first of [hosts], in their order, where one answers. */
    suspend fun find(hosts: List<String>, http: ServiceHttp): SeerrClient.Server? = coroutineScope {
        hosts.map { host -> async { try { SeerrClient("http://$host:$PORT", null, http).info() } catch (_: ServiceError) { null } } }.firstNotNullOfOrNull { it.await() }
    }
}
