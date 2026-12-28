// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.Vault
import com.ari1008.tribune.services.ServiceJson
import java.net.URI
import java.net.URISyntaxException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * Where the owner of a server takes requests when it is not in a Seerr: a Discord channel, or any web page. The first
 * person gives each server its link. An invitation can open a private place, so it is kept with the sign-ins and never shown whole.
 */
class RequestLinks(private val vault: Vault) {
    /** A server that takes its requests at a link. */
    data class Place(val server: String, val name: String, val link: String) { val isDiscord get() = isDiscord(link) }

    /** By the server's id. */
    private val _all = MutableStateFlow(vault.read(SAVED)?.let { runCatching { ServiceJson.decodeFromString<Map<String, String>>(it) }.getOrNull() }.orEmpty())
    val all = _all.asStateFlow()

    /** False when the text is no link. An empty one takes the link away. */
    fun set(server: String, typed: String): Boolean {
        val text = typed.trim()
        val link = if (text.isEmpty()) null else link(text) ?: return false
        val now = if (link == null) _all.value - server else _all.value + (server to link)
        if (now != _all.value) { vault.write(SAVED, if (now.isEmpty()) null else ServiceJson.encodeToString(now)); _all.value = now }
        return true
    }

    companion object {
        private const val SAVED = "requestLinks"
        private val SCHEMES = setOf("https", "http", "discord")

        /** Those of [servers] with a link, under the [name] each is shown by. */
        fun places(links: Map<String, String>, servers: List<Account>, name: (Account) -> String) = servers.distinctBy { it.serverId }.mapNotNull { one -> links[one.serverId]?.let { Place(one.serverId, name(one), it) } }

        /** A web page, or Discord's own kind of address. "discord.gg/abc" is taken as typed. */
        fun link(typed: String): String? {
            if (typed.any { it.isWhitespace() }) return null
            val text = if ("://" in typed) typed else "https://$typed"
            val address = try { URI(text) } catch (_: URISyntaxException) { return null }
            val scheme = address.scheme?.lowercase()
            return text.takeIf { scheme in SCHEMES && address.host != null && (scheme == "discord" || '.' in address.host) }
        }
        fun host(link: String): String = runCatching { URI(link).host }.getOrNull().orEmpty().lowercase()
        fun isDiscord(link: String) = link.startsWith("discord:", ignoreCase = true) || host(link).let { host -> listOf("discord.gg", "discord.com", "discordapp.com").any { host == it || host.endsWith(".$it") } }

        /** What to paste in the channel: the title, its year and its page on TMDB. */
        fun message(title: SeerrTitle) = listOfNotNull(title.name, title.year?.let { "($it)" }).joinToString(" ") + "\nhttps://www.themoviedb.org/${if (title.key.isFilm) "movie" else "tv"}/${title.key.tmdb}"
    }
}
