// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.data.GroupChoices
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.LibraryGroup
import com.ari1008.tribune.data.LibraryGroups
import com.ari1008.tribune.data.PlacedLibrary
import com.ari1008.tribune.services.ServiceJson
import kotlinx.serialization.encodeToString
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LibraryGroupsTest {
    private val big = "big"
    private val nas = "nas"
    private val plex = "plex"
    private val servers = listOf(big, nas, plex)

    private fun library(name: String, server: String, kind: Kind = Kind.MOVIE, id: String = name) = PlacedLibrary(server, id, Library("@$server:$id", name, kind))
    private fun arranged(all: List<PlacedLibrary>, choices: GroupChoices = GroupChoices(), silent: Set<String> = emptySet(), isChild: Boolean = false) =
        LibraryGroups.arranged(all.sortedBy { servers.indexOf(it.server) }, choices, silent, isChild)
    private fun names(group: LibraryGroup) = group.members.map { "${it.server}/${it.library.name}" }
    private fun joined(vararg all: PlacedLibrary, choices: GroupChoices = GroupChoices()) = arranged(all.toList(), choices).filter { it.isJoined }.map(::names)
    private fun together(vararg all: PlacedLibrary) = GroupChoices().placed(all.map { it.key }, "g")

    @Test fun theSameThingInTwoLanguagesJoins() {
        assertEquals(listOf(listOf("big/Movies", "nas/Films", "plex/Films Plex")), joined(library("Films", nas), library("Movies", big), library("Films Plex", plex)))
        assertEquals(1, joined(library("Séries", nas, Kind.SERIES), library("TV Shows", big, Kind.SERIES)).size)
        assertEquals(1, joined(library("Animé", nas, Kind.SERIES), library("Anime Series", big, Kind.SERIES)).size)
        assertEquals(1, joined(library("Films enfants", nas), library("Kids Movies", big)).size)
        assertEquals(1, joined(library("Films 4K", nas), library("Movies UHD", big)).size)
        assertEquals(1, joined(library("Soirée d'été", nas), library("soiree d'ete", big)).size)
    }

    @Test fun inDoubtTheyStayApart() {
        for ((a, b) in listOf(
            "Films" to "Anime", "Films" to "Films 4K", "Films" to "Films enfants", "Anime" to "Anime 4K", "Films" to "Films de Noël", "Films" to "Dessins animés",
            "Anime" to "Dessins animés", "Anime" to "Films animés", "Films de Noël" to "Films d'horreur", "Films" to "Documentaires", "Films" to "🎬", "Films" to "Plex",
        )) assertEquals("$a and $b", emptyList<List<String>>(), joined(library(a, nas), library(b, big)))
        assertEquals(emptyList<List<String>>(), joined(library("Anime", nas), library("Anime", big, Kind.SERIES)))
        // Two of the same name on one server were set apart there.
        assertEquals(emptyList<List<String>>(), joined(library("Films", nas, id = "1"), library("Films", nas, id = "2"), library("Movies", big)))
    }

    @Test fun eachLibraryIsInOneGroupTheJoinedFirst() {
        val all = listOf(library("Photos", nas, Kind.PHOTOS), library("Films", nas), library("Movies", big), library("Anime", nas))
        val groups = arranged(all)
        assertEquals(listOf(true, false, false), groups.map { it.isJoined })
        assertEquals(all.map { it.key }.sorted(), groups.flatMap { it.members }.map { it.key }.sorted())
        assertEquals(emptyList<List<String>>(), joined(library("Photos", nas, Kind.PHOTOS), library("Photos", big, Kind.PHOTOS)))
    }

    @Test fun theAutomaticIdDoesNotHangOnTheNames() {
        val a = arranged(listOf(library("Films", nas, id = "1"), library("Movies", big, id = "1")))[0].id
        val b = arranged(listOf(library("Cinéma", nas, id = "1"), library("Films", big, id = "1"), library("Films", plex)))[0].id
        assertEquals(a, b)
    }

    @Test fun aChoiceOutlivesNamesServersAndAbsences() {
        val films = library("Films", nas, id = "1")
        val anime = library("Anime", big, id = "2")
        val movies = library("Movies", big, id = "1")
        val choices = together(films, anime)
        assertEquals(listOf(listOf("big/Anime", "nas/Films")), joined(films, anime, movies, choices = choices))
        // Renamed on its server, and a server added.
        val renamed = library("Tout", nas, id = "1")
        assertEquals(setOf(listOf("big/Anime", "nas/Tout"), listOf("big/Movies", "plex/Films")), joined(renamed, anime, movies, library("Films", plex), choices = choices).toSet())
        // Off, then back.
        assertEquals(emptyList<List<String>>(), joined(films, movies, choices = choices))
        val off = arranged(listOf(films, movies), choices, silent = setOf(big))[0]
        assertEquals(listOf(films), off.members)
        assertEquals(listOf(big), off.absent)
        assertEquals(1, joined(films, anime, choices = choices).size)
    }

    @Test fun separatedStaysSeparated() {
        val films = library("Films", nas)
        val movies = library("Movies", big)
        val apart = GroupChoices().separating(films)
        assertEquals(listOf(listOf("big/Movies", "plex/Films")), joined(films, movies, library("Films", plex), choices = apart))
        assertEquals(1, joined(films, movies, choices = apart.placed(listOf(films.key), null)).size)
    }

    @Test fun twoKindsNeverShareAGroupWhateverWasSaved() {
        val films = library("Films", nas)
        val shows = library("Séries", big, Kind.SERIES)
        assertEquals(emptyList<List<String>>(), joined(films, shows, choices = together(films, shows)))
    }

    @Test fun aChildSeesNoNameAndNoLibraryOfOthers() {
        val films = library("Films", nas)
        val movies = library("Movies", big)
        val choices = together(films, movies).let { it.copy(places = it.places + ("plex/secret" to "g")) }.named(LibraryGroups.chosenId("g", Kind.MOVIE), "Interdit aux enfants")
        val seen = arranged(listOf(films, movies), choices, setOf(plex), isChild = true)
        assertEquals(listOf("Movies"), seen.map { it.title })
        assertEquals(emptyList<String>(), seen[0].absent)
        assertTrue(arranged(listOf(films), choices, setOf(big, plex), isChild = true).none { it.isJoined })
        assertEquals(listOf("Interdit aux enfants"), arranged(listOf(films, movies), choices).map { it.title })
    }

    @Test fun joinRenameSeparateAndBackToAutomatic() {
        val films = library("Films", nas)
        val movies = library("Movies", big)
        val anime = library("Anime", big)
        val all = listOf(films, movies, anime)
        var choices = GroupChoices()
        fun groups() = arranged(all, choices)
        choices = choices.renaming(groups()[0], "  Cinéma ")
        assertEquals("Cinéma", groups()[0].title)
        assertFalse("a name alone does not freeze what it holds", groups()[0].isChosen)
        choices = choices.joining(anime, groups()[0])
        assertEquals("the name follows", listOf("Cinéma"), groups().map { it.title })
        assertEquals(3, groups()[0].members.size)
        assertEquals(choices, ServiceJson.decodeFromString<GroupChoices>(ServiceJson.encodeToString(choices)))
        assertEquals("another kind changes nothing", choices, choices.joining(library("Séries", nas, Kind.SERIES), groups()[0]))
        choices = choices.separating(films)
        assertEquals(listOf(listOf("big/Movies", "big/Anime")), groups().filter { it.isJoined }.map(::names))
        assertEquals("a blank name gives the first one back", "Movies", arranged(all, choices.renaming(groups()[0], " "))[0].title)
        choices = choices.automatic(groups()[0])
        assertTrue("Films was set apart by hand", groups().none { it.isJoined })
        assertEquals("Movies", arranged(all)[0].title)
    }
}
