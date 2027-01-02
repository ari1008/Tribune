// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** What a folder of the disk holds: another folder, or a title. */
data class Shelved(val id: String, val name: String, val title: Title?)
/** A list of films and episodes. A smart one is made of the server's rules: it can be read, not changed. */
data class VideoList(val id: String, val name: String, val picture: Picture?, val count: Int, val isSmart: Boolean = false)
/** A title's place in a list: the same one can be there twice. */
data class ListedTitle(val entry: String, val title: Title)

/** How a server arranges its titles besides its libraries: the folders of its disks, and the lists people made. */
interface ArrangedSource {
    /** Whether a library can be looked at folder by folder. */
    fun hasFolders(library: Library): Boolean
    /** Folders first. [folder] is null at the top. */
    suspend fun folder(library: Library, folder: String?, start: Int, limit: Int): Slice<Shelved>

    val canMakeLists: Boolean
    suspend fun lists(): List<VideoList>
    suspend fun inList(id: String): List<ListedTitle>
    /** A series or a season brings its episodes. */
    suspend fun addTo(list: String, title: String)
    suspend fun create(name: String, title: String)
    suspend fun remove(list: String, entry: String)
    /** [after] is the place before the one it goes to; null puts it first. [at] is that place's number. */
    suspend fun move(list: String, entry: String, after: String?, at: Int)
    suspend fun rename(list: String, name: String)
    suspend fun delete(list: String)
}

/** For a child, and for what has neither. */
object NothingArranged : ArrangedSource {
    override fun hasFolders(library: Library) = false
    override suspend fun folder(library: Library, folder: String?, start: Int, limit: Int) = Slice(emptyList<Shelved>(), 0)
    override val canMakeLists get() = false
    override suspend fun lists() = emptyList<VideoList>()
    override suspend fun inList(id: String) = emptyList<ListedTitle>()
    override suspend fun addTo(list: String, title: String) = throw ServerError.NotFound()
    override suspend fun create(name: String, title: String) = throw ServerError.NotFound()
    override suspend fun remove(list: String, entry: String) = throw ServerError.NotFound()
    override suspend fun move(list: String, entry: String, after: String?, at: Int) = throw ServerError.NotFound()
    override suspend fun rename(list: String, name: String) = throw ServerError.NotFound()
    override suspend fun delete(list: String) = throw ServerError.NotFound()
}

class EmbyArranged(private val server: EmbyServer) : ArrangedSource {
    private val client = server.client
    private val map = TitleMapper(client)
    private val isJellyfin = server.account.kind.speaksJellyfin
    private val user = "UserId" to server.account.userId

    /** Its films and series are arranged better than their folders are. */
    override fun hasFolders(library: Library) = library.kind == Kind.VIDEO
    override suspend fun folder(library: Library, folder: String?, start: Int, limit: Int): Slice<Shelved> {
        val all: ItemsResult = client.get(
            server.userItems, "ParentId" to (folder ?: library.id), "SortBy" to "IsFolder,SortName", "SortOrder" to "Ascending,Ascending", "StartIndex" to "$start", "Limit" to "$limit", "Fields" to EmbyServer.LISTED,
        )
        // A series or a season opens as itself; photos have their own pages.
        return Slice(all.items.filter { it.type != "Photo" }.map { Shelved(it.id, it.name, if (it.isFolder && it.type != "Series" && it.type != "Season") null else map.title(it)) }, all.totalRecordCount)
    }

