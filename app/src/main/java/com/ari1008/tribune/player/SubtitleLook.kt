// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import android.graphics.Color
import androidx.annotation.OptIn
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.SubtitleView
import com.ari1008.tribune.R
import com.ari1008.tribune.subtitles.Languages
import com.ari1008.tribune.subtitles.SubtitleTaste
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Type

/** Draws them as the person likes. */
@OptIn(UnstableApi::class)
internal fun SubtitleView.dress(taste: SubtitleTaste) {
    if (taste.isBoxed) setUserDefaultStyle()
    else setStyle(CaptionStyleCompat(Color.WHITE, Color.TRANSPARENT, Color.TRANSPARENT, CaptionStyleCompat.EDGE_TYPE_OUTLINE, Color.BLACK, null))
    // At the usual size, the one chosen in the device's own settings holds.
    if (taste.size == SubtitleTaste.Size.NORMAL) setUserDefaultTextSize() else setFractionalTextSize(SubtitleView.DEFAULT_TEXT_SIZE_FRACTION * taste.size.scale)
    // A file's own sizes would undo the person's.
    setApplyEmbeddedFontSizes(taste.size == SubtitleTaste.Size.NORMAL)
}

/** Where a subtitle being looked for has got to. */
@Composable
internal fun SubtitleNotice(notice: TitlePlayback.Notice, language: String, modifier: Modifier) {
    val name = Languages.display(language).lowercase()
    Row(modifier.background(androidx.compose.ui.graphics.Color(0xCC000000), CircleShape).padding(horizontal = 18.dp, vertical = 10.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
        if (notice == TitlePlayback.Notice.SEARCHING) CircularProgressIndicator(Modifier.size(18.dp), Palette.progress, strokeWidth = 2.dp)
        Text(when (notice) {
            TitlePlayback.Notice.SEARCHING -> stringResource(R.string.notice_searching, name)
            TitlePlayback.Notice.FOUND -> stringResource(R.string.notice_found, name)
            TitlePlayback.Notice.NOTHING -> stringResource(R.string.notice_nothing, name)
            TitlePlayback.Notice.NO_SOURCE -> stringResource(R.string.online_no_source)
            TitlePlayback.Notice.FAILED -> stringResource(R.string.notice_failed)
        }, style = Type.label)
    }
}
