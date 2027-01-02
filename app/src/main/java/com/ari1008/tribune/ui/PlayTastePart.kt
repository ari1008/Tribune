// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.player.PlayTaste
import com.ari1008.tribune.player.qualityOf
import com.ari1008.tribune.subtitles.Languages

/** One choice among a few, each under the eye rather than behind a menu. */
@Composable
private fun <T> Choices(id: String, title: String, about: String?, all: List<T>, chosen: T, name: @Composable (T) -> String, first: Boolean = false, onPick: (T) -> Unit) {
    Text(title, Modifier.padding(top = if (first) 0.dp else 14.dp), style = Type.section)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        all.forEachIndexed { i, one -> Chip(name(one), one == chosen, { onPick(one) }, Modifier.remembersFocus("$id:$i", first = first && i == 0)) }
    }
    if (about != null) Text(about, color = Palette.secondary, style = Type.small)
}

/** What the player does by itself, for the person here. */
@Composable
internal fun PlayTasteSection(app: TribuneApp) {
    val taste by app.playTastes.state.collectAsStateWithLifecycle()
    val change = app.playTastes::change
    Choices("countdown", stringResource(R.string.play_countdown), stringResource(R.string.play_countdown_about), PlayTaste.COUNTDOWNS, taste.countdown, { if (it == 0) stringResource(R.string.play_never) else stringResource(R.string.play_seconds, it) }, first = true) { change(taste.copy(countdown = it)) }
    Choices("credits", stringResource(R.string.play_credits), null, PlayTaste.Credits.entries, taste.credits, {
        stringResource(when (it) { PlayTaste.Credits.NEXT -> R.string.play_credits_next; PlayTaste.Credits.BUTTON -> R.string.play_button; PlayTaste.Credits.OFF -> R.string.play_nothing })
    }) { change(taste.copy(credits = it)) }
    val skip = @Composable { one: PlayTaste.Skip -> stringResource(when (one) { PlayTaste.Skip.BUTTON -> R.string.play_button; PlayTaste.Skip.AUTO -> R.string.play_auto; PlayTaste.Skip.OFF -> R.string.play_nothing }) }
    Choices("intro", stringResource(R.string.play_intros), null, PlayTaste.Skip.entries, taste.intro, skip) { change(taste.copy(intro = it)) }
    Choices("recap", stringResource(R.string.play_recaps), null, PlayTaste.Skip.entries, taste.recap, skip) { change(taste.copy(recap = it)) }
    Choices("ads", stringResource(R.string.play_ads), stringResource(R.string.play_marks_about), PlayTaste.Skip.entries, taste.ads, skip) { change(taste.copy(ads = it)) }
    Choices("outside", stringResource(R.string.play_outside), stringResource(R.string.play_outside_about), listOf(false, true), taste.asksOutside, { stringResource(if (it) R.string.yes else R.string.no) }) { change(taste.copy(asksOutside = it)) }
    val seconds = @Composable { n: Int -> stringResource(R.string.play_seconds, n) }
    Choices("back", stringResource(R.string.play_back), null, PlayTaste.JUMPS, taste.back, seconds) { change(taste.copy(back = it)) }
    Choices("forward", stringResource(R.string.play_forward), stringResource(R.string.play_jumps_about), PlayTaste.JUMPS, taste.forward, seconds) { change(taste.copy(forward = it)) }

    var every by remember { mutableStateOf(false) }
    val short = remember { (listOfNotNull(taste.sound) + Languages.preferred() + "en").distinct() }
    Choices("sound", stringResource(R.string.play_sound), stringResource(R.string.play_sound_about), listOf<String?>(null) + if (every) (short + Languages.common.sortedBy(Languages::display)).distinct() else (short + listOfNotNull(taste.sound)).distinct(), taste.sound, { it?.let(Languages::display) ?: stringResource(R.string.play_sound_usual) }) { change(taste.copy(sound = it)) }
    Chip(stringResource(if (every) R.string.taste_fewer else R.string.taste_more), false, { every = !every }, Modifier.remembersFocus("sounds"))

    val limit = @Composable { kbps: Int? -> kbps?.let(::qualityOf) ?: stringResource(R.string.quality_original) }
    Choices("home", stringResource(R.string.play_home), null, PlayTaste.LIMITS, taste.homeKbps, limit) { change(taste.copy(homeKbps = it)) }
    Choices("away", stringResource(R.string.play_away), stringResource(R.string.play_quality_about), PlayTaste.LIMITS, taste.awayKbps, limit) { change(taste.copy(awayKbps = it)) }
}
