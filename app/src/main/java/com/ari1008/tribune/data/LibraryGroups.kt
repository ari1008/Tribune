// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import android.content.SharedPreferences
import androidx.core.content.edit
import com.ari1008.tribune.live.plain
import com.ari1008.tribune.services.ServiceJson
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import java.text.Normalizer
import java.util.UUID

/** A library with what tells it from all others for good: [key] is its server's lasting id, then its own id there. */
data class PlacedLibrary(val server: String, val id: String, val library: Library) {
    val key get() = "$server/$id"
}

/** One library as the app lists it: a server's own, or several of different servers shown as one. Made on the device each time; no server knows of it. */
data class LibraryGroup(
    val id: String, val title: String, val kind: Kind, /** The preferred server's first. */ val members: List<PlacedLibrary>,
    /** Made or changed by hand, so never touched by the names of the libraries. */ val isChosen: Boolean,
    val isNamed: Boolean = false, /** Servers that do not answer and hold a library of this group. */ val absent: List<String> = emptyList(),
) {
    val isJoined get() = members.size > 1 || absent.isNotEmpty()
}

/** Which libraries stand together, as chosen by hand: the group of each by [PlacedLibrary.key], and the names typed by group. One not named here goes by its name. */
@Serializable
data class GroupChoices(val places: Map<String, String> = emptyMap(), val names: Map<String, String> = emptyMap()) {
    val isEmpty get() = places.isEmpty() && names.isEmpty()
    fun placed(keys: List<String>, group: String?) = copy(places = if (group == null) places - keys.toSet() else places + keys.associateWith { group })
    fun named(group: String, name: String?) = copy(names = if (name == null) names - group else names + (group to name))
    fun membersOf(group: String): List<String> = places.filterValues { it == group }.keys.sorted()

    // By hand

    /** Puts [library] with those of [group]. Nothing happens between two kinds. A group made by the names becomes one made by hand. */
    fun joining(library: PlacedLibrary, group: LibraryGroup): GroupChoices {
        if (library.library.kind != group.kind || !LibraryGroups.canJoin(library.library)) return this
        val isMade = group.isChosen && group.isJoined
        val place = if (isMade) LibraryGroups.placeOf(group.id) else UUID.randomUUID().toString()
        val joined = placed((group.members + library).map { it.key }, place)
        return if (isMade || !group.isNamed) joined else joined.named(group.id, null).named(LibraryGroups.chosenId(place, group.kind), group.title)
    }
    /** Leaves [library] by itself, whatever its name. */
    fun separating(library: PlacedLibrary) = placed(listOf(library.key), ALONE)
    /** A blank name gives the group the name of its first library back. */
    fun renaming(group: LibraryGroup, name: String): GroupChoices = name.trim().let { if (it == group.title) this else named(group.id, it.ifEmpty { null }) }
    /** Lets the names decide again for this group, the libraries not listed now included. */
    fun automatic(group: LibraryGroup): GroupChoices {
        val away = if (group.isChosen && group.isJoined) membersOf(LibraryGroups.placeOf(group.id)) else emptyList()
        return placed(group.members.map { it.key } + away, null).named(group.id, null)
    }

    companion object { /** The place of a library that stays by itself. */ const val ALONE = "alone" }
}

object LibraryGroups {
    private const val CHOSEN = "chosen|"
    private const val AUTOMATIC = "auto|"
    /** Films with films, series with series. The others have nothing to tell their titles by. */
    fun canJoin(library: Library) = library.kind == Kind.MOVIE || library.kind == Kind.SERIES
    fun isGroup(id: String) = id.startsWith(CHOSEN) || id.startsWith(AUTOMATIC)
    fun chosenId(place: String, kind: Kind) = "$CHOSEN$kind|$place"
    fun placeOf(id: String) = id.split('|', limit = 3).last()

    /** Who stands with whom by [LibraryGroup.id], those left with a single library included. */
    fun gathered(libraries: List<PlacedLibrary>, choices: GroupChoices): Map<String, List<PlacedLibrary>> {
        val groups = LinkedHashMap<String, MutableList<PlacedLibrary>>()
        val undecided = LinkedHashMap<String, MutableList<PlacedLibrary>>()
        for (one in libraries) if (canJoin(one.library)) {
            when (val place = choices.places[one.key]) {
                GroupChoices.ALONE -> Unit
                null -> LibraryNaming.meaning(one.library.name, one.library.kind)?.let { undecided.getOrPut("$AUTOMATIC${one.library.kind}|$it") { ArrayList() }.add(one) }
                // By kind too: a group never holds two, whatever was saved.
                else -> groups.getOrPut(chosenId(place, one.library.kind)) { ArrayList() }.add(one)
            }
        }
        // Two of the same name on one server were kept apart there for a reason.
        for ((id, found) in undecided) found.filter { one -> found.count { it.server == one.server } == 1 }.let { if (it.isNotEmpty()) groups[id] = it.toMutableList() }
        return groups
    }

