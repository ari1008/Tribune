// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.catalog.CatalogEntry
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.Sort
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.live.SheetFrame
import java.text.Collator

/** The titles of a genre, of some years, or both. */
data class TitleFilter(val genre: String? = null, /** 1990 for the nineties. */ val decade: Int? = null) {
    val isEmpty get() = genre == null && decade == null
    fun matches(title: Title) = (genre == null || title.genres.any { it.equals(genre, ignoreCase = true) }) && (decade == null || title.year != null && title.year / 10 * 10 == decade)

    fun of(entries: List<CatalogEntry>, sort: Sort, unwatchedOnly: Boolean): List<Title> {
        val all = entries.map { it.title }.filter { matches(it) && !(unwatchedOnly && it.played) }
        val named = compareBy<Title, String>(Collator.getInstance()) { it.stamps.sorted ?: it.name }
        return when (sort) {
            Sort.TITLE -> all.sortedWith(named)
            Sort.ADDED -> all.sortedWith(compareByDescending<Title> { it.stamps.added }.then(named))
            Sort.RELEASED -> all.sortedWith(compareByDescending<Title> { it.stamps.released ?: it.year?.toString().orEmpty() }.then(named))
            Sort.RATING -> all.sortedWith(compareByDescending<Title> { it.score ?: 0.0 }.then(named))
        }
    }

    companion object {
        val Saver = listSaver<TitleFilter, Any>({ listOf(it.genre.orEmpty(), it.decade ?: 0) }, { TitleFilter((it[0] as String).ifEmpty { null }, (it[1] as Int).takeIf { year -> year > 0 }) })
        /** Those with the most titles first. */
        fun genres(entries: List<CatalogEntry>): List<String> = entries.flatMap { it.title.genres }.filter { it.isNotBlank() }.groupBy { it.lowercase() }.values.sortedByDescending { it.size }.map { it[0] }
        fun decades(entries: List<CatalogEntry>): List<Int> = entries.mapNotNull { it.title.year }.filter { it > 1800 }.map { it / 10 * 10 }.distinct().sortedDescending()
    }
}

@Composable
internal fun TitleFilter.words(): String? = listOfNotNull(genre, decade?.let { stringResource(R.string.decade, it) }).joinToString(" · ").ifEmpty { null }

/** What the device knows of [libraries]; of every library of a kind, for the one that stands for all. */
@Composable
internal fun rememberWithin(app: TribuneApp, libraries: List<Library>): List<CatalogEntry> {
    val catalog by app.catalog.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { app.catalog.refresh() }
    return produceState(emptyList<CatalogEntry>(), libraries, catalog.titles) {
        val whole = libraries.singleOrNull()?.takeIf { it.name.isEmpty() }
        value = if (whole != null) app.catalog.entries.filter { it.title.kind == whole.kind } else app.catalog.within(libraries.mapTo(HashSet()) { it.id })
    }.value
}

@Composable
internal fun FilterSheet(entries: List<CatalogEntry>, filter: TitleFilter, onChange: (TitleFilter) -> Unit, onClose: () -> Unit) {
    val genres = remember(entries) { TitleFilter.genres(entries).take(30) }
    val decades = remember(entries) { TitleFilter.decades(entries) }
    SheetFrame(stringResource(R.string.filter), null, onClose) { first ->
        Column(Modifier.padding(horizontal = 8.dp, vertical = 6.dp), Arrangement.spacedBy(14.dp)) {
            @Composable fun <T> part(name: String, all: List<T>, chosen: T?, word: @Composable (T) -> String, onPick: (T?) -> Unit) {
                if (all.isEmpty()) return
                Text(name, style = Type.section)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { for (one in all) Chip(word(one), one == chosen, { onPick(one.takeIf { it != chosen }) }) }
            }
            part(stringResource(R.string.filter_genre), genres, genres.firstOrNull { it.equals(filter.genre, true) }, { it }) { onChange(filter.copy(genre = it)) }
            part(stringResource(R.string.filter_years), decades, filter.decade, { stringResource(R.string.decade, it) }) { onChange(filter.copy(decade = it)) }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                ActionButton(stringResource(R.string.filter_show), onClose, Modifier.focusRequester(first), main = true)
                if (!filter.isEmpty) ActionButton(stringResource(R.string.filter_clear), { onChange(TitleFilter()); onClose() })
            }
        }
    }
}
