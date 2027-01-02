// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import android.app.ActivityManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.media.MediaCodecList
import android.os.Build
import android.os.StatFs
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ari1008.tribune.BuildConfig
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.CriticReview
import com.ari1008.tribune.data.MediaServer
import java.time.Instant
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** What each version brought, the latest first. */
private val NEWS = listOf("2.10" to R.string.news_2_10, "2.9" to R.string.news_2_9, "2.8" to R.string.news_2_8, "2.7" to R.string.news_2_7, "2.6" to R.string.news_2_6, "2.5" to R.string.news_2_5)

@Composable
internal fun NewsPart() {
    for ((i, entry) in NEWS.withIndex()) {
        // The remote goes from one version to the next, which is what scrolls the page.
        Column(Modifier.fillMaxWidth().remembersFocus("news:${entry.first}", first = i == 0).focusable().padding(vertical = 8.dp), Arrangement.spacedBy(6.dp)) {
            Text(stringResource(R.string.version, entry.first), Modifier.semantics { heading() }, style = Type.section)
            for (line in stringResource(entry.second).split(" / ")) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { Text("•", color = Palette.secondary, style = Type.detail); Text(line, color = Palette.secondary, style = Type.detail) }
        }
    }
}

/** What helps to find a fault. Nothing leaves the device unless the person sends it, and it holds no address, name or login. */
@Composable
internal fun DiagnosticsPart(app: TribuneApp, server: MediaServer) {
    val context = LocalContext.current
    val report by produceState<String?>(null) { value = withContext(Dispatchers.IO) { Diagnostics.of(context, app, server) } }
    Text(stringResource(R.string.diagnostics_about), color = Palette.secondary)
    val text = report ?: return
    if (!LocalMetrics.current.isTv) ActionButton(stringResource(R.string.diagnostics_share), {
        val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
        try { context.startActivity(Intent.createChooser(send, null)) } catch (_: ActivityNotFoundException) { }
    }, Modifier.remembersFocus("share", first = true), main = true)
    for ((i, part) in text.split("\n\n").withIndex()) Text(part, Modifier.fillMaxWidth().remembersFocus("part:$i", first = i == 0 && LocalMetrics.current.isTv).focusable(), style = Type.small)
}

internal object Diagnostics {
    fun of(context: Context, app: TribuneApp, server: MediaServer): String {
        val memory = ActivityManager.MemoryInfo().also { context.getSystemService(ActivityManager::class.java).getMemoryInfo(it) }
        val disk = StatFs(context.filesDir.path)
        val screen = context.resources.displayMetrics
        val live = app.live.state.value
        val decoders = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { !it.isEncoder }.flatMap { it.supportedTypes.toList() }.map { it.lowercase() }.toSet()
        fun mb(bytes: Long) = "${bytes / 1_048_576} MB"
        return listOf(
            "Tribune ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})\n${Build.MANUFACTURER} ${Build.MODEL}, Android ${Build.VERSION.RELEASE} (${Build.VERSION.SDK_INT}), ${Build.SUPPORTED_ABIS.firstOrNull()}\n${screen.widthPixels} x ${screen.heightPixels}, ${screen.densityDpi} dpi",
            "Memory: ${mb(memory.availMem)} free of ${mb(memory.totalMem)}${if (memory.lowMemory) ", low" else ""}\nStorage: ${mb(disk.availableBytes)} free\nDecoders: " + KNOWN.filter { it.second in decoders }.joinToString(", ") { it.first },
            "Servers: " + server.parts.joinToString(", ") { it.account.kind.name.lowercase() } + "\nLive TV: " + (live.source?.let { s -> (if (s.server != null) "server" else if (s.isXtream) "xtream" else "m3u") + ", ${live.channels.size} channels, guide ${if (live.guideError != null) "failed" else "ok"}" } ?: "none") +
                "\nRequests: ${if (app.requests.account.value != null) "connected" else "none"}\nDownloads and recordings: ${app.recordings.all.value.size} recordings",
            "Ends of the app:\n" + ends(context).ifEmpty { listOf("none known") }.joinToString("\n"),
        ).joinToString("\n\n")
    }

    /** Why the app stopped the last times, as the system wrote it down. */
    private fun ends(context: Context): List<String> {
        if (Build.VERSION.SDK_INT < 30) return emptyList()
        return context.getSystemService(ActivityManager::class.java).getHistoricalProcessExitReasons(null, 0, 8).map { "${Instant.ofEpochMilli(it.timestamp)} ${REASONS[it.reason] ?: "reason ${it.reason}"}, ${it.pss / 1024} MB" }
    }

    private val REASONS = mapOf(1 to "closed itself", 2 to "signal", 3 to "low memory", 4 to "crash", 5 to "native crash", 6 to "not responding", 10 to "closed by the person", 11 to "stopped by the person", 13 to "other", 16 to "app updated")
    private val KNOWN = listOf("H.264" to "video/avc", "HEVC" to "video/hevc", "AV1" to "video/av01", "VP9" to "video/x-vnd.on2.vp9", "MPEG-2" to "video/mpeg2", "Dolby Vision" to "video/dolby-vision", "AC-3" to "audio/ac3", "E-AC-3" to "audio/eac3", "DTS" to "audio/vnd.dts", "TrueHD" to "audio/true-hd")
}

/** What critics wrote, in their own words. */
@Composable
internal fun Critics(reviews: List<CriticReview>) {
    val m = LocalMetrics.current
    GlassCard {
        SectionTitle(stringResource(R.string.critics), hue = Hue.DOWNLOADS)
        for (one in reviews.take(6)) Column(Modifier.fillMaxWidth().then(if (m.isTv) Modifier.focusable() else Modifier).padding(horizontal = m.inset, vertical = 8.dp).semantics(mergeDescendants = true) {}, Arrangement.spacedBy(3.dp)) {
            Text(listOfNotNull(one.isGood?.let { stringResource(if (it) R.string.critic_good else R.string.critic_bad) }, one.critic, one.outlet).joinToString(" · "), color = if (one.isGood == true) Hue.RESUME.color else Palette.secondary, style = Type.small)
            Text(one.text, style = Type.detail)
        }
    }
}
