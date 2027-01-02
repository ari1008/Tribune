// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.Shader
import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import kotlin.math.roundToInt

/**
 * The dark violet with soft lights under every page, the same as on Apple's devices. Drawn once for a shape of screen and
 * kept: a page shows a picture, not five gradients to mix on every frame.
 */
object Backdrop {
    /** The centre is in parts of the width and the height, the reach in parts of the longer side. */
    private class Light(val color: Color, val x: Float, val y: Float, val reach: Float)

    private val lights = listOf(
        Light(Color(0xFFD67860).copy(alpha = 0.34f), 0.06f, 0.15f, 0.28f),
        Light(Color(0xFF3E8C96).copy(alpha = 0.40f), 0.95f, 0.25f, 0.28f),
        Light(Color(0xFF6854BE).copy(alpha = 0.38f), 0.60f, 0.70f, 0.34f),
        Light(Color(0xFF46786E).copy(alpha = 0.24f), 0.00f, 0.92f, 0.28f),
        Light(Color(0xFF8B68E2).copy(alpha = 0.50f), 0.50f, 1.02f, 0.36f),
    )
    private const val SIDE = 480f
    private val kept = LinkedHashMap<IntSize, ImageBitmap>()

    /** In steps of 8, so that a window being resized uses the last few again. */
    fun steps(size: Size): IntSize {
        val scale = SIDE / maxOf(size.width, size.height)
        fun step(length: Float) = maxOf(8, (length * scale / 8).roundToInt() * 8)
        return IntSize(step(size.width), step(size.height))
    }

    fun picture(size: Size): ImageBitmap {
        val steps = steps(size)
        kept[steps]?.let { return it }
        if (kept.size > 8) kept.clear()
        return draw(steps).asImageBitmap().also { kept[steps] = it }
    }

    private fun draw(size: IntSize): Bitmap {
        // Sixteen bits a part where there are: with eight, lights this soft show as bands.
        val bitmap = Bitmap.createBitmap(size.width, size.height, if (Build.VERSION.SDK_INT >= 26) Bitmap.Config.RGBA_F16 else Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawColor(Palette.background.toArgb())
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { isDither = true }
        // Listed first is on top.
        for (light in lights.asReversed()) {
            paint.shader = RadialGradient(light.x * size.width, light.y * size.height, maxOf(size.width, size.height) * light.reach, light.color.toArgb(), light.color.copy(alpha = 0f).toArgb(), Shader.TileMode.CLAMP)
            canvas.drawPaint(paint)
        }
        return bitmap
    }
}

fun Modifier.backdrop(): Modifier = drawWithCache {
    val picture = if (size.width >= 1 && size.height >= 1) Backdrop.picture(size) else null
    onDrawBehind { if (picture != null) drawImage(picture, dstSize = IntSize(size.width.roundToInt(), size.height.roundToInt()), filterQuality = FilterQuality.Medium) }
}

/** Glass on a page: nothing moves under it, so it is drawn and not blurred, which old phones could not do. */
fun Modifier.glass(shape: Shape = RoundedCornerShape(CARD_CORNER), fill: Color = Palette.surface): Modifier = background(fill, shape).border(0.75.dp, Palette.edge, shape)

/** Glass that stands over a picture or over what scrolls: dark enough for white text on any of them. */
fun Modifier.glassOver(shape: Shape = RoundedCornerShape(CARD_CORNER)): Modifier = background(Palette.overPicture, shape).border(0.75.dp, Palette.edge, shape)

val CARD_CORNER = 22.dp

/** How far from the edges what a row holds stands: the page's margin, or a card's own. Null outside of a card. */
val LocalInset = compositionLocalOf<Dp?> { null }

/** A row of a page, in its card of glass. */
@Composable
fun GlassCard(modifier: Modifier = Modifier, top: Dp = LocalMetrics.current.rowGap, content: @Composable ColumnScope.() -> Unit) {
    val m = LocalMetrics.current
    Column(Modifier.fillMaxWidth().padding(horizontal = m.cardMargin).padding(top = top).glass().padding(top = m.inset, bottom = if (m.isTv) 4.dp else 6.dp).then(modifier)) {
        CompositionLocalProvider(LocalInset provides m.inset) { content() }
    }
}

/** Where what stands in a row starts: in its card of glass, else at the page's margin. */
val inset: Dp @Composable get() = LocalInset.current ?: LocalMetrics.current.margin

/** One line of a card of glass that is drawn as several lines of a list. */
@Composable
fun Modifier.glassPart(isFirst: Boolean = false, isLast: Boolean = false): Modifier {
    val top = if (isFirst) CARD_CORNER else 0.dp
    val bottom = if (isLast) CARD_CORNER else 0.dp
    return padding(horizontal = LocalMetrics.current.cardMargin).background(Palette.surface, RoundedCornerShape(top, top, bottom, bottom))
}

/** What scrolls goes out softly above the bar that floats at the bottom of a phone. */
fun Modifier.fadesDown(over: Dp): Modifier = graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawWithContent {
    drawContent()
    val tall = over.toPx()
    drawRect(Brush.verticalGradient(0f to Color.Black, 1f to Color.Transparent, startY = size.height - tall, endY = size.height), Offset(0f, size.height - tall), Size(size.width, tall), blendMode = BlendMode.DstIn)
}

/** The colour a kind of content wears, in the mark of its row and in its icon. */
enum class Hue(val color: Color) {
    RESUME(Color(0xFFFFA54A)), FILMS(Color(0xFF9A8CFF)), SHOWS(Color(0xFF4FA8FF)), LIVE(Color(0xFFFF7F8C)), SPORT(Color(0xFF7BE495)), FAVORITES(Color(0xFFFF8FB8)),
    DOWNLOADS(Color(0xFFFFD65A)), REQUESTS(Color(0xFFD98CFF)), COLLECTIONS(Color(0xFF58D6AE)), PLAIN(Color(0xFFC9C4D6)),
}
