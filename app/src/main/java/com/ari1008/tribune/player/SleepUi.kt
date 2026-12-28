// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Popup
import com.ari1008.tribune.R
import com.ari1008.tribune.live.SheetFrame
import com.ari1008.tribune.live.SheetLine
import com.ari1008.tribune.live.hour
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.Type
import kotlinx.coroutines.delay

val SleepTimer.icon get() = if (choice == SleepTimer.Choice.OFF) Icons.moonOutline else Icons.moon

/** The choice in force, in a few words. Null while off. */
@Composable
fun SleepTimer.summary(playing: SleepTimer.Playing): String? = stopsAt?.let { hour(it) } ?: if (choice == SleepTimer.Choice.OFF) null else stringResource(SleepTimer.name(choice, playing))

@Composable
fun SleepSheet(timer: SleepTimer, playing: SleepTimer.Playing, onClose: () -> Unit) {
    SheetFrame(stringResource(R.string.sleep_timer), null, onClose) { first ->
        for (one in playing.choices) {
            val isOn = one == timer.choice
            val at = timer.stopsAt.takeIf { isOn } ?: (playing as? SleepTimer.Playing.Programme)?.end?.takeIf { one == SleepTimer.Choice.END }
            SheetLine(stringResource(SleepTimer.name(one, playing)), null, if (isOn) Modifier.focusRequester(first) else Modifier, isOn, about = at?.let { hour(it) }) { timer.choose(one, playing); onClose() }
        }
    }
}

/** A word at the top one minute before, over any player. */
@Composable
fun SleepNotice(timer: SleepTimer) {
    var isShown by remember { mutableStateOf(false) }
    LaunchedEffect(timer.isSoon) { isShown = timer.isSoon; if (isShown) { delay(8_000); isShown = false } }
    if (!isShown || LocalActivity.current?.isInPictureInPictureMode == true) return
    Popup(Alignment.TopCenter) {
        Row(Modifier.safeDrawingPadding().padding(top = 24.dp).background(Color(0xE6000000), CircleShape).padding(horizontal = 18.dp, vertical = 10.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            Icon(Icons.moon, null, Modifier.size(20.dp), Color.White)
            Text(stringResource(R.string.sleep_soon), color = Color.White, style = Type.label)
        }
    }
}

/** Closing the question is an answer too: nobody goes on by mistake. */
@Composable
fun StillThere(onYes: () -> Unit, onNo: () -> Unit) {
    LaunchedEffect(Unit) { delay(StillWatching.ANSWER_MS); onNo() }
    SheetFrame(stringResource(R.string.still_there), stringResource(R.string.still_about), onNo) { first ->
        SheetLine(stringResource(R.string.still_yes), Icons.play, Modifier.focusRequester(first), onClick = onYes)
        SheetLine(stringResource(R.string.still_no), Icons.stop, onClick = onNo)
    }
}
