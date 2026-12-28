// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

/** A request and the title it asks for. */
class Requested(val request: SeerrRequest, val title: SeerrTitle)

/** A signed-in server that takes requests for films and series: a Seerr, or a Silo. Both answer in Seerr's words. */
interface RequestServer {
    /** The curated lists it has, in page order. */
    val shelves: List<SeerrClient.Shelf>
    suspend fun shelf(shelf: SeerrClient.Shelf): List<SeerrTitle>
    suspend fun search(text: String): List<SeerrTitle>
    suspend fun title(key: TitleKey): SeerrTitle
    /** What this person asked for, newest first. */
    suspend fun requested(user: Int): List<Requested>
    /** The same without their titles, and further back. */
    suspend fun latest(user: Int): List<SeerrRequest>
    /** Asks for a film, or for these seasons of a series. */
    suspend fun request(key: TitleKey, seasons: List<Int> = emptyList())
    suspend fun cancel(request: Long)
    suspend fun signOut()
}
