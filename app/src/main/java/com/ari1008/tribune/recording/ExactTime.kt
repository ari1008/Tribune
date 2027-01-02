// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.recording

import android.app.AlarmManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.ari1008.tribune.R
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Type

/** Whether Android wakes Tribune at the minute asked for. The version from Google Play has to be given this right by the person. */
private fun isExact(context: Context) = Build.VERSION.SDK_INT < 31 || context.getSystemService(AlarmManager::class.java).canScheduleExactAlarms()

/** Says what is missing for a recording to start with the app closed, and opens the switch. Nothing when all is well. */
@Composable
internal fun ExactTimeAsk() {
    val context = LocalContext.current
    var exact by remember { mutableStateOf(isExact(context)) }
    // The person comes back from the settings.
    LifecycleResumeEffect(Unit) { exact = isExact(context); onPauseOrDispose { } }
    if (exact || Build.VERSION.SDK_INT < 31) return
    Column(Modifier.padding(vertical = 6.dp).widthIn(max = 620.dp), Arrangement.spacedBy(8.dp)) {
        Text(stringResource(R.string.record_exact_about), color = Palette.error, style = Type.small)
        ActionButton(stringResource(R.string.record_exact), {
            val page = Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM
            try { context.startActivity(Intent(page, "package:${context.packageName}".toUri())) } catch (_: ActivityNotFoundException) {
                // Some TVs only have the list of apps.
                try { context.startActivity(Intent(page)) } catch (_: ActivityNotFoundException) { }
            }
        }, icon = Icons.lock)
    }
}
