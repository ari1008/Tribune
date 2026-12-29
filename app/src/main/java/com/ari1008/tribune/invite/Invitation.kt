// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.invite

import com.ari1008.tribune.data.ServerKind
import com.ari1008.tribune.tracking.TrackingApps
import com.ari1008.tribune.tracking.TrackingService
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okio.ByteString.Companion.decodeBase64
import okio.ByteString.Companion.encodeUtf8

/**
 * What the invitation's code says: which servers, and as whom. The same on iPhone and iPad. Whoever sees a code can read
 * it, so it never holds a password, a token, or the live TV subscription; and anyone can make one, so nothing in it is
 * believed or asked before the person signs in to that very server.
 */
data class Invitation(val name: String?, val servers: List<Server>, val clients: Map<TrackingService, String> = emptyMap()) {
    /** [url] and [user] are null for Plex alone, whose own site finds the server. */
    data class Server(val kind: ServerKind, val id: String, val name: String?, val url: HttpUrl? = null, val user: String? = null, /** The machine's name there, when only Tailscale reaches it. */ val tailscale: String? = null) {
        val title get() = name ?: kind.title
    }

    sealed interface Reading {
        data class Good(val invitation: Invitation) : Reading
        /** Made by an app that knows more than this one. */
        data object Newer : Reading
        data object NotOne : Reading
    }

    /** In this order, that of the letters, so that every app writes the same code. */
    @Serializable private data class Clients(val simkl: String? = null, val trakt: String? = null)
    @Serializable private data class Entry(val id: String? = null, val kind: String? = null, val name: String? = null, val tailscale: String? = null, val url: String? = null, val user: String? = null)
    @Serializable private data class Whole(val clients: Clients? = null, val name: String? = null, val servers: List<Entry> = emptyList(), @SerialName("v") val version: Int = 0)
    @Serializable private data class Version(@SerialName("v") val version: Int = 0)

    val link: String get() {
        val ids = Clients(clients[TrackingService.SIMKL], clients[TrackingService.TRAKT]).takeIf { it.simkl != null || it.trakt != null }
        val whole = Whole(ids, name, servers.map { Entry(it.id, it.kind.name.lowercase(), it.name, it.tailscale, it.url?.let(::written), it.user) }, VERSION)
        return START + json.encodeToString(Whole.serializer(), whole).encodeUtf8().base64Url().trimEnd('=')
    }

    companion object {
        private const val START = "rivulet://invite?d="
        private const val VERSION = 1
        private const val MOST = 10
        // Written without what is missing; the version is no default, or it would be left out too.
        private val json = Json { ignoreUnknownKeys = true; explicitNulls = false; isLenient = false; coerceInputValues = true; encodeDefaults = true }

        fun isOne(link: String) = link.trim().startsWith("rivulet://invite", ignoreCase = true)

        fun read(link: String): Reading {
            val text = link.trim()
            if (!isOne(text) || text.length > 16_000) return Reading.NotOne
            val query = text.substringAfter('?', "").substringBefore('#').split('&').firstOrNull { it.startsWith("d=") }?.drop(2)
            val said = query?.trimEnd('=')?.decodeBase64()?.utf8() ?: return Reading.NotOne
            // Alone first: a newer code may be unreadable further on.
            val version = runCatching { json.decodeFromString<Version>(said).version }.getOrNull() ?: return Reading.NotOne
            if (version > VERSION) return Reading.Newer
            val whole = runCatching { json.decodeFromString<Whole>(said) }.getOrNull()?.takeIf { version == VERSION } ?: return Reading.NotOne
            val servers = whole.servers.mapNotNull(::server).distinctBy { Triple(it.kind, it.id, it.user) }.take(MOST).ifEmpty { return Reading.NotOne }
            val clients = listOf(TrackingService.TRAKT to whole.clients?.trakt, TrackingService.SIMKL to whole.clients?.simkl).mapNotNull { (service, id) -> id?.takeIf(TrackingApps::isOne)?.let { service to it } }.toMap()
            return Reading.Good(Invitation(shown(whole.name), servers, clients))
        }

        private fun server(entry: Entry): Server? {
            val kind = ServerKind.entries.firstOrNull { it.name.lowercase() == entry.kind } ?: return null
            val id = entry.id?.takeIf { it.isNotBlank() && it.length <= 200 } ?: return null
            if (kind == ServerKind.PLEX) return Server(kind, id, shown(entry.name), tailscale = shown(entry.tailscale))
            return Server(kind, id, shown(entry.name), address(entry.url.orEmpty()) ?: return null, shown(entry.user) ?: return null, shown(entry.tailscale))
        }

        /** An address someone else can use, or null. What was written in it before the "@" could pass for the server's name. */
        fun address(typed: String): HttpUrl? = typed.trim().toHttpUrlOrNull()?.takeUnless { isThisDevice(it.host) }
            ?.newBuilder()?.username("")?.password("")?.query(null)?.fragment(null)?.build()
        private fun isThisDevice(host: String) = host == "localhost" || host.endsWith(".localhost") || host.startsWith("127.") || host == "0.0.0.0" || host == "::1" || host == "::"
        /** Only from the same Wi-Fi. */
        fun isAtHome(url: HttpUrl) = url.host.let { host ->
            host.startsWith("192.168.") || host.startsWith("10.") || Regex("172\\.(1[6-9]|2\\d|3[01])\\..*").matches(host) || host.endsWith(".local") || host.endsWith(".lan") || host.endsWith(".home") || '.' !in host && ':' !in host
        }
        /** As it is typed, without the last slash. */
        fun written(url: HttpUrl) = url.toString().trimEnd('/')

        /** Without what turns the text around or hides some of it. */
        private fun shown(text: String?): String? = text?.filterNot { it.isISOControl() || Character.getType(it).let { type -> type == Character.FORMAT.toInt() || type == Character.LINE_SEPARATOR.toInt() || type == Character.PARAGRAPH_SEPARATOR.toInt() } }?.trim()?.take(100)?.ifEmpty { null }
    }
}
