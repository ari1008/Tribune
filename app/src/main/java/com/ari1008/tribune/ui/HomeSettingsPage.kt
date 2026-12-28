// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.home.HeroSource
import com.ari1008.tribune.home.HomeLayout
import com.ari1008.tribune.home.HomeRows

/** What Home shows at its top, and its rows: their order, and which ones. Each person has their own. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun HomeSettingsPage(app: TribuneApp, server: MediaServer, navigator: Navigator) {
    val layout by app.homeStore.layout.collectAsStateWithLifecycle()
    val libraries by produceState<List<Library>?>(null) { value = runCatching { server.home().rows.map { it.library } }.getOrDefault(emptyList()) }
    val change = { next: HomeLayout -> app.homeStore.change(next) }
    Column(Modifier.fillMaxSize().openedPage()) {
        PageHeader(stringResource(R.string.tab_home), navigator::back)
        val known = libraries ?: return@Column Waiting()
        val rows = HomeRows.of(known.map { it.id })
        PageScroll { Column(
            Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = LocalMetrics.current.margin, vertical = 12.dp).navigationBarsPadding().widthIn(max = 620.dp),
            Arrangement.spacedBy(10.dp),
        ) {
            Text(stringResource(R.string.home_hero), style = Type.section)
            Text(stringResource(R.string.home_hero_about), color = Palette.secondary)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                for (one in HeroSource.entries) Chip(stringResource(name(one)), one in layout.hero, { change(layout.toggled(one)) }, Modifier.remembersFocus("hero:${one.name}", first = one.ordinal == 0))
            }
            Text(stringResource(R.string.home_rows), Modifier.padding(top = 16.dp), style = Type.section)
            Text(stringResource(R.string.home_rows_about), color = Palette.secondary)
            val placed = layout.arranged(rows)
            placed.forEachIndexed { i, id -> key(id) {
                val name = rowName(id, known)
                val isShown = id !in layout.hidden
                Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                    Text(name, Modifier.weight(1f), if (isShown) Palette.text else Palette.secondary, style = Type.label, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    // At an end of the list a button does nothing, rather than leave from under the remote.
                    RoundButton(Icons.up, stringResource(R.string.home_row_up, name), { change(layout.moved(id, -1, rows)) }, Modifier.remembersFocus("up:$id"), ink = if (i > 0) Palette.text else Palette.track)
                    RoundButton(Icons.down, stringResource(R.string.home_row_down, name), { change(layout.moved(id, 1, rows)) }, Modifier.remembersFocus("down:$id"), ink = if (i < placed.lastIndex) Palette.text else Palette.track)
                    RoundButton(if (isShown) Icons.eye else Icons.eyeOff, stringResource(if (isShown) R.string.home_row_hide else R.string.home_row_show, name), { change(layout.toggled(id)) }, Modifier.remembersFocus("eye:$id"))
                }
            } }
            ActionButton(stringResource(R.string.home_reset), { change(HomeLayout()) }, Modifier.padding(top = 12.dp).remembersFocus("reset"), Icons.replay, enabled = !layout.isDefault)
        } }
    }
}

private fun name(source: HeroSource): Int = when (source) {
    HeroSource.TRENDING -> R.string.hero_trending
    HeroSource.RESUME -> R.string.continue_watching
    HeroSource.ADDED -> R.string.hero_added
    HeroSource.WATCHLIST -> R.string.my_list
    HeroSource.FAVORITES -> R.string.favorites
}

@Composable
private fun rowName(id: String, libraries: List<Library>): String = when (id) {
    HomeRows.RESUME -> stringResource(R.string.continue_watching)
    HomeRows.PLATFORMS -> stringResource(R.string.collections_platforms)
    HomeRows.LIVE -> stringResource(R.string.home_live)
    HomeRows.FAVORITES -> stringResource(R.string.favorites)
    HomeRows.PANEL -> stringResource(R.string.iptv_newest)
    else -> libraries.firstOrNull { HomeRows.library(it.id) == id }?.let { rowName(it) } ?: id
}
