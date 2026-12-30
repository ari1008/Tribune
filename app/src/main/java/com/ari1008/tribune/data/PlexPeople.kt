// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The Plex accounts of the people at home, beside the one the app is signed in with: in a Plex Home or not, each opens the
 * servers of the home with their own. The rules are those of Docs/PLEX_PEOPLE_FORMAT.md, which the iPhone app follows too.
 */
class PlexPeople(private val plex: PlexSignIn, /** plex.tv is not waited for longer than this before a page. */ private val patienceMs: Long = 8_000) {
    /**
     * The account that approved the code, on [server] and on the other Plex servers of the [home] that it has too: one code
     * is enough for all of them. [known] are the accounts someone here uses already, whose sign-in must outlive a failure.
     */
    suspend fun link(token: String, server: String, home: List<Account>, known: Set<String>): List<Account> {
        val me = plex.me(token)
        val servers = home.filter { it.kind == ServerKind.PLEX }
        // The token is left alone: plex.tv may have given the very one the app is signed in with.
        if (servers.any { it.userId == me.uuid }) throw PlexError.HomeAccount(me.name)
        try {
            // By their identifier: a name can be anyone's.
            val theirs = plex.servers(token).associateBy { it.clientIdentifier }
            if (server !in theirs) throw PlexError.NoAccess(me.name, servers.firstOrNull { it.serverId == server }?.serverName ?: "Plex")
            return servers.distinctBy { it.serverId }.mapNotNull { one -> theirs[one.serverId]?.let { plex.account(it, token, me, one.serverUrl) } }
        } catch (e: Exception) {
            if (me.uuid !in known) withContext(NonCancellable) { plex.signOut(token) }
            throw e
        }
    }

    /**
     * [theirs] as plex.tv knows it now: the token of a server can change. Null when plex.tv no longer takes the account; as
     * it was when plex.tv does not answer, for the server still knows the token it gave last.
     */
    suspend fun renewed(theirs: Account): Account? {
        val token = theirs.plexToken ?: return null
        val servers = try { withTimeoutOrNull(patienceMs) { plex.servers(token) } } catch (_: ServerError.SignedOut) { return null } catch (_: PlexError) { null } catch (_: ServerError) { null } ?: return theirs
        val server = servers.firstOrNull { it.clientIdentifier == theirs.serverId } ?: throw PlexError.NoAccess(theirs.userName, theirs.serverName)
        return theirs.copy(token = server.accessToken!!)
    }
}
