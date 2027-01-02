// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import android.app.UiModeManager
import android.content.Context
import android.content.res.Configuration
import android.provider.Settings
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * Dark violet with soft lights, clear glass on it, violet for what to do next, lilac for how far something is. Red is left
 * to what is live or records, and white to where the remote is. The same colours as on Apple's devices.
 */
object Palette {
    /** Under every page; `Backdrop` draws the lights over it. */
    val background = Color(0xFF1B1725)
    /** Glass on the page: a card, a chip, a field. See-through: what hides something wears [panel]. */
    val surface = Color.White.copy(alpha = 0.085f)
    /** Glass on a card, and the button beside the main one. */
    val raised = Color.White.copy(alpha = 0.14f)
    /** [surface] and [raised] over the background, solid. */
    val panel = Color(0xFF2E2A37)
    val raisedPanel = Color(0xFF3B3743)
    /** Dark glass over a picture or what scrolls. */
    val overPicture = Color(0xD9221D2D)
    val edge = Brush.verticalGradient(listOf(Color.White.copy(alpha = 0.28f), Color.White.copy(alpha = 0.11f)))
    val text = Color.White
    val secondary = Color(0xFFC9C4D6)
    val onWhite = Color(0xFF0B0B0C)
    /** The main button of a page, then the chosen chip, and the line around both. */
    val main = Color(0xFF7F62D0)
    val chosen = Color(0xFF6752A0)
    val mainEdge = Color(0x80D8C8FF)
    val progress = Color(0xFFC3ADFF)
    val track = Color.White.copy(alpha = 0.22f)
    val live = Color(0xFFD42A1E)
    val error = Color(0xFFFF7F8C)
}

enum class Form { PHONE, TABLET, TV }

/**
 * The sizes that change between a phone, a tablet and a television, the same as on Apple's devices. A television draws
 * its 1920 points as 960 here, so that what is 80 there is 40.
 */
data class Metrics(
    val form: Form, val margin: Dp, /** Between the cards of a row. */ val gap: Dp, /** Between those of a grid. */ val gridGap: Dp,
    val wideCard: Dp, val resumeCard: Dp, val poster: Dp, /** The narrowest a poster of a grid gets. */ val gridPoster: Dp,
    val button: Dp, val chip: Dp, /** Above the heading of a row. */ val rowGap: Dp,
    /** The person asked the device for no movement. */ val isStill: Boolean = false,
) {
    val isTv get() = form == Form.TV
    val isPhone get() = form == Form.PHONE
    val corner get() = if (isTv) 8.dp else 12.dp
    /** From the side of a card to what it holds. */
    val inset get() = if (isTv) 16.dp else 14.dp
    /** From the side of the screen to a card. */
    val cardMargin get() = if (isTv) 32.dp else margin - 4.dp
}

val LocalMetrics = staticCompositionLocalOf<Metrics> { error("No metrics") }

fun isTelevision(context: Context): Boolean =
    (context.getSystemService(Context.UI_MODE_SERVICE) as UiModeManager).currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
        context.packageManager.hasSystemFeature("android.software.leanback")

/** The text styles of one kind of screen. */
class Styles(private val form: Form) {
    private fun size(phone: Int, tablet: Int, tv: Double) = when (form) { Form.PHONE -> phone.sp; Form.TABLET -> tablet.sp; Form.TV -> tv.sp }
    /** The title over a wide picture. */
    val hero = size(34, 60, 36.0).let { TextStyle(fontSize = it, fontWeight = FontWeight.Bold, lineHeight = it * 1.1f) }
    val page = TextStyle(fontSize = size(28, 32, 21.0), fontWeight = FontWeight.Bold)
    /** What a page is about, where the picture beside it leaves less room. */
    val heading = size(24, 30, 22.0).let { TextStyle(fontSize = it, fontWeight = FontWeight.Bold, lineHeight = it * 1.15f) }
    val section = TextStyle(fontSize = size(17, 17, 14.5), fontWeight = FontWeight.SemiBold)
    val button = TextStyle(fontSize = size(16, 16, 14.5), fontWeight = FontWeight.SemiBold)
    val body = size(17, 17, 13.5).let { TextStyle(fontSize = it, lineHeight = it * 1.32f) }
    /** The line of facts under a title. */
    val detail = size(15, 15, 12.5).let { TextStyle(fontSize = it, lineHeight = it * 1.3f) }
    /** Chips and the lines of a list. */
    val label = TextStyle(fontSize = size(15, 15, 13.5), fontWeight = FontWeight.SemiBold)
    /** What is on a channel, and the channel's name. */
    val programme = TextStyle(fontSize = size(16, 16, 14.0), fontWeight = FontWeight.Bold)
    val channel = TextStyle(fontSize = size(13, 13, 11.0))
    /** Under a card. */
    val card = TextStyle(fontSize = size(13, 13, 12.0), fontWeight = FontWeight.SemiBold)
    val note = TextStyle(fontSize = size(12, 12, 11.0))
    val small = TextStyle(fontSize = size(13, 13, 12.0), lineHeight = if (form == Form.TV) 16.sp else 17.sp)
}

private val LocalStyles = staticCompositionLocalOf<Styles> { error("No styles") }
val Type: Styles @Composable @ReadOnlyComposable get() = LocalStyles.current

@Composable
fun TribuneTheme(content: @Composable () -> Unit) {
    val context = LocalContext.current
    val television = remember { isTelevision(context) }
    val narrowest = LocalConfiguration.current.smallestScreenWidthDp
    val still = remember { Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f }
    val form = if (television) Form.TV else if (narrowest >= 600) Form.TABLET else Form.PHONE
    val styles = remember(form) { Styles(form) }
    val metrics = when (form) {
        Form.TV -> Metrics(form, 40.dp, 20.dp, 20.dp, 205.dp, 160.dp, 130.dp, 124.dp, 33.dp, 32.dp, 12.dp, still)
        Form.TABLET -> Metrics(form, 20.dp, 8.dp, 12.dp, 260.dp, 240.dp, 146.dp, 146.dp, 48.dp, 44.dp, 12.dp, still)
        Form.PHONE -> Metrics(form, 20.dp, 8.dp, 12.dp, 210.dp, 210.dp, 118.dp, 100.dp, 48.dp, 44.dp, 12.dp, still)
    }
    val colors = darkColorScheme(
        primary = Palette.progress, onPrimary = Palette.onWhite, background = Palette.background, onBackground = Palette.text,
        surface = Palette.panel, onSurface = Palette.text, onSurfaceVariant = Palette.secondary, error = Palette.error,
    )
    MaterialTheme(colorScheme = colors) {
        CompositionLocalProvider(LocalMetrics provides metrics, LocalStyles provides styles, LocalContentColor provides Palette.text, LocalTextStyle provides styles.body, content = content)
    }
}
