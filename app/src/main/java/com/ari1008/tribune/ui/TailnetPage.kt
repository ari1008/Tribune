// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

package com.ari1008.tribune.ui

import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.requests.Code
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import kotlinx.coroutines.launch

@Composable
fun TailnetPage(app: TribuneApp, navigator: Navigator) = FormPage("Tailscale", navigator) { TailnetForm(app) }

/** The app's own way into the person's private network, and which of its machines to reach through it. */
@Composable
fun TailnetForm(app: TribuneApp) {
    val isOn by app.tailnet.isOn.collectAsStateWithLifecycle()
    val status by app.tailnet.status.collectAsStateWithLifecycle()
    val chosen by app.tailnet.chosen.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    LaunchedEffect(Unit) { app.tailnet.follow() }
    Text(stringResource(R.string.tailnet_about), color = Palette.secondary)
    if (!isOn) {
        ActionButton(stringResource(R.string.online_connect), app.tailnet::turnOn, Modifier.remembersFocus("tailnet", first = true), main = true)
        return
    }
    val link = status.signIn
    Text(
        when {
            status.isRunning -> stringResource(R.string.online_connected)
            status.state == "NeedsMachineAuth" -> stringResource(R.string.tailnet_approval)
            link != null -> stringResource(R.string.tailnet_sign_in_needed)
            else -> status.error ?: stringResource(R.string.online_connecting)
        }, style = Type.label,
    )
    if (link != null) SignIn(link)
    val machines = status.machines.sortedBy { it.name.lowercase() } + chosen.filter { kept -> status.machines.none { it.address == kept.address } }.map { it.copy(online = false) }
    if (machines.isNotEmpty()) {
        Text(stringResource(R.string.tailnet_through), Modifier.padding(top = 16.dp), style = Type.section)
        Text(stringResource(R.string.tailnet_through_about), color = Palette.secondary)
        for (machine in machines) {
            val about = when { !machine.online -> stringResource(R.string.tailnet_offline); machine.direct -> stringResource(R.string.tailnet_direct); else -> machine.address }
            Switch(machine.name, about, chosen.any { it.address == machine.address }, Modifier.remembersFocus("machine:${machine.address}")) { app.tailnet.choose(machine, it) }
        }
    }
    ActionButton(stringResource(R.string.online_disconnect), { scope.launch { app.tailnet.turnOff() } }, Modifier.remembersFocus("tailnet", first = true))
}

/** A phone opens the page; a TV has no browser and shows a code for the phone. */
@Composable
private fun SignIn(link: String) {
    val browser = LocalUriHandler.current
    if (!LocalMetrics.current.isTv) {
        ActionButton(stringResource(R.string.tailnet_sign_in), { runCatching { browser.openUri(link) } }, Modifier.remembersFocus("signIn"), main = true)
        return
    }
    val code = remember(link) { runCatching { QRCodeWriter().encode(link, BarcodeFormat.QR_CODE, 0, 0, mapOf(EncodeHintType.MARGIN to 3)) }.getOrNull() }
    Text(stringResource(R.string.tailnet_scan), color = Palette.secondary)
    if (code != null) Code(code, stringResource(R.string.tailnet_scan), Modifier.size(200.dp))
    Text(link, color = Palette.secondary, style = Type.small)
}
