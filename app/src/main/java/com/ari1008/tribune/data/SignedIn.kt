// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import kotlinx.serialization.Serializable

/** Names the server and the account on it. */
val Account.owner get() = "$serverId|$userId"

/**
 * The servers signed in to, in that order. The ids of [plain], the first there ever was, are used as they are, so that
 * what was downloaded before there could be several is still found. It keeps that place even once signed out.
 */
@Serializable
data class SignedIn(val accounts: List<Account> = emptyList(), val plain: String? = null, /** The server whose copy plays when several have a title. */ val first: String? = null) {
    /** Signing in again to a server takes the place of the old sign-in. */
    fun with(account: Account) = copy(accounts = if (accounts.any { it.owner == account.owner }) accounts.map { if (it.owner == account.owner) account else it } else accounts + account, plain = plain ?: account.owner)
    fun without(owner: String) = copy(accounts = accounts.filter { it.owner != owner })
    /** One that moved, unless it was signed out meanwhile. */
    fun updated(account: Account) = copy(accounts = accounts.map { if (it.owner == account.owner) account else it })
    /** The servers as one person has them, the preferred one first: with their own user where they have one, and only those [given] to a child. One where they are [linked] to an account this device has no sign-in for stays out: never the first person's in its place. */
    fun seenBy(own: List<Account>, given: Set<String>? = null, linked: Set<String> = emptySet()): List<Account> = accounts.filter { given == null || it.serverId in given }.filter { home -> home.serverId !in linked || own.any { it.serverId == home.serverId } }
        .map { home -> own.firstOrNull { it.serverId == home.serverId } ?: home }.distinctBy { it.owner }.sortedBy { it.serverId != first }
    fun tag(owner: String): ServerTag? = if (owner == plain) null else ServerTag.of(owner)
}
