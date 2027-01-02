// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.year

import android.content.Context
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.edit
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.people.Viewer
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Artwork
import com.ari1008.tribune.ui.GlassCard
import com.ari1008.tribune.ui.Hue
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.PageHeader
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.SectionTitle
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import com.ari1008.tribune.ui.inset
import com.ari1008.tribune.ui.openedPage
import com.ari1008.tribune.ui.remembersFocus
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.launch

/** Asked once for each year and server: a history can be long. */
class Years(context: Context, private val viewer: () -> String?) {
    private val saved = context.getSharedPreferences("year", Context.MODE_PRIVATE)
    private val known = HashMap<String, YearReview?>()
    private fun key(year: Int) = Viewer.key("hidden:$year", viewer())
    fun isHidden(year: Int) = saved.getBoolean(key(year), false)
    fun hide(year: Int) = saved.edit { putBoolean(key(year), true) }

    /** The first server that remembers enough. */
    suspend fun of(year: Int, server: MediaServer): YearReview? {
        for (part in server.parts) {
            val key = "$year|${part.owner}"
            if (key !in known) {
                val plays = try { part.plays(year) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (_: Exception) { null }
                known[key] = plays?.let { YearReview.of(it, year) }
            }
            known[key]?.let { return it }
        }
        return null
    }
}

/** The way to it from Home, while it is the season. */
@Composable
fun rememberYear(app: TribuneApp, server: MediaServer): YearReview? {
    val year = remember { YearReview.yearOn(LocalDate.now()) } ?: return null
    return produceState<YearReview?>(null, server) { if (!app.years.isHidden(year)) value = app.years.of(year, server) }.value
}

@Composable
fun YearCard(review: YearReview, onOpen: () -> Unit) {
    GlassCard {
        SectionTitle(stringResource(R.string.year_title, review.year), hue = Hue.RESUME)
        Text(stringResource(R.string.year_invite, hoursOf(review.hours)), Modifier.padding(horizontal = inset, vertical = 4.dp), Palette.secondary)
        ActionButton(stringResource(R.string.year_open), onOpen, Modifier.padding(horizontal = inset, vertical = 10.dp).remembersFocus("year"), Icons.play)
    }
}

@Composable
private fun hoursOf(hours: Double) = hours.toInt().coerceAtLeast(1).let { pluralStringResource(R.plurals.hours, it, it) }

private class Sheet(val art: Picture?, val content: @Composable BoxScope.() -> Unit)

/** The year, a thought at a time. */
@Composable
fun YearPage(app: TribuneApp, server: MediaServer, year: Int, navigator: Navigator) {
    val m = LocalMetrics.current
    val scope = rememberCoroutineScope()
    val answer by produceState<Pair<Boolean, YearReview?>>(false to null, year) { value = true to app.years.of(year, server) }
    val review = answer.second
    Column(Modifier.fillMaxSize().openedPage().navigationBarsPadding(), Arrangement.spacedBy(12.dp)) {
        PageHeader(stringResource(R.string.year_title, year), navigator::back)
        if (review == null) { if (answer.first) Message(stringResource(R.string.year_nothing)) else Waiting(); return@Column }
        val sheets = remember(review) { sheets(review) }
        val pages = rememberPagerState { sheets.size }
        HorizontalPager(pages, Modifier.weight(1f).fillMaxWidth(), userScrollEnabled = !m.isTv) { i ->
            Box(Modifier.fillMaxSize().padding(horizontal = m.margin)) {
                sheets[i].art?.let { Artwork(it, LocalConfiguration.current.screenWidthDp.dp, "", Modifier.fillMaxWidth().aspectRatio(if (m.isPhone) 1.2f else 2.6f).align(Alignment.TopCenter)) }
                sheets[i].content(this)
            }
        }
        Row(Modifier.fillMaxWidth().padding(horizontal = m.margin, vertical = 14.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            val isLast = pages.currentPage == sheets.lastIndex
            ActionButton(stringResource(if (isLast) R.string.year_done else R.string.year_next), { if (isLast) navigator.back() else scope.launch { pages.animateScrollToPage(pages.currentPage + 1) } }, Modifier.remembersFocus("next", first = true), Icons.next, main = true)
            if (pages.currentPage > 0) ActionButton(stringResource(R.string.year_before), { scope.launch { pages.animateScrollToPage(pages.currentPage - 1) } }, Modifier.remembersFocus("before"), Icons.previous)
            if (isLast && !app.years.isHidden(year)) ActionButton(stringResource(R.string.year_hide), { app.years.hide(year); navigator.back() }, Modifier.remembersFocus("hide"), Icons.eyeOff)
        }
    }
}

@Composable
private fun BoxScope.Words(above: String, large: String, below: String?, more: @Composable () -> Unit = {}) = Column(Modifier.align(Alignment.BottomStart).padding(bottom = 12.dp).widthIn(max = 720.dp), Arrangement.spacedBy(8.dp)) {
    Text(above, color = Palette.secondary, style = Type.section)
    Text(large, style = Type.hero, maxLines = 3, overflow = TextOverflow.Ellipsis)
    if (below != null) Text(below, style = Type.body)
    more()
}

private fun sheets(r: YearReview): List<Sheet> = listOfNotNull(
    Sheet(null) { Words(stringResource(R.string.year_hours), hoursOf(r.hours), stringResource(R.string.year_split, hoursOf(r.seriesHours), hoursOf(r.filmHours))) },
    r.first?.let { first -> Sheet(first.art ?: first.poster) { Words(stringResource(R.string.year_first), first.name, listOfNotNull(first.episode, Instant.ofEpochSecond(first.at).atZone(ZoneId.systemDefault()).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.LONG))).joinToString(" · ")) } },
    r.show?.let { show -> Sheet(show.art ?: show.poster) {
        val episodes = pluralStringResource(R.plurals.year_episodes, show.count, show.count)
        Words(stringResource(R.string.year_show), show.name, if (show.seasons > 1) stringResource(R.string.year_across, episodes, pluralStringResource(R.plurals.seasons, show.seasons, show.seasons)) else episodes)
    } },
    if (r.films.isEmpty()) null else Sheet(null) { Words(stringResource(R.string.year_films), pluralStringResource(R.plurals.year_films_count, r.filmCount, r.filmCount), null) {
        val m = LocalMetrics.current
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) { for (film in r.films.take(if (m.isPhone) 3 else 5)) Artwork(film.poster, m.poster, film.name, Modifier.then(if (m.isPhone) Modifier.weight(1f) else Modifier.width(m.poster)).aspectRatio(2f / 3f)) }
        Text(r.films.joinToString(", ") { it.name }, color = Palette.secondary, style = Type.detail, maxLines = 3, overflow = TextOverflow.Ellipsis)
    } },
    r.longest?.let { day -> Sheet(null) { Words(stringResource(R.string.year_longest), day.date.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.LONG)), listOfNotNull(hoursOf(day.hours), day.name?.let { stringResource(R.string.year_longest_with, it) }).joinToString(" · ")) } },
    r.moment?.let { moment -> Sheet(null) {
        val part = stringResource(when (moment.part) { YearReview.Part.MORNING -> R.string.year_morning; YearReview.Part.AFTERNOON -> R.string.year_afternoon; YearReview.Part.EVENING -> R.string.year_evening; YearReview.Part.NIGHT -> R.string.year_night })
        Words(stringResource(R.string.year_moment), part, stringResource(R.string.year_peak, moment.hour))
    } },
    r.artist?.let { artist -> Sheet(artist.poster) { Words(stringResource(R.string.year_artist), artist.name, pluralStringResource(R.plurals.year_songs, artist.count, artist.count)) } },
    Sheet(null) { Words(stringResource(R.string.year_title, r.year), hoursOf(r.hours), listOfNotNull(
        pluralStringResource(R.plurals.year_episodes, r.episodeCount, r.episodeCount), pluralStringResource(R.plurals.year_films_count, r.filmCount, r.filmCount),
        if (r.songCount > 0) pluralStringResource(R.plurals.year_songs, r.songCount, r.songCount) else null,
    ).joinToString(" · ")) },
)
