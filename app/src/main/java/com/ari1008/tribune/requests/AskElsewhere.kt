// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.widget.Toast
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.live.SheetFrame
import com.ari1008.tribune.people.peopleHere
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.remembersFocus
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.common.BitMatrix
import com.google.zxing.qrcode.QRCodeWriter

/** The servers that take requests at a link, for whoever may ask for films: not a child. */
@Composable
fun placesHere(app: TribuneApp, server: MediaServer): List<RequestLinks.Place> {
    val links by app.requestLinks.all.collectAsStateWithLifecycle()
    if (peopleHere(app).childAge != null) return emptyList()
    return RequestLinks.places(links, server.parts.map { it.account }) { account -> server.label(server.parts.first { it.account === account }) }
}

/**
 * Asks for something where a server's owner takes requests. On a phone or a tablet it copies [message] and opens the
 * link; a TV has neither, and shows a code for a phone to scan.
 */
@Composable
fun AskButton(place: RequestLinks.Place, message: String?, modifier: Modifier = Modifier, main: Boolean = false, first: Boolean = main) {
    val context = LocalContext.current
    val isTv = LocalMetrics.current.isTv
    var isShown by remember { mutableStateOf(false) }
    ActionButton(stringResource(if (place.isDiscord) R.string.ask_discord else R.string.ask_link, place.name), { if (isTv) isShown = true else open(context, place.link, message) }, modifier.remembersFocus("ask:${place.server}", first), Icons.plus, main = main)
    if (isShown) CodeSheet(place, message) { isShown = false }
}

private fun open(context: Context, link: String, message: String?) {
    if (message != null) {
        context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText(message.substringBefore('\n'), message))
        Toast.makeText(context, R.string.ask_copied, Toast.LENGTH_LONG).show()
    }
    try { context.startActivity(Intent(Intent.ACTION_VIEW, link.toUri()).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) } catch (_: ActivityNotFoundException) { Toast.makeText(context, R.string.ask_nothing_opens, Toast.LENGTH_LONG).show() }
}

@Composable
private fun CodeSheet(place: RequestLinks.Place, message: String?, onClose: () -> Unit) {
    val code = remember(place.link) { runCatching { QRCodeWriter().encode(place.link, BarcodeFormat.QR_CODE, 0, 0, mapOf(EncodeHintType.MARGIN to 3)) }.getOrNull() }
    SheetFrame(place.name, stringResource(R.string.ask_scan), onClose) { focus ->
        Column(Modifier.fillMaxWidth().padding(8.dp), Arrangement.spacedBy(14.dp), Alignment.CenterHorizontally) {
            if (code != null) Code(code, stringResource(R.string.ask_scan), Modifier.size(200.dp))
            if (message != null) Text(message.substringBefore('\n'), textAlign = TextAlign.Center, style = Type.label)
            ActionButton(stringResource(R.string.back), onClose, Modifier.focusRequester(focus))
        }
    }
}

@Composable
internal fun Code(code: BitMatrix, says: String, modifier: Modifier) = Canvas(modifier.background(Color.White, RoundedCornerShape(8.dp)).semantics { contentDescription = says }) {
    val side = size.minDimension / code.width
    // A hair wider than its place, or the light shows between two dots.
    for (y in 0 until code.height) for (x in 0 until code.width) if (code[x, y]) drawRect(Color.Black, Offset(x * side, y * side), Size(side + 0.5f, side + 0.5f))
}

/** What the first person sets for one server. */
@Composable
fun LinkButton(app: TribuneApp, server: MediaServer, name: String) {
    val id = server.account.serverId
    val links by app.requestLinks.all.collectAsStateWithLifecycle()
    var isOpen by remember { mutableStateOf(false) }
    links[id]?.let { Text(stringResource(R.string.link_set, if (RequestLinks.isDiscord(it)) "Discord" else RequestLinks.host(it)), color = Palette.secondary, style = Type.small) }
    ActionButton(stringResource(if (id in links) R.string.link_change else R.string.link_add), { isOpen = true }, Modifier.remembersFocus("link:$id"), Icons.plus)
    if (isOpen) LinkSheet(name, links[id].orEmpty(), { isOpen = false }) { app.requestLinks.set(id, it) }
}

/** [onSave] says no to what is not a link. */
@Composable
private fun LinkSheet(name: String, first: String, onClose: () -> Unit, onSave: (String) -> Boolean) {
    var text by remember { mutableStateOf(first) }
    var isRefused by remember { mutableStateOf(false) }
    fun submit() { if (onSave(text)) onClose() else isRefused = true }
    SheetFrame(name, stringResource(R.string.link_about), onClose) { focus ->
        Column(Modifier.padding(horizontal = 8.dp), Arrangement.spacedBy(12.dp)) {
            if (isRefused) Text(stringResource(R.string.link_refused), color = Palette.progress)
            Field(text, { text = it.take(500); isRefused = false }, "discord.gg/…", KeyboardType.Uri, modifier = Modifier.focusRequester(focus), last = true, onDone = ::submit)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                ActionButton(stringResource(R.string.live_save), ::submit, main = true)
                ActionButton(stringResource(R.string.cancel), onClose)
            }
        }
    }
}
