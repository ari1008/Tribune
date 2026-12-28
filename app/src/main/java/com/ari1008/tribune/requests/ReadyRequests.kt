// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.services.ServiceJson
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString

/**
 * Finds which of the person's own requests have arrived since the last look. No server sends this to the app, so the app
 * looks when it can, and calls [markTold] once it has shown the news.
 */
class ReadyRequests(
    /** Who may be told, and where they ask: null for a child, and without an account. */
    private val here: () -> Here?,
    private val isOn: () -> Boolean, private val read: (String) -> String?, private val write: (String, String?) -> Unit,
) {
    /** [key] is the person's place on this device. */
    data class Here(val account: SeerrAccount, val server: RequestServer, val key: String) {
        /** Request numbers mean something for one account only. */
        val name get() = "${account.address}#${account.userId}#${account.userName}"
    }

    @Serializable private data class Saved(val account: String, val told: Set<Long>, val isWaiting: Boolean)
    private fun saved(key: String): Saved? = read(key)?.let { runCatching { ServiceJson.decodeFromString<Saved>(it) }.getOrNull() }
    private fun keep(key: String, saved: Saved) = write(key, ServiceJson.encodeToString(saved))

    /** Whether something asked for has yet to arrive, as of the last look. */
    val isWaiting: Boolean get() = isOn() && here()?.let { saved(it.key)?.isWaiting } == true

    /** Turned on again, it starts afresh. */
    fun forget(key: String) = write(key, null)

    /** What has arrived and was not told yet. The first look at an account tells nothing, or every film it ever asked for would be news. */
    suspend fun check(): List<Requested> {
        if (!isOn()) return emptyList()
        val asking = here() ?: return emptyList()
        val requests = try { asking.server.latest(asking.account.userId) } catch (_: ServiceError) { return emptyList() }
        // Someone else may have come in while the server answered.
        if (!isStill(asking)) return emptyList()
        val own = requests.filter { it.requestedBy == null || it.requestedBy.id == asking.account.userId }
        val ready = own.filter { it.isReady }
        val told = saved(asking.key)?.takeIf { it.account == asking.name }?.told
        keep(asking.key, Saved(asking.name, told ?: ready.mapTo(HashSet()) { it.id }, own.any { it.isWaiting }))
        if (told == null) return emptyList()
        // Without its title there is nothing to say yet: the next look tries again.
        val news = ready.filter { it.id !in told }.mapNotNull { request -> try { Requested(request, asking.server.title(request.key)) } catch (_: ServiceError) { null } }
        return if (isStill(asking)) news else emptyList()
    }

    fun markTold(news: List<Requested>) {
        if (news.isEmpty()) return
        val asking = here() ?: return
        val saved = saved(asking.key)?.takeIf { it.account == asking.name } ?: return
        keep(asking.key, saved.copy(told = saved.told + news.map { it.request.id }))
    }

    private fun isStill(asking: Here) = isOn() && here().let { it != null && it.key == asking.key && it.account == asking.account }

    companion object {
        /** Past this many at once, one message counts them. */
        const val APART = 3
        /** What each message is about. */
        fun messages(news: List<Requested>): List<List<Requested>> = if (news.size > APART) listOf(news) else news.map(::listOf)
    }
}
