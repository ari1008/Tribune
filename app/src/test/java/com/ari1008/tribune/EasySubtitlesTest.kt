package com.ari1008.tribune

import com.ari1008.tribune.data.Identity
import com.ari1008.tribune.player.SubtitleChoice
import com.ari1008.tribune.player.Track
import com.ari1008.tribune.subtitles.OnlineSubtitle
import com.ari1008.tribune.subtitles.RankedSubtitle.Match
import com.ari1008.tribune.subtitles.SubtitleError
import com.ari1008.tribune.subtitles.SubtitleQuery
import com.ari1008.tribune.subtitles.SubtitleSearch
import com.ari1008.tribune.subtitles.SubtitleSearch.Outcome
import com.ari1008.tribune.subtitles.SubtitleService
import com.ari1008.tribune.subtitles.SubtitleSource
import com.ari1008.tribune.subtitles.SubtitleTaste.Mode
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class EasySubtitlesTest {
    @Test fun theyAreWantedAsThePersonSaid() {
        assertNull(SubtitleChoice.wants(Mode.SERVER, null, "eng", "fr"))
        assertEquals(true, SubtitleChoice.wants(Mode.ALWAYS, null, "fre", "fr"))
        assertEquals(true, SubtitleChoice.wants(Mode.FOREIGN, null, "eng", "fr"))
        assertEquals(false, SubtitleChoice.wants(Mode.FOREIGN, null, "fre", "fr"))
        assertNull(SubtitleChoice.wants(Mode.FOREIGN, null, "und", "fr")); assertNull(SubtitleChoice.wants(Mode.FOREIGN, null, null, "fr"))
        // The button of the player counts first.
        assertEquals(false, SubtitleChoice.wants(Mode.ALWAYS, false, "eng", "fr")); assertEquals(true, SubtitleChoice.wants(Mode.SERVER, true, "fre", "fr"))
    }

    @Test fun theWholeDialogueInTheRightLanguageIsPicked() {
        val forced = Track(3, "Français forcé", "fre", isForced = true)
        val drawn = Track(4, "Français", "fra", isText = false)
        val hearing = Track(5, "Français SDH", "fr", isForHardOfHearing = true)
        val words = Track(6, "Français", "fre")
        val english = Track(7, "English", "eng")
        assertEquals(6, SubtitleChoice.best(listOf(forced, drawn, hearing, words, english), "fr"))
        assertEquals(5, SubtitleChoice.best(listOf(forced, drawn, hearing, english), "fr"))
        assertEquals(4, SubtitleChoice.best(listOf(forced, drawn, english), "fr"))
        assertNull(SubtitleChoice.best(listOf(forced, english), "fr"))
        assertEquals(3, SubtitleChoice.forced(listOf(english, forced), "fr"))
        // The server's pick is kept when it will do.
        assertEquals(5, SubtitleChoice.best(listOf(hearing, words), "fr", usual = 5)); assertEquals(6, SubtitleChoice.best(listOf(words, english), "fr", usual = 7))
        assertEquals(8, SubtitleChoice.nameless(listOf(english, Track(8, null, "und"))))
    }

    @Test fun aNameSaysWhatTheFileForgot() {
        assertTrue(SubtitleChoice.saysForced("Français (forcé)")); assertTrue(SubtitleChoice.saysForced(null, "French FORCED"))
        assertFalse(SubtitleChoice.saysForced("Reinforced", null))
        assertTrue(SubtitleChoice.saysForHardOfHearing("English [SDH]")); assertFalse(SubtitleChoice.saysForHardOfHearing("Accents"))
    }

    // Looking online by itself

    private val film = Identity("Dune", 2021, fileName = "Dune.2021.1080p.BluRay.x264-SPARKS.mkv")
    private fun found(id: String, release: String, language: String = "fr") = OnlineSubtitle(SubtitleService.SUBDL, id, language, listOf(release))
    private inner class Shelf(val all: List<OnlineSubtitle>, val broken: Set<String> = emptySet(), val gate: CompletableDeferred<Unit>? = null) : SubtitleSource {
        override val service = SubtitleService.SUBDL
        override suspend fun search(query: SubtitleQuery): List<OnlineSubtitle> { gate?.await(); return all.filter { it.language in query.languages } }
        override suspend fun download(subtitle: OnlineSubtitle) = if (subtitle.fileId in broken) throw SubtitleError.Http(500) else "1\n00:00:01,000 --> 00:00:02,000\nx\n".toByteArray()
    }
    private val given = ArrayList<String>()
    private fun CoroutineScope.search(shelf: SubtitleSource?) = SubtitleSearch(this, listOf("fr", "en"), { listOfNotNull(shelf) }, { SubtitleQuery(film, null, it) }, { _, from, _ -> given += from.fileId }, { given.lastOrNull()?.let { "SUBDL:$it" } })
    private suspend fun SubtitleSearch.outcome(language: String = "fr", inTime: Boolean = false): Outcome {
        val answer = CompletableDeferred<Outcome>()
        bring(language, { !inTime || it.match != Match.OTHER_RELEASE }) { answer.complete(it) }
        return answer.await().also { yield() }
    }

    @Test fun oneLookFindsTheBestThenTheNext() = runBlocking {
        val search = search(Shelf(listOf(found("web", "Dune.2021.1080p.WEB-DL.x264-NTb"), found("same", "Dune.2021.1080p.BluRay.x264-SPARKS"), found("odd", "Dune.2021.720p.BluRay.x264-YIFY")), broken = setOf("odd")))
        assertEquals(Outcome.FOUND, search.outcome()); assertEquals(listOf("same"), given)
        assertFalse(search.isBringing)
        // A broken one is passed over.
        assertEquals(Outcome.FOUND, search.outcome()); assertEquals(listOf("same", "web"), given)
        assertEquals(Outcome.NOTHING, search.outcome())
    }

    @Test fun theOneOnScreenIsNotTheNextOne() = runBlocking {
        given += "same" // Kept from another day.
        val search = search(Shelf(listOf(found("same", "Dune.2021.1080p.BluRay.x264-SPARKS"), found("disc", "Dune.2021.720p.BluRay.x264-YIFY"))))
        assertEquals(Outcome.FOUND, search.outcome()); assertEquals("disc", given.last())
    }

    @Test fun aloneItOnlyTakesOneThatShouldBeInTime() = runBlocking {
        val search = search(Shelf(listOf(found("web", "Dune.2021.1080p.WEB-DL.x264-NTb"))))
        assertEquals(Outcome.NOTHING, search.outcome(inTime = true)); assertTrue(given.isEmpty())
        assertEquals(Outcome.FOUND, search.outcome())
    }

    @Test fun anotherLanguageIsAskedAgain() = runBlocking {
        val search = search(Shelf(listOf(found("fr", "Dune.2021"), found("it", "Dune.2021", "it"))))
        assertEquals(Outcome.FOUND, search.outcome("it")); assertEquals(listOf("it"), given); assertEquals("it", search.languages.first())
    }

    @Test fun whyNothingCameIsKnown() = runBlocking {
        assertEquals(Outcome.NO_SOURCE, search(null).outcome())
        assertEquals(Outcome.FAILED, search(object : SubtitleSource {
            override val service = SubtitleService.SUBDL
            override suspend fun search(query: SubtitleQuery): List<OnlineSubtitle> = throw SubtitleError.Unreachable()
            override suspend fun download(subtitle: OnlineSubtitle) = ByteArray(0)
        }).outcome())
    }

    @Test fun nothingComesOnceTheTitleIsOver() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val search = search(Shelf(listOf(found("a", "Dune.2021")), gate = gate))
        var answered = false
        search.bring("fr") { answered = true }
        yield(); assertTrue(search.isBringing)
        search.stop(); gate.complete(Unit)
        repeat(20) { yield() }
        assertTrue(given.isEmpty()); assertFalse(answered); assertFalse(search.isBringing); assertFalse(search.isSearching)
    }
}
