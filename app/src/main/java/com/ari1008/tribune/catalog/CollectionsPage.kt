// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.catalog

import com.ari1008.tribune.ui.Hue
import com.ari1008.tribune.ui.GlassCard
import com.ari1008.tribune.data.Picture
import coil3.compose.AsyncImage
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import com.ari1008.tribune.ui.ChipRow
import androidx.compose.runtime.setValue
import com.ari1008.tribune.ui.PageFrame
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.ui.Artwork
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageHeader
import com.ari1008.tribune.ui.PageScroll
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.ProgressLine
import com.ari1008.tribune.ui.SectionTitle
import com.ari1008.tribune.ui.Shelf
import com.ari1008.tribune.ui.TitleGrid
import com.ari1008.tribune.ui.TitleRow
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.rememberLoaded
import com.ari1008.tribune.ui.remembersFocus
import com.ari1008.tribune.ui.openedPage

/** What the titles of the libraries make, kept as they are read. Looks up where they stream too. */
@Composable
fun rememberCollections(app: TribuneApp, scope: CollectionScope = CollectionScope.ALL): State<SmartCollections?> {
    val state by app.catalog.state.collectAsStateWithLifecycle()
    LaunchedEffect(state.titles) { app.catalog.updateStreaming() }
    return produceState(null, state.titles, scope) { app.catalog.collections(scope)?.let { value = it } }
}

@Composable
fun CollectionsPage(app: TribuneApp, server: MediaServer, navigator: Navigator, embedded: Boolean = false) {
    val state by app.catalog.state.collectAsStateWithLifecycle()
    var picked by rememberSaveable { mutableStateOf(CollectionScope.ALL) }
    val found by rememberCollections(app, picked)
    val sagas = rememberLoaded(server, "sagas:$picked") { server.sagas(picked.libraries) }.value.orEmpty()
    LaunchedEffect(Unit) { app.catalog.refresh() }
    val shown = found
    PageFrame(stringResource(R.string.collections), navigator, embedded) {
        // A library that leaves can leave nothing to choose.
        val scopes = shown?.scopes ?: listOf(CollectionScope.ALL)
        LaunchedEffect(scopes) { if (shown != null && picked !in scopes) picked = CollectionScope.ALL }
        if (scopes.size > 1) ChipRow(scopes, picked, { stringResource(it.title) }, { "scope-$it" }) { picked = it }
        key(picked) { when {
            shown != null && (!shown.isEmpty || sagas.isNotEmpty()) -> PageScroll { LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 32.dp)) {
                // The remote starts on the first card, whatever the libraries make.
                var isFirst = true
                fun first() = (isFirst && !embedded).also { isFirst = false }
                item("progress") { CatalogProgress(state) }
                fun shelf(id: String, title: Int, collections: List<SmartCollection>) { if (collections.isNotEmpty()) { val takes = first(); item(id) { CollectionShelf(id, stringResource(title), collections, picked, navigator, takes) } } }
                fun people(id: String, title: Int, people: List<PersonCollection>) { if (people.isNotEmpty()) item(id) { PeopleShelf(id, stringResource(title), people, navigator) } }
                if (shown.platforms.isNotEmpty()) { val takes = first(); item("platforms") { PlatformShelf(app, shown.platforms, navigator, takes, picked) } }
                shelf("shows", R.string.search_series, shown.shows)
                shelf("moods", R.string.collections_moods, shown.moods)
                shelf("awards", R.string.collections_awards, shown.awards)
                people("directors", R.string.collections_directors, shown.directors)
                people("writers", R.string.collections_writers, shown.writers)
                people("actors", R.string.collections_actors, shown.actors)
                if (sagas.isNotEmpty()) item("sagas") { TitleRow("sagas", stringResource(R.string.collections_sagas), sagas, wide = false, Hue.COLLECTIONS) { navigator.open(Page.Saga(it.id, it.name)) } }
                shelf("studios", R.string.collections_studios, shown.studios)
                shelf("genres", R.string.collections_genres, shown.genres)
                shelf("countries", R.string.collections_countries, shown.countries)
                shelf("decades", R.string.collections_decades, shown.decades)
            } }
            state.isReading || shown == null && !state.isUnfinished -> Box(Modifier.fillMaxSize()) { Waiting(); Box(Modifier.align(Alignment.TopStart)) { CatalogProgress(state) } }
            state.isUnfinished -> Message(stringResource(R.string.catalog_failed), action = stringResource(R.string.retry), onAction = { app.catalog.refresh(force = true) })
            else -> Message(stringResource(R.string.collections_none))
        } }
    }
}

