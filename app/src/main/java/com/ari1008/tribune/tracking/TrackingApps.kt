// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.tracking

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * The home's client ID for each service: typed once by whoever runs the app, then everyone signs in to an account of
 * their own with it. It names an app and opens nothing by itself.
 */
class TrackingApps(private val read: (String) -> String?, private val write: (String, String?) -> Unit, /** What an account connected before there was one for the home came with. */ earlier: (TrackingService) -> String?) {
    private val _ids = MutableStateFlow(TrackingService.entries.mapNotNull { service -> (read(key(service)) ?: earlier(service))?.let { service to it } }.toMap())
    val ids = _ids.asStateFlow()

    /** Only what a sign-in just worked with. */
    fun keep(service: TrackingService, id: String) {
        if (read(key(service)) != id) write(key(service), id)
        _ids.value += service to id
    }
    /** From an invitation: never in place of one there is. */
    fun offer(service: TrackingService, id: String) { if (service !in ids.value && isOne(id)) keep(service, id) }

    companion object {
        /** Not under the accounts' own names, which stay on their device. */
        fun key(service: TrackingService) = "trackingApp.${service.name}"
        fun isOne(id: String) = id.length in 8..200 && id.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it == '-' || it == '_' }
    }
}
