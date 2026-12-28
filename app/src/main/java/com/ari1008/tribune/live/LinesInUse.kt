// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import kotlinx.coroutines.delay

/** How many streams of the subscription play now, on every device, and how many may. */
data class LinesInUse(val open: Int, val limit: Int) {
    val isFull get() = limit in 1..open

    companion object {
        /** What the subscription allows, when every stream of it is in use. A panel can still count one closed a moment ago, so a full line is asked again. */
        suspend fun full(settlingMs: Long = 2_000, ask: suspend () -> LinesInUse?): Int? {
            if (ask()?.isFull != true) return null
            delay(settlingMs)
            return ask()?.takeIf { it.isFull }?.limit
        }
    }
}
