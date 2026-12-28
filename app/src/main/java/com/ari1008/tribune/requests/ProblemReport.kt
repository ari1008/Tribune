// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import androidx.compose.ui.graphics.vector.ImageVector
import com.ari1008.tribune.R
import com.ari1008.tribune.data.Identity
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.TaggedServer
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.home.isWhole
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.ui.Icons

/** What can be wrong with a title: Seerr's `IssueType`. */
enum class Problem(val type: Int, val text: Int, val icon: ImageVector) {
    PICTURE(1, R.string.problem_picture, Icons.quality), SOUND(2, R.string.problem_sound, Icons.volume),
    SUBTITLES(3, R.string.problem_subtitles, Icons.subtitles), OTHER(4, R.string.problem_other, Icons.edit);

    /** The kind alone says nothing there. */
    val needsNote get() = this == OTHER
    fun accepts(note: String) = !needsNote || note.isNotBlank()
}

/**
 * "Something is wrong with this title", for whoever runs the Seerr. Only about a title that Seerr has on the media server
 * it is tied to: it could do nothing about a copy elsewhere.
 */
data class ProblemTarget(
    private val media: Int, val title: String, /** Who reads it. */ val seerr: String, /** Whose copy it is about. */ val server: String,
    /** A series' seasons that are there; empty for a film. */
    val seasons: List<Int> = emptyList(), val episode: Identity.Episode? = null,
    /** What a film already has an open report for, from anyone. A series' reports do not say which season they are about. */
    val reported: Set<Problem> = emptySet(),
) {
    /** [season] is null for the whole series, or the page's own episode. */
    suspend fun send(client: SeerrClient, problem: Problem, words: String, season: Int?) =
        client.report(problem.type, words, media, episode?.season ?: season ?: 0, episode?.number ?: 0)

    companion object {
        /** Null when nothing can be reported about [title]. */
        suspend fun find(title: Title, server: MediaServer, account: SeerrAccount, client: SeerrClient): ProblemTarget? = try { look(title, server, account, client) } catch (_: ServiceError) { null } catch (_: ServerError) { null }

        private suspend fun look(title: Title, server: MediaServer, account: SeerrAccount, client: SeerrClient): ProblemTarget? {
            if (!title.isWhole && title.kind != Kind.EPISODE) return null
            val known = server.identity(title) ?: return null
            // Seerr knows series, not episodes.
            val episode = if (title.kind == Kind.EPISODE) known.episode ?: return null else null
            val whole = if (episode != null) server.detail(title.seriesId ?: return null).title else title
            val isFilm = whole.kind == Kind.MOVIE
            val page = client.title(TitleKey(isFilm, known.ids.tmdb ?: whole.ids.tmdb ?: return null))
            val media = page.media ?: return null
            val number = media.id ?: return null
            if (media.status !in THERE) return null
            val holder = (sequenceOf(whole.id) + server.copies(whole).map { it.title.id }).firstOrNull { media.holds(plain(server, it)) } ?: return null
            // Asked last: most titles never get here.
            if (!client.me().canReportProblems) return null
            return ProblemTarget(
                number, page.name, account.serverName, server.label(server.of(holder)),
                if (isFilm) emptyList() else media.seasons.orEmpty().filter { it.status in THERE && it.seasonNumber > 0 }.map { it.seasonNumber }.sorted(), episode,
                if (isFilm) media.issues.orEmpty().filter { it.isOpen }.mapNotNullTo(HashSet()) { issue -> Problem.entries.firstOrNull { it.type == issue.issueType } } else emptySet(),
            )
        }

        /** As the server itself writes it. */
        private fun plain(server: MediaServer, id: String) = (server.of(id) as? TaggedServer)?.tag?.off(id) ?: id
        /** Partly there, or whole. */
        private val THERE = setOf(4, 5)
    }
}