    override val canMakeLists get() = server.account.kind != ServerKind.SILO
    private suspend fun listed(parent: String?): List<EmbyItem> = client.get<ItemsResult>(
        server.userItems, "ParentId" to parent, "IncludeItemTypes" to "Playlist", "Recursive" to "true", "SortBy" to "SortName", "Fields" to "ChildCount",
    ).items
    /** Emby does not say what a list holds: those of songs are the ones its music libraries show. */
    override suspend fun lists(): List<VideoList> {
        val all = listed(null)
        val songs = if (isJellyfin || all.isEmpty()) emptySet() else server.views().filter { it.collectionType == "music" }.flatMapTo(HashSet()) { view -> listed(view.id).map { it.id } }
        return all.filter { if (isJellyfin) it.mediaType != "Audio" else it.id !in songs }.map { VideoList(it.id, it.name, map.title(it).poster, it.childCount ?: 0) }
    }
    override suspend fun inList(id: String): List<ListedTitle> {
        val all = ArrayList<EmbyItem>()
        do { val page: ItemsResult = client.get("Playlists/$id/Items", user, "StartIndex" to "${all.size}", "Limit" to "200", "Fields" to EmbyServer.LISTED); all += page.items } while (page.items.isNotEmpty() && all.size < page.totalRecordCount)
        // Without the number of its place, Emby can neither move nor remove it.
        return all.filter { it.type != "Audio" }.mapNotNull { item -> (item.playlistItemId ?: item.id.takeIf { isJellyfin })?.let { ListedTitle(it, map.title(item)) } }
    }
    override suspend fun addTo(list: String, title: String) { client.send("POST", "Playlists/$list/Items", listOf("Ids" to title, user)); server.changed() }
    override suspend fun create(name: String, title: String) {
        if (isJellyfin) client.send("POST", "Playlists", body = EmbyJson.encodeToString(NewList(name, listOf(title), server.account.userId)))
        else client.send("POST", "Playlists", listOf("Name" to name, "MediaType" to "Video", "Ids" to title, user))
        server.changed()
    }
    override suspend fun remove(list: String, entry: String) { client.send("DELETE", "Playlists/$list/Items", listOf("EntryIds" to entry)); server.changed() }
    override suspend fun move(list: String, entry: String, after: String?, at: Int) { client.send("POST", "Playlists/$list/Items/$entry/Move/$at"); server.changed() }
    /** Emby has no way of its own for it, and wants the numbers of the item beside its name. */
    override suspend fun rename(list: String, name: String) {
        client.send("POST", if (isJellyfin) "Playlists/$list" else "Items/$list", body = if (isJellyfin) EmbyJson.encodeToString(Renamed(name)) else EmbyJson.encodeToString(RenamedItem(name)))
        server.changed()
    }
    override suspend fun delete(list: String) { client.send("DELETE", "Items/$list"); server.changed() }
}
@Serializable private class NewList(val name: String, val ids: List<String>, val userId: String, @kotlinx.serialization.EncodeDefault val mediaType: String = "Video")
@Serializable private class Renamed(val name: String)
@Serializable private class RenamedItem(val name: String, @kotlinx.serialization.EncodeDefault val providerIds: Map<String, String> = emptyMap())

class PlexArranged(private val server: PlexServer) : ArrangedSource {
    override fun hasFolders(library: Library) = library.kind == Kind.MOVIE || library.kind == Kind.SERIES || library.kind == Kind.VIDEO
    override suspend fun folder(library: Library, folder: String?, start: Int, limit: Int): Slice<Shelved> {
        val box = server.get("library/sections/${library.id}/folder", "parent" to folder, "X-Plex-Container-Start" to "$start", "X-Plex-Container-Size" to "$limit")
        // A folder has no number of its own: the address it opens has it.
        return Slice(box.items.mapNotNull { item ->
            val id = item.ratingKey
            if (id == null) parent(item.key)?.let { Shelved(it, item.title, null) } else PlexMapper.title(item)?.let { Shelved(id, item.title, it) }
        }, box.totalSize ?: box.items.size)
    }

    override val canMakeLists get() = true
    override suspend fun lists() = server.get("playlists", "playlistType" to "video", "sort" to "titleSort").items.map {
        VideoList(it.ratingKey.orEmpty(), it.title, PlexMapper.picture(it.composite ?: it.thumb), it.leafCount ?: 0, it.isSmart)
    }
    override suspend fun inList(id: String): List<ListedTitle> {
        val all = ArrayList<PlexItem>()
        do { val box = server.get("playlists/$id/items", "X-Plex-Container-Start" to "${all.size}", "X-Plex-Container-Size" to "200"); all += box.items } while (box.items.isNotEmpty() && all.size < (box.totalSize ?: 0))
        // A smart list gives no places.
        return all.mapIndexedNotNull { i, item -> PlexMapper.title(item)?.let { ListedTitle(item.playlistItemID ?: "$i:${it.id}", it) } }
    }
    private fun uri(title: String) = "uri" to "server://${server.account.serverId}/com.plexapp.plugins.library/library/metadata/$title"
    override suspend fun addTo(list: String, title: String) { server.send("PUT", "playlists/$list/items", uri(title)); server.changed() }
    override suspend fun create(name: String, title: String) { server.send("POST", "playlists", "type" to "video", "title" to name, "smart" to "0", uri(title)); server.changed() }
    override suspend fun remove(list: String, entry: String) { server.send("DELETE", "playlists/$list/items/$entry"); server.changed() }
    override suspend fun move(list: String, entry: String, after: String?, at: Int) { server.send("PUT", "playlists/$list/items/$entry/move", "after" to after); server.changed() }
    override suspend fun rename(list: String, name: String) { server.send("PUT", "playlists/$list", "title" to name); server.changed() }
    override suspend fun delete(list: String) { server.send("DELETE", "playlists/$list"); server.changed() }

    companion object { fun parent(key: String?): String? = key?.let { "http://plex/${it.removePrefix("/")}".toHttpUrlOrNull()?.queryParameter("parent") } }
}
