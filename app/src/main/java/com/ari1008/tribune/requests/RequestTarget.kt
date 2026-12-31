// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import com.ari1008.tribune.data.MediaServer
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * The server requests are made for: what it lacks can be asked for, even when another server has it. Until one is chosen,
 * only what no server has can be. The choice is the home's, and it may name a server that is not here: it then counts for nothing.
 */
class RequestTarget(saved: String?, private val save: (String?) -> Unit) {
    private val _id = MutableStateFlow(saved)
    /** The server's id; null for all of them together. */
    val id = _id.asStateFlow()

    fun choose(id: String?) { if (id != _id.value) { save(id); _id.value = id } }

    companion object {
        /** The chosen one among those of [server]: the same server can be there under several accounts. */
        fun among(server: MediaServer, id: String?): String? = id?.takeIf { server.parts.any { one -> one.account.serverId == it } }
    }
}