/** The streaming services the titles come from, as square tiles, here and on Home. */
@Composable
fun PlatformShelf(app: TribuneApp, platforms: List<SmartCollection>, navigator: Navigator, takesFocus: Boolean = false, scope: CollectionScope = CollectionScope.ALL) {
    val m = LocalMetrics.current
    LaunchedEffect(Unit) { app.platformLogos.load() }
    val logos by app.platformLogos.logos.collectAsStateWithLifecycle()
    // TMDB asks for JustWatch to be named wherever its data shows.
    val credit = if (app.catalog.guide?.isAvailable == true) "JustWatch" else null
    GlassCard {
        SectionTitle(stringResource(R.string.collections_platforms), aside = credit, hue = Hue.COLLECTIONS)
        Shelf(gap = if (m.isTv) 18.dp else 12.dp) {
            items(platforms, key = { it.kind.value }) {
                PlatformTile(it, logos[StreamingPlatform.valueOf(it.kind.value)], Modifier.remembersFocus("platforms:${it.kind.value}", first = takesFocus && it === platforms[0])) { navigator.open(Page.Collection(it.kind, scope)) }
            }
        }
    }
}

@Composable
private fun PlatformTile(platform: SmartCollection, logo: Picture?, spot: Modifier, onOpen: () -> Unit) {
    val m = LocalMetrics.current
    val name = platform.kind.name(LocalResources.current)
    val side = if (m.isTv) 92.dp else 104.dp
    val shape = RoundedCornerShape(if (m.isTv) 16.dp else 24.dp)
    var failed by remember(logo) { mutableStateOf(false) }
    Column(Modifier.width(side), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally) {
        Pressable(onOpen, Modifier.size(side).then(spot), shape, label = "$name, ${pluralStringResource(R.plurals.titles, platform.count, platform.count)}", growth = 1.1f) {
            Box(Modifier.fillMaxSize().background(Palette.surface), Alignment.Center) {
                if (logo == null || failed) Text(name, Modifier.padding(8.dp), style = Type.card, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
                else AsyncImage(logo.address, null, Modifier.size(side * 0.62f).clip(RoundedCornerShape(side * 0.14f)), onError = { failed = true })
            }
        }
        Text(name, color = Palette.secondary, style = Type.note, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun CollectionShelf(id: String, title: String, collections: List<SmartCollection>, scope: CollectionScope, navigator: Navigator, takesFocus: Boolean) {
    GlassCard {
        SectionTitle(title, hue = Hue.COLLECTIONS)
        Shelf { items(collections, key = { it.kind.value }) { CollectionCard(it, Modifier.remembersFocus("$id:${it.kind.value}", first = takesFocus && it === collections[0])) { navigator.open(Page.Collection(it.kind, scope)) } } }
    }
}

/** A collection's name over the picture of one of its titles. */
@Composable
private fun CollectionCard(collection: SmartCollection, spot: Modifier, onOpen: () -> Unit) {
    val m = LocalMetrics.current
    val name = collection.kind.name(LocalResources.current)
    val count = pluralStringResource(R.plurals.titles, collection.count, collection.count)
    val width = if (m.isPhone) 180.dp else m.wideCard
    Pressable(onOpen, Modifier.width(width).aspectRatio(16f / 9f).then(spot), label = "$name, $count") {
        Artwork(collection.cover?.let { it.backdrop ?: it.poster }, width, "", Modifier.fillMaxSize())
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.45f)))
        Text(name, Modifier.align(Alignment.Center).padding(horizontal = 12.dp), Color.White, style = Type.section, textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
        Text("${collection.count}", Modifier.align(Alignment.BottomEnd).padding(8.dp), Color.White.copy(alpha = 0.85f), style = Type.small)
    }
}

@Composable
private fun PeopleShelf(id: String, title: String, people: List<PersonCollection>, navigator: Navigator) {
    GlassCard {
        SectionTitle(title, hue = Hue.COLLECTIONS)
        Shelf { items(people, key = { it.person.id }) { entry -> PersonCard(entry.person, pluralStringResource(R.plurals.titles, entry.count, entry.count), Modifier.remembersFocus("$id:${entry.person.id}"), navigator) } }
    }
}

/** Someone's face in a circle, which leads to their titles. */
@Composable
fun PersonCard(person: CreditedPerson, about: String?, spot: Modifier, navigator: Navigator) {
    Column(Modifier.width(96.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Pressable({ navigator.open(Page.Person(person.id, person.name)) }, Modifier.size(84.dp).then(spot), CircleShape, label = person.name) {
            Artwork(person.picture, 84.dp, person.name.split(" ").mapNotNull { it.firstOrNull()?.toString() }.take(2).joinToString(""), Modifier.fillMaxSize())
        }
        Text(person.name, Modifier.padding(top = 6.dp), style = Type.small, maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
        if (about != null) Text(about, color = Palette.secondary, style = Type.small, maxLines = 1, textAlign = TextAlign.Center)
    }
}

/** How far the first reading of the libraries is, or that the server stopped answering before the end. */
@Composable
private fun CatalogProgress(state: LibraryCatalog.State) {
    val progress = state.progress
    val modifier = Modifier.padding(horizontal = LocalMetrics.current.margin).widthIn(max = 420.dp)
    if (progress != null && progress.total > 0) Column(modifier.padding(top = 8.dp), Arrangement.spacedBy(6.dp)) {
        Text(stringResource(R.string.catalog_progress, progress.library, progress.read, progress.total), color = Palette.secondary, style = Type.small)
        ProgressLine(progress.read.toFloat() / progress.total, Modifier.fillMaxWidth().clip(CircleShape))
        Text(stringResource(R.string.catalog_progress_about), color = Palette.secondary, style = Type.small)
    } else if (state.isUnfinished) Text(stringResource(R.string.catalog_unfinished), modifier, Palette.secondary, style = Type.small)
}

@Composable
fun CollectionPage(app: TribuneApp, kind: CollectionKind, scope: CollectionScope, navigator: Navigator) {
    val found by rememberCollections(app, scope)
    Column(Modifier.fillMaxSize().openedPage(), Arrangement.spacedBy(12.dp)) {
        PageHeader(kind.name(LocalResources.current), navigator::back)
        val titles: List<Title>? = found?.let { it[kind]?.titles.orEmpty() }
        when {
            titles == null -> Waiting()
            titles.isEmpty() -> Message(stringResource(R.string.empty_library))
            else -> {
                Text(pluralStringResource(R.plurals.titles, titles.size, titles.size), Modifier.padding(horizontal = LocalMetrics.current.margin), Palette.secondary, style = Type.detail)
                TitleGrid(titles, navigator, takesFocus = true)
            }
        }
    }
}

/** A collection the server keeps, such as the films of one saga. */
@Composable
fun SagaPage(server: MediaServer, saga: Page.Saga, navigator: Navigator) {
    val titles = rememberLoaded(server, "saga:${saga.id}") { server.saga(saga.id) }
    Column(Modifier.fillMaxSize().openedPage(), Arrangement.spacedBy(12.dp)) {
        PageHeader(saga.name, navigator::back)
        val list = titles.value
        when {
            list != null && list.isEmpty() -> Message(stringResource(R.string.empty_library))
            list != null -> TitleGrid(list, navigator, takesFocus = true)
            titles.error != null -> Message(explain(titles.error!!), action = stringResource(R.string.retry), onAction = titles::retry)
            else -> Waiting()
        }
    }
}
