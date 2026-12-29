// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.invite

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.view.CameraController
import androidx.camera.view.LifecycleCameraController
import androidx.camera.view.PreviewView
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.ari1008.tribune.R
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.FormPage
import com.ari1008.tribune.ui.Palette
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.LuminanceSource
import com.google.zxing.NotFoundException
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import java.util.concurrent.Executors

/** Reads the code with the camera, or takes the link pasted: some send it in a message. */
@Composable
internal fun ScanPage(onClose: () -> Unit, onLink: (String) -> Unit) {
    val context = LocalContext.current
    val hasCamera = remember { context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY) }
    var isAllowed by remember { mutableStateOf(ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) }
    var wasAsked by remember { mutableStateOf(false) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { isAllowed = it; wasAsked = true }
    LaunchedEffect(Unit) { if (hasCamera && !isAllowed) ask.launch(Manifest.permission.CAMERA) }
    var typed by remember { mutableStateOf("") }
    var isOther by remember { mutableStateOf(false) }
    FormPage(stringResource(R.string.invite_scan), onClose) {
        if (hasCamera && isAllowed) {
            Text(stringResource(R.string.invite_aim), color = Palette.secondary)
            // Any other code in sight is not a reason to stop looking.
            CodeCamera { if (Invitation.isOne(it)) onLink(it) else isOther = true }
            if (isOther) Text(stringResource(R.string.invite_not_one), color = Palette.progress)
        } else if (hasCamera && wasAsked) Text(stringResource(R.string.invite_no_camera), color = Palette.secondary)
        Text(stringResource(R.string.invite_paste), color = Palette.secondary)
        Field(typed, { typed = it }, "rivulet://invite…", KeyboardType.Uri, last = true, onDone = { onLink(typed) })
        ActionButton(stringResource(R.string.invite_read), { onLink(typed) }, enabled = typed.isNotBlank())
    }
}

@Composable
private fun CodeCamera(onCode: (String) -> Unit) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val found by rememberUpdatedState(onCode)
    val camera = remember { LifecycleCameraController(context) }
    DisposableEffect(owner) {
        val thread = Executors.newSingleThreadExecutor()
        val main = ContextCompat.getMainExecutor(context)
        camera.setEnabledUseCases(CameraController.IMAGE_ANALYSIS)
        camera.imageAnalysisBackpressureStrategy = ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST
        camera.setImageAnalysisAnalyzer(thread) { image -> image.use(CodeReader::read)?.let { main.execute { found(it) } } }
        // A tablet may only have the one in front.
        camera.initializationFuture.addListener({
            runCatching { if (!camera.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA)) camera.cameraSelector = CameraSelector.DEFAULT_FRONT_CAMERA }
        }, main)
        runCatching { camera.bindToLifecycle(owner) }
        onDispose { camera.clearImageAnalysisAnalyzer(); camera.unbind(); thread.shutdown() }
    }
    AndroidView({ PreviewView(it).apply { controller = camera } }, Modifier.fillMaxWidth().aspectRatio(1f).clip(RoundedCornerShape(14.dp)))
}

/** Nothing seen is kept: each picture is looked at once, on the device. */
internal object CodeReader {
    private val hints = mapOf(DecodeHintType.TRY_HARDER to true)

    fun read(image: ImageProxy): String? {
        val plane = image.planes[0]
        val bytes = ByteArray(plane.buffer.remaining()).also { plane.buffer.get(it) }
        // The last line may stop at its last dot.
        val lines = (bytes.size + plane.rowStride - image.width) / plane.rowStride
        return read(PlanarYUVLuminanceSource(bytes, plane.rowStride, lines, 0, 0, image.width, minOf(lines, image.height), false))
    }

    /** A dark screen can show the code light on dark. */
    fun read(picture: LuminanceSource): String? = decode(picture) ?: decode(picture.invert())
    private fun decode(picture: LuminanceSource): String? = try { QRCodeReader().decode(BinaryBitmap(HybridBinarizer(picture)), hints).text } catch (_: NotFoundException) { null } catch (_: ReaderException) { null }
}