    /**
     * [libraries], given in the order of the servers, each in exactly one group, those shown as one first. [silent] are the
     * servers that do not answer: a group is not undone by one being off. For a child only what they are given counts: no
     * name typed by someone else, no word of a library that is not theirs.
     */
    fun arranged(libraries: List<PlacedLibrary>, choices: GroupChoices, silent: Set<String> = emptySet(), isChild: Boolean = false): List<LibraryGroup> {
        val groups = gathered(libraries, choices)
        val joined = groups.map { (id, members) ->
            val isChosen = id.startsWith(CHOSEN)
            val known = if (isChosen && !isChild) choices.membersOf(placeOf(id)) else emptyList()
            val absent = (known - members.map { it.key }.toSet()).map { it.substringBeforeLast('/') }.filter { it in silent }.distinct()
            val name = if (isChild) null else choices.names[id]
            LibraryGroup(id, name ?: members[0].library.name, members[0].library.kind, members, isChosen, name != null, absent)
        }.filter { it.isJoined }.sortedWith(compareBy({ it.kind != Kind.MOVIE }, { plain(it.title) }))
        val taken = joined.flatMapTo(HashSet()) { group -> group.members.map { it.key } }
        return joined + libraries.filter { it.key !in taken }.map { LibraryGroup("library|${it.key}", it.library.name, it.library.kind, listOf(it), isChosen = it.key in choices.places) }
    }
}

/**
 * What a library's name says it holds, so "Films" and "Movies" are the same thing and "Anime" is not. A word that is not
 * known makes the whole name count: then only the very same name is the same thing.
 */
object LibraryNaming {
    /** The words for everything of a kind, and those that say nothing. */
    private val general = mapOf(
        Kind.MOVIE to setOf("film", "films", "movie", "movies", "cinema"),
        Kind.SERIES to setOf("serie", "series", "show", "shows", "tv", "television", "tele"),
    )
    private val empty = setOf("my", "mes", "nos", "our", "all", "the", "les", "la", "le", "tous", "toutes", "de", "des", "pour", "for", "plex", "emby", "jellyfin", "silo", "nas")
    private val special = mapOf(
        "anime" to listOf("anime", "animes", "japanimation"), "kids" to listOf("kids", "kid", "children", "enfant", "enfants", "jeunesse"),
        "4k" to listOf("4k", "uhd", "2160p"), "documentary" to listOf("documentary", "documentaries", "documentaire", "documentaires", "docs"),
    ).flatMap { (meaning, words) -> words.map { it to meaning } }.toMap()
    private val between = Regex("[^\\p{L}\\p{N}]+")

    /** Two libraries of one kind hold the same thing when this is equal. Null when the name says nothing. */
    fun meaning(title: String, kind: Kind): String? {
        val words = plain(title).split(between).filter { it.isNotEmpty() }
        if (words.isEmpty()) return null
        val whole = "=" + words.joinToString(" ")
        val general = general[kind].orEmpty()
        val telling = words.filter { it !in empty && it !in general }
        if (telling.isEmpty()) return if (words.any { it in general }) "all" else whole
        // "Films animés" can be cartoons as well as anime.
        val isDoubtful = words.size > 1 && Normalizer.normalize(title, Normalizer.Form.NFC).lowercase().contains("animé")
        val known = telling.mapNotNull { special[it] }
        return if (known.size < telling.size || isDoubtful) whole else known.toSortedSet().joinToString("+")
    }
}

/** The home's choices, kept on the device: who sets up the home decides for all. */
class GroupStore(private val saved: SharedPreferences) {
    private val _choices = MutableStateFlow(saved.getString("groups", null)?.let { runCatching { ServiceJson.decodeFromString<GroupChoices>(it) }.getOrNull() } ?: GroupChoices())
    val choices = _choices.asStateFlow()
    fun change(to: GroupChoices) {
        _choices.value = to
        saved.edit { if (to.isEmpty) remove("groups") else putString("groups", ServiceJson.encodeToString(to)) }
    }
}
