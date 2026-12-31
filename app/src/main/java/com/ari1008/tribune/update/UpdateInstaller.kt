// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.update

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import androidx.core.content.IntentCompat
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.await
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request

/** Hands a version to Android, which only takes it if it was signed with the same key as this one. */
class UpdateInstaller(private val context: Context, private val http: OkHttpClient) {
    private val installer get() = context.packageManager.packageInstaller

    /** Whether the person let Tribune install its updates. Before Android 8, the system asks by itself. */
    val isAllowed: Boolean get() = Build.VERSION.SDK_INT < 26 || context.packageManager.canRequestPackageInstalls()

    /** Downloads [release] straight to where Android will read it, so that it takes its room only once. The number is for [install]. */
    suspend fun download(release: AppRelease, onProgress: (Float) -> Unit): Int = withContext(Dispatchers.IO) {
        // What an earlier try left.
        installer.mySessions.forEach { discard(it.sessionId) }
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(context.packageName)
            setSize(release.bytes)
            // From Android 12 an app may update itself without a second question.
            if (Build.VERSION.SDK_INT >= 31) setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val id = installer.createSession(params)
        try {
            http.newCall(Request.Builder().url(release.url).build()).await().use { answer ->
                if (!answer.isSuccessful) throw ServerError.Unreachable()
                installer.openSession(id).use { session ->
                    session.openWrite("Tribune.apk", 0, release.bytes).use { out ->
                        copyChecked(answer.body.byteStream(), out, release) { ensureActive(); onProgress(it) }
                        session.fsync(out)
                    }
                }
            }
            id
        } catch (e: Throwable) { discard(id); throw e }
    }

    /** The rest is told to [UpdateReceiver]. */
    fun install(id: Int) {
        val result = Intent(context, UpdateReceiver::class.java).setAction(UpdateReceiver.RESULT)
        // Android writes its answer in it.
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        installer.openSession(id).use { it.commit(PendingIntent.getBroadcast(context, id, result, flags).intentSender) }
    }

    fun discard(id: Int) { try { installer.abandonSession(id) } catch (_: SecurityException) { } catch (_: IOException) { } }
}

/** What Android answers during an installation, and its word that the new version is in place. */
class UpdateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val updates = (context.applicationContext as TribuneApp).updates
        when (intent.action) {
            Intent.ACTION_MY_PACKAGE_REPLACED -> updates.installed()
            RESULT -> updates.answered(
                intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1),
                intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE),
                IntentCompat.getParcelableExtra(intent, Intent.EXTRA_INTENT, Intent::class.java),
            )
        }
    }
    companion object { const val RESULT = "com.ari1008.tribune.UPDATE_RESULT" }
}
