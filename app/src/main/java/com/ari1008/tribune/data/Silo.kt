// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.services.ServiceHttp
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.HttpUrl
import okhttp3.Request

/**
 * The two addresses of a Silo server (github.com/Silo-Server/silo-server): its own, with its pages and its API, and the one
 * for Jellyfin apps, where it says it is a Jellyfin. Only the first answers requests for films, only the second gives films.
 */
object Silo {
    private const val OWN = 8090
    private const val APPS = 8096
    const val API = "api/v2"

    enum class Side { OWN, APPS }

    /** Which of the two is at [address]; null for any other server. Silo's apps' address refuses its API in words of its own. */
    suspend fun side(address: HttpUrl, http: ServiceHttp): Side? = withTimeoutOrNull(GUESS_MS) {
        val answer = try { http.ask(Request.Builder().url("$API/system/identity" under address).header("Accept", "application/json").build()) } catch (_: ServiceError) { return@withTimeoutOrNull null }
        when {
            answer.status == 200 && "\"server_id\"" in answer.text -> Side.OWN
            answer.status == 404 && "jellyfin_compat_endpoint" in answer.text -> Side.APPS
            else -> null
        }
    }

    /** Where the other address is on a server installed as Silo's guide says. */
    fun forApps(own: HttpUrl): HttpUrl = own.newBuilder().port(APPS).encodedPath("/").build()
    /** Where Silo's own address may be when [typed] was given: there, at the root of its host, or on its usual port. */
    fun own(typed: HttpUrl): List<HttpUrl> = typed.newBuilder().encodedPath("/").build().let { root -> listOf(typed, root, root.newBuilder().port(OWN).build()).distinct() }

    infix fun String.under(address: HttpUrl): HttpUrl = address.newBuilder().addPathSegments(this).build().let { url ->
        // An address that ends with "/" has an empty last part.
        url.newBuilder().encodedPath(url.encodedPath.replace("//", "/")).build()
    }

    /** A port that answers nothing must not hold a sign-in for long. */
    private const val GUESS_MS = 8_000L
}
