// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.update

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.text.format.Formatter
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.withResumed
import com.ari1008.tribune.BuildConfig
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.live.SheetFrame
import com.ari1008.tribune.live.SheetLine
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.ProgressLine
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.remembersFocus

/** The window that offers a new version, over any page but a player. */
@Composable
fun UpdateSheet(app: TribuneApp) {
    val updates = app.updates
    val state by updates.state.collectAsStateWithLifecycle()
    val release = state.release ?: return
    if (!state.isOpen) return
    val context = LocalContext.current
    val step = state.step
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    if (step is UpdateStep.Question) LaunchedEffect(step) {
        // Android refuses windows from an app behind another one.
        lifecycle.withResumed { context.startActivity(step.screen) }
        updates.questionShown(step.screen)
    }
    SheetFrame(stringResource(R.string.update_title), stringResource(R.string.update_versions, "${release.version}", BuildConfig.VERSION_NAME), updates::close) { first ->
        when (step) {
            UpdateStep.Offered -> {
                if (release.notes.isNotEmpty()) Words(release.notes, maxLines = 10)
                Words(stringResource(R.string.update_about), isGrey = true)
                SheetLine(stringResource(R.string.update_start), Icons.download, Modifier.focusRequester(first), about = Formatter.formatShortFileSize(context, release.bytes), onClick = updates::start)
                SheetLine(stringResource(R.string.update_later), Icons.history, onClick = updates::close)
            }
            UpdateStep.Permission -> {
                Words(stringResource(if (LocalMetrics.current.isTv) R.string.update_permission_tv else R.string.update_permission))
                SheetLine(stringResource(R.string.update_open_settings), Icons.lock, Modifier.focusRequester(first)) {
                    updates.askedPermission()
                    if (!openInstallSettings(context)) updates.startAnyway()
                }
                SheetLine(stringResource(R.string.update_later), Icons.history, onClick = updates::close)
            }
            is UpdateStep.Downloading -> {
                Words(stringResource(R.string.update_downloading, (step.progress * 100).toInt()))
                ProgressLine(step.progress, Modifier.padding(horizontal = 8.dp, vertical = 10.dp).clip(CircleShape))
                SheetLine(stringResource(R.string.cancel), Icons.stop, Modifier.focusRequester(first), onClick = updates::close)
            }
            is UpdateStep.Question, is UpdateStep.Installing -> {
                Words(stringResource(R.string.update_installing))
                val question = (step as? UpdateStep.Installing)?.question
                if (question != null) SheetLine(stringResource(R.string.update_see_question), Icons.info, Modifier.focusRequester(first)) { context.startActivity(question) }
                SheetLine(stringResource(R.string.cancel), Icons.stop, if (question == null) Modifier.focusRequester(first) else Modifier, onClick = updates::close)
            }
            is UpdateStep.Failed -> {
                Words(stringResource(when (step.why) {
                    UpdateTrouble.NETWORK -> R.string.update_no_network
                    UpdateTrouble.WRONG_FILE -> R.string.update_wrong_file
                    UpdateTrouble.NO_SPACE -> R.string.update_no_space
                    UpdateTrouble.RECORDING -> R.string.update_recording
                    UpdateTrouble.REFUSED -> R.string.update_refused
                }))
                SheetLine(stringResource(R.string.update_again), Icons.replay, Modifier.focusRequester(first), onClick = updates::start)
                SheetLine(stringResource(R.string.update_later), Icons.history, onClick = updates::close)
            }
        }
        // Each step has its own first line: without this the remote is left on one that is gone.
        LaunchedEffect(step::class) { runCatching { first.requestFocus() }.getOrDefault(false) }
    }
}

@Composable
private fun Words(text: String, isGrey: Boolean = false, maxLines: Int = Int.MAX_VALUE) =
    Text(text, Modifier.padding(horizontal = 8.dp, vertical = 6.dp), if (isGrey) Palette.secondary else Palette.text, style = if (isGrey) Type.small else Type.label, maxLines = maxLines, overflow = TextOverflow.Ellipsis)

/** Opens the page with Tribune's switch, or the nearest one a TV has. */
private fun openInstallSettings(context: Context): Boolean {
    if (Build.VERSION.SDK_INT < 26) return false
    val pages = listOf(
        Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, "package:${context.packageName}".toUri()),
        Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES), Intent(Settings.ACTION_SECURITY_SETTINGS), Intent(Settings.ACTION_SETTINGS),
    )
    return pages.any { try { context.startActivity(it); true } catch (_: ActivityNotFoundException) { false } catch (_: SecurityException) { false } }
}

/** In the account page: the version there is, or a way to look for one. */
@Composable
fun UpdateSection(app: TribuneApp) {
    val state by app.updates.state.collectAsStateWithLifecycle()
    val release = state.release
    Text(stringResource(R.string.updates), Modifier.padding(top = 16.dp), style = Type.section)
    Text(when {
        release != null -> stringResource(R.string.update_versions, "${release.version}", BuildConfig.VERSION_NAME)
        state.look == Look.FAILED -> stringResource(R.string.update_look_failed)
        state.look == Look.DONE -> stringResource(R.string.update_none, BuildConfig.VERSION_NAME)
        else -> stringResource(R.string.version, BuildConfig.VERSION_NAME)
    }, color = Palette.secondary)
    val spot = Modifier.remembersFocus("update")
    if (release != null) ActionButton(stringResource(R.string.update_start), app.updates::open, spot, Icons.download, main = true)
    // Not greyed while it looks: the remote would lose its place.
    else ActionButton(stringResource(if (state.look == Look.LOOKING) R.string.update_looking else R.string.update_look), app.updates::lookNow, spot, Icons.replay)
}
