// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import com.ari1008.tribune.R
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.services.ServiceHttp
import kotlinx.coroutines.delay
import okhttp3.FormBody
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody

/**
 * Lets another app, such as a Seerr, use someone's Plex account, as "Sign in with Plex" does on that app's own page. plex.tv
 * makes a token for it. This app's own is never handed over: it would stop working there at the next sign-out of Plex here.
 */
class PlexApproval(
    /** Follows no redirection, which would carry an account's token along. */ private val http: ServiceHttp, private val device: Device,
    private val service: HttpUrl = "https://plex.tv/api/v2/".toHttpUrl(), private val waitMs: Long = 3_000,
    /** Ten minutes: plex.tv keeps a code for fifteen. */ private val tries: Int = 200,
) {
    /** Who asks, as plex.tv lists it among the account's devices. */
    class Asker(val id: String, val name: String)

    /** The [account] signed in here approves by itself. [ask] shows the code for any other, and when plex.tv doesn't take that approval. */
    suspend fun grant(asker: Asker, account: String?, ask: (code: String) -> Unit): String {
        val pin: PlexPin = try { send("POST", "pins", asker, ByteArray(0).toRequestBody()).checked().read(PlexJson) }
            catch (_: ServiceError) { throw ServiceError.Explained(R.string.error_plex_unavailable) }
        if (account != null) try { approve(pin.code, account); token(asker, pin.id)?.let { return it } } catch (_: ServiceError) {}
        ask(pin.code)
        repeat(tries) {
            delay(waitMs)
            // The phone was on plex.tv's page, or the network blinked: ask again.
            try { token(asker, pin.id)?.let { return it } } catch (_: ServiceError.Unreachable) {} catch (e: ServiceError.Http) { if (e.status == 404) throw expired() }
        }
        throw expired()
    }
    private fun expired() = ServiceError.Explained(R.string.error_code_expired)

    /** As plex.tv/link does once the code is typed. */
    private suspend fun approve(code: String, account: String) {
        val request = Request.Builder().url(address("pins/link")).put(FormBody.Builder().add("code", code).build()).header("Accept", "application/json")
            .header("X-Plex-Client-Identifier", device.id).header("X-Plex-Product", "Plex SSO").header("X-Plex-Token", account)
        http.ask(request.build()).checked()
    }
    /** Null until someone approves. */
    private suspend fun token(asker: Asker, pin: Long): String? = send("GET", "pins/$pin", asker).checked().read<PlexPin>(PlexJson).authToken?.ifEmpty { null }

    private suspend fun send(method: String, path: String, asker: Asker, body: RequestBody? = null) = http.ask(
        Request.Builder().url(address(path)).method(method, body).header("Accept", "application/json")
            .header("X-Plex-Client-Identifier", asker.id).header("X-Plex-Product", asker.name).header("X-Plex-Device-Name", asker.name).build(),
    )
    private fun address(path: String) = service.newBuilder().addPathSegments(path).build()
}
