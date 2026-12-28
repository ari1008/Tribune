// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.home

import android.content.SharedPreferences
import androidx.core.content.edit
import com.ari1008.tribune.people.Viewer
import com.ari1008.tribune.services.ServiceJson
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString

/** How someone arranged their Home. Rows have the ids of [HomeRows]. */
@Serializable
data class HomeLayout(val order: List<String> = emptyList(), val hidden: Set<String> = emptySet(), val hero: Set<HeroSource> = setOf(HeroSource.TRENDING)) {
    val isDefault get() = this == HomeLayout()

    /** Those of [rows], given in their usual order, as this person wants them. One they never placed stays after the row it usually follows. */
    fun arranged(rows: List<String>): List<String> {
        val result = order.filterTo(ArrayList()) { it in rows }
        rows.forEachIndexed { i, row ->
            if (row in result) return@forEachIndexed
            val before = (i - 1 downTo 0).firstOrNull { rows[it] in result }
            result.add(if (before == null) 0 else result.indexOf(rows[before]) + 1, row)
        }
        return result
    }
    fun shown(rows: List<String>): List<String> = arranged(rows).filter { it !in hidden }

    /** [by] places up or down among all of [rows]. Rows of a server that is off for now keep their place. */
    fun moved(row: String, by: Int, rows: List<String>): HomeLayout {
        val now = arranged(rows).toMutableList()
        val from = now.indexOf(row)
        val to = from + by
        if (from < 0 || to !in now.indices) return this
        val other = now[to]; now[to] = row; now[from] = other
        // The ids of rows not here now go back where they were, after the same neighbour.
        val away = order.withIndex().filter { it.value !in rows }
        for ((_, id) in away) { val before = order.subList(0, order.indexOf(id)).lastOrNull { it in now }; now.add(if (before == null) 0 else now.indexOf(before) + 1, id) }
        return copy(order = now)
    }
    fun toggled(row: String) = copy(hidden = if (row in hidden) hidden - row else hidden + row)
    fun toggled(source: HeroSource) = copy(hero = if (source in hero) hero - source else hero + source)
}

/** The ids of Home's rows, in their usual order: what was begun, the platforms, live TV, the servers', the person's own, and the subscription's at the end. */
object HomeRows {
    const val RESUME = "resume"
    const val PLATFORMS = "platforms"
    const val LIVE = "live"
    const val FAVORITES = "favorites"
    const val PANEL = "panel"
    fun of(libraries: List<String>): List<String> = listOf(RESUME, PLATFORMS, LIVE) + libraries.map(::library) + FAVORITES + PANEL
    fun library(id: String) = "library:$id"
}

class HomeStore(private val saved: SharedPreferences, /** Whose Home: null for the first person. */ private val viewer: () -> String?) {
    private fun key(who: String?) = Viewer.key("layout", who)
    private fun read() = saved.getString(key(viewer()), null)?.let { runCatching { ServiceJson.decodeFromString<HomeLayout>(it) }.getOrNull() } ?: HomeLayout()
    private val _layout = MutableStateFlow(read())
    val layout = _layout.asStateFlow()
    fun change(layout: HomeLayout) {
        _layout.value = layout
        saved.edit { if (layout.isDefault) remove(key(viewer())) else putString(key(viewer()), ServiceJson.encodeToString(layout)) }
    }
    /** Someone else uses the app. */
    fun reload() { _layout.value = read() }
    fun forget(who: String) = saved.edit { remove(key(who)) }
}
