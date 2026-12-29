// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.ari1008.tribune.R
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.common.BitMatrix
import com.google.zxing.qrcode.QRCodeWriter

/** A link for a phone's camera. Shows nothing when the link is too long for a code. */
@Composable
fun QrCode(link: String, says: String, side: Dp = 200.dp) {
    val code = remember(link) { runCatching { QRCodeWriter().encode(link, BarcodeFormat.QR_CODE, 0, 0, mapOf(EncodeHintType.MARGIN to 3)) }.getOrNull() } ?: return
    Code(code, says, Modifier.size(side))
}

/** A sign-in someone approves on [name]'s own site: by scanning, or by typing [code] at [address]. */
@Composable
fun ApprovalCode(name: String, page: String, address: String, code: String, onCancel: () -> Unit, spot: Modifier = Modifier) {
    val browser = LocalUriHandler.current
    Text(stringResource(R.string.tracking_scan), color = Palette.secondary)
    QrCode(page, stringResource(R.string.tracking_scan))
    Text(stringResource(R.string.tracking_type_code, address), color = Palette.secondary)
    Text(code, style = Type.heading)
    Text(stringResource(R.string.tracking_waiting, name), color = Palette.secondary)
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        if (!LocalMetrics.current.isTv) ActionButton(stringResource(R.string.tracking_open, name), { runCatching { browser.openUri(page) } }, main = true)
        ActionButton(stringResource(R.string.cancel), onCancel, spot)
    }
}

@Composable
internal fun Code(code: BitMatrix, says: String, modifier: Modifier) = Canvas(modifier.background(Color.White, RoundedCornerShape(8.dp)).semantics { contentDescription = says }) {
    val side = size.minDimension / code.width
    // A hair wider than its place, or the light shows between two dots.
    for (y in 0 until code.height) for (x in 0 until code.width) if (code[x, y]) drawRect(Color.Black, Offset(x * side, y * side), Size(side + 0.5f, side + 0.5f))
}
